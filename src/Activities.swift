import AppKit
import SwiftUI
import IOKit.pwr_mgt
import QuickLookUI
import AppIntents
import Observation

/// Focus timer, quick note and file shelf. Lives outside the view tree, so
/// collapsing the island never loses anything.
@MainActor @Observable
final class Activities: NSObject, QLPreviewPanelDataSource {
    static let shared = Activities()

    /// The words of the note you last wrote. Its first line can sit in the notch as today's task.
    var note = UserDefaults.standard.string(forKey: "quickNote") ?? "" {
        didSet { UserDefaults.standard.set(note, forKey: "quickNote") }
    }
    var taskPinned = UserDefaults.standard.bool(forKey: "taskPinned") {
        didSet { UserDefaults.standard.set(taskPinned, forKey: "taskPinned") }
    }
    var end = UserDefaults.standard.double(forKey: "focusEnd") {
        didSet { UserDefaults.standard.set(end, forKey: "focusEnd") }
    }
    var paused = UserDefaults.standard.double(forKey: "focusPaused") {
        didSet { UserDefaults.standard.set(paused, forKey: "focusPaused") }
    }
    var total = UserDefaults.standard.double(forKey: "focusTotal") {
        didSet { UserDefaults.standard.set(total, forKey: "focusTotal") }
    }
    var now = Date()
    static let shelfLimit = 30
    var files: [URL] = []
    var shelfMessage = ""
    var completed = false
    var privacy = false { didSet { if privacy && !oldValue { NoteWindow.shared.hide() } } }
    var awake = false { didSet { updateAssertion() } }

    @ObservationIgnored private var assertion: IOPMAssertionID = 0
    @ObservationIgnored private var previewURL: URL?
    @ObservationIgnored private var shelfTouched = Date()
    @ObservationIgnored private(set) var shelfLightDue = false

