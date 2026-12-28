// Recent: spotting moves, putting files back safely, keeping history, tips,
// meeting glance. Uses its own temporary folder; touches nothing of yours.

import AppKit
import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "  ok  \(what)" : "FAIL  \(what)"); if !ok { failures += 1 } }

UserDefaults.standard.register(defaults: [Module.media.key: true, Module.notes.key: true])
MainActor.assumeIsolated {
let fm = FileManager.default
let root = fm.temporaryDirectory.appendingPathComponent("veylit-recent-\(UUID().uuidString)")
try! fm.createDirectory(at: root.appendingPathComponent("a"), withIntermediateDirectories: true)
try! fm.createDirectory(at: root.appendingPathComponent("b"), withIntermediateDirectories: true)
func p(_ s: String) -> String { root.appendingPathComponent(s).path }
func write(_ s: String, _ text: String) { try! text.write(toFile: p(s), atomically: true, encoding: .utf8) }

print("Spotting moves")
var f = MoveFinder(home: "/Users/x")
let t = Date()
check(f.add(id: 1, path: "/Users/x/Desktop/a.txt", at: t) == nil, "one event isn't a move")
let m = f.add(id: 1, path: "/Users/x/Documents/a.txt", at: t)
check(m == .init(from: "/Users/x/Desktop/a.txt", to: "/Users/x/Documents/a.txt"), "old and new path pair up")
check(m.map(f.kind) == .move, "to another folder is a move")
check(f.kind(of: .init(from: "/Users/x/Desktop/a.txt", to: "/Users/x/Desktop/b.txt")) == .rename, "same folder is a rename")
check(f.kind(of: .init(from: "/Users/x/Desktop/a.txt", to: "/Users/x/.Trash/a.txt")) == .trash, "into the Trash is trashed")
_ = f.add(id: 2, path: "/Users/x/.Trash/a.txt", at: t)
check(f.add(id: 2, path: "/Users/x/Desktop/a.txt", at: t) == nil, "coming out of the Trash isn't recorded")
_ = f.add(id: 3, path: "/Users/x/Desktop/a.txt", at: t)
check(f.add(id: 3, path: "/Users/x/Desktop/b.txt", at: t.addingTimeInterval(5)) == nil, "events far apart don't pair")
for bad in ["Desktop/.hidden", "Desktop/~$report.docx", "Downloads/film.mp4.crdownload", "Documents/x/node_modules/y.js", "Desktop/App.app/Contents/z", "Documents/repo/.git/HEAD"] {
    check(!f.isPersonal("/Users/x/" + bad), "ignores \(bad)")
}
check(f.isPersonal("/Users/x/Desktop/App.app") && f.isPersonal("/Users/x/.Trash/a.txt") && !f.isPersonal("/tmp/a"), "keeps apps and Trash, not other folders")

print("Putting back")
write("b/one.txt", "one")
check(PutBack.run(.init(from: p("a/one.txt"), to: p("b/one.txt"))) == nil && fm.fileExists(atPath: p("a/one.txt")), "goes back")
write("a/two.txt", "original"); write("b/two.txt", "moved")
check(PutBack.run(.init(from: p("a/two.txt"), to: p("b/two.txt"))) == .taken, "never replaces a file")
check((try? String(contentsOfFile: p("a/two.txt"), encoding: .utf8)) == "original" && fm.fileExists(atPath: p("b/two.txt")), "both files are untouched")
check(PutBack.run(.init(from: p("a/x"), to: p("b/none"))) == .gone, "says when it's gone")
check(PutBack.run(.init(from: p("zz/two.txt"), to: p("b/two.txt"))) == .noFolder, "says when the folder is gone")
write("a/Photo.txt", "x")
check(PutBack.run(.init(from: p("a/photo.txt"), to: p("a/Photo.txt"))) == nil && (try! fm.contentsOfDirectory(atPath: p("a"))).contains("photo.txt"), "capitals can be undone")

print("Old history")
let old = #"[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","kind":"text","text":"hi","filePaths":[],"date":0,"pinned":true}]"#
check((try? JSONDecoder().decode([ClipItem].self, from: Data(old.utf8)))?.first?.text == "hi", "clips saved by earlier versions still open")
let a = RecentAction(kind: .trash, name: "a", moves: [.init(from: "x", to: "y")])
check((try? JSONDecoder().decode(RecentAction.self, from: JSONEncoder().encode(a))) == a, "actions save and load")

print("Undo rows")
func did(_ kind: RecentAction.Kind, _ moves: [(String, String)] = [], date: Date = Date()) -> RecentAction {
    RecentAction(kind: kind, name: "a", moves: moves.map { .init(from: $0.0, to: $0.1) }, date: date)
}
check(did(.quit).detail == "Quit", "an app you quit")
check(did(.move, [("/x/Docs/a", "/x/Desk/a")]).detail == "Moved from Docs to Desk", "says where from and where to")
check(did(.move, [("/x/Docs/a", "/x/Desk/a"), ("/y/Docs/b", "/x/Desk/b")]).detail == "Moved to Desk", "leaves out the origin when there are several")
check(did(.trash, [("/x/Down/a", "/t/a")]).detail == "Trashed from Down" && did(.trash, [("/x/a", "/t/a"), ("/y/b", "/t/b")]).detail == "Trashed", "the same for the Trash")
check(did(.rename, [("/x/old.txt", "/x/a")]).detail == "Renamed from old.txt", "gives the old name")
let noon = Date(timeIntervalSince1970: 1_000_000)
check([5, 120, 7200, 90_000, 200_000].map { did(.quit, date: noon.addingTimeInterval(-$0)).ago(now: noon) } == ["Just now", "2 min ago", "2 hr ago", "1 day ago", "2 days ago"], "says how long ago")

print("Words in images")
let img = NSImage(size: NSSize(width: 600, height: 160), flipped: false) { r in
    NSColor.white.setFill(); r.fill()
    ("Invoice 4821" as NSString).draw(at: NSPoint(x: 30, y: 50), withAttributes: [.font: NSFont.systemFont(ofSize: 56), .foregroundColor: NSColor.black])
    return true
}
try! NSBitmapImageRep(data: img.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent("i.png"))
let words = ClipboardModel.words(in: root.appendingPathComponent("i.png"))
check(words.contains("4821"), "finds the text in a picture (\(words))")

print("Tips")
@MainActor func tip(music: Bool = false, copies: Int = 0, undo: Bool = false, shown: Int = 0, used: Set<String> = []) -> String? {
    Tips.pick(musicPlaying: music, recentCopies: copies, undoable: undo, drop: false, shown: { _ in shown }, used: { used.contains($0) })?.id
}
check(tip() == nil, "nothing going on, no tip")
check(tip(music: true) == "swipe" && tip(copies: 3) == "clipboard", "matches what you're doing")
check(tip(copies: 3, used: ["clipboard"]) == "note", "skips what you already use")
check(tip(music: true, shown: 2) == nil, "stops after two showings")

print("Shortcuts card")
check(Help.pending(seen: nil, tips: true) && Help.pending(seen: "older", tips: true), "announces what's new after an update")
check(!Help.pending(seen: Help.news?.id, tips: true) && !Help.pending(seen: nil, tips: false), "once, and never with tips off")
check(Help.gestures(hover: true, swipes: true, drop: true).count == 5 && Help.gestures(hover: false, swipes: false, drop: false).count == 2, "lists only what is switched on")
check(!IslandTab.bar.contains(.help), "opens from the ?, not the tab bar")

print("Meeting glance")
check(CalendarModel.minutesAway(t.addingTimeInterval(601), now: t) == 11, "rounds up")
check(CalendarModel.minutesAway(t.addingTimeInterval(-30), now: t) == 0, "says now as it starts")
check(CalendarModel.minutesAway(t.addingTimeInterval(1900), now: t) == nil && CalendarModel.minutesAway(t.addingTimeInterval(-200), now: t) == nil && CalendarModel.minutesAway(nil) == nil, "stays quiet otherwise")

print(failures == 0 ? "All passed" : "\(failures) failed")
try? fm.removeItem(at: root)
exit(failures == 0 ? 0 : 1)
}
