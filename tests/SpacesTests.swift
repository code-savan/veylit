// Spaces: which desktops the grid shows, and which keys reach them.
// Works on made-up answers from macOS; reads and changes nothing on yours.

import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "  ok  \(what)" : "FAIL  \(what)"); if !ok { failures += 1 } }

func display(_ name: String, current: Int, _ spaces: [(id: Int, type: Int)]) -> [String: Any] {
    ["Display Identifier": name, "Current Space": ["ManagedSpaceID": current] as [String: Any],
     "Spaces": spaces.map { ["ManagedSpaceID": $0.id, "type": $0.type] as [String: Any] }]
}

print("Desktops")
let one = [display("Main", current: 7, [(3, 0), (50, 4), (7, 0), (9, 0), (4, 0)])]
let d = SpaceMap.desktops(one, display: "some-uuid")
check(d.map(\.id) == [3, 7, 9, 4], "in Mission Control's order, without full-screen apps")
check(d.map(\.number) == [1, 2, 3, 4], "numbered as Mission Control does")
check(d.filter(\.current).map(\.id) == [7], "knows where you are")
check(!SpaceMap.desktops([display("Main", current: 50, [(3, 0), (50, 4)])], display: nil).contains(where: \.current), "nowhere, while an app is full screen")
let two = [display("A", current: 1, [(1, 0), (2, 0)]), display("B", current: 6, [(5, 0), (6, 0)])]
check(SpaceMap.desktops(two, display: "B") == [Desktop(id: 5, number: 3, current: false), Desktop(id: 6, number: 4, current: true)], "a second display carries on counting")
check(SpaceMap.desktops([], display: nil).isEmpty && SpaceMap.desktops([["Spaces": "?"]], display: nil).isEmpty, "copes with an answer it doesn't know")
check(SpaceMap.desktops([display("Main", current: 1, (1...12).map { ($0, 0) })], display: nil).count == 8, "stops at eight")

print("Full screen")
// What a MacBook with a notch reports while an app is full screen. The app's window stops below the notch and
// the menu bar is still listed, so only the kind of space tells.
func showing(_ type: Int, on name: String = "Main") -> [String: Any] { ["Display Identifier": name, "Current Space": ["ManagedSpaceID": 9, "type": type] as [String: Any], "Spaces": []] }
check(SpaceMap.isFullScreen([showing(4)], display: "some-uuid") == true, "a full-screen app")
check(SpaceMap.isFullScreen([showing(0)], display: "some-uuid") == false, "not a desktop, whatever its windows cover")
check(SpaceMap.isFullScreen([showing(0, on: "A"), showing(4, on: "B")], display: "A") == false && SpaceMap.isFullScreen([showing(0, on: "A"), showing(4, on: "B")], display: "B") == true, "only on the display it fills")
check(SpaceMap.isFullScreen([], display: nil) == nil && SpaceMap.isFullScreen([["Current Space": "?"]], display: nil) == nil, "says so when macOS doesn't tell")

print("Grid")
check([1, 2, 3, 4].allSatisfy { SpaceMap.columns($0) == 2 }, "up to four make a square")
check(SpaceMap.columns(5) == 3 && SpaceMap.columns(6) == 3 && SpaceMap.columns(7) == 4 && SpaceMap.columns(8) == 4, "more get wider, not taller")

print("Little desktops")
let screen = CGRect(x: 1000, y: 0, width: 1000, height: 500)
check(SpaceMap.outline(CGRect(x: 1250, y: 125, width: 500, height: 250), on: screen) == CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5), "windows sit where they do on the screen")
check(SpaceMap.outline(CGRect(x: 1900, y: 0, width: 500, height: 500), on: screen) == CGRect(x: 0.9, y: 0, width: 0.1, height: 1), "cut off at the edge")
check(SpaceMap.outline(CGRect(x: 0, y: 0, width: 500, height: 500), on: screen) == nil && SpaceMap.outline(CGRect(x: 1980, y: 0, width: 500, height: 500), on: screen) == nil, "left out when it's on another display or hardly shows")
check(SpaceMap.miniature(aspect: 2, within: CGSize(width: 100, height: 70)) == CGSize(width: 100, height: 50) && SpaceMap.miniature(aspect: 1, within: CGSize(width: 100, height: 70)) == CGSize(width: 70, height: 70), "keeps the screen's shape")

print("Carrying a window")
func slot(_ x: CGFloat, _ y: CGFloat, _ n: Int = 4) -> Int? { SpaceMap.slot(at: CGPoint(x: x, y: y), width: 488, count: n, tile: 60, gap: 8) }
check(slot(10, 10) == 0 && slot(480, 10) == 1 && slot(10, 100) == 2 && slot(480, 127) == 3, "finds the desktop under the pointer")
check(slot(244, 10) == nil && slot(10, 64) == nil, "nothing between two of them")
check(slot(-1, 10) == nil && slot(489, 10) == nil && slot(10, 129) == nil && slot(10, -20) == nil, "nothing outside")
check(slot(480, 100, 3) == nil && slot(480, 100, 8) == 7 && slot(170, 100, 6) == 4, "not on an unused place, and right in wider grids")
let o = CGPoint.zero
check(SpaceMap.follows(window: o, to: CGPoint(x: 200, y: -80), pointer: o, to: CGPoint(x: 205, y: 120)), "a window that comes along is being dragged")
check(!SpaceMap.follows(window: o, to: o, pointer: o, to: CGPoint(x: 0, y: 300)), "selecting text isn't")
check(!SpaceMap.follows(window: o, to: CGPoint(x: 0, y: 40), pointer: o, to: CGPoint(x: 300, y: 0)), "nor is a window going its own way")

print("Shortcuts")
func entry(_ on: Bool, _ key: Int, _ flags: Int) -> [String: Any] { ["enabled": on, "value": ["type": "standard", "parameters": [65535, key, flags]] as [String: Any]] }
check(SpaceMap.chord(1, in: nil) == nil && SpaceMap.chord(1, in: ["118": entry(false, 18, 262144)]) == nil, "off means off")
check(SpaceMap.chord(2, in: ["119": entry(true, 19, 262144)]) == .init(key: 19, flags: 262144), "finds ⌃2")
check(SpaceMap.chord(1, in: ["118": entry(true, 0, 786432)]) == .init(key: 0, flags: 786432), "uses keys you chose")
let before: [String: Any] = ["118": entry(false, 0, 786432), "64": entry(true, 49, 1048576)]
let after = SpaceMap.enabling([1, 2, 5, 6], in: before)
check(SpaceMap.chord(1, in: after) == .init(key: 0, flags: 786432), "turning on keeps your keys")
check(SpaceMap.chord(5, in: after)?.key == 23 && SpaceMap.chord(6, in: after)?.key == 22, "5 and 6 are the right way round")
check((after["64"] as? NSDictionary) == (before["64"] as? NSDictionary) && after.count == 5, "leaves every other shortcut alone")

print(failures == 0 ? "All passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
