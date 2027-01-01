// Recent: what you just did, and a way back.
//
// Remembers apps you quit and files you moved, renamed or put in the Trash in
// Finder, so ⌃⌥Z (or a click in the Recent tab) can bring them back. Only names
// and places are kept, never what's inside a file. It all stays on this Mac for
// 24 hours (or 7 days), and nothing is recorded while Privacy is on.

import AppKit
import CoreServices
import Observation
import SwiftUI

extension Date {
    func ago(now: Date = Date()) -> String {
        let s = now.timeIntervalSince(self)
        if s < 60 { return "Just now" }
        if s < 3600 { return "\(Int(s / 60)) min ago" }
        if s < 86_400 { return "\(Int(s / 3600)) hr ago" }
        let days = Int(s / 86_400)
        return days == 1 ? "1 day ago" : "\(days) days ago"
    }
}

extension P {
    static var undo: Bool { bool("undoHistory", true) }
    /// How long copies and recent actions are kept: 24 hours, or 7 days.
    static var historyHours: Double { double("historyHours", 24) }
    static var historyCutoff: Date { Date().addingTimeInterval(-historyHours * 3600) }
}

struct RecentAction: Identifiable, Codable, Equatable {
    enum Kind: String, Codable { case quit, move, rename, trash }
    struct Move: Codable, Hashable { var from: String, to: String }
    var id = UUID()
    var kind: Kind
    var name: String
    var bundleID: String?
    var moves: [Move] = []
    var date = Date()

    /// What happened, and between which folders when there is only one to name.
    var detail: String {
        let from = Set(moves.map { ($0.from as NSString).deletingLastPathComponent })
        let origin = from.count == 1 ? from.first.map { " from " + Self.folderName($0) } ?? "" : ""
        switch kind {
        case .quit: return "Quit"
        case .rename: return "Renamed" + (moves.first.map { " from " + ($0.from as NSString).lastPathComponent } ?? "")
        case .trash: return "Trashed" + origin
        case .move: return "Moved" + origin + (moves.first.map { " to " + Self.folderName(($0.to as NSString).deletingLastPathComponent) } ?? "")
        }
    }
    private static func folderName(_ path: String) -> String { FileManager.default.displayName(atPath: path) }

    func ago(now: Date = Date()) -> String { date.ago(now: now) }
    var undoTitle: String {
        switch kind {
        case .quit: return "Reopen"
        case .rename: return "Rename Back"
        case .move, .trash: return "Put Back"
        }
    }
}

/// Finds moves in a stream of "this file's path changed" events. macOS sends one
/// for the old path and one for the new, sharing the file's ID.
struct MoveFinder {
    private var waiting: [UInt64: (path: String, at: Date)] = [:]
    let home: String

    init(home: String = NSHomeDirectory()) { self.home = home }

    mutating func add(id: UInt64, path: String, at now: Date = Date()) -> RecentAction.Move? {
        waiting = waiting.filter { now.timeIntervalSince($0.value.at) < 3 }
        guard let old = waiting.removeValue(forKey: id), old.path != path else { waiting[id] = (path, now); return nil }
        let move = RecentAction.Move(from: old.path, to: path)
        // Coming out of the Trash is itself an undo.
        guard !inTrash(move.from), isPersonal(move.from), isPersonal(move.to) else { return nil }
        return move
    }

    func inTrash(_ path: String) -> Bool { path.hasPrefix(home + "/.Trash/") }

    /// Leaves out hidden files, half-finished downloads and the insides of apps and packages.
    func isPersonal(_ path: String) -> Bool {
        var parts = path.dropFirst(home.count).split(separator: "/").map(String.init)
        guard path.hasPrefix(home + "/"), let last = parts.last else { return false }
        if parts.first == ".Trash" { parts.removeFirst() }
        if last.contains(".sb-") || last.hasPrefix("~$") { return false }
        if ["download", "crdownload", "part", "partial", "tmp"].contains((last as NSString).pathExtension.lowercased()) { return false }
        if parts.contains(where: { $0.hasPrefix(".") || $0 == "node_modules" }) { return false }
        return !parts.dropLast().contains { ["app", "photoslibrary", "bundle", "framework", "xcodeproj", "fcpbundle", "band"].contains(($0 as NSString).pathExtension.lowercased()) }
    }

    func kind(of m: RecentAction.Move) -> RecentAction.Kind {
        if inTrash(m.to) { return .trash }
        return (m.from as NSString).deletingLastPathComponent == (m.to as NSString).deletingLastPathComponent ? .rename : .move
    }
}

struct UndoFailure: Equatable {
    var action: RecentAction
    var index: Int
    var reason: String
}

