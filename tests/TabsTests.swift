// The first two tabs: Now Playing and Clipboard swap places, and never under the pointer.
import AppKit

var failed = 0
func check(_ what: String, _ ok: Bool) { print(ok ? "  ok    \(what)" : "  FAIL  \(what)"); if !ok { failed += 1 } }

UserDefaults.standard.register(defaults: ["clipsTab": true])
MainActor.assumeIsolated {
    let island = IslandModel.shared, media = MediaModel.shared
    let long = IslandModel.copyLeads + 1
    @MainActor func first() -> [IslandTab] { Array(island.bar.prefix(2)) }

    check("Now Playing starts first", first() == [.media, .clips])
    check("no tab is lost or doubled", Set(island.bar) == Set(IslandTab.bar) && island.bar.count == IslandTab.bar.count)

    media.active = true; media.playing = true
    island.copied(at: Date().addingTimeInterval(1))
    check("a copy puts Clipboard first", first() == [.clips, .media])
    check("and the island opens on it", island.relevantTab == .clips)
    check("the other tabs stay in order", Array(island.bar.dropFirst(2)) == IslandTab.bar.filter { ![.media, .clips].contains($0) })

    island.reorder(now: Date().addingTimeInterval(long + 1))
    check("Now Playing comes back while something plays", first() == [.media, .clips])

    media.playing = false
    island.copied(at: Date().addingTimeInterval(1)); island.reorder(now: Date().addingTimeInterval(long + 1))
    check("Clipboard stays first when nothing plays", first() == [.clips, .media])
    media.playing = true
    check("the gap between two songs isn't a new start", first() == [.clips, .media])

    media.playing = false
    island.copied(at: Date())
    RunLoop.main.run(until: Date().addingTimeInterval(2.2))
    media.playing = true
    check("pressing play puts Now Playing first", first() == [.media, .clips] && island.relevantTab == .media)

    island.mode = .expanded; island.hovering = true
    island.copied(at: Date().addingTimeInterval(1))
    check("nothing moves under the pointer", first() == [.media, .clips])
    island.hovering = false; island.reorder()
    check("it moves once the pointer has left", first() == [.clips, .media])

    Activities.shared.privacy = true; island.reorder()
    check("privacy keeps Clipboard back", first() == [.media, .clips])
    Activities.shared.privacy = false
    UserDefaults.standard.register(defaults: ["clipsTab": false]); island.reorder()
    check("no Clipboard tab when it's switched off", island.bar.first == .media && !island.bar.contains(.clips))

    print(failed == 0 ? "All tab checks passed." : "\(failed) failed."); exit(failed == 0 ? 0 : 1)
}
