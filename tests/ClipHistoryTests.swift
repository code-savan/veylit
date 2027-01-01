// How long copies are kept, and how many. Uses made-up copies in a temporary folder; your clipboard history isn't touched.
import AppKit

var failed = 0
func check(_ what: String, _ ok: Bool) { print(ok ? "  ok    \(what)" : "  FAIL  \(what)"); if !ok { failed += 1 } }
let day = 86_400.0
let folder = FileManager.default.temporaryDirectory.appendingPathComponent("veylit-history-\(UUID().uuidString)", isDirectory: true)
try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

MainActor.assumeIsolated {
    ClipboardModel.testFolder = folder
    let clips = ClipboardModel.shared
    func copy(_ text: String, _ age: Double, pinned: Bool = false, kind: ClipItem.Kind = .text) -> ClipItem {
        var c = ClipItem(kind: kind, text: text); c.date = Date().addingTimeInterval(-age); c.pinned = pinned; return c
    }
    @MainActor func forget() { ["clipHours", "historyHours"].forEach { P.defaults.removeObject(forKey: $0) } }
    forget()

    print("How long")
    clips.items = [copy("6 days", 6 * day), copy("8 days", 8 * day), copy("8 days, pinned", 8 * day, pinned: true)]
    clips.prune()
    check("7 days at first, and pinned ones stay", clips.items.map(\.text) == ["6 days", "8 days, pinned"])
    P.set(24.0, "clipHours")
    clips.items = [copy("new", 60), copy("old", 3 * day), copy("old, pinned", 3 * day, pinned: true)]
    clips.prune()
    check("a shorter limit spares pinned ones, too", clips.items.map(\.text) == ["new", "old, pinned"])
    P.set(0.0, "clipHours")
    clips.items = (0..<400).map { copy("\($0)", Double($0) * day) }
    clips.trim(); clips.prune()
    check("or until you clear them", clips.items.count == 400)
    P.set(24.0, "historyHours")
    check("the limit for Undo is its own", P.clipHours == 0 && P.historyHours == 24)

    print("After the update")
    @MainActor func updated(from hours: Double?) -> Double { forget(); if let hours { P.set(hours, "historyHours") }; clips.load(); return P.clipHours }
    check("a choice of 30 days is kept for copies", updated(from: 720) == 720)
    check("everyone else gets 7 days", updated(from: 24) == 168 && updated(from: 168) == 168 && updated(from: nil) == 168)
    P.set(720.0, "historyHours"); clips.load()
    check("a later change to Undo doesn't touch it", P.clipHours == 168)

    print("How many")
    P.set(0.0, "clipHours")
    let most = ClipboardModel.most
    clips.items = [copy("pinned", 0, pinned: true)] + (0...most).map { copy("note \($0)", Double($0)) }
    clips.trim()
    check("the oldest go when there are very many, and pinned ones don't count", clips.items.count == most + 1 && clips.items.last?.text == "note \(most - 1)")
    clips.query = "note 49"
    let began = Date(), found = clips.filtered.count, took = Date().timeIntervalSince(began) * 1000
    print("        searching \(most): \(String(format: "%.0f", took)) ms")
    check("a full history is still quick to search", found == 111 && took < 100)
    clips.query = ""
    clips.items = (0...ClipboardModel.mostImages).map { copy("picture \($0)", Double($0), kind: .image) }
    clips.trim()
    check("pictures have a limit of their own", clips.items.count == ClipboardModel.mostImages)
    clips.items = []; forget()
}
print(failed == 0 ? "All passed" : "\(failed) failed"); exit(failed == 0 ? 0 : 1)