    var remaining: TimeInterval { paused > 0 ? paused : max(0, end - now.timeIntervalSince1970) }
    var running: Bool { end > now.timeIntervalSince1970 && paused == 0 }
    var hasTimer: Bool { end > 0 || paused > 0 || completed }
    /// A session is under way, paused or not.
    var inSession: Bool { hasTimer && !completed }
    var progress: Double { total > 0 ? min(1, max(0, 1 - remaining / total)) : 0 }
    var timerText: String {
        let n = Int(ceil(remaining))
        return n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60) : String(format: "%d:%02d", n / 60, n % 60)
    }
    var endsAt: Date { Date(timeIntervalSince1970: end) }
    var task: String { String(note.split(separator: "\n").first ?? "").trimmingCharacters(in: .whitespaces) }

    /// How much of the session has gone by, pauses left out.
    func elapsed(at date: Date) -> TimeInterval {
        max(0, total - (paused > 0 ? paused : max(0, end - date.timeIntervalSince1970)))
    }

    func start(minutes: Int = 25, task: UUID? = nil) {
        FocusTasks.shared.settle()
        let minutes = max(1, min(180, minutes))
        now = Date(); total = Double(minutes) * 60
        end = now.timeIntervalSince1970 + total; paused = 0; completed = false
        FocusTasks.shared.began(minutes: minutes, task: task)
        IslandModel.shared.tab = .focus
        updateAssertion()
    }
    func togglePause() {
        FocusTasks.shared.settle()
        now = Date()
        if paused > 0 { end = now.timeIntervalSince1970 + paused; paused = 0 }
        else if running { paused = remaining; end = 0 }
        updateAssertion()
    }
    func extend() {
        FocusTasks.shared.settle()
        now = Date(); total = max(total, remaining) + 300
        if paused > 0 { paused += 300 } else { end = max(end, now.timeIntervalSince1970) + 300 }
        completed = false; updateAssertion()
    }
    func reset() {
        FocusTasks.shared.settle()
        end = 0; paused = 0; total = 0; completed = false; updateAssertion()
        FocusTasks.shared.ended()
        IslandModel.shared.leaveIfOff()
    }

    /// Called once a second by the app clock.
    func tick() {
        if end > 0 { now = Date() }
        if end > 0 && end <= now.timeIntervalSince1970 && paused == 0 {
            FocusTasks.shared.settle()
            end = 0; completed = true; updateAssertion()
            LiveCenter.shared.post(title: "Focus session complete", detail: "Nice work. Take a breath.", kind: "focus")
            if !privacy { NSSound(named: "Glass")?.play() }
        }
        if !files.isEmpty && Date().timeIntervalSince(shelfTouched) > 3600 && P.bool("clearShelf", true) { clearShelf() }
    }

    func updateAssertion() {
        if assertion != 0 { IOPMAssertionRelease(assertion); assertion = 0 }
        if awake && running {
            IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                                        IOPMAssertionLevel(kIOPMAssertionLevelOn), "Veylit focus session" as CFString, &assertion)
        }
    }

    // MARK: shelf

    /// Files dropped on the Shelf. `pasteboard` is the drag itself, read first while it's still there.
    func accept(_ providers: [NSItemProvider], pasteboard: NSPasteboard? = nil) -> Bool {
        shelfTouched = Date()
        shelfMessage = ""
        DroppedFiles.read(providers, pasteboard: pasteboard, for: .shelf) { urls, lost in
            let shelf = Activities.shared
            var full = false
            let before = shelf.files.count
            withAnimation(Motion.pick(Motion.morph)) {
                for url in urls where !shelf.files.contains(url) {
                    if shelf.files.count < Self.shelfLimit { shelf.files.append(url) } else { full = true; DroppedFiles.letGo(url) }
                }
            }
            if shelf.files.count > before { shelf.shelfLightDue = true; shelf.lightShelf() }
            if full { shelf.shelfMessage = "The Shelf holds \(Self.shelfLimit) files. Clear a few first." }
            else if lost > 0 { shelf.shelfMessage = lost == 1 ? "That one couldn't be read. Try dragging the saved file." : "\(lost) of those couldn't be read." }
        }
        return !providers.isEmpty
    }

    /// Dropping a file opens the island, so the light waits until it has closed again.
    func lightShelf() {
        guard shelfLightDue, IslandModel.shared.mode != .expanded else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [self] in
            guard shelfLightDue, IslandModel.shared.mode != .expanded else { return }
            shelfLightDue = false
            guard !files.isEmpty, !privacy, P.livingLightCopies, IslandController.shared?.quietForLight != true else { return }
            LivingLight.shared.pulse(.shelf)
        }
    }

    func remove(_ url: URL) { withAnimation(Motion.pick(Motion.morph)) { files.removeAll { $0 == url } }; letGo([url]); IslandModel.shared.leaveIfOff() }

    func clearShelf() {
        let old = files
        withAnimation(Motion.pick(Motion.morph)) { files.removeAll() }
        shelfMessage = ""
        letGo(old)
        IslandModel.shared.leaveIfOff()
    }

    /// Copies Veylit made go to the Trash, unless Drop is still using them.
    private func letGo(_ urls: [URL]) { for u in urls where !DropModel.shared.staged.contains(u) { DroppedFiles.letGo(u) } }

    /// Pictures Veylit is holding come back after a restart: there may be no other copy.
    func restoreShelf() {
        for u in DroppedFiles.waiting(.shelf) where !files.contains(u) && files.count < Self.shelfLimit { files.append(u) }
        DroppedFiles.waiting(.drop).forEach(DroppedFiles.letGo)
        shelfTouched = Date()
    }

    func airDrop(_ urls: [URL]) {
        guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: urls) else {
            shelfMessage = "AirDrop isn't available right now."; return
        }
        service.perform(withItems: urls)
    }

    func preview(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { shelfMessage = "That file has moved or was deleted."; return }
        previewURL = url
        if let panel = QLPreviewPanel.shared() { panel.dataSource = self; panel.reloadData(); panel.makeKeyAndOrderFront(nil) }
    }
    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { previewURL == nil ? 0 : 1 }
    }
    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated { previewURL as NSURL? }
    }
}

// MARK: - App Intents (Shortcuts; Siri where the build includes metadata)

struct StartVeylitTimer: AppIntent {
    static var title: LocalizedStringResource = "Start Focus Timer"
    static var description = IntentDescription("Start a 25-minute focus session in Veylit.")
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        Activities.shared.start(); IslandController.shared?.open(.focus); return .result()
    }
}
struct ShowVeylitShelf: AppIntent {
    static var title: LocalizedStringResource = "Show Drop Shelf"
    static var openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult { IslandController.shared?.open(.shelf); return .result() }
}
struct NotesOff: Error, CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource { "Notes is turned off in Veylit Settings." }
}
struct CaptureVeylitNote: AppIntent {
    static var title: LocalizedStringResource = "Capture Note"
    static var openAppWhenRun = true
    @Parameter(title: "Text") var text: String
    @MainActor func perform() async throws -> some IntentResult {
        guard P.notes else { throw NotesOff() }
        NotesModel.shared.add(text); return .result()
    }
}
struct VeylitShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartVeylitTimer(), phrases: ["Start a timer in \(.applicationName)"], shortTitle: "Focus Timer", systemImageName: "timer")
        AppShortcut(intent: ShowVeylitShelf(), phrases: ["Show \(.applicationName) shelf"], shortTitle: "Drop Shelf", systemImageName: "tray")
        AppShortcut(intent: CaptureVeylitNote(), phrases: ["Take a note in \(.applicationName)"], shortTitle: "Capture Note", systemImageName: "note.text")
    }
}
