// Everything that's playing, like the Now Playing list in macOS's menu bar.
//
// macOS follows one app at a time, and that one has the full card. Every other app
// with something on gets a row below it, and clicking a row brings it into the card.
// The list comes from a small helper (helper/PlayerList.m) that only runs while the
// card is on screen.
//
// macOS sends every play and pause to the app it follows, whichever one is named. So
// another app only gets buttons if it takes commands itself, as Spotify and Music
// do. The rest get a button that brings them to the front.

import AppKit
import SwiftUI

struct Player: Identifiable, Equatable {
    var id: String, track: String, app: String
    var title: String, artist: String
    var playing: Bool, isMain: Bool
    var duration: Double = 0, elapsedBase: Double = 0, rate: Double = 0
    var stamp = Date()

    func elapsed(at date: Date) -> Double {
        let value = elapsedBase + (playing ? date.timeIntervalSince(stamp) * (rate > 0 ? rate : 1) : 0)
        return max(0, duration > 0 ? min(value, duration) : value)
    }
}

@MainActor @Observable
final class Players {
    static let shared = Players()

    /// What to do with a player's buttons.
    enum Control: Equatable { case system, own, open }
    struct Update { var players: [Player], pictures: [String: NSImage] }

    /// Rows on screen before the list scrolls.
    static let maxRows = 3
    static let rowHeight: CGFloat = 36, rowGap: CGFloat = 6

    private(set) var list: [Player] = []
    private(set) var pictures: [String: NSImage] = [:]
    /// The tracks whose picture is only their app's logo.
    private var logos: Set<String> = []
    /// The one clicked in the list. Nobody means the one macOS follows.
    private(set) var picked: String?

    @ObservationIgnored private var viewers = 0
    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var apps: [String: (name: String, icon: NSImage?)] = [:]
    @ObservationIgnored private let queue = DispatchQueue(label: "veylit.players", qos: .userInitiated)

    // MARK: what shows

    /// The player in the big card, when it isn't the one macOS follows.
    var featured: Player? { list.first { $0.id == picked && !isMain($0) } }

    /// Everyone who isn't in the big card: playing first, then in a steady order.
    var others: [Player] {
        let big = featured?.id
        return list.filter { big == nil ? !isMain($0) : $0.id != big }
            .sorted { ($0.playing ? 0 : 1, $0.id) < ($1.playing ? 0 : 1, $1.id) }
    }

    /// The island hears about a new main player before the list does, so it has the last word.
    func isMain(_ player: Player) -> Bool {
        let main = MediaModel.shared.bundleID
        guard list.contains(where: { $0.app == main }) else { return player.isMain }
        guard player.app == main else { return false }
        let same = list.filter { $0.app == main }
        return same.count == 1 || player.id == (same.first(where: \.isMain) ?? same[0]).id
    }

    /// Height of the rows and the gap above them.
    func rowsHeight(gap: CGFloat) -> CGFloat {
        let n = min(others.count, Self.maxRows)
        return n == 0 ? 0 : gap + CGFloat(n) * Self.rowHeight + CGFloat(n - 1) * Self.rowGap
    }

    func control(_ player: Player) -> Control {
        if isMain(player) { return .system }
        return SecondPlayer.announcements[player.app] != nil ? .own : .open
    }

    func pick(_ player: Player) {
        withAnimation(Motion.pick(Motion.morph)) { picked = isMain(player) ? nil : player.id }
    }

    func send(_ command: SecondPlayer.Command, to player: Player) {
        switch control(player) {
        case .system:
            switch command {
            case .toggle: MediaEngine.shared.toggle()
            case .next: MediaEngine.shared.next()
            case .previous: MediaEngine.shared.previous()
            }
        case .own: SecondPlayer.shared.send(command, to: player.app)
        case .open: open(player)
        }
    }

    /// More rows than fit, so a vertical swipe moves the list and doesn't close the island.
    var scrolls: Bool { others.count > Self.maxRows }

    /// Who a sideways swipe skips: the player in the big card. Nobody, if that one can't be skipped from here.
    var swipeTarget: Control { featured.map(control) ?? (MediaModel.shared.isStandIn ? .open : .system) }

