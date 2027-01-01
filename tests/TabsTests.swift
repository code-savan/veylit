// Which tabs there are and their order: what you hide and move, what stays until it's over, and Now Playing
// coming first when something is playing as the island opens.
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

    // Hiding and moving tabs
    let activities = Activities.shared
    media.playing = false; media.active = false; close(); open(after: later)
    check("each tab has its page in Settings", IslandTab.choices.allSatisfy { $0.pane.tab == $0 && $0.pane.isUnderTabs })
    for tab in usual {
        tab.show(false); check("\(tab) can be hidden", !island.bar.contains(tab) && island.bar.count == usual.count - 1)
        tab.show(true); check("and comes back in its place", island.bar == usual)
    }
    island.select(.focus); IslandTab.focus.show(false)
    check("hiding the open tab leaves it, for \(island.tab)", island.tab == .media)
    activities.start(minutes: 25)
    check("a timer brings Focus back", island.bar.contains(.focus) && island.tab == .focus)
    activities.reset()
    check("until it's over, even with Focus open", !island.bar.contains(.focus) && island.tab != .focus)
    IslandTab.focus.show(true)

    activities.files = [URL(fileURLWithPath: "/tmp/a.txt")]; IslandTab.shelf.show(false); island.select(.shelf)
    check("Shelf stays while it has files", island.bar.contains(.shelf) && island.tab == .shelf)
    check("but the help doesn't offer to keep more", !Help.gestures(drop: false).contains { $0.name.contains("Drag") } && Help.gestures(drop: true).contains { $0.name.hasSuffix("to send it") })
    activities.clearShelf()
    check("then it goes", !island.bar.contains(.shelf) && island.tab != .shelf)
    IslandTab.shelf.show(true)

    P.set(false, "undoHistory"); island.tabsChanged()
    check("Undo goes when nothing is recorded", !island.bar.contains(.recent))
    P.set(nil, "undoHistory"); IslandTab.recent.show(false)
    check("hiding Undo still records, for the shortcut", P.undo && !island.bar.contains(.recent))
    IslandTab.recent.show(true)

    for tab in IslandTab.choices { tab.show(false) }
    check("with everything hidden, Focus is there", island.bar == [.focus] && !P.focusTab && IslandTab.home == .focus)
    check("and its page says why", IslandSwitch(pane: .focus).note?.contains("at least one tab") == true)
    IslandTab.focus.show(true); check("turning it on is seen at once", IslandSwitch.isOn(.focus) && IslandSwitch.isLast(.focus)); IslandTab.focus.show(false)
    check("and can be turned back on", !IslandSwitch.isOn(.focus) && !IslandSwitch.isLast(.focus))
    IslandTab.recent.show(true)
    check("the last tab can't be hidden", IslandSwitch.isLast(.recent))
    IslandTab.recent.show(true); IslandTab.shelf.show(true)
    check("one tab is enough to let it go, and the first one is home", island.bar == [.shelf, .recent] && IslandTab.home == .shelf)
    check("with two, either can", !IslandSwitch.isLast(.recent) && !IslandSwitch.isLast(.shelf))
    IslandTab.arrange([.recent, .shelf])
    check("home follows your order", island.bar == [.recent, .shelf] && IslandTab.home == .recent)
    Preferences.forget(); island.tabsChanged()

    IslandTab.arrange([.recent, .media, .clips, .focus, .shelf])
    check("your order, and a tab it doesn't know goes after the one it usually follows, got \(IslandTab.order)",
          IslandTab.order == [.recent, .media, .today, .spaces, .drop, .clips, .focus, .shelf])
    check("an unknown, repeated or unmovable name changes nothing", IslandTab.order(saved: ["gone", "help", "shelf", "shelf"]) == [.clips, .shelf, .focus, .media, .today, .spaces, .drop, .recent]
          && IslandTab.order(saved: []) == IslandTab.choices)
    media.active = true; media.playing = true; reopen()
    check("Now Playing still comes first when something plays", island.bar.first == .media && Array(island.bar.dropFirst()) == [.recent, .clips, .focus, .shelf])
    P.set(false, "nowPlayingFirst"); reopen()
    check("unless you'd rather keep your order", island.bar == [.recent, .media, .clips, .focus, .shelf])
    Preferences.forget(); island.tabsChanged()

    // The tab the island opens on
    let live = LiveCenter.shared
    @MainActor func opening(_ on: OpensOn) -> IslandTab { P.set(on.rawValue, "opensOn"); reopen(); return island.openingTab }
    check("usually what's playing", P.opensOn == .now && island.openingTab == .media)
    island.select(.shelf); island.select(.devices); island.tab = .focus
    check("the last one you picked, not Devices or where the island went by itself, got \(island.openingTab)", opening(.last) == .shelf)
    island.select(.devices, picked: false); island.select(.home, picked: false)
    check("closing Devices picks nothing", opening(.last) == .shelf)
    IslandTab.shelf.show(false)
    check("or home once it's hidden", opening(.last) == .home)
    IslandTab.shelf.show(true); IslandTab.arrange([.recent, .clips])
    check("the first tab is Now Playing while something plays", opening(.first) == .media)
    P.set(false, "nowPlayingFirst")
    check("or always the same one", opening(.first) == .recent)
    live.alarmRinging = true
    check("a ringing alarm comes before any choice", OpensOn.allCases.allSatisfy { opening($0) == .today })
    live.stopAlarm()
    Preferences.forget(); island.tabsChanged()

    print(failed == 0 ? "All tab order checks passed." : "\(failed) failed."); exit(failed == 0 ? 0 : 1)
}
