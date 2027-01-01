// A film that carries on behind a paused video.
//
// A browser tells macOS about one thing at a time, the last one started. Pause that one and
// macOS says nothing is playing, even with a film on in another tab. macOS also says which
// apps are making sound, so while a paused browser still is, what was playing before comes back.

import AppKit
import CoreAudio

@MainActor
final class StillPlaying {
    static let shared = StillPlaying()

    struct Track {
        var app: String, title: String
        var artist = "", artwork: NSImage?, artworkIsIcon = false
        func isSame(as other: Track) -> Bool { app == other.app && title == other.title }
    }

    private static let maxHidden = 5

    private var playing: Track?
    private var paused: Track?
    /// What was still playing when something else in the same browser took over, latest first.
    private var hidden: [Track] = []
    private var watch: Task<Void, Never>?
    private(set) var standIn: Track?

    /// Leaves a browser time to end its sound after a pause.
    var settle: Duration = .seconds(8)
    var step: Duration = .seconds(1)
    var isSounding: (_ app: String) -> Bool = AppSound.isPlaying
    var isOpen: (_ track: Track) async -> Bool = { await PlayingTab.isOpen($0.title, in: $0.app) }
    var show: (Track) -> Void = { MediaModel.shared.standIn($0) }
    var restore: () -> Void = { MediaEngine.shared.retry() }

    /// Takes in what macOS says. False while something else is shown in its place.
    func heard(_ track: Track, isPlaying: Bool, isBrowser: Bool) -> Bool {
        if !isPlaying, let paused, paused.isSame(as: track) { return standIn == nil }
        stop()
        if isPlaying, let playing, playing.app == track.app, playing.title != track.title {
            hidden = Array(([playing] + hidden.filter { !$0.isSame(as: playing) }).prefix(Self.maxHidden))
        }
        hidden.removeAll { $0.app != track.app || $0.isSame(as: track) }
        playing = isPlaying ? track : nil
        if isBrowser, !isPlaying { paused = track; look(behind: track) }
        return true
    }

    func stop() {
        watch?.cancel(); watch = nil
        paused = nil; standIn = nil
    }

    private func look(behind track: Track) {
        let candidates = hidden, start = ContinuousClock.now
        watch = Task {
            guard isSounding(track.app) else { return }
            for candidate in candidates where await isOpen(candidate) {
                guard !Task.isCancelled else { return }
                present(candidate)
                break
            }
            while !Task.isCancelled, isSounding(track.app) {
                if standIn == nil, ContinuousClock.now - start >= settle {
                    present(Track(app: track.app, title: "Playing in \(MediaModel.shared.appName)", artist: "Another tab"))
                }
                try? await Task.sleep(for: step)
            }
            guard !Task.isCancelled, standIn != nil else { return }
            standIn = nil
            restore()
        }
    }

    private func present(_ track: Track) { standIn = track; show(track) }
}

enum AppSound {
    /// Whether an app, or one of its helpers, is making sound. Not during a call, which uses the microphone too.
    static func isPlaying(_ app: String) -> Bool {
        guard #available(macOS 14.2, *) else { return false }
        let own = processes().filter { id in
            guard let name = bundleID(id)?.lowercased() else { return false }
            return name == app.lowercased() || name.hasPrefix(app.lowercased() + ".")
        }
        return own.contains { isOn($0, kAudioProcessPropertyIsRunningOutput) } && !own.contains { isOn($0, kAudioProcessPropertyIsRunningInput) }
    }

    private static func address(_ property: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: property, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    @available(macOS 14.2, *)
    private static func processes() -> [AudioObjectID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var list = address(kAudioHardwarePropertyProcessObjectList), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &list, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &list, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func isOn(_ process: AudioObjectID, _ property: AudioObjectPropertySelector) -> Bool {
        var at = address(property), value: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(process, &at, 0, nil, &size, &value) == noErr && value == 1
    }

    @available(macOS 14.2, *)
    private static func bundleID(_ process: AudioObjectID) -> String? {
        var at = address(kAudioProcessPropertyBundleID), name: Unmanaged<CFString>?, size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(process, &at, 0, nil, &size, &name) == noErr else { return nil }
        return name?.takeRetainedValue() as String?
    }
}
