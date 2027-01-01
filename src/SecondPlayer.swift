// The other player. macOS only ever follows one app as "now playing", and sends
// every play and pause to that one. When a video in the browser takes over from
// Spotify or Music, this keeps the music on its own row with its own controls.
//
// Both apps announce each change themselves, so nothing is polled. Their buttons
// use the apps' own commands, and macOS asks the person once before the first one.

import AppKit
import SwiftUI

@MainActor @Observable
final class SecondPlayer {
    static let shared = SecondPlayer()

    struct Track: Equatable {
        var bundleID: String, title: String, artist: String, playing: Bool
        var changed = Date()
        var app: String { bundleID == "com.spotify.client" ? "Spotify" : "Music" }
    }
    enum Command: String { case toggle = "playpause", next = "next track", previous = "previous track" }

    /// The apps that can be controlled on their own, and what each one calls its announcement.
    nonisolated static let announcements = ["com.spotify.client": "com.spotify.client.PlaybackStateChanged", "com.apple.Music": "com.apple.Music.playerInfo"]
    /// A paused song stays reachable this long.
    nonisolated static let keep: TimeInterval = 20 * 60

    private(set) var tracks: [String: Track] = [:]
    /// The app macOS wouldn't let Veylit control, until it works again.
    private(set) var blocked: String?

    @ObservationIgnored private var watching = false
    @ObservationIgnored var isRunning: (String) -> Bool = { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }

    /// The one to show under what's playing, if there is one.
    var shown: Track? {
        let media = MediaModel.shared
        guard media.active, !media.bundleID.isEmpty else { return nil }
        return tracks.values
            .filter { $0.bundleID != media.bundleID && ($0.playing || Date().timeIntervalSince($0.changed) < Self.keep) }
            .max { ($0.playing ? 1 : 0, $0.changed) < ($1.playing ? 1 : 0, $1.changed) }
    }

    func start() {
        guard !watching else { return }
        watching = true
        for (id, name) in Self.announcements {
            DistributedNotificationCenter.default().addObserver(forName: .init(name), object: nil, queue: .main) { note in
                let info = note.userInfo
                let title = info?["Name"] as? String ?? "", artist = info?["Artist"] as? String ?? "", state = info?["Player State"] as? String ?? ""
                MainActor.assumeIsolated { SecondPlayer.shared.heard(id, title: title, artist: artist, state: state) }
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { note in
            let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier ?? ""
            MainActor.assumeIsolated { SecondPlayer.shared.forget(id) }
        }
    }

    func heard(_ id: String, title: String, artist: String, state: String) {
        guard P.music, Self.announcements[id] != nil else { return }
        guard !title.isEmpty, state != "Stopped" else { forget(id); return }
        let next = Track(bundleID: id, title: title, artist: artist, playing: state == "Playing")
        withAnimation(Motion.pick(Motion.morph)) { tracks[id] = next }
    }

    /// Called just before another app takes over, with what was on. The apps only
    /// announce changes, so a song that was already playing would be missed.
    func handOver(from media: MediaModel, to id: String) {
        guard Self.announcements[media.bundleID] != nil, id != media.bundleID, !media.title.isEmpty, isRunning(media.bundleID) else { return }
        if let known = tracks[media.bundleID], known.title == media.title { return }
        tracks[media.bundleID] = Track(bundleID: media.bundleID, title: media.title, artist: media.artist, playing: media.playing)
    }

    func clear() { tracks = [:] }

    func forget(_ id: String) {
        guard tracks[id] != nil else { return }
        withAnimation(Motion.pick(Motion.morph)) { _ = tracks.removeValue(forKey: id) }
    }

    nonisolated static func script(_ command: Command, for id: String) -> String? {
        guard announcements[id] != nil else { return nil }
        return "if application id \"\(id)\" is running then tell application id \"\(id)\" to \(command.rawValue)"
    }

    func send(_ command: Command, to id: String) {
        guard let script = Self.script(command, for: id) else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        p.terminationHandler = { done in
            let worked = done.terminationStatus == 0
            Task { @MainActor in withAnimation(Motion.pick(Motion.morph)) { SecondPlayer.shared.blocked = worked ? nil : id } }
        }
        do { try p.run() } catch { blocked = id }
    }

    func openPermission() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") { NSWorkspace.shared.open(url) }
    }
}

/// The row under the main player: icon, song, play or pause, next.
struct SecondPlayerRow: View {
    let track: SecondPlayer.Track
    var body: some View {
        let player = SecondPlayer.shared, blocked = player.blocked == track.bundleID
        HStack(spacing: 10) {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: track.bundleID) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 22, height: 22).accessibilityHidden(true)
            }
            if blocked {
                Button { player.openPermission() } label: {
                    Text("Allow Veylit to control \(track.app)…").font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.secondary)
                }
                .buttonStyle(.plain)
                .help("Opens Privacy & Security, Automation")
            } else {
                HStack(spacing: 5) {
                    Text(track.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Text(track.artist).font(.system(size: 12)).foregroundStyle(Ink.tertiary).lineLimit(1).layoutPriority(-1)
                }
            }
            Spacer(minLength: 6)
            Button { player.send(.toggle, to: track.bundleID); haptic() } label: {
                Image(systemName: track.playing ? "pause.fill" : "play.fill").font(.system(size: 12, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace.offUp))
            }
            .buttonStyle(IconButtonStyle(size: 26))
            .accessibilityLabel(track.playing ? "Pause \(track.app)" : "Play \(track.app)")
            Button { player.send(.next, to: track.bundleID); haptic() } label: {
                Image(systemName: "forward.fill").font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(IconButtonStyle(size: 26))
            .accessibilityLabel("Next song in \(track.app)")
        }
        .padding(.leading, 8).padding(.trailing, 6).frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.07)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Also open: \(track.app)")
    }
}
