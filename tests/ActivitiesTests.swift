// Regression tests for Veylit's models. Run with scripts/test.sh.
import Foundation
import AppKit

@MainActor
func check(_ condition: Bool, _ message: String) {
    if !condition { print("FAIL: \(message)"); exit(1) }
}

@MainActor
func runTests() {
    // Focus timer
    let model = Activities.shared
    model.reset()
    model.start(minutes: 37)
    check(model.total == 2220 && model.remaining > 2218, "custom timer duration")
    check(IslandModel.shared.tab == .focus, "starting focus selects the Focus tab")
    model.reset()
    model.start(minutes: 1)
    check(model.running && model.remaining > 58 && model.remaining <= 60, "start uses an absolute deadline")
    model.togglePause()
    check(!model.running && model.paused > 58 && model.end == 0, "pause preserves remaining duration")
    let paused = model.paused
    model.extend()
    check(model.paused == paused + 300, "extend a paused session")
    model.togglePause()
    check(model.running && model.paused == 0, "resume reconstructs deadline")
    model.end = Date().addingTimeInterval(-1).timeIntervalSince1970
    model.privacy = true
    model.tick()
    check(model.completed && !model.running && model.end == 0, "completion after sleep happens once")
    model.tick()
    check(model.completed, "completion survives later ticks")
    model.reset()
    check(!model.hasTimer && model.remaining == 0, "reset clears timer")

    // Note
    model.note = "First task\nMore detail"
    model.taskPinned = true
    check(model.task == "First task", "compact task only shows the first line")
    check(UserDefaults.standard.string(forKey: "quickNote") == model.note, "note is persisted")
    model.note = ""; model.taskPinned = false

    // Audio
    let muted = AudioSnapshot(volume: 0.8, supported: true, muted: true)
    check(muted.effectiveVolume == 0, "muting renders zero even with a stored level")
    check(!model.accept([]), "empty drops are rejected")

    // Alarms and alerts
    let live = LiveCenter.shared
    live.stopAlarm()
    live.setAlarm(Date().addingTimeInterval(-1))
    live.tick()
    check(live.alarmRinging && live.alarmDate == nil, "expired alarm rings once")
    let count = live.notices.count
    live.tick()
    check(live.notices.count == count, "alarm tick does not duplicate notices")
    live.snooze()
    check(!live.alarmRinging && (live.alarmDate?.timeIntervalSinceNow ?? 0) > 298, "snooze uses five minutes")
    live.stopAlarm()
    check(!live.alarmRinging && live.alarmDate == nil, "stop clears alarm")
    for i in 0..<20 { live.post(title: "Test \(i)", detail: "local", kind: "test", notify: false) }
    check(live.notices.count == 12 && live.visible == nil, "history is bounded and privacy suppresses the peek")
    let now = Date()
    check(LiveCenter.nextAlarm(time: now.addingTimeInterval(-3600), now: now) > now, "a past clock time schedules the next occurrence")
    live.notices.removeAll()
    model.privacy = false

    // Island sizing and priorities
    let island = IslandModel.shared
    island.geometry = IslandGeometry(hasNotch: false, notchWidth: 0, barHeight: 24)
    island.mode = .compact; island.clearPeek()
    island.restingWidthScale = 1.0
    check(island.compactKind == .idle, "idle when nothing is happening")
    let idle = island.targetSize
    check(idle.height == 24 && idle.width == 180 + IslandModel.shared.flare * 2, "idle island is a virtual notch flush with the menu bar")
    model.start(minutes: 5)
    check(island.compactKind == .timer && island.targetSize.width > idle.width, "a running timer widens the island")
    model.privacy = true
    check(island.compactKind == .privacy && island.displayMode == .compact, "privacy wins over everything")
    model.privacy = false
    model.reset()
    island.mode = .expanded
    check(island.displayMode == .expanded && island.targetSize.height > 100, "expanded card has room for content")
    island.mode = .compact
    island.geometry = IslandGeometry(hasNotch: true, notchWidth: 200, barHeight: 32)
    check(island.targetSize.width == 200 + IslandModel.shared.flare * 2 && island.targetSize.height == 32, "on a notched Mac the island matches the notch")

    // Collapsed width changes independently of the open card and previews.
    island.geometry = IslandGeometry(hasNotch: false, notchWidth: 0, barHeight: 24)
    island.restingWidthScale = 1
    let normalResting = island.targetSize
    island.mode = .expanded
    let normalExpanded = island.targetSize
    island.mode = .compact
    island.showPeek(.track)
    let normalPeek = island.targetSize
    island.clearPeek()
    island.restingWidthScale = 0.35
    check(island.targetSize.width < normalResting.width, "resting slider shrinks virtual notch")
    check(island.targetSize.height == normalResting.height, "resting slider preserves height")
    island.mode = .expanded
    check(island.targetSize == normalExpanded, "resting slider leaves expanded size unchanged")
    island.mode = .compact
    island.showPeek(.track)
    check(island.targetSize == normalPeek, "resting slider leaves preview size unchanged")
    island.clearPeek()
    island.geometry = IslandGeometry(hasNotch: true, notchWidth: 200, barHeight: 32)
    island.restingWidthScale = 0
    check(island.restingBaseWidth == 200, "physical notch cannot be narrowed")
    for kind in [CompactKind.idle, .media, .timer, .meeting, .activity, .task, .hud, .drop, .alarm, .privacy, .shelf] {
        check(island.restingWing(for: kind) <= island.wing(for: kind), "minimum never enlarges wings")
        let narrow = island.restingWing(for: kind)
        island.restingWidthScale = 1
        check(island.restingWing(for: kind) == island.wing(for: kind), "100 percent restores original wings")
        check(island.restingWing(for: kind) >= narrow, "width grows monotonically")
        island.restingWidthScale = 0
    }
    island.restingWidthScale = 1

    // Meeting links
    check(CalendarEngine.meetingURL(in: ["Join: https://us02web.zoom.us/j/123456"])?.host == "us02web.zoom.us", "finds Zoom links")
    check(CalendarEngine.meetingURL(in: ["https://meet.google.com/abc-defg-hij"]) != nil, "finds Meet links")
    check(CalendarEngine.meetingURL(in: ["https://example.com/agenda"]) == nil, "ignores ordinary links")

    // Styles
    island.geometry = IslandGeometry(hasNotch: false, notchWidth: 0, barHeight: 24)
    island.setStyle(.floating)
    check(island.flare == 0 && island.topInset == 3 && island.targetSize.height == 18, "floating style is a detached capsule")
    island.setStyle(.notch)
    check(island.flare == 7 && island.topInset == 0, "notch style is flush and flared")

    // Live activities
    let live2 = LiveCenter.shared
    live2.upsertActivity(LiveActivity(id: "t", app: "Uber", symbol: "car.fill", title: "Driver arriving", detail: "Toyota · 4 min away", progress: nil, source: .shortcut), announce: false)
    check(island.compactKind == .activity, "a live activity shows in the compact island")
    check(live2.activities.first?.shortValue == "4 min", "compact value pulls out the time")
    check(island.relevantTab == .today, "opening goes straight to Today while an activity is live")
    live2.endActivity("t")
    check(live2.activities.isEmpty, "activities end cleanly")
    check(LiveActivity(id: "s", app: "", symbol: "", title: "Arsenal 2–1 Chelsea", detail: "", progress: nil, source: .iphone).shortValue == "2–1", "scores are recognised")

    // Clipboard and devices
    check(ClipItem.color(from: "#5E5CE6") != nil && ClipItem.color(from: "#FFF") != nil && ClipItem.color(from: "hello") == nil, "colour clips are recognised")
    check(BTDevice.kind(name: "Eric's AirPods Pro", major: 0, minor: 0) == .airpodsPro, "AirPods Pro are recognised by name")
    check(BTDevice.kind(name: "AirPods Max", major: 0, minor: 0) == .airpodsMax, "AirPods Max are recognised by name")
    let buds = BTDevice(id: "x", name: "AirPods", kind: .airpods, connected: true, single: nil, left: 40, right: 15, caseLevel: 80)
    check(buds.lowest == 15 && buds.isEarbuds && buds.isAudio, "lowest earbud level is what matters")

    print("PASS: focus timer, note, audio, alarms, alerts, island sizing, styles, live activities, clipboard, devices, meeting links")
}

MainActor.assumeIsolated { runTests() }

// Somewhere that isn't temporary, or the Shelf would rightly make its own copy.
let fixture = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches").appendingPathComponent("veylit-shelf-test-" + UUID().uuidString + ".txt")
try "Shelf regression fixture".write(to: fixture, atomically: true, encoding: .utf8)
Task { @MainActor in
    let model = Activities.shared
    check(model.accept([NSItemProvider(object: fixture as NSURL)]), "drop accepted")
    for _ in 0..<30 {
        if model.files.contains(fixture) { break }
        try? await Task.sleep(nanoseconds: 100_000_000)
    }
    check(model.files.contains(fixture), "file provider loads an actual local URL")
    IslandModel.shared.tab = .today
    IslandModel.shared.tab = .shelf
    check(model.files.contains(fixture), "switching tabs keeps staged files")
    model.remove(fixture)
    check(!model.files.contains(fixture) && FileManager.default.fileExists(atPath: fixture.path), "removing from the shelf never deletes the original")
    try? FileManager.default.removeItem(at: fixture)
    print("PASS: file drop, shelf retention, original files untouched")
    exit(0)
}
dispatchMain()
