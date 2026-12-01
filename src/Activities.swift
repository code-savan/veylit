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
    var files: [URL] = []
    var shelfMessage = ""
    var completed = false
    var privacy = false
    var awake = false { didSet { updateAssertion() } }

    @ObservationIgnored private var assertion: IOPMAssertionID = 0
    @ObservationIgnored private var previewURL: URL?
    @ObservationIgnored private var shelfTouched = Date()

    var remaining: TimeInterval { paused > 0 ? paused : max(0, end - now.timeIntervalSince1970) }
    var running: Bool { end > now.timeIntervalSince1970 && paused == 0 }
    var hasTimer: Bool { end > 0 || paused > 0 || completed }
    var progress: Double { total > 0 ? min(1, max(0, 1 - remaining / total)) : 0 }
    var timerText: String {
        let n = Int(ceil(remaining))
        return n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60) : String(format: "%d:%02d", n / 60, n % 60)
    }
    var endsAt: Date { Date(timeIntervalSince1970: end) }
    var task: String { String(note.split(separator: "\n").first ?? "").trimmingCharacters(in: .whitespaces) }

    func start(minutes: Int = 25) {
        now = Date(); total = Double(max(1, min(180, minutes))) * 60
        end = now.timeIntervalSince1970 + total; paused = 0; completed = false
        IslandModel.shared.tab = .focus
        updateAssertion()
    }
    func togglePause() {
        now = Date()
        if paused > 0 { end = now.timeIntervalSince1970 + paused; paused = 0 }
        else if running { paused = remaining; end = 0 }
        updateAssertion()
    }
    func extend() {
        now = Date(); total = max(total, remaining) + 300
        if paused > 0 { paused += 300 } else { end = max(end, now.timeIntervalSince1970) + 300 }
        completed = false; updateAssertion()
    }
    func reset() { end = 0; paused = 0; total = 0; completed = false; updateAssertion() }

    /// Called once a second by the app clock.
    func tick() {
        if end > 0 { now = Date() }
        if end > 0 && end <= now.timeIntervalSince1970 && paused == 0 {
            end = 0; completed = true; updateAssertion()
            LiveCenter.shared.post(title: "Focus session complete", detail: "Nice work. Take a breath.", kind: "focus")
            if !privacy { NSSound(named: "Glass")?.play() }
        }
        if !files.isEmpty && Date().timeIntervalSince(shelfTouched) > 3600 && P.bool("clearShelf", true) { files.removeAll() }
    }

    func updateAssertion() {
        if assertion != 0 { IOPMAssertionRelease(assertion); assertion = 0 }
        if awake && running {
            IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                                        IOPMAssertionLevel(kIOPMAssertionLevelOn), "Veylit focus session" as CFString, &assertion)
        }
    }

    // MARK: shelf

    func accept(_ providers: [NSItemProvider]) -> Bool {
        shelfTouched = Date()
        for provider in providers {
            provider.loadItem(forTypeIdentifier: "public.file-url", options: nil) { value, _ in
                let url: URL?
                if let data = value as? Data { url = URL(dataRepresentation: data, relativeTo: nil) }
                else if let u = value as? URL { url = u } else { url = nil }
                Task { @MainActor in
                    guard let url, url.isFileURL, FileManager.default.fileExists(atPath: url.path) else { return }
                    let shelf = Activities.shared
                    if !shelf.files.contains(url) && shelf.files.count < 30 {
                        withAnimation(Motion.pick(Motion.morph)) { shelf.files.append(url) }
                    }
                }
            }
        }
        return !providers.isEmpty
    }

    func remove(_ url: URL) { withAnimation(Motion.pick(Motion.morph)) { files.removeAll { $0 == url } } }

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
struct CaptureVeylitNote: AppIntent {
    static var title: LocalizedStringResource = "Capture Note"
    static var openAppWhenRun = true
    @Parameter(title: "Text") var text: String
    @MainActor func perform() async throws -> some IntentResult {
        Activities.shared.note += (Activities.shared.note.isEmpty ? "" : "\n") + text
        IslandController.shared?.open(.note); return .result()
    }
}
struct VeylitShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartVeylitTimer(), phrases: ["Start a timer in \(.applicationName)"], shortTitle: "Focus Timer", systemImageName: "timer")
        AppShortcut(intent: ShowVeylitShelf(), phrases: ["Show \(.applicationName) shelf"], shortTitle: "Drop Shelf", systemImageName: "tray")
        AppShortcut(intent: CaptureVeylitNote(), phrases: ["Take a note in \(.applicationName)"], shortTitle: "Capture Note", systemImageName: "note.text")
    }
}
