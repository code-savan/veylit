// A film that carries on behind a paused video: when it comes back to the island, and when it leaves.
import AppKit

var failed = 0
func check(_ what: String, _ ok: Bool) { print(ok ? "  ok    \(what)" : "  FAIL  \(what)"); if !ok { failed += 1 } }

MainActor.assumeIsolated {
    typealias Track = StillPlaying.Track
    let chrome = "com.google.Chrome"
    let film = Track(app: chrome, title: "The Film"), video = Track(app: chrome, title: "A Video"), next = Track(app: chrome, title: "Next Video")
    var sounding = true, open: Set<String> = [], shown: [String] = [], restored = 0
    var still = StillPlaying()
    func wait(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
    @MainActor func start() -> StillPlaying {
        still.stop()
        let still = StillPlaying()
        still.settle = .milliseconds(200); still.step = .milliseconds(20)
        still.isSounding = { _ in sounding }; still.isOpen = { open.contains($0.title) }
        still.show = { shown.append($0.title) }; still.restore = { restored += 1 }
        sounding = true; open = []; shown = []; restored = 0
        return still
    }
    @MainActor @discardableResult func plays(_ still: StillPlaying, _ track: Track) -> Bool { still.heard(track, isPlaying: true, isBrowser: true) }
    @MainActor @discardableResult func pauses(_ still: StillPlaying, _ track: Track) -> Bool { still.heard(track, isPlaying: false, isBrowser: true) }

    still = start(); open = ["The Film", "A Video"]
    plays(still, film); plays(still, video)
    check("nothing changes while both play", still.standIn == nil)
    check("a pause is taken in", pauses(still, video))
    wait(0.1)
    check("the film comes back right away", shown == ["The Film"])
    check("the same pause, said again, doesn't hide it", !pauses(still, video) && still.standIn?.title == "The Film")
    sounding = false; wait(0.1)
    check("it leaves once the browser is silent", still.standIn == nil && restored == 1)
    check("and the pause counts again", pauses(still, video))

    still = start(); open = ["The Film"]
    plays(still, film); plays(still, video); pauses(still, video); wait(0.1)
    check("playing again takes its place back", plays(still, video) && still.standIn == nil)
    pauses(still, video); wait(0.1)
    check("a second pause finds the film again", shown == ["The Film", "The Film"])
    check("so does the film itself", plays(still, film) && still.standIn == nil)
    pauses(still, film); wait(0.1)
    check("a film that was paused isn't brought back", shown.count == 2)

    still = start(); open = ["Next Video", "The Film"]
    plays(still, film); plays(still, video); plays(still, next); pauses(still, next); wait(0.1)
    check("the video before in the same tab is skipped", shown == ["The Film"])

    still = start(); open = ["A Video"]
    plays(still, video); pauses(still, video); wait(0.1); sounding = false; wait(0.25)
    check("an ordinary pause shows nothing", shown.isEmpty && restored == 0)

    still = start()
    plays(still, film); plays(still, video); pauses(still, video); wait(0.1)
    check("without the tab, the browser gets time to go silent", shown.isEmpty)
    wait(0.25)
    check("then its name stands in", shown == ["Playing in \(MediaModel.shared.appName)"])

    still = start(); open = ["The Film"]
    plays(still, film)
    check("another app takes over as usual", still.heard(Track(app: "com.spotify.client", title: "Song"), isPlaying: true, isBrowser: false))
    _ = still.heard(Track(app: "com.spotify.client", title: "Song"), isPlaying: false, isBrowser: false); wait(0.3)
    check("and its pause stays a pause", shown.isEmpty)

    let media = MediaModel.shared
    media.active = true; media.bundleID = chrome; media.appName = "Google Chrome"; media.title = "A Video"; media.duration = 60; media.playing = false
    media.standIn(film)
    check("the island lights up with the film", media.playing && media.title == "The Film" && media.isStandIn && IslandModel.shared.compactKind == .media)
    check("without a position, and swipes don't reach the paused video", media.duration == 0 && Players.shared.swipeTarget == .open)

    check("an app that isn't running makes no sound", !AppSound.isPlaying("com.example.nothing"))

    print(failed == 0 ? "All still playing checks passed." : "\(failed) failed."); exit(failed == 0 ? 0 : 1)
}
