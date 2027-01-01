// The order of the tabs: Now Playing comes first when something is playing as the island opens, and nothing moves until it closes.
import AppKit

var failed = 0
func check(_ what: String, _ ok: Bool) { print(ok ? "  ok    \(what)" : "  FAIL  \(what)"); if !ok { failed += 1 } }

UserDefaults.standard.register(defaults: [Module.media.key: true, "clipsTab": true])
MainActor.assumeIsolated {
    let island = IslandModel.shared, media = MediaModel.shared, second = SecondPlayer.shared
    let spotify = "com.spotify.client", chrome = "com.google.Chrome"
    let usual = IslandTab.bar, mediaFirst = [.media] + usual.filter { $0 != .media }
    let later = MediaModel.songGap + 1
    @MainActor func open(after seconds: Double = 0) { island.orderTabs(now: Date().addingTimeInterval(seconds)); island.mode = .expanded }
    @MainActor func close() { island.mode = .compact }
    @MainActor func reopen(after seconds: Double = 0) { close(); open(after: seconds) }

    open()
    check("nothing playing: the usual order, got \(island.bar)", island.bar == usual && usual.first == .clips)

    media.active = true; media.bundleID = chrome; media.playing = true
    check("a song that starts moves nothing while the island is open", island.bar == usual)
    reopen()
    check("the next time, Now Playing is first and the others keep their order, got \(island.bar)", island.bar == mediaFirst)

    close(); island.showEcho(.copied(ClipItem(kind: .text, text: "a copy"))); open()
    check("a copy changes nothing", island.bar == mediaFirst)

    media.playing = false; island.orderTabs(now: Date().addingTimeInterval(later))
    check("a pause moves nothing while the island is open", island.bar == mediaFirst)
    reopen()
    check("the silence between two songs isn't a stop", island.bar == mediaFirst)
    reopen(after: later)
    check("after a stop, the usual order is back", island.bar == usual)

    second.heard(spotify, title: "Kerala", artist: "Bonobo", state: "Playing"); reopen(after: later)
    check("the second player counts too", island.bar == mediaFirst)
    second.heard(spotify, title: "Kerala", artist: "Bonobo", state: "Paused"); reopen(after: later)
    check("until it's paused", island.bar == usual)
    second.clear()

    media.playing = true; reopen()
    island.tab = .media; island.select(.clips)
    check("from Now Playing, Clipboard is forward", island.tabForward)
    island.select(.media)
    check("and Now Playing is back", !island.tabForward)
    island.select(.devices)
    check("Devices comes after every tab", island.tabForward)
    island.select(.recent)
    check("so Undo is back from there", !island.tabForward)

    UserDefaults.standard.register(defaults: [Module.media.key: false]); close(); Module.media.changed(); media.playing = true; open()
    check("switched off, Now Playing is gone and the rest is as usual", island.bar == usual.filter { $0 != .media })
    UserDefaults.standard.register(defaults: [Module.media.key: true]); Module.media.changed()
    check("switched on while the island is open, it takes its usual place", island.bar == usual)

    print(failed == 0 ? "All tab order checks passed." : "\(failed) failed."); exit(failed == 0 ? 0 : 1)
}