    func skip(_ command: SecondPlayer.Command) {
        if let featured {
            if control(featured) != .open { send(command, to: featured) }
        } else if MediaModel.shared.isStandIn {
            return
        } else if command == .next { MediaEngine.shared.next() } else { MediaEngine.shared.previous() }
    }

    func open(_ player: Player) { PlayerOpener.shared.open(player.app, title: player.title) }

    func app(_ player: Player) -> (name: String, icon: NSImage?) {
        if let known = apps[player.app] { return known }
        var found: (String, NSImage?) = ("the app", nil)
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: player.app) {
            found = (FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""), NSWorkspace.shared.icon(forFile: url.path))
        }
        apps[player.app] = found
        return found
    }

    func icon(_ player: Player) -> NSImage? { SiteIcons.shared.icon(player.app, title: player.title) ?? app(player).icon }

    /// What a player may show. Privacy leaves only which app it is.
    func face(_ player: Player) -> (title: String, detail: String, picture: NSImage?) {
        let name = app(player).name
        if Activities.shared.privacy { return (name, player.playing ? "Playing" : "Paused", nil) }
        let isReplaced = logos.contains(player.track) && SiteIcons.shared.icon(player.app, title: player.title) != nil
        return (player.title, player.artist.isEmpty ? name : player.artist, isReplaced ? nil : pictures[player.track])
    }

    // MARK: the helper

    /// The card came on screen. Each call needs one `leave`.
    func enter() {
        viewers += 1
        guard viewers == 1 else { return }
        // The list from last time is a good start, without the apps that were closed since.
        list.removeAll { NSRunningApplication.runningApplications(withBundleIdentifier: $0.app).isEmpty }
        failures = 0; run()
    }

    func leave() {
        viewers = max(0, viewers - 1)
        guard viewers == 0 else { return }
        stop()
        picked = nil
    }

    func stop() {
        process?.terminationHandler = nil
        process?.terminate()
        process = nil
    }

    private func run() {
        guard process == nil, let folder = ProcessInfo.processInfo.environment["VEYLIT_ADAPTER_DIR"] ?? Bundle.main.resourceURL?.path else { return }
        let script = folder + "/players.pl", library = folder + "/PlayerList.dylib"
        guard FileManager.default.fileExists(atPath: script), FileManager.default.fileExists(atPath: library) else { return }
        let p = Process(), out = Pipe(), lines = LineBuffer()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = [script, library]
        p.standardOutput = out; p.standardError = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { [queue] handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            queue.async {
                for line in lines.add(data) {
                    guard let update = Self.read(line) else { continue }
                    Task { @MainActor in if Players.shared.process === p { Players.shared.apply(update) } }
                }
            }
        }
        p.terminationHandler = { ended in
            Task { @MainActor in Players.shared.ended(ended) }
        }
        do { try p.run(); process = p } catch { clear() }
    }

    /// The helper stopped by itself. It gets a few more tries; without it, the row for Spotify or Music still works.
    private func ended(_ p: Process) {
        guard process === p else { return }
        process = nil; failures += 1
        clear()
        guard viewers > 0, failures < 3, p.terminationStatus != 2 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if self.viewers > 0 { self.run() } }
    }

    func clear() { apply(Update(players: [], pictures: [:])) }

    func apply(_ update: Update) {
        let tracks = Set(update.players.map(\.track))
        let kept = pictures.merging(update.pictures) { $1 }.filter { tracks.contains($0.key) }
        if kept != pictures {
            pictures = kept
            logos = Set(update.players.filter { player in app(player).icon.map { kept[player.track]?.looksLike($0) == true } ?? false }.map(\.track))
        }
        guard update.players != list else { return }
        for player in update.players where !list.contains(where: { $0.app == player.app && $0.title == player.title }) {
            SiteIcons.shared.look(player.app, title: player.title)
        }
        withAnimation(Motion.pick(Motion.morph)) {
            list = update.players
            if let picked, !list.contains(where: { $0.id == picked }) { self.picked = nil }
        }
    }

    /// One line from the helper.
    nonisolated static func read(_ line: Data) -> Update? {
        struct Wire: Decodable {
            struct One: Decodable {
                var id, track, app, title, artist: String
                var playing, main: Bool
                var duration, elapsed, rate, stamp: Double
            }
            var players: [One], pictures: [String: String]
        }
        guard let wire = try? JSONDecoder().decode(Wire.self, from: line) else { return nil }
        return Update(
            players: wire.players.map {
                Player(id: $0.id, track: $0.track, app: $0.app, title: $0.title, artist: $0.artist, playing: $0.playing, isMain: $0.main,
                       duration: max(0, $0.duration), elapsedBase: max(0, $0.elapsed), rate: $0.rate, stamp: $0.stamp > 0 ? Date(timeIntervalSince1970: $0.stamp) : Date())
            },
            pictures: wire.pictures.compactMapValues { Data(base64Encoded: $0).flatMap { NSImage.shrunk($0, to: 180) } })
    }
}