enum PutBack {
    enum Failure: Error, Equatable {
        case gone, taken, noFolder, blocked
        var text: String {
            switch self {
            case .gone: return "It's been moved or deleted since."
            case .taken: return "Something with the same name is already there."
            case .noFolder: return "The folder it came from is gone."
            case .blocked: return "macOS didn't allow it. You can move it back in Finder."
            }
        }
    }
    /// Never replaces anything: if the old place is taken, the file stays where it is.
    static func run(_ m: RecentAction.Move) -> Failure? {
        let fm = FileManager.default
        // Changing only capitals looks "taken" on most Macs, because it's the same file.
        let sameFile = m.from.lowercased() == m.to.lowercased()
        guard sameFile || !fm.fileExists(atPath: m.from) else { return .taken }
        guard fm.fileExists(atPath: (m.from as NSString).deletingLastPathComponent) else { return .noFolder }
        // Just try it: macOS can refuse to say what's in the Trash yet still allow the move.
        do { try fm.moveItem(atPath: m.to, toPath: m.from); return nil }
        catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile { return .gone }
        catch CocoaError.fileWriteFileExists { return .taken }
        catch { return m.to.hasPrefix(NSHomeDirectory() + "/.Trash/") ? viaFinder(m) : .blocked }
    }

    /// Only Finder may take things out of the Trash, so ask it to. macOS checks with the person once.
    private static func viaFinder(_ m: RecentAction.Move) -> Failure? {
        let fm = FileManager.default
        let folder = (m.from as NSString).deletingLastPathComponent, name = (m.to as NSString).lastPathComponent
        // The Trash adds a number when two names clash, so it may come back under that name first.
        let landed = folder + "/" + name
        guard (m.to as NSString).deletingLastPathComponent == NSHomeDirectory() + "/.Trash", !fm.fileExists(atPath: landed) else { return .blocked }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", """
            on run argv
              with timeout of 120 seconds
                tell application "Finder" to move item (item 1 of argv) of trash to folder ((POSIX file (item 2 of argv)) as text)
              end timeout
            end run
            """, name.replacingOccurrences(of: ":", with: "/"), folder]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return .blocked }
        p.waitUntilExit()
        guard p.terminationStatus == 0, fm.fileExists(atPath: landed) else { return .blocked }
        if landed != m.from { try? fm.moveItem(atPath: landed, toPath: m.from) }
        return nil
    }
}

@MainActor @Observable
final class RecentsModel {
    static let shared = RecentsModel()

    /// Newest first.
    private(set) var actions: [RecentAction] = []
    /// The last undo that didn't work, for the open island: alerts only show when it's closed.
    private(set) var failure: UndoFailure?
    /// The failed one keeps its row even when its file is gone and there's nothing left to undo.
    var rows: [RecentAction] {
        guard let failure, !actions.contains(where: { $0.id == failure.action.id }) else { return actions }
        var list = actions
        list.insert(failure.action, at: min(failure.index, list.count))
        return list
    }

    @ObservationIgnored private var stream: FSEventStreamRef?
    @ObservationIgnored private var regular: Set<String> = []
    @ObservationIgnored private var shuttingDown = false
    @ObservationIgnored private var finderLeft = Date.distantPast
    @ObservationIgnored private var mine: Set<RecentAction.Move> = []
    @ObservationIgnored private var saveWork: DispatchWorkItem?
    @ObservationIgnored private var busy = false
    /// ⌃⌥Z pressed again before the last one finished.
    @ObservationIgnored private var again = 0

    private static var file: URL { ClipboardModel.folder.appendingPathComponent("recent.json") }

    func start() {
        if let d = try? Data(contentsOf: Self.file), let list = try? JSONDecoder().decode([RecentAction].self, from: d) { actions = list }
        prune()
        watchApps()
        sync()
        let t = Timer(timeInterval: 900, repeats: true) { _ in MainActor.assumeIsolated { RecentsModel.shared.prune(); ClipboardModel.shared.prune() } }
        t.tolerance = 120
        RunLoop.main.add(t, forMode: .common)
    }

    /// Starts or stops watching files to match the setting.
    func sync() { P.undo ? watchFiles() : stopWatching() }

    func prune() {
        let kept = actions.filter { $0.date > P.historyCutoff }.prefix(200)
        if kept.count != actions.count { actions = Array(kept); save() }
    }

    func clear() { withAnimation(Motion.pick(Motion.morph)) { actions = [] }; save() }
    func remove(_ a: RecentAction) { withAnimation(Motion.pick(Motion.morph)) { actions.removeAll { $0.id == a.id } }; save() }

    func forgetFailure() { if failure != nil { withAnimation(Motion.pick(Motion.morph)) { failure = nil } } }

    private var recording: Bool { P.undo && !shuttingDown && !Activities.shared.privacy }

    // MARK: apps

    private func watchApps() {
        let ws = NSWorkspace.shared.notificationCenter
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular { if let id = app.bundleIdentifier { regular.insert(id) } }
        func on(_ name: Notification.Name, _ block: @escaping @MainActor (NSRunningApplication?) -> Void) {
            ws.addObserver(forName: name, object: nil, queue: .main) { n in
                let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                MainActor.assumeIsolated { block(app) }
            }
        }
        on(NSWorkspace.didActivateApplicationNotification) { app in
            guard let app, let id = app.bundleIdentifier, app.activationPolicy == .regular else { return }
            RecentsModel.shared.regular.insert(id)
        }
        on(NSWorkspace.didLaunchApplicationNotification) { app in
            guard let id = app?.bundleIdentifier else { return }
            RecentsModel.shared.reopened(id)
        }
        on(NSWorkspace.didDeactivateApplicationNotification) { app in
            if app?.bundleIdentifier == "com.apple.finder" { RecentsModel.shared.finderLeft = Date() }
        }
        on(NSWorkspace.didTerminateApplicationNotification) { app in
            guard let app, let id = app.bundleIdentifier else { return }
            RecentsModel.shared.quit(id, name: app.localizedName ?? id)
        }
        on(NSWorkspace.willPowerOffNotification) { _ in
            // Shutting down quits everything; that isn't something to undo. It can be cancelled, though.
            RecentsModel.shared.shuttingDown = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 90) { RecentsModel.shared.shuttingDown = false }
        }
    }

    func quit(_ id: String, name: String) {
        guard recording, regular.contains(id), id != Bundle.main.bundleIdentifier, id != "com.apple.finder" else { return }
        actions.removeAll { $0.kind == .quit && $0.bundleID == id }
        add(RecentAction(kind: .quit, name: name, bundleID: id))
    }

    private func reopened(_ id: String) {
        guard actions.contains(where: { $0.kind == .quit && $0.bundleID == id }) else { return }
        withAnimation(Motion.pick(Motion.morph)) { actions.removeAll { $0.kind == .quit && $0.bundleID == id } }
        save()
    }

    private func add(_ a: RecentAction) {
        withAnimation(Motion.pick(Motion.morph)) { actions.insert(a, at: 0) }
        prune(); save()
    }

    // MARK: files

    private final class Watcher { var finder = MoveFinder() }

    private func watchFiles() {
        guard stream == nil else { return }
        let home = NSHomeDirectory()
        let folders = ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", ".Trash", "Library/Mobile Documents/com~apple~CloudDocs"].map { "\(home)/\($0)" }
        let watcher = Unmanaged.passRetained(Watcher())
        var context = FSEventStreamContext(version: 0, info: watcher.toOpaque(), retain: nil, release: { p in p.map { Unmanaged<Watcher>.fromOpaque($0).release() } }, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let w = Unmanaged<Watcher>.fromOpaque(info).takeUnretainedValue()
            let list = unsafeBitCast(paths, to: CFArray.self) as NSArray
            var moves: [RecentAction.Move] = []
            for i in 0..<count where flags[i] & UInt32(kFSEventStreamEventFlagItemRenamed) != 0 {
                guard let e = list[i] as? [String: Any], let path = e[kFSEventStreamEventExtendedDataPathKey as String] as? String,
                      let id = (e[kFSEventStreamEventExtendedFileIDKey as String] as? NSNumber)?.uint64Value else { continue }
                if let m = w.finder.add(id: id, path: path) { moves.append(m) }
            }
            guard !moves.isEmpty else { return }
            Task { @MainActor in RecentsModel.shared.moved(moves) }
        }
        let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagUseExtendedData
        guard let s = FSEventStreamCreate(nil, callback, &context, folders as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.5, UInt32(flags)) else { watcher.release(); return }
        FSEventStreamSetDispatchQueue(s, DispatchQueue(label: "veylit.recent", qos: .utility))
        FSEventStreamStart(s)
        stream = s
    }

    private func stopWatching() {
        guard let s = stream else { return }
        FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s); stream = nil
    }

    /// Only what you do in Finder counts. Other apps rename files constantly while saving.
    private var inFinder: Bool {
        (P.testCopy && P.bool("undoAnyApp", false)) || NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" || Date().timeIntervalSince(finderLeft) < 1.5
    }

    private func moved(_ found: [RecentAction.Move]) {
        let ours = found.filter { mine.remove($0) != nil }
        guard recording, inFinder else { return }
        record(found.filter { !ours.contains($0) })
    }

    /// Things moved together (a multiple selection) come back together.
    func record(_ moves: [RecentAction.Move], at now: Date = Date()) {
        let finder = MoveFinder()
        for m in moves {
            let kind = finder.kind(of: m), folder = (m.to as NSString).deletingLastPathComponent
            if kind != .rename, let first = actions.first, first.kind == kind, now.timeIntervalSince(first.date) < 1.5, first.moves.count < 500,
               let last = first.moves.last, (last.to as NSString).deletingLastPathComponent == folder {
                actions[0].moves.append(m)
                actions[0].name = "\(actions[0].moves.count) items"
            } else {
                add(RecentAction(kind: kind, name: ((kind == .rename ? m.to : m.from) as NSString).lastPathComponent, moves: [m], date: now))
            }
        }
        save()
    }

    // MARK: undo

    func undoLast() {
        guard !busy else { again += 1; return }
        guard let a = actions.first else {
            LiveCenter.shared.post(title: "Nothing to undo", detail: P.undo ? "Quit an app or move a file in Finder, and it'll wait here." : "Turn on “Save what I close and move” in Veylit Settings › Undo.", kind: "undo", notify: false)
            return
        }
        undo([a])
    }

    /// Everything from the newest back to and including this one.
    func upTo(_ a: RecentAction) -> [RecentAction] { actions.firstIndex(of: a).map { Array(actions[...$0]) } ?? [] }

    func undo(_ list: [RecentAction]) {
        guard !busy, !list.isEmpty else { return }
        busy = true; haptic(); Tips.used("undo"); forgetFailure()
        Task {
            var done: [RecentAction] = [], problem: String?
            for a in list {
                let index = actions.firstIndex { $0.id == a.id } ?? 0
                guard let why = await undoOne(a) else { done.append(a); continue }
                if problem == nil {
                    problem = why
                    if IslandModel.shared.mode == .expanded { withAnimation(Motion.pick(Motion.morph)) { failure = UndoFailure(action: a, index: index, reason: why) } }
                }
            }
            busy = false
            defer { if again > 0 { again -= 1; if problem == nil, !actions.isEmpty { undoLast() } else { again = 0 } } }
            tell(done, problem: problem)
        }
    }

    /// Something that came back shows in the island; anything that didn't is put into words.
    func tell(_ done: [RecentAction], problem: String?) {
        if let problem, done.isEmpty {
            LiveCenter.shared.post(title: "Couldn't undo", detail: problem, kind: "undo", notify: false)
        } else if let a = done.first {
            let title = done.count > 1 ? "\(done.count) things undone" : a.kind == .quit ? "\(a.name) is back" : "Back where it was"
            if problem == nil, IslandModel.shared.showEcho(.undone(a)) {
                AccessibilityNotification.Announcement(title).post()
                return
            }
            LiveCenter.shared.post(title: title, detail: problem.map { "One thing couldn't be undone. \($0)" } ?? (done.count > 1 ? done.map(\.name).joined(separator: ", ") : a.kind == .quit ? "Reopened" : a.moves.count == 1 ? (a.moves[0].from as NSString).abbreviatingWithTildeInPath : a.name), kind: "undo", notify: false)
        }
    }

    /// Returns why it couldn't, or nil when it's back.
    private func undoOne(_ a: RecentAction) async -> String? {
        if a.kind == .quit {
            guard let id = a.bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return "\(a.name) isn't on this Mac any more." }
            do { _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init()) } catch { return "\(a.name) didn't open." }
            remove(a); return nil
        }
        let back = Array(a.moves.reversed())
        for m in back {
            mine.insert(.init(from: m.to, to: m.from))
            // Coming out of the Trash can take a second step, back to its own name.
            let landed = (m.from as NSString).deletingLastPathComponent + "/" + (m.to as NSString).lastPathComponent
            if a.kind == .trash, landed != m.from {
                let step = RecentAction.Move(from: landed, to: m.from); mine.insert(step)
                DispatchQueue.main.asyncAfter(deadline: .now() + 150) { [weak self] in self?.mine.remove(step) }
            }
        }
        let results = await Task.detached(priority: .userInitiated) { back.map { PutBack.run($0) } }.value
        let left = zip(back, results).filter { $0.1 != nil }
        for (m, _) in left { mine.remove(.init(from: m.to, to: m.from)) }
        guard let why = left.first?.1 else { remove(a); return nil }
        // Keep only what's still out of place, unless it's gone for good.
        let still = left.filter { $0.1 != .gone }.map(\.0)
        if still.isEmpty { remove(a) } else if let i = actions.firstIndex(of: a) { actions[i].moves = still.reversed(); save() }
        return why.text
    }

    private func save() {
        saveWork?.cancel()
        let snapshot = actions, file = Self.file
        let work = DispatchWorkItem { if let d = try? JSONEncoder().encode(snapshot) { try? d.write(to: file, options: .atomic) } }
        saveWork = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.6, execute: work)
    }
}
