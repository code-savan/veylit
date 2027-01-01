// Tasks for the Focus tab: a title, a day it's due, and the time spent on it.
// Kept in one small file on this Mac, with the session being timed, so time is
// never counted twice or lost if Veylit quits halfway.

import AppKit
import Observation
import SwiftUI

struct FocusTask: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var due: Day?
    var spent: TimeInterval = 0
    var added = Date()

    static func inOrder(_ a: FocusTask, _ b: FocusTask) -> Bool {
        switch (a.due, b.due) {
        case let (x?, y?) where x != y: return x < y
        case (_?, nil): return true
        case (nil, _?): return false
        default: return a.added < b.added
        }
    }
}

/// A date with no time or time zone, so it stays the same day wherever the Mac goes.
struct Day: Codable, Equatable, Comparable {
    var year: Int, month: Int, day: Int

    init(_ date: Date, calendar: Calendar = .current) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        year = c.year ?? 0; month = c.month ?? 0; day = c.day ?? 0
    }
    static func from(today days: Int, now: Date = Date()) -> Day { Day(Calendar.current.date(byAdding: .day, value: days, to: now) ?? now) }

    func date(calendar: Calendar = .current) -> Date { calendar.date(from: DateComponents(year: year, month: month, day: day)) ?? Date() }
    func daysAway(now: Date = Date(), calendar: Calendar = .current) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date(calendar: calendar))).day ?? 0
    }
    func label(now: Date = Date()) -> String {
        let away = daysAway(now: now)
        switch away {
        case ..<(-1): return "\(-away) days late"
        case -1: return "Yesterday"
        case 0: return "Today"
        case 1: return "Tomorrow"
        default:
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US")
            f.dateFormat = away < 7 ? "EEEE" : (Day(now).year == year ? "d MMM" : "d MMM yyyy")
            return f.string(from: date())
        }
    }
    static func < (a: Day, b: Day) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }
}

@MainActor @Observable
final class FocusTasks {
    static let shared = FocusTasks()

    /// The session on the clock. `counted` is how much of it has already gone to a task.
    struct Session: Codable, Equatable {
        var id = UUID()
        var task: UUID?
        var counted: TimeInterval
        var minutes: Int
    }
    struct Gone: Equatable { let task: FocusTask, completed: Bool, session: UUID? }
    private struct Saved: Codable { var tasks: [FocusTask], session: Session? }

    private(set) var tasks: [FocusTask] = []
    private(set) var session: Session?
    /// Ticked, and about to leave the list.
    private(set) var ticked: Set<UUID> = []
    private(set) var gone: Gone?
    private(set) var latest: UUID?
    enum Trouble { case unreadable, unsaved }
    private(set) var trouble: Trouble?

    var draft = "" { didSet { keyPressed() } }
    /// The keyboard is in the field for a new task.
    var typing = false { didSet { released() } }
    private(set) var editing: UUID? { didSet { released() } }
    var editingTitle = ""
    var datePicking: UUID? = nil { didSet { released() } }
    nonisolated static let usualMinutes = 25
    var minutes = min(180, max(5, Int(P.double("focusMinutes", Double(usualMinutes))))) { didSet { P.set(Double(minutes), "focusMinutes") } }

    /// Someone is in the middle of something, so the island shouldn't close under them.
    var holding: Bool {
        guard !Activities.shared.privacy else { return false }
        return (typing && (!draft.isEmpty || justTyped)) || editing != nil || datePicking != nil
    }
    private func released() { if !holding { IslandController.shared?.closeSoon() } }