/// Puts lines back together from the pieces a pipe delivers. Used from one queue.
final class LineBuffer: @unchecked Sendable {
    private var data = Data()
    func add(_ more: Data) -> [Data] {
        data.append(more)
        var lines: [Data] = []
        while let end = data.firstIndex(of: 0x0A) {
            if end > data.startIndex { lines.append(data.subdata(in: data.startIndex..<end)) }
            data.removeSubrange(data.startIndex...end)
        }
        return lines
    }
}

// MARK: - Views

/// The rows under the big card.
struct PlayerRows: View {
    var body: some View {
        let players = Players.shared.others
        let rows = VStack(spacing: Players.rowGap) {
            ForEach(players) { PlayerRow(player: $0).transition(.opacity.combined(with: .offset(y: 6))) }
        }
        if Players.shared.scrolls {
            ScrollView(.vertical, showsIndicators: false) { rows }.frame(height: Players.shared.rowsHeight(gap: 0))
        } else { rows }
    }
}

private struct PlayerRow: View {
    let player: Player
    @State private var hover = false
    var body: some View {
        let players = Players.shared, app = players.app(player), control = players.control(player), face = players.face(player)
        HStack(spacing: 10) {
            if SecondPlayer.shared.blocked == player.app, control == .own {
                AllowButton(name: app.name)
                Spacer(minLength: 6)
            } else {
                Button { players.pick(player); haptic() } label: {
                    HStack(spacing: 10) {
                        ArtworkView(image: face.picture, appIcon: players.icon(player), size: 26, radius: 6)
                        HStack(spacing: 5) {
                            Text(face.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                            Text(face.detail).font(.system(size: 12)).foregroundStyle(Ink.tertiary).lineLimit(1).layoutPriority(-1)
                        }
                        Spacer(minLength: 6)
                        if player.playing { Waveform(playing: true, color: Ink.secondary, bars: 3).frame(width: 13, height: 11) }
                    }
                    .frame(maxHeight: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show \(app.name) above")
                .accessibilityLabel(Activities.shared.privacy ? "\(face.title), \(face.detail)" : "\(face.title), \(face.detail), \(player.playing ? "playing" : "paused") in \(app.name)")
                .accessibilityHint("Shows it in the card above")
            }
            if control == .open { OpenPlayerButton(player: player, size: 26) } else { PlayPauseButton(player: player, size: 26, symbol: 12) }
        }
        .padding(.leading, 6).padding(.trailing, 6).frame(height: Players.rowHeight)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(hover ? 0.11 : 0.07)))
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.14), value: hover)
    }
}

/// Shown after macOS refused a command to Spotify or Music.
private struct AllowButton: View {
    let name: String
    var body: some View {
        Button("Allow Veylit to control \(name)…") { SecondPlayer.shared.openPermission() }
            .buttonStyle(ChipButtonStyle()).help("Opens Privacy & Security, Automation")
    }
}

private struct PlayPauseButton: View {
    let player: Player, size: CGFloat, symbol: CGFloat
    var body: some View {
        let name = Players.shared.app(player).name
        Button { Players.shared.send(.toggle, to: player); haptic() } label: {
            Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.system(size: symbol, weight: .semibold))
                .contentTransition(.symbolEffect(.replace.offUp))
        }
        .buttonStyle(IconButtonStyle(size: size))
        .accessibilityLabel(player.playing ? "Pause \(name)" : "Play \(name)")
    }
}

