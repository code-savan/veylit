// Tasks in Focus: their order, the time that goes to each, undo, and what's kept on disk.
// Works in a folder of its own and moves the clock by hand.

import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "  ok  \(what)" : "FAIL  \(what)"); if !ok { failures += 1 } }

let root = FileManager.default.temporaryDirectory.appendingPathComponent("veylit-focus-tests-\(getpid())")
P.supportRoot = root
let folder = root.appendingPathComponent("Focus"), file = folder.appendingPathComponent("tasks.json")

@MainActor func runTests() {
    let a = Activities.shared, t = FocusTasks.shared
    a.privacy = true   // no sound when a session ends

    /// Makes `minutes` go by on the timer, and while the Mac sleeps too: only the end time matters.
    func pass(_ minutes: Double) { if a.paused == 0, a.end > 0 { a.end -= minutes * 60 } }
    func finish() { a.end = Date().timeIntervalSince1970 - 1; a.tick() }
    func task(_ title: String) -> FocusTask { t.add(title); return t.tasks.last! }
    func spent(_ task: FocusTask) -> Int { Int(((t.tasks.first { $0.id == task.id } ?? t.gone?.task)?.spent ?? -60) / 60 + 0.02) }
    func startOver() { a.reset(); for x in t.tasks { t.remove(x.id, completed: false) } }

    print("The list")
    t.add("   ")
    check(t.tasks.isEmpty, "an empty title adds nothing")
    let first = task("No date, first"), late = task("Late"), soon = task(" Soon "), second = task("No date, second")
    t.setDue(late.id, .from(today: -3)); t.setDue(soon.id, .from(today: 1))
    check(t.listed.map(\.title) == ["Late", "Soon", "No date, first", "No date, second"], "soonest first, then the order they were added")
    t.rename(first.id, "  "); check(t.tasks[0].title == "No date, first", "an emptied title goes back to what it was")
    t.setDue(late.id, nil); check(t.listed.first?.title == "Soon", "a date can be removed")
    _ = second
    check([-3, -1, 0, 1].map { Day.from(today: $0).label() } == ["3 days late", "Yesterday", "Today", "Tomorrow"], "days in words")
    let monday = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 12))!
    check([6, 7, 40].map { Day.from(today: $0, now: monday).label(now: monday) } == ["Sunday", "4 Jan 2027", "6 Feb 2027"], "then the weekday, then the date")
    let zone: (String) -> Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: $0)!; return c }
    let day = Day(monday, calendar: zone("Pacific/Auckland"))
    check(Day(day.date(calendar: zone("America/Los_Angeles")), calendar: zone("America/Los_Angeles")) == day, "a day stays that day in another time zone")

    print("Time spent")
    startOver()
    var x = task("A"); a.start(minutes: 25, task: x.id); finish()
    check(spent(x) == 25, "a whole session"); finish(); a.reset(); check(spent(x) == 25, "counted once")

    startOver(); x = task("A"); a.start(minutes: 25, task: x.id); pass(10); a.reset()
    check(spent(x) == 10, "ended after 10 min")

    startOver(); x = task("A"); a.start(minutes: 25, task: x.id); pass(10); a.togglePause(); pass(60); a.togglePause(); finish()
    check(spent(x) == 25, "a pause isn't counted")
    startOver(); x = task("A"); a.start(minutes: 25, task: x.id); pass(10); a.togglePause(); t.settle()
    check(spent(x) == 10, "nor while it lasts")

    startOver(); x = task("A"); a.start(minutes: 25, task: x.id); pass(70); a.tick()
    check(a.completed && spent(x) == 25, "asleep past the end, only the session counts")

    startOver(); x = task("A"); var y = task("B"); a.start(minutes: 25, task: x.id); pass(10); t.focus(on: y.id); finish()
    check(spent(x) == 10 && spent(y) == 15, "switching splits the time")
    check(t.session?.task == y.id && t.listed.map(\.id) == [x.id], "the one being timed leaves the list")

    startOver(); x = task("A"); a.start(minutes: 25, task: x.id); pass(10); a.extend(); finish()
    check(spent(x) == 30 && t.session?.minutes == 25, "five more minutes count, and Again still means 25")

    startOver(); y = task("B"); a.start(minutes: 25); pass(10); t.focus(on: y.id); finish()
    check(spent(y) == 15, "linked halfway, only the rest counts")

    startOver(); x = task("A"); a.start(minutes: 25, task: x.id); pass(10); a.togglePause(); t.focus(on: x.id)
    check(a.paused > 0, "switching leaves a paused session paused")

    startOver(); x = task("A"); a.start(minutes: 25, task: x.id); pass(10); a.start(minutes: 15); finish()
    check(spent(x) == 10, "a new session from the menu or a shortcut settles the old one")

    print("Completing and undo")
    startOver(); x = task("A"); a.start(minutes: 25, task: x.id); pass(10); t.remove(x.id, completed: true)
    check(a.running && t.session?.task == nil && t.tasks.isEmpty, "completing leaves the timer running")
    a.togglePause(); a.togglePause(); pass(2); t.undo(); finish()
    check(t.tasks.count == 1 && spent(x) == 25, "undone, the time in between is its own again")

    startOver(); x = task("A"); y = task("B"); a.start(minutes: 25, task: x.id); pass(10); t.remove(x.id, completed: true); t.focus(on: y.id); t.undo(); finish()
    check(spent(x) == 10 && spent(y) == 15, "undo doesn't take the session from another task")

    startOver(); x = task("A"); a.start(minutes: 25, task: x.id); pass(10); t.remove(x.id, completed: true); a.reset(); a.start(minutes: 25); t.undo(); finish()
    check(spent(x) == 10, "nor join a later session")

    startOver(); x = task("A"); a.start(minutes: 25, task: x.id); pass(10); t.remove(x.id, completed: true); finish(); t.undo()
    check(spent(x) == 25 && FocusTasks().tasks[0].spent == t.tasks[0].spent, "undone after the session ended, the rest is saved at once")

    print("Renaming, and staying open")
    startOver(); x = task("A"); y = task("B")
    t.beginRename(x); t.editingTitle = "A, renamed"; t.beginRename(y)
    check(t.tasks[0].title == "A, renamed" && t.editing == y.id, "going from one title to the next keeps the first")
    t.editingTitle = "B, renamed"; t.remove(y.id, completed: true)
    check(t.gone?.task.title == "B, renamed" && t.editing == nil, "completing a task keeps the title being typed")
    t.beginRename(x); t.editingTitle = "No"; t.finishRename(saving: false)
    check(t.tasks[0].title == "A, renamed", "Esc leaves it as it was")
    a.privacy = false
    t.draft = "Call"; check(!t.holding, "a draft left behind doesn't hold the island open")
    t.typing = true; check(t.holding, "one being typed does")
    a.privacy = true; check(!t.holding, "nothing does in Privacy mode")
    a.privacy = false; t.draft = ""; check(t.holding, "after adding one, there's time for the next")
    RunLoop.main.run(until: Date().addingTimeInterval(4.3)); check(!t.holding, "then an empty field lets go")
    t.typing = false; a.privacy = true

    startOver(); x = task("A"); t.tick(x.id); t.tick(x.id)
    RunLoop.main.run(until: Date().addingTimeInterval(1))
    check(t.tasks.count == 1, "unticked in time, it stays")
    t.tick(x.id); RunLoop.main.run(until: Date().addingTimeInterval(1))
    check(t.tasks.isEmpty && t.gone?.completed == true, "ticked, it goes")

    print("On disk")
    startOver(); x = task("Kept"); t.setDue(x.id, .from(today: 2)); a.start(minutes: 25, task: x.id); pass(10); a.togglePause()
    let mode: (URL) -> Int = { ((try? FileManager.default.attributesOfItem(atPath: $0.path))?[.posixPermissions] as? NSNumber)?.intValue ?? 0 }
    check(mode(file) == 0o600 && mode(folder) == 0o700, "only you can read it")
    var again = FocusTasks()
    check(again.tasks == t.tasks && again.session == t.session, "tasks and session come back")
    a.togglePause(); a.end = Date().timeIntervalSince1970 - 3600
    again = FocusTasks(); again.settle()
    check(Int((again.tasks[0].spent) / 60 + 0.02) == 25, "Veylit was closed when the session ended")
    a.reset()
    again = FocusTasks()
    check(again.session == nil && again.listed.count == 1, "with no timer, the task is back in the list")

    try! Data("{ broken".utf8).write(to: file)
    let broken = FocusTasks()
    let kept = (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.first { $0.hasPrefix("tasks-unreadable") }
    check(broken.trouble == .unreadable && broken.tasks.isEmpty && kept != nil, "a file that can't be read is said so, and kept")
    broken.add("New")
    check(kept.flatMap { try? String(contentsOf: folder.appendingPathComponent($0), encoding: .utf8) } == "{ broken" && FocusTasks().tasks.map(\.title) == ["New"], "new tasks go to a new file")
    try! FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
    broken.add("Unsaved"); check(broken.trouble == .unsaved, "says so when tasks can't be saved")
    try! FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
    broken.add("Saved"); check(broken.trouble == nil && FocusTasks().tasks.count == 3, "and stops once they can")
}
MainActor.assumeIsolated { runTests() }
try? FileManager.default.removeItem(at: root)
print(failures == 0 ? "All passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
