// The desktops behind the Spaces tab, worked out from what macOS reports.
// Nothing here touches the system, so all of it can be tested.

import Foundation

struct Desktop: Identifiable, Equatable {
    /// macOS's own number for this space. It stays the same when desktops are reordered.
    let id: Int
    /// 1 for "Desktop 1" in Mission Control, counting across displays.
    let number: Int
    let current: Bool
}

enum SpaceMap {
    /// Two rows of four is as many as stay readable in the island.
    static let limit = 8

    /// The desktops on one display. Full-screen apps have spaces too, but they aren't desktops.
    /// `display` is the display's UUID. When displays share one set of spaces macOS calls it "Main",
    /// so a UUID it doesn't list means the first set.
    static func desktops(_ displays: [[String: Any]], display: String?) -> [Desktop] {
        var number = 0
        var sets: [(name: String?, desktops: [Desktop])] = []
        for d in displays {
            let current = (d["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? Int
            var found: [Desktop] = []
            for space in d["Spaces"] as? [[String: Any]] ?? [] {
                guard (space["type"] as? Int ?? 0) == 0, let id = space["ManagedSpaceID"] as? Int else { continue }
                number += 1
                found.append(Desktop(id: id, number: number, current: id == current))
            }
            sets.append((d["Display Identifier"] as? String, found))
        }
        let match = sets.first { $0.name != nil && $0.name == display } ?? sets.first
        return Array((match?.desktops ?? []).prefix(limit))
    }

    /// macOS's type for the space a full-screen app, a video or a Split View gets to itself. Desktops are 0.
    private static let fullScreenType = 4

    /// Whether that display is showing something full screen. nil when macOS doesn't say.
    static func isFullScreen(_ displays: [[String: Any]], display: String?) -> Bool? {
        let match = displays.first { display != nil && $0["Display Identifier"] as? String == display } ?? displays.first
        guard let type = (match?["Current Space"] as? [String: Any])?["type"] as? Int else { return nil }
        return type == fullScreenType
    }

    /// Always two rows, so four desktops make a square: 1 2 over 3 4.
    static func columns(_ count: Int) -> Int { max(2, (min(count, limit) + 1) / 2) }

    /// Where a window sits on its display, as fractions of it, cut off at the edges. nil when hardly any of it shows.
    static func outline(_ window: CGRect, on display: CGRect) -> CGRect? {
        guard display.width > 0, display.height > 0 else { return nil }
        let seen = window.intersection(display)
        guard !seen.isNull, seen.width >= 40, seen.height >= 40 else { return nil }
        return CGRect(x: (seen.minX - display.minX) / display.width, y: (seen.minY - display.minY) / display.height,
                      width: seen.width / display.width, height: seen.height / display.height)
    }

    /// The largest little screen with a display's proportions that fits.
    static func miniature(aspect: CGFloat, within room: CGSize) -> CGSize {
        let a = aspect > 0 ? aspect : 1.6
        let width = min(room.width, room.height * a)
        return CGSize(width: width.rounded(), height: (width / a).rounded())
    }

    /// Which place in the grid a point is over, measured from the grid's top left corner. nil between tiles.
    static func slot(at p: CGPoint, width: CGFloat, count: Int, tile: CGFloat, gap: CGFloat) -> Int? {
        let columns = CGFloat(columns(count))
        let step = (width + gap) / columns
        guard p.x >= 0, p.x < width, p.y >= 0, p.y < tile * 2 + gap else { return nil }
        let column = (p.x / step).rounded(.down), row = (p.y / (tile + gap)).rounded(.down)
        guard p.x - column * step <= step - gap, p.y - row * (tile + gap) <= tile else { return nil }
        let i = Int(row * columns + column)
        return i < min(count, limit) ? i : nil
    }

    /// True when a window went where the pointer went, so it's being dragged. Selecting text or dragging
    /// a file leaves it still. Up and down can differ, since macOS stops windows below the menu bar.
    static func follows(window a: CGPoint, to b: CGPoint, pointer c: CGPoint, to d: CGPoint) -> Bool {
        hypot(b.x - a.x, b.y - a.y) >= 10 && abs((b.x - a.x) - (d.x - c.x)) <= 24
    }

    // MARK: "Switch to Desktop N", the only way macOS lets an app change desktop

    struct Chord: Equatable { let key: Int, flags: Int }

    private static let control = 262_144
    /// Where 1 to 9 sit on the keyboard. They aren't in order.
    private static let digits = [18, 19, 20, 21, 23, 22, 26, 28, 25]
    private static func entry(_ number: Int) -> String { String(117 + number) }

    /// The shortcut the person has for a desktop, even if they changed its keys. nil when it's off, as it is on a new Mac.
    static func chord(_ number: Int, in table: [String: Any]?) -> Chord? {
        guard number >= 1, let e = table?[entry(number)] as? [String: Any], (e["enabled"] as? NSNumber)?.boolValue == true else { return nil }
        if let p = (e["value"] as? [String: Any])?["parameters"] as? [Int], p.count == 3, p[1] != 65_535 { return Chord(key: p[1], flags: p[2]) }
        return digits.indices.contains(number - 1) ? Chord(key: digits[number - 1], flags: control) : nil
    }

    /// The same settings with these desktops' shortcuts on. Keys the person chose are kept, and so is everything else.
    static func enabling(_ numbers: [Int], in table: [String: Any]?) -> [String: Any] {
        var all = table ?? [:]
        for n in numbers where digits.indices.contains(n - 1) && chord(n, in: table) == nil {
            var e = all[entry(n)] as? [String: Any] ?? [:]
            let keys = (e["value"] as? [String: Any])?["parameters"] as? [Int]
            if keys?.count != 3 || keys?[1] == 65_535 {
                e["value"] = ["type": "standard", "parameters": [65_535, digits[n - 1], control]] as [String: Any]
            }
            e["enabled"] = true
            all[entry(n)] = e
        }
        return all
    }
}
