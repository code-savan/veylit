// What the Shelf does with files that don't stay put, and where the island listens for the pointer.
import AppKit
import SwiftUI
import UniformTypeIdentifiers

var passed = 0, failures = 0
func check(_ ok: Bool, _ what: String) { if ok { passed += 1 } else { failures += 1; print("FAIL \(what)") } }

MainActor.assumeIsolated {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("veylit-shelf-\(UUID().uuidString)")
    let home = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/veylit-shelf-\(UUID().uuidString)")   // somewhere that isn't temporary
    for d in [root, home] { try? fm.createDirectory(at: d, withIntermediateDirectories: true) }
    P.supportRoot = home.appendingPathComponent("support")
    defer { try? fm.removeItem(at: root); try? fm.removeItem(at: home) }
    let shelf = Activities.shared
    func wait(_ until: () -> Bool) { let end = Date().addingTimeInterval(3); while !until() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } }
    func provider(_ u: URL) -> NSItemProvider { NSItemProvider(object: u as NSURL) }
    func write(_ dir: URL, _ name: String) -> URL { let u = dir.appendingPathComponent(name); try? Data(name.utf8).write(to: u); return u }

    // A normal file is only remembered.
    let normal = write(home, "report.txt")
    _ = shelf.accept([provider(normal)]); wait { shelf.files.count == 1 }
    check(shelf.files.first?.path == normal.path, "a normal file stays where it is")

    // A screenshot-style temporary file that vanishes after the drop.
    let shot = write(root, "Screenshot 1.png")
    check(DroppedFiles.isTemporary(shot) && !DroppedFiles.isTemporary(normal), "tells temporary files apart")
    let board = NSPasteboard(name: NSPasteboard.Name("veylit-test-\(UUID().uuidString)"))
    board.clearContents(); board.writeObjects([shot as NSURL])
    _ = shelf.accept([provider(shot)], pasteboard: board)
    try? fm.removeItem(at: shot)                                  // gone the moment the drop returns
    wait { shelf.files.count == 2 }
    check(shelf.files.count == 2 && fm.fileExists(atPath: shelf.files.last!.path), "a vanishing screenshot is kept")
    check((try? String(contentsOf: shelf.files.last!, encoding: .utf8)) == "Screenshot 1.png", "with its contents")
    let kept = shelf.files.last!

    // The same name again doesn't replace the first.
    let again = write(root, "Screenshot 1.png")
    _ = shelf.accept([provider(again)]); wait { shelf.files.count == 3 }
    check(shelf.files.last?.lastPathComponent == "Screenshot 1 2.png", "a second one gets its own name")

    // A picture with no file behind it.
    let image = NSImage(size: NSSize(width: 4, height: 4), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }
    let png = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
    let picture = NSItemProvider(); picture.suggestedName = "cat"
    picture.registerDataRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { done in done(png, nil); return nil }
    _ = shelf.accept([picture]); wait { shelf.files.count == 4 }
    check(shelf.files.last?.lastPathComponent == "cat.png" && (try? Data(contentsOf: shelf.files.last!)) == png, "a picture from a web page is kept")

    // Already gone: say so, instead of nothing at all.
    let gone = root.appendingPathComponent("never.png")
    _ = shelf.accept([provider(gone)]); wait { !shelf.shelfMessage.isEmpty }
    check(shelf.files.count == 4 && !shelf.shelfMessage.isEmpty, "a missing file says so")

    // Back after a restart, because it may be the only copy.
    shelf.files = []
    shelf.restoreShelf()
    check(shelf.files.count == 3 && shelf.files.contains { $0.lastPathComponent == kept.lastPathComponent }, "kept pictures come back after a restart")
    check(!DroppedFiles.isOurs(normal), "someone's own file is never treated as ours")
    DroppedFiles.letGo(normal)
    check(fm.fileExists(atPath: normal.path), "letting go leaves their file alone")

    // The pointer, with a second screen above (issue #6).
    let pill = CGRect(x: 400, y: 770, width: 200, height: 30), top: CGFloat = 800
    func inside(_ x: CGFloat, _ y: CGFloat) -> Bool { IslandController.isInside(CGPoint(x: x, y: y), pill: pill, screenTop: top) }
    check(inside(500, 785) && inside(500, 800), "over the island, and the very top edge")
    check(!inside(500, 801) && !inside(500, 1400), "not on the screen above")
    check(!inside(300, 800) && !inside(500, 700), "not beside or below it")
    check(IslandController.isInside(CGPoint(x: 500, y: 799), pill: pill.offsetBy(dx: 0, dy: -8), screenTop: top), "the gap above a floating island counts")

    // Touch ID in front of clips and notes.
    let u = Unlock.shared, now = Date()
    var asked = 0, answer = false, opened = 0
    u.ask = { _, done in asked += 1; done(answer) }
    for p in Unlock.Place.allCases { P.defaults.removeObject(forKey: p.rawValue) }
    u.open(.clips) { opened += 1 }
    check(opened == 1 && asked == 0, "off by default: nothing is asked")
    u.set(.clips, on: true) { _ in }
    u.open(.clips) { opened += 1 }
    check(opened == 1 && asked == 1, "a no opens nothing")
    u.set(.clips, on: false) { check($0, "a no can't turn the lock off") }
    check(Unlock.Place.clips.on, "and it stays on")
    answer = true
    u.open(.clips) { opened += 1 }; u.open(.clips) { opened += 1 }
    check(opened == 3 && asked == 3, "one yes lasts a while")
    u.relock(); answer = false
    u.open(.clips) { opened += 1 }
    check(opened == 3 && asked == 4, "locking the Mac asks again")

    // What a copy shows beside the notch, while the clipboard is locked and after a yes.
    let photo = ClipItem(kind: .image, text: "Image 10×10"), file = ClipItem(kind: .file, text: "Salary.pdf", filePaths: ["/Salary.pdf"])
    let color = ClipItem(kind: .color, text: "#FF0000"), words = ClipItem(kind: .text, text: "hello"), link = ClipItem(kind: .link, text: "https://veylit.app")
    check(![photo, file, color, words, link].contains(where: \.showsPicture), "locked, a copy says only what kind it is")
    check(color.kindTint == Ink.secondary && photo.kindTint == photo.tint, "and a color isn't given away by its icon")
    answer = true; u.open(.clips) {}
    check([photo, file, color].allSatisfy(\.showsPicture) && !words.showsPicture && !link.showsPicture, "unlocked, pictures, files and colors show again")
    u.relock(); P.defaults.removeObject(forKey: Unlock.Place.clips.rawValue)
    check(photo.showsPicture, "without the lock, nothing changes")
    check(Unlock.fresh(now, now: now.addingTimeInterval(299)) && !Unlock.fresh(now, now: now.addingTimeInterval(301)) && !Unlock.fresh(now, now: now.addingTimeInterval(-60)), "five minutes, and not fooled by the clock going back")

    // The smaller island, and Desktops until someone turns it on.
    check(!P.bool("spacesTab", false) && !P.spaces && !P.spacesDrag, "Desktops is off by default")
    let m = IslandModel.shared; m.mode = .expanded
    let regular = m.targetSize; m.compact = true
    check(m.targetSize.width < regular.width, "Compact is narrower")
}
print("Shelf: \(passed) ok, \(failures) failed")
exit(failures == 0 ? 0 : 1)