private struct OpenPlayerButton: View {
    let player: Player, size: CGFloat
    var body: some View {
        let name = Players.shared.app(player).name
        Button { Players.shared.open(player) } label: { Image(systemName: "arrow.up.right").font(.system(size: 12, weight: .semibold)) }
            .buttonStyle(IconButtonStyle(size: size))
            .help("Open \(name). macOS only lets it be paused there.").accessibilityLabel("Open \(name)")
    }
}

/// The big card for a player that was picked from the list. The same size as the usual one.
struct PickedPlayerCard: View {
    let player: Player
    var body: some View {
        let players = Players.shared, compact = IslandModel.shared.compact, app = players.app(player), face = players.face(player)
        HStack(alignment: .center, spacing: 14) {
            OpenPlayingButton(app: app.name, title: face.title) { players.open(player) } artwork: {
                ArtworkView(image: face.picture, appIcon: players.icon(player), size: compact ? 48 : 60, radius: compact ? 11 : 13)
            } detail: {
                Text(face.detail).lineLimit(1)
            }
            let opens = players.control(player) == .open
            BarsButton(symbol: opens ? "arrow.up.right" : player.playing ? "pause.fill" : "play.fill",
                       label: opens ? "Open \(app.name)" : player.playing ? "Pause \(app.name)" : "Play \(app.name)") {
                players.send(.toggle, to: player); haptic()
            } bars: {
                Waveform(playing: player.playing, color: Ink.secondary).frame(width: 20, height: 16).opacity(player.playing ? 1 : 0.45)
            }
        }
        PickedProgress(player: player)
        controls(app.name).frame(height: 38)
    }

    @ViewBuilder private func controls(_ name: String) -> some View {
        if SecondPlayer.shared.blocked == player.app {
            // The button stays, to try again once it's allowed.
            HStack(spacing: 14) { AllowButton(name: name); PlayPauseButton(player: player, size: 38, symbol: 23) }
        } else if Players.shared.control(player) == .open {
            Button("Open \(name)") { Players.shared.open(player) }
                .buttonStyle(ChipButtonStyle()).help("macOS only lets \(name) be paused in its own window while something else is the main player")
        } else {
            HStack(spacing: 14) {
                Button { Players.shared.send(.previous, to: player) } label: { Image(systemName: "backward.fill").font(.system(size: 16, weight: .semibold)) }
                    .buttonStyle(IconButtonStyle(size: 34)).accessibilityLabel("Previous")
                PlayPauseButton(player: player, size: 38, symbol: 23).keyboardShortcut(.space, modifiers: [])
                Button { Players.shared.send(.next, to: player) } label: { Image(systemName: "forward.fill").font(.system(size: 16, weight: .semibold)) }
                    .buttonStyle(IconButtonStyle(size: 34)).accessibilityLabel("Next")
            }
        }
    }
}

/// Where the song is. Only the player macOS follows can be moved from here, so this one doesn't look draggable.
private struct PickedProgress: View {
    let player: Player
    var body: some View {
        if player.duration > 0 {
            let elapsed = player.elapsed(at: Ticker.shared.now)
            HStack(spacing: 10) {
                PlayerTime(seconds: elapsed, duration: player.duration)
                GeometryReader { geo in
                    Capsule().fill(Color.white.opacity(0.18))
                        .overlay(alignment: .leading) { Capsule().fill(Color.white.opacity(0.7)).frame(width: max(4, geo.size.width * elapsed / player.duration)) }
                        .frame(height: 4).frame(maxHeight: .infinity)
                }
                PlayerTime(seconds: player.duration - elapsed, duration: player.duration, isRemaining: true)
            }
            .font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(Ink.tertiary)
            .frame(height: 14)
            .accessibilityElement(children: .ignore).accessibilityLabel("\(playerClock(elapsed)) of \(playerClock(player.duration))")
            .onAppear { Ticker.shared.acquire("picked") }
            .onDisappear { Ticker.shared.release("picked") }
        } else {
            Color.clear.frame(height: 14)
        }
    }
}
