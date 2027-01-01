// Volume and brightness keys: which presses Veylit takes over, how far each one goes, and where the level shows.
// Nothing here changes this Mac's sound or screen.
import AppKit

var failed = 0
func check(_ what: String, _ ok: Bool) { print(ok ? "  ok    \(what)" : "  FAIL  \(what)"); if !ok { failed += 1 } }
func data(_ key: Int, down: Bool = true, again: Bool = false) -> Int { key << 16 | (down ? 0xA : 0xB) << 8 | (again ? 1 : 0) }
func near(_ a: Float, _ b: Float) -> Bool { abs(a - b) < 0.0001 }

print("Keys")
check("volume up, down and mute", [0, 1, 7].map { LevelPress(data1: data($0), flags: [])?.key } == [.volumeUp, .volumeDown, .mute])
check("brightness up and down", [2, 3].map { LevelPress(data1: data($0), flags: [])?.key } == [.brightnessUp, .brightnessDown])
check("play, next and keyboard light are left alone", [16, 17, 18, 19, 20, 21, 22].allSatisfy { LevelPress(data1: data($0), flags: []) == nil })
check("press, hold and let go are told apart", LevelPress(data1: data(0), flags: [])?.down == true && LevelPress(data1: data(0, down: false), flags: [])?.down == false && LevelPress(data1: data(0, again: true), flags: [])?.held == true)
check("⌥⇧ takes small steps", LevelPress(data1: data(0), flags: [.option, .shift])?.fine == true && LevelPress(data1: data(0), flags: [.shift])?.fine == false)
check("⌥, ⌘ and ⌃ keep their macOS meaning", [NSEvent.ModifierFlags.option, .command, .control].allSatisfy { LevelPress(data1: data(0), flags: $0) == nil })
check("fn and caps lock don't matter", LevelPress(data1: data(0), flags: [.function, .capsLock]) != nil)

print("Steps")
check("one press is a sixteenth", near(Levels.next(0.5, up: true, fine: false), 0.5625) && near(Levels.next(0.5, up: false, fine: false), 0.4375))
check("a small one is a quarter of that", near(Levels.next(0.5, up: true, fine: true), 0.515625))
check("it stops at both ends", Levels.next(1, up: true, fine: false) == 1 && Levels.next(0, up: false, fine: false) == 0)
check("in-between levels land on a step", near(Levels.next(0.53, up: true, fine: false), 0.5625) && near(Levels.next(0.53, up: false, fine: false), 0.5))
check("sixteen presses go from nothing to full", near((0..<16).reduce(Float(0)) { v, _ in Levels.next(v, up: true, fine: false) }, 1))
check("headphones that round the level still move each press", (0..<16).reduce(into: [Float(0)]) { a, _ in a.append((Levels.next(a.last!, up: true, fine: false) * 127).rounded() / 127) }.last == 1)

MainActor.assumeIsolated {
    let island = IslandModel.shared, a = Activities.shared
    island.geometry = IslandGeometry(hasNotch: true, notchWidth: 190, barHeight: 33)

    print("In the notch")
    check("they're called Volume and Brightness", HUDKind.volume.name == "Volume" && HUDKind.brightness.name == "Brightness")
    island.restingWidthScale = 0.2
    island.showHUD(.brightness, value: 0.5)
    check("brightness shows", island.compactKind == .hud && island.level == .brightness && island.displayMode == .compact)
    check("with room for its name, however narrow the island rests", island.restingWing(for: .hud) == island.wing(for: .hud) && island.wing(for: .hud) >= 100)
    island.showHUD(.volume, value: 0.3)
    check("volume takes its place", island.level == .volume && island.hudValue == 0.3)
    island.peek = .track
    check("a song preview doesn't cover it", island.displayMode == .compact && island.compactKind == .hud)
    island.peek = nil
    LiveCenter.shared.alarmRinging = true
    check("nor does a ringing alarm", island.compactKind == .hud)
    LiveCenter.shared.alarmRinging = false
    a.privacy = true; island.hud = nil
    island.showHUD(.volume, value: 0.4)
    check("it shows with privacy on", island.compactKind == .hud)
    island.hud = nil
    island.showHUD(.battery, value: 0.4)
    check("charging still waits for privacy to end", island.hud == nil)
    a.privacy = false
    island.mode = .expanded
    island.showHUD(.volume, value: 0.6)
    check("an open island shows it too", island.level == .volume && island.displayMode == .expanded)
    island.mode = .compact; island.hud = nil; island.restingWidthScale = 1
    island.showHUD(.battery, value: 0.4)
    check("charging isn't a level", island.hud == .battery && island.level == nil && island.wing(for: .hud) == 60)
    island.hud = nil
}
print(failed == 0 ? "All passed" : "\(failed) failed"); exit(failed == 0 ? 0 : 1)
