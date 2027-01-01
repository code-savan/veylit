// Settings: every one can be found, a result leads to a row that exists, and ▶ changes nothing.
import Foundation

var failed = 0
func check(_ what: String, _ ok: Bool) { print("  \(ok ? "ok  " : "FAIL") \(what)"); if !ok { failed += 1 } }

MainActor.assumeIsolated {
    Preferences.forget()
    let files = try! FileManager.default.contentsOfDirectory(atPath: "src").filter { $0.hasSuffix(".swift") && $0 != "SettingsSearch.swift" }
    let source = files.map { try! String(contentsOfFile: "src/\($0)", encoding: .utf8) }.joined(separator: "\n")
    func titles(_ pattern: Regex<(Substring, Substring)>) -> Set<String> { Set(source.matches(of: pattern).map { String($0.1) }) }
    let switches = titles(#/SettingToggle\("([^"]+)"/#)
    let rows = switches.union(titles(#/\.setting\("([^"]+)"\)/#)).union(titles(#/GroupTitle\("([^"]+)"\)/#)).union(titles(#/PermissionRow\(title: "([^"]+)"/#))

    let listed = Set(Setting.listed.map(\.title))
    check("every switch is in the search, missing: \(switches.subtracting(listed).sorted())", switches.count > 50 && switches.isSubset(of: listed))
    let lost = Setting.all.map(\.target).filter { !rows.contains($0) }
    check("every result leads to a row, lost: \(lost)", lost.isEmpty)
    check("no result appears twice", Set(Setting.all.map(\.id)).count == Setting.all.count)
    let links = titles(#/PaneLink\("[^"]+", \.\w+, at: "([^"]+)"\)/#)
    check("every link leads to a row, lost: \(links.subtracting(rows).sorted())", links.count > 5 && links.isSubset(of: rows))

    for (typed, pane, title) in [
        ("focus", SettingsPane.focus, "Show Focus in the island"), ("hide undo", .recent, "Show Undo in the island"),
        ("airpods", .alerts, "Headphones and devices connecting"), ("delete", .clips, "Clear Copies (Keep Pinned)"),
        ("animal", .appearance, "Pet"), ("living light", .appearance, "Show light effects on the screen"),
        ("audio visualizer", .media, "Show sound bars"), ("KEEP CLIPBOARD", .clips, "Save what I copy"),
        ("light up a dark screen to show it, then turn it off again", .appearance, "Even if the screen is off"), ("two-finger swipes (skip songs, open, close)", .gestures, "Swipe with two fingers"),
        ("lock clipboard history", .privacy, "Ask for Touch ID to open"), ("resting the pointer on it", .gestures, "Open the island by"), ("clicking it", .gestures, "Open the island by"),
        ("alarm", .today, "Show Today in the island"), ("timer", .focus, "Show Focus in the island"), ("show my desktops in the island", .spaces, "Show Desktops in the island"),
        ("peek", .alerts, "New song"), ("touch id", .privacy, "Ask for Touch ID to open"),
    ] {
        check("“\(typed)” finds \(title)", Setting.find(typed).contains { $0.pane == pane && $0.title == title })
    }
    check("a title comes before other words", Setting.find("volume").first?.title == "Volume")
    check("nothing typed or nothing found", Setting.find("  ").isEmpty && Setting.find("zzz").isEmpty)

    // ▶
    SystemModel.shared.hasBattery = false; check("no battery, no ▶ for it", !EffectPreview.battery.available); SystemModel.shared.hasBattery = true
    let island = IslandModel.shared, activities = Activities.shared
    let samples: [(EffectPreview, IslandMode, CompactKind?)] = [(.song, .peek, nil), (.device, .peek, nil), (.meeting, .compact, .sample), (.bars, .compact, .sample), (.volume, .compact, .hud), (.battery, .compact, .hud)]
    for key in ["trackPeek", "bluetoothCards", "idleMeeting", "showMediaVisualizer", "hudVolume", "hudBattery", "livingLight"] { P.set(false, key) }
    let before = P.defaults.persistentDomain(forName: ProcessInfo.processInfo.processName) as NSDictionary?
    for (effect, mode, kind) in samples {
        effect.play()
        check("▶ \(effect) shows, even switched off", island.displayMode == mode && (kind == nil || island.compactKind == kind))
    }
    check("the last ▶ replaces the others", island.sample == nil && island.peek == nil && island.hud == .battery)
    EffectPreview.song.play()
    check("made-up examples go in no list", DevicesModel.shared.devices.isEmpty && DevicesModel.shared.lastConnected == nil && MediaModel.shared.title.isEmpty)
    check("▶ changes no setting", before != nil && before == P.defaults.persistentDomain(forName: ProcessInfo.processInfo.processName) as NSDictionary?)
    RunLoop.main.run(until: Date().addingTimeInterval(3.6))
    check("and goes away by itself", island.sample == nil && island.displayMode == .compact && island.compactKind == .idle)
    activities.privacy = true
    check("Privacy greys out what the island would show", !EffectPreview.song.available && !EffectPreview.volume.available && EffectPreview.power.available && EffectPreview.vibration.available)
    EffectPreview.song.play(); EffectPreview.meeting.play(); check("and keeps it hidden", island.peek == nil && island.sample == nil)
    activities.privacy = false

    Preferences.forget()
    print(failed == 0 ? "All settings checks passed." : "\(failed) failed."); exit(failed == 0 ? 0 : 1)
}