    /// Leaves time to think of the next task before the island closes on an empty field.
    private func keyPressed() {
        justTyped = true
        typedWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.justTyped = false; self?.released() }
        typedWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }
    @ObservationIgnored private var justTyped = false
    @ObservationIgnored private var typedWork: DispatchWorkItem?

    @ObservationIgnored private var goneWork: DispatchWorkItem?
    @ObservationIgnored private var canSave = true

    init() { load() }

    // MARK: the list

    var current: FocusTask? { session?.task.flatMap { id in tasks.first { $0.id == id } } }
    var listed: [FocusTask] { tasks.filter { $0.id != session?.task }.sorted(by: FocusTask.inOrder) }

    func add(_ title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let task = FocusTask(title: title)
        withAnimation(Motion.pick(Motion.morph)) { tasks.append(task); latest = task.id }
        save()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { withAnimation(Motion.pick(Motion.smooth)) { if self.latest == task.id { self.latest = nil } } }
    }
    func rename(_ id: UUID, _ title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        change(id) { $0.title = title }
    }
    func beginRename(_ task: FocusTask) {
        finishRename()
        editingTitle = task.title; editing = task.id
    }
    func finishRename(saving: Bool = true) {
        guard let id = editing else { return }
        editing = nil
        if saving { rename(id, editingTitle) }
    }
    func setDue(_ id: UUID, _ day: Day?) { change(id) { $0.due = day } }

    private func change(_ id: UUID, _ edit: (inout FocusTask) -> Void) {
        guard let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(Motion.pick(Motion.morph)) { edit(&tasks[i]) }
        save()
    }

    /// Crosses it out for a moment, in case that was a slip, then takes it away.
    func tick(_ id: UUID) {
        guard ticked.insert(id).inserted else { ticked.remove(id); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) { if self.ticked.contains(id) { self.remove(id, completed: true) } }
    }

    func remove(_ id: UUID, completed: Bool) {
        settle()
        if editing == id { finishRename() }
        ticked.remove(id)
        guard let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(Motion.pick(Motion.morph)) {
            let linked = session?.task == id
            gone = Gone(task: tasks.remove(at: i), completed: completed, session: linked ? session?.id : nil)
            if linked { session?.task = nil }
        }
        if datePicking == id { datePicking = nil }
        save()
        goneWork?.cancel()
        let work = DispatchWorkItem { withAnimation(Motion.pick(Motion.morph)) { FocusTasks.shared.gone = nil } }
        goneWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
    }

    func undo() {
        guard let back = gone else { return }
        goneWork?.cancel()
        withAnimation(Motion.pick(Motion.morph)) {
            tasks.append(back.task); gone = nil
            // `counted` stays put, so the time since then goes to this task after all.
            if let s = session, s.id == back.session, s.task == nil { session?.task = back.task.id }
        }
        settle()
        save()
    }

    // MARK: time spent

    func spent(on task: FocusTask, now: Date) -> TimeInterval {
        session?.task == task.id ? task.spent + uncounted(at: now) : task.spent
    }
    /// Time on the clock that hasn't gone to a task yet.
    private func uncounted(at now: Date) -> TimeInterval { max(0, Activities.shared.elapsed(at: now) - (session?.counted ?? 0)) }

    /// Gives the time so far to the task being timed. Call before anything changes the timer or the task.
    func settle(now: Date = Date()) {
        guard let id = session?.task, let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        let extra = uncounted(at: now)
        guard extra > 0 else { return }
        tasks[i].spent += extra
        session?.counted += extra
        save()
    }

    func began(minutes: Int, task: UUID?) { session = Session(task: task, counted: 0, minutes: minutes); save() }
    func ended() { session = nil; save() }

    /// Starts a session on this task, or moves the one that's running over to it.
    func focus(on id: UUID) {
        let a = Activities.shared
        guard a.inSession else { return a.start(minutes: minutes, task: id) }
        settle()
        withAnimation(Motion.pick(Motion.morph)) {
            if session == nil { session = Session(task: nil, counted: 0, minutes: minutes) }
            session?.task = id
            session?.counted = a.elapsed(at: Date())
        }
        save()
    }

    // MARK: saving

    private static var folder: URL { P.support("Focus") }
    private static var file: URL { folder.appendingPathComponent("tasks.json") }

    private func load() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: Self.file.path) else { return }
        do {
            let saved = try JSONDecoder().decode(Saved.self, from: Data(contentsOf: Self.file))
            tasks = saved.tasks
            session = Activities.shared.hasTimer ? saved.session : nil
        } catch {
            let kept = Self.folder.appendingPathComponent("tasks-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            canSave = (try? fm.moveItem(at: Self.file, to: kept)) != nil
            trouble = canSave ? .unreadable : .unsaved
        }
    }

    private func save() {
        guard canSave, let data = try? JSONEncoder().encode(Saved(tasks: tasks, session: session)) else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: Self.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        do { try data.write(to: Self.file, options: .atomic) } catch { trouble = .unsaved; return }
        if trouble == .unsaved { trouble = nil }
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file.path)
    }
}

extension TimeInterval {
    /// "40 min", "2 hr 15 min"
    var spentText: String {
        let m = Int(self / 60)
        guard m >= 60 else { return "\(m) min" }
        return m % 60 == 0 ? "\(m / 60) hr" : "\(m / 60) hr \(m % 60) min"
    }
}
