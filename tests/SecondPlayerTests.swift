// The second player row: which app shows, when it goes away, and what may be sent.
import AppKit

var failed = 0
func check(_ what: String, _ ok: Bool) { print(ok ? "  ok    \(what)" : "  FAIL  \(what)"); if !ok { failed += 1 } }

UserDefaults.standard.register(defaults: [Module.media.key: true, Module.notes.key: true])
MainActor.assumeIsolated {
    let second = SecondPlayer.shared, media = MediaModel.shared
    let spotify = "com.spotify.client", music = "com.apple.Music"
    second.isRunning = { _ in true }

    for id in ["com.apple.Safari", "com.google.Chrome", "com.brave.Browser.beta",
               "org.mozilla.firefox", "app.zen-browser.zen", "com.microsoft.edgemac.helper"] {
        media.bundleID = id
        check("recognizes browser playback from \(id)", media.isBrowser)
    }
    for id in [spotify, music, "com.apple.SafariViewService", "org.videolan.vlc", ""] {
        media.bundleID = id
        check("keeps normal playback for \(id)", !media.isBrowser)
    }

    second.heard(spotify, title: "Kerala", artist: "Bonobo", state: "Playing")
    check("nothing extra when nothing is playing", second.shown == nil)
    media.active = true; media.bundleID = spotify
    check("the main player is never repeated", second.shown == nil)
    media.bundleID = "com.google.Chrome"
    check("a browser taking over leaves Spotify on its own row", second.shown?.title == "Kerala" && second.shown?.playing == true)
    second.heard(spotify, title: "Kerala", artist: "Bonobo", state: "Paused")
    check("pausing keeps the row, now paused", second.shown?.playing == false)
    second.heard(music, title: "Intro", artist: "The xx", state: "Playing")
    check("the one that is playing wins over a paused one", second.shown?.bundleID == music)
    second.heard(music, title: "Intro", artist: "The xx", state: "Stopped")
    check("a stopped player goes away", second.shown?.bundleID == spotify)
    second.forget(spotify)
    check("a closed app goes away", second.shown == nil)
    second.heard("com.example.other", title: "X", artist: "Y", state: "Playing")
    check("other apps are ignored", second.tracks.isEmpty)
    second.heard(spotify, title: "", artist: "", state: "Playing")
    check("an empty announcement is ignored", second.tracks.isEmpty)

    media.bundleID = spotify; media.title = "Cirrus"; media.artist = "Bonobo"; media.playing = true
    second.handOver(from: media, to: "com.google.Chrome"); media.bundleID = "com.google.Chrome"
    check("a song that was already on is remembered when another app takes over", second.shown?.title == "Cirrus")
    second.forget(spotify); second.isRunning = { _ in false }
    media.bundleID = spotify; second.handOver(from: media, to: "com.google.Chrome")
    check("but not if its app was closed", second.tracks.isEmpty)
    media.bundleID = "com.google.Chrome"; second.isRunning = { _ in true }; second.handOver(from: media, to: spotify)
    check("a browser is never kept as a second player", second.tracks.isEmpty)

    check("commands only go to the two known apps", SecondPlayer.script(.toggle, for: "com.apple.finder") == nil && SecondPlayer.script(.next, for: "x\" to quit") == nil)
    check("a command never opens a closed app", SecondPlayer.script(.toggle, for: spotify)?.hasPrefix("if application id \"com.spotify.client\" is running then") == true)

    let island = IslandModel.shared
    let preference = P.defaults.object(forKey: "hideBrowserPlayback")
    island.mode = .compact
    media.active = true; media.playing = true; media.bundleID = "com.brave.Browser"
    island.hideBrowserPlayback = false
    check("browser playback appears in the compact island by default", island.compactKind == .media)
    island.showPeek(.track)
    check("browser track previews appear by default", island.displayMode == .peek)
    island.hideBrowserPlayback = true
    check("hiding browser playback removes visible artwork and previews", island.compactKind != .media && island.peek == nil)
    island.showPeek(.track)
    check("hidden browser playback does not open new track previews", island.displayMode == .compact)
    island.mode = .expanded
    check("expanded Now Playing remains available", island.displayMode == .expanded && island.relevantTab == .media)
    island.mode = .compact
    media.bundleID = music
    island.showPeek(.track)
    check("native music keeps compact artwork and track previews", island.compactKind == .media && island.displayMode == .peek)
    media.bundleID = "com.brave.Browser"
    check("an existing track preview disappears on browser takeover", island.displayMode == .compact)

    let around = CGSize(width: 356 + island.flare * 2, height: 62), below = CGSize(width: 380 + island.flare * 2, height: 98)
    media.bundleID = music; island.compact = false; island.style = .notch; island.headerBelowNotch = false
    island.geometry = IslandGeometry(hasNotch: true, notchWidth: 220, barHeight: 38)
    island.showPeek(.track)
    check("a new song sits either side of the notch", island.songAroundNotch && island.targetSize == around)
    island.showPeek(.device)
    check("headphones stay below it", !island.songAroundNotch && island.targetSize == below)
    island.showPeek(.track)
    LiveCenter.shared.visible = LiveNotice(title: "Tea", detail: "Ready", kind: "alarm")
    check("so does a notice that arrives with the song", !island.songAroundNotch && island.targetSize == below)
    LiveCenter.shared.visible = nil
    island.headerBelowNotch = true
    check("and the song, when the tabs are below the notch", !island.songAroundNotch && island.targetSize == below)
    island.headerBelowNotch = false; island.style = .floating
    check("floating keeps its own size", !island.songAroundNotch && island.targetSize.height == 60)
    island.style = .notch; island.geometry = IslandGeometry()
    check("so does a screen without a notch", !island.songAroundNotch && island.targetSize.height == 84)

    // The sound bars are a button, so the pointer can rest there without opening the island
    island.clearPeek(); media.bundleID = music; media.playing = true; island.restingWidthScale = 1
    island.geometry = IslandGeometry(hasNotch: true, notchWidth: 220, barHeight: 38)
    @MainActor func zone() -> CGRect { island.barsZone ?? .null }
    check("the closed island has its bars at the right end", zone().contains(CGPoint(x: island.touchSize.width - 25, y: 19)) && !zone().contains(CGPoint(x: 25, y: 19)))
    check("the rest of it still opens", zone().minX > island.touchSize.width * 0.8)
    island.showPeek(.track)
    check("a new song has them beside the notch", zone().contains(CGPoint(x: island.touchSize.width - 37, y: 31)))
    island.headerBelowNotch = true
    check("or below it, with the song", zone().contains(CGPoint(x: island.touchSize.width - 37, y: 68)) && !zone().contains(CGPoint(x: island.touchSize.width - 37, y: 19)))
    island.headerBelowNotch = false; island.showPeek(.device)
    check("headphones have none", island.barsZone == nil)
    island.clearPeek(); P.set(false, "showMediaVisualizer")
    check("nor does an island without bars", island.barsZone == nil)
    P.set(nil, "showMediaVisualizer")

    IslandModel.keepSeconds = 0.1
    media.playing = false
    check("a pause from elsewhere clears the island", island.compactKind != .media && island.barsZone == nil)
    media.playing = true; island.overBars = true; island.pressBars(); media.playing = false
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    check("a pause from the bars stays under the pointer", island.compactKind == .media && island.barsZone != nil)
    island.overBars = false
    check("and for a moment after", island.compactKind == .media)
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    check("then it goes", island.compactKind != .media)
    island.geometry = IslandGeometry()

    island.clearPeek()
    P.set(preference, "hideBrowserPlayback")

    print(failed == 0 ? "All second player checks passed." : "\(failed) failed."); exit(failed == 0 ? 0 : 1)
}
