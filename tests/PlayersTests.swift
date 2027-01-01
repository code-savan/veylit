// The list of everything that's playing: who has a row, what the buttons do, and that it always fits.
import AppKit

var failed = 0
func check(_ what: String, _ ok: Bool) { print(ok ? "  ok    \(what)" : "  FAIL  \(what)"); if !ok { failed += 1 } }

func one(_ app: String, pid: Int = 1, title: String = "Song", playing: Bool = true, main: Bool = false) -> Player {
    Player(id: "\(app)|\(pid)", track: "\(app)|\(pid)|\(title)", app: app, title: title, artist: "", playing: playing, isMain: main, duration: 100, elapsedBase: 10)
}

UserDefaults.standard.register(defaults: [Module.media.key: true])
MainActor.assumeIsolated {
    SiteIcons.shared.isAllowed = { _ in false }
    let players = Players.shared, media = MediaModel.shared, island = IslandModel.shared
    let spotify = "com.spotify.client", chrome = "com.google.Chrome", music = "com.apple.Music", vlc = "org.videolan.vlc"
    @MainActor func show(_ list: [Player], main: String) { media.active = true; media.bundleID = main; players.apply(.init(players: list, pictures: [:])) }

    // What the helper prints.
    let line = #"{"players":[{"id":"com.google.Chrome|7","track":"t","app":"com.google.Chrome","title":"A \"video\"","artist":"","playing":true,"main":false,"duration":60,"elapsed":5,"rate":1,"stamp":1000}],"pictures":{"t":"bm90IGEgcGljdHVyZQ=="}}"#
    let read = Players.read(Data(line.utf8))
    check("a line from the helper is read", read?.players.first?.title == "A \"video\"" && read?.players.first?.stamp == Date(timeIntervalSince1970: 1000))
    check("a picture that isn't one is left out", read?.pictures.isEmpty == true)
    check("a broken line is ignored", Players.read(Data("{\"players\":".utf8)) == nil)
    let buffer = LineBuffer()
    check("half a line waits", buffer.add(Data("ab".utf8)).isEmpty)
    check("lines are put back together", buffer.add(Data("c\n\nde\nf".utf8)).map { String(decoding: $0, as: UTF8.self) } == ["abc", "de"])

    // Who has a row.
    show([one(spotify, main: true)], main: spotify)
    check("one player has no rows", players.others.isEmpty && players.rowsHeight(gap: 12) == 0)
    show([one(chrome), one(spotify, main: true)], main: spotify)
    check("a browser keeps a row when Spotify is the main one", players.others.map(\.app) == [chrome])
    show([one(chrome), one(spotify, main: true)], main: chrome)
    check("a new main player counts before the list catches up", players.others.map(\.app) == [spotify])
    show([one(chrome, playing: false), one(music), one(spotify, main: true), one(vlc)], main: spotify)
    check("everything shows, with what's playing first", players.others.map(\.app) == [music, vlc, chrome])
    show([one(chrome, pid: 1), one(chrome, pid: 2, main: true)], main: chrome)
    check("two windows of one app are two players", players.others.map(\.id) == ["\(chrome)|1"])

    // The buttons.
    show([one(chrome), one(music), one(spotify, main: true)], main: spotify)
    let list = players.list
    check("the main one is controlled through macOS", players.control(list[2]) == .system)
    check("Music takes its own commands", players.control(list[1]) == .own)
    check("a browser in the background only opens", players.control(list[0]) == .open)
    check("previous is a known command", SecondPlayer.script(.previous, for: spotify)?.hasSuffix("to previous track") == true)

    // Picking.
    players.pick(list[0])
    check("a picked player takes the big card", players.featured?.app == chrome)
    check("and the main one moves to the rows", Set(players.others.map(\.app)) == [music, spotify])
    check("a swipe leaves the main one alone when a browser is in the card", players.swipeTarget == .open)
    players.pick(list[1])
    check("a swipe skips the picked player", players.swipeTarget == .own)
    players.pick(list[0]); media.bundleID = chrome
    check("a swipe goes through macOS for the main one", players.swipeTarget == .system)
    check("a picked player that becomes the main one gets the usual card", players.featured == nil && Set(players.others.map(\.app)) == [music, spotify])
    media.bundleID = spotify
    players.pick(list[2])
    check("picking the main one goes back", players.picked == nil)
    players.pick(list[0]); show([one(spotify, main: true)], main: spotify)
    check("a picked player that closes gives the card back", players.picked == nil && players.featured == nil)

    // Privacy.
    var video = one(chrome, title: "A private video"); video.artist = "Someone"
    media.active = true; media.bundleID = spotify
    players.apply(.init(players: [video, one(spotify, main: true)], pictures: [video.track: NSImage(size: NSSize(width: 4, height: 4))]))
    let open = players.face(video)
    check("a row shows the title, artist and picture", open.title == "A private video" && open.detail == "Someone" && open.picture != nil)
    Activities.shared.privacy = true
    let hidden = players.face(video)
    check("privacy leaves only the app's name", hidden.title == players.app(video).name && hidden.detail == "Playing" && hidden.picture == nil)
    video.playing = false
    check("and whether it's paused", players.face(video).detail == "Paused")
    players.pick(video)
    check("a player can still be picked with privacy on", players.featured?.app == chrome)
    Activities.shared.privacy = false; players.pick(players.list[1])
    check("the title comes back afterwards", players.face(video).title == "A private video")

    // Time.
    var song = one(chrome); song.stamp = Date(timeIntervalSince1970: 0)
    check("time moves while it plays, and stops at the end", song.elapsed(at: Date(timeIntervalSince1970: 5)) == 15 && song.elapsed(at: Date(timeIntervalSince1970: 500)) == 100)
    song.playing = false
    check("time stands still while it's paused", song.elapsed(at: Date(timeIntervalSince1970: 50)) == 10)

    // Room.
    show([one(chrome), one(music), one(vlc), one("a.b"), one(spotify, main: true)], main: spotify)
    check("three rows, then it scrolls", players.others.count == 4 && players.scrolls && players.rowsHeight(gap: 12) == 12 + 36 * 3 + 6 * 2)
    island.mode = .expanded; island.tab = .media
    island.geometry.hasNotch = true; island.geometry.barHeight = 38
    check("the tallest list fits the island's window, with a tip (\(island.targetSize.height + Tips.height))", island.targetSize.height + Tips.height + 40 <= 440)

    // Without the helper.
    show([], main: chrome)
    SecondPlayer.shared.heard(spotify, title: "Kerala", artist: "Bonobo", state: "Playing")
    let withRow = island.expandedContentHeight; SecondPlayer.shared.forget(spotify)
    check("Spotify still gets its row if the list can't be read", withRow - island.expandedContentHeight == 48)

    // Switched off in Settings.
    show([one(chrome), one(spotify, main: true)], main: spotify); players.pick(players.list[0])
    MediaEngine.shared.pause()
    check("switching Now Playing off empties the list", players.list.isEmpty && players.picked == nil)

    func fits(_ duration: Double) -> Bool {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        return [false, true].allSatisfy { isRemaining in
            let time = PlayerTime(seconds: duration, duration: duration, isRemaining: isRemaining)
            return (time.text as NSString).size(withAttributes: [.font: font]).width <= time.width
        }
    }
    check("the time fits for a song, a film and a long stream", [3599, 3600, 7199, 36_000].allSatisfy(fits))

    print(failed == 0 ? "All player list checks passed." : "\(failed) failed."); exit(failed == 0 ? 0 : 1)
}
