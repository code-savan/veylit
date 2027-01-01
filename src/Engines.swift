// Data sources: now playing (mediaremote-adapter), volume, brightness,
// battery and calendar. Everything is event-driven where macOS allows it and
// only writes to a model when a value actually changed.

import AppKit
import SwiftUI
import CoreAudio
import IOKit.ps
import os
@preconcurrency import EventKit

// MARK: - Media engine

// Streams now-playing data through the bundled mediaremote-adapter helper
// (BSD-3-Clause, github.com/ungive/mediaremote-adapter). The helper runs under
// /usr/bin/perl, which mediaremoted trusts on macOS 15.4 and later.
final class MediaEngine: @unchecked Sendable {
    static let shared = MediaEngine()

    private typealias GetBrightnessFn = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private var displayHandle: UnsafeMutableRawPointer?
    private var process: Process?
    private var stopping = false
    private var restartDelay: Double = 2
    private var seekWork: DispatchWorkItem?
    private var scriptPath: String?
    private var fwPath: String?
    private let queue = DispatchQueue(label: "veylit.media", qos: .userInitiated)
    private var buffer = Data()
    private var payload: [String: Any] = [:]
    private var lastArtworkHash = 0
    private var lastLook = ""
    private var artIsIcon = false
    private var cachedArtwork: NSImage?
    private var cachedAccent: NSColor?
    private var iconCache: [String: (String, NSImage?)] = [:]

    func start() {
        displayHandle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
        let dir = ProcessInfo.processInfo.environment["VEYLIT_ADAPTER_DIR"] ?? Bundle.main.resourceURL?.path
        if let dir {
            let script = dir + "/mediaremote-adapter.pl", fw = dir + "/MediaRemoteAdapter.framework"
            if FileManager.default.fileExists(atPath: script) && FileManager.default.fileExists(atPath: fw) { scriptPath = script; fwPath = fw }
        }
        guard scriptPath != nil else {
            Task { @MainActor in MediaModel.shared.error = "The media helper is missing. Reinstall Veylit." }
            return
        }
        queue.async { self.clearAbandonedHelpers(); self.startStream(); self.refresh() }
    }

    /// A crash or force quit leaves the last helper running with nobody listening.
    /// Ends only this copy of Veylit's own, and only ones whose app is gone (parent 1).
    private func clearAbandonedHelpers() {
        guard let scriptPath else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        p.arguments = ["-P", "1", "-f", NSRegularExpression.escapedPattern(for: scriptPath)]
        p.standardError = FileHandle.nullDevice
        do { try p.run(); p.waitUntilExit() } catch {}
    }

    private func startStream() {
        guard let scriptPath, let fwPath else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = [scriptPath, fwPath, "stream", "--micros"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { [weak self] _ in
            guard let self else { return }
            self.queue.async {
                guard !self.stopping else { return }
                self.process = nil; self.buffer.removeAll()
                let delay = self.restartDelay
                self.restartDelay = min(30, delay * 2)
                self.queue.asyncAfter(deadline: .now() + delay) {
                    guard !self.stopping, self.process == nil else { return }
                    self.startStream(); self.refresh()
                }
            }
        }
        out.fileHandleForReading.readabilityHandler = { [weak self] fh in
            let data = fh.availableData
            guard !data.isEmpty else { fh.readabilityHandler = nil; return }
            self?.queue.async { self?.ingest(data) }
        }
        do { try p.run(); process = p }
        catch { Task { @MainActor in MediaModel.shared.error = "Media connection unavailable." } }
    }

    private func ingest(_ data: Data) {
        buffer.append(data)
        while let idx = buffer.firstIndex(of: 0x0A) {
            let line = buffer.subdata(in: buffer.startIndex..<idx)
            buffer.removeSubrange(buffer.startIndex...idx)
            guard !line.isEmpty,
                  let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  obj["type"] as? String == "data",
                  let update = obj["payload"] as? [String: Any] else { continue }
            var merged: [String: Any] = (obj["diff"] as? Bool ?? false) ? payload : [:]
            for (k, v) in update { if v is NSNull { merged.removeValue(forKey: k) } else { merged[k] = v } }
            payload = merged
            restartDelay = 2
            // Some updates (a pause, a resume) arrive without a position. Only
            // trust the stored elapsed/timestamp when this update carried one.
            apply(merged, timing: update["elapsedTimeMicros"] is NSNumber || update["timestampEpochMicros"] is NSNumber)
        }
    }

    private func appInfo(_ bundleID: String) -> (String, NSImage?) {
        if let cached = iconCache[bundleID] { return cached }
        var info: (String, NSImage?) = ("Media", nil)
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            icon.size = NSSize(width: 64, height: 64)
            info = (name, icon)
        }
        iconCache[bundleID] = info
        return info
    }

    private func apply(_ d: [String: Any], timing updateHasTiming: Bool = true) {
        // While paused the system often reports no position at all; treat that as
        // "unknown" and hold the current position rather than snapping to 0:00.
        let timing = updateHasTiming && d["elapsedTimeMicros"] is NSNumber
        let title = d["title"] as? String ?? ""
        let artist = d["artist"] as? String ?? ""
        let album = d["album"] as? String ?? ""
        let playing = d["playing"] as? Bool ?? false
        let bundleID = (d["parentApplicationBundleIdentifier"] as? String) ?? (d["bundleIdentifier"] as? String) ?? ""
        let active = !title.isEmpty || !bundleID.isEmpty
        let duration = ((d["durationMicros"] as? NSNumber)?.doubleValue ?? 0) / 1_000_000
        let elapsed = ((d["elapsedTimeMicros"] as? NSNumber)?.doubleValue ?? 0) / 1_000_000
        let stampMicros = (d["timestampEpochMicros"] as? NSNumber)?.doubleValue ?? 0
        let stamp = stampMicros > 0 ? Date(timeIntervalSince1970: stampMicros / 1_000_000) : Date()
        let rateValue = (d["playbackRate"] as? NSNumber)?.doubleValue ?? 1
        let rate = playing ? (rateValue > 0 ? rateValue : 1) : 0
        let canSkip = !(d["prohibitsSkip"] as? Bool ?? false)
        let skip15 = (d["supportsFastForward15Seconds"] as? Bool ?? false) && (d["supportsRewind15Seconds"] as? Bool ?? false)

        if let b64 = d["artworkData"] as? String, !b64.isEmpty {
            let hash = b64.hashValue
            if hash != lastArtworkHash, let data = Data(base64Encoded: b64), let image = NSImage.shrunk(data) ?? NSImage(data: data) {
                lastArtworkHash = hash; cachedArtwork = image; cachedAccent = image.islandAccent()
            }
        } else if d["artworkData"] == nil && !active {
            lastArtworkHash = 0; cachedArtwork = nil; cachedAccent = nil
        }
        let artwork = cachedArtwork, accent = cachedAccent
        let (appName, appIcon) = bundleID.isEmpty ? ("Media", nil) : appInfo(bundleID)
        let look = "\(lastArtworkHash)|\(bundleID)"
        if look != lastLook { lastLook = look; artIsIcon = cachedArtwork.map { art in appIcon.map(art.looksLike) ?? false } ?? false }
        let isIcon = artIsIcon
        let key = bundleID + "|" + title + "|" + artist

        Task { @MainActor in
            let m = MediaModel.shared
            let newTrack = key != m.trackKey && !title.isEmpty
            if m.error != nil { m.error = nil }
            if m.bundleID != bundleID { SecondPlayer.shared.handOver(from: m, to: bundleID) }
            if m.active != active { m.active = active }
            if m.title != title { m.title = title }
            if m.artist != artist { m.artist = artist }
            if m.album != album { m.album = album }
            if m.bundleID != bundleID { m.bundleID = bundleID; m.appName = appName; m.appIcon = appIcon }
            if m.artwork !== artwork { m.artwork = artwork }
            if m.artworkIsIcon != isIcon { m.artworkIsIcon = isIcon }
            if let accent, accent != m.accentNS { m.accentNS = accent; m.accent = Color(nsColor: accent) }
            if m.canSkip != canSkip { m.canSkip = canSkip }
            if m.supportsSkip15 != skip15 { m.supportsSkip15 = skip15 }
            if m.duration != duration { m.duration = duration }
            if timing || (newTrack && d["elapsedTimeMicros"] is NSNumber) {
                m.elapsedBase = elapsed; m.stamp = stamp
            } else if newTrack {
                m.elapsedBase = 0; m.stamp = Date()
            } else if m.rate != rate {
                // Play/pause without a new position: continue from where we are now.
                let now = Date()
                m.elapsedBase = m.elapsed(at: now); m.stamp = now
            }
            if m.rate != rate { m.rate = rate }
            if m.playing != playing { withAnimation(Motion.pick(Motion.morph)) { m.playing = playing } }
            if newTrack {
                let first = m.trackKey.isEmpty
                m.trackKey = key
                if playing && !first && P.trackPeek { IslandModel.shared.showPeek(.track) }
            }
            LockCards.shared.reconcile()
        }
    }

    func refresh() {
        guard let scriptPath, let fwPath else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = [scriptPath, fwPath, "get", "--micros"]
        let out = Pipe()
        p.standardOutput = out; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5) { if p.isRunning { p.terminate() } }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if text == "null" || text.isEmpty { payload = [:]; apply([:]) }
        else if let d = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] { payload = d; apply(d) }
    }

    private var lastResync = Date.distantPast
    /// Asks the system for the exact position again. Called when the island
    /// opens, when the Mac locks, and every 15 s while a timeline is visible,
    /// so the scrubber can never drift from Spotify or Music.
    func resync() {
        queue.async {
            guard Date().timeIntervalSince(self.lastResync) > 2 else { return }
            self.lastResync = Date()
            self.refresh()
        }
    }

    func retry() { queue.async { if self.process == nil && !self.stopping { self.startStream() }; self.refresh() } }

    func stop() {
        queue.sync { stopping = true; process?.terminationHandler = nil; process?.terminate(); process = nil }
    }

    private func run(_ args: [String]) {
        guard let scriptPath, let fwPath else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = [scriptPath, fwPath] + args
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try? p.run()
    }

    func send(_ id: Int) { queue.async { self.run(["send", String(id)]) } }
    func toggle() { send(2) }
    func next() { send(4) }
    func previous() { send(5) }

    func seek(to seconds: Double) {
        guard seconds.isFinite, seconds >= 0 else { return }
        queue.async {
            self.seekWork?.cancel()
            let work = DispatchWorkItem { self.run(["seek", String(Int(seconds * 1_000_000))]) }
            self.seekWork = work
            self.queue.asyncAfter(deadline: .now() + 0.08, execute: work)
        }
    }

    // Brightness (DisplayServices, private).
    func brightness() -> Float? {
        guard let dh = displayHandle, let sym = dlsym(dh, "DisplayServicesGetBrightness") else { return nil }
        let fn = unsafeBitCast(sym, to: GetBrightnessFn.self)
        var v: Float = 0
        guard let id = Self.displays.first(where: { CGDisplayIsBuiltin($0) != 0 }) else { return nil }
        return fn(id, &v) == 0 ? v : nil
    }

    private static var displays: [UInt32] {
        NSScreen.screens.compactMap { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value }
    }

    /// Whether the keys can only mean the built-in display. With an Apple display attached as well,
    /// macOS decides which one they're for.
    var onlyBuiltInDims: Bool {
        guard let dh = displayHandle, let sym = dlsym(dh, "DisplayServicesCanChangeBrightness") else { return false }
        let can = unsafeBitCast(sym, to: (@convention(c) (UInt32) -> Bool).self)
        let dimmable = Self.displays.filter { can($0) }
        return dimmable.count == 1 && CGDisplayIsBuiltin(dimmable[0]) != 0
    }

    func setBrightness(_ value: Float) -> Bool {
        guard let dh = displayHandle, let sym = dlsym(dh, "DisplayServicesSetBrightness"),
              let id = Self.displays.first(where: { CGDisplayIsBuiltin($0) != 0 }) else { return false }
        return unsafeBitCast(sym, to: (@convention(c) (UInt32, Float) -> Int32).self)(id, max(0, min(1, value))) == 0
    }
}

// MARK: - System monitor (volume, brightness, battery)

@MainActor
enum BatteryEventRouter { static var monitor: SystemMonitor? }

@MainActor
final class SystemMonitor {
    static let shared = SystemMonitor()
    private var brightnessTimer: Timer?
    private var runLoopSource: CFRunLoopSource?
    private let volumeWatcher = VolumeWatcher()
    private var lastVolume: Float = -1
    private var lastBrightness: Float = -1
    private var lastAudibleVolume: Float = 0.5
    private var suppressVolumeHUDUntil = Date.distantPast
    private var startedAt = Date()
    private var lastBrightnessKey = Date.distantPast
    private var keyMonitors: [Any] = []

    func start() {
        startedAt = Date()
        readBattery()
        BatteryEventRouter.monitor = self
        let callback: @convention(c) (UnsafeMutableRawPointer?) -> Void = { _ in
            Task { @MainActor in BatteryEventRouter.monitor?.batteryChanged() }
        }
        if let src = IOPSNotificationCreateRunLoopSource(callback, nil) {
            runLoopSource = src.takeRetainedValue()
            CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .defaultMode)
        }
        volumeWatcher.start { Task { @MainActor in SystemMonitor.shared.refreshAudio() } }
        if let b = MediaEngine.shared.brightness() { SystemModel.shared.brightness = b; lastBrightness = b }
        // Brightness keys arrive as "system defined" events (NX_KEYTYPE_BRIGHTNESS_UP = 2,
        // DOWN = 3). Remember when one was pressed so only deliberate changes show the HUD.
        let handler: (NSEvent) -> Void = { e in
            guard e.subtype.rawValue == 8 else { return }
            let code = (e.data1 & 0xFFFF0000) >> 16
            guard code == 2 || code == 3 else { return }
            MainActor.assumeIsolated { SystemMonitor.shared.brightnessKeyPressed() }
        }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .systemDefined, handler: handler) { keyMonitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .systemDefined, handler: { e in handler(e); return e }) { keyMonitors.append(m) }
        // There is no brightness notification on macOS; the keys trigger
        // their own reads, so this slow one only keeps the number fresh. It writes only when the value changes.
        let t = Timer(timeInterval: 2, repeats: true) { _ in Task { @MainActor in SystemMonitor.shared.brightnessTick(); LevelKeys.shared.sync() } }
        t.tolerance = 0.1
        RunLoop.main.add(t, forMode: .common)
        brightnessTimer = t
        LevelKeys.shared.sync()
    }

    private var settled: Bool { Date().timeIntervalSince(startedAt) > 3 }

    fileprivate func batteryChanged() {
        let model = SystemModel.shared
        let wasPlugged = model.plugged
        readBattery()
        if settled, wasPlugged != model.plugged {
            let plugged = model.plugged
            LivingLight.shared.powerChanged(plugged: plugged) {
                // Skip it if the charger has already moved again.
                guard P.hudBattery, model.plugged == plugged else { return }
                IslandModel.shared.showHUD(.battery, value: Double(model.batteryLevel) / 100, charging: plugged, seconds: 2.4)
            }
        }
    }

    private func readBattery() {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] else { return }
        let model = SystemModel.shared
        for ps in list {
            guard let desc = IOPSGetPowerSourceDescription(snapshot, ps)?.takeUnretainedValue() as? [String: Any] else { continue }
            let cap = desc[kIOPSCurrentCapacityKey as String] as? Int ?? 100
            let max = desc[kIOPSMaxCapacityKey as String] as? Int ?? 100
            let level = max > 0 ? Int(Double(cap) / Double(max) * 100) : 100
            let plugged = (desc[kIOPSPowerSourceStateKey as String] as? String) == "AC Power"
            let charging = desc[kIOPSIsChargingKey as String] as? Bool ?? false
            if !model.hasBattery { model.hasBattery = true }
            if model.batteryLevel != level { model.batteryLevel = level }
            if model.plugged != plugged { model.plugged = plugged }
            if model.charging != charging { model.charging = charging }
            break
        }
    }

    func refreshAudio() {
        let defaultDevice = Audio.defaultOutputDevice()
        let value = Audio.snapshot(defaultDevice)
        let model = SystemModel.shared
        let deviceChanged = model.deviceName != value.name
        if let defaultDevice, model.deviceID != defaultDevice { model.deviceID = defaultDevice }
        if deviceChanged || model.outputs.isEmpty {
            let outputs = Audio.outputDevices()
            if model.outputs != outputs { model.outputs = outputs }
        }
        let muteChanged = model.muted != value.muted
        if deviceChanged { model.deviceName = value.name }
        if model.volumeSupported != value.supported { model.volumeSupported = value.supported }
        if model.muted != value.muted { model.muted = value.muted }
        if model.muteSupported != value.muteSupported { model.muteSupported = value.muteSupported }
        if value.volume > 0.001 { lastAudibleVolume = value.volume }
        let effective = value.effectiveVolume
        if model.volume != effective { model.volume = effective }
        let changed = lastVolume >= 0 && (abs(effective - lastVolume) > 0.004 || muteChanged) && !deviceChanged
        if changed, settled, P.hudVolume, Date() > suppressVolumeHUDUntil {
            IslandModel.shared.showHUD(.volume, value: Double(effective))
        }
        lastVolume = effective
    }

    fileprivate func brightnessKeyPressed() {
        lastBrightnessKey = Date()
        // The level changes a moment after the key; read it a few times so the bar follows.
        for delay in [0.02, 0.08, 0.2, 0.4] { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { SystemMonitor.shared.brightnessTick() } }
    }

    func brightnessTick() {
        guard let b = MediaEngine.shared.brightness() else { return }
        guard abs(b - lastBrightness) > 0.0005 else { return }
        SystemModel.shared.brightness = b
        // Only show the HUD right after you press a brightness key — never for True
        // Tone or auto-brightness adjusting the screen on its own (macOS doesn't either).
        if lastBrightness >= 0, settled, P.hudBrightness, Date().timeIntervalSince(lastBrightnessKey) < 1.5 {
            IslandModel.shared.showHUD(.brightness, value: Double(b))
        }
        lastBrightness = b
    }

    // MARK: the keys, when Veylit has them

    /// Asked while the key waits, so it only looks at what's already known.
    func canChange(_ key: LevelKey) -> Bool {
        if key.isBrightness { return P.hudBrightness && MediaEngine.shared.onlyBuiltInDims && MediaEngine.shared.brightness() != nil }
        return P.hudVolume && SystemModel.shared.volumeSupported
    }

    func change(_ press: LevelPress) {
        if press.key.isBrightness { changeBrightness(press) } else { changeVolume(press) }
        IslandController.shared?.showLevel()
    }

    private func changeBrightness(_ press: LevelPress) {
        guard let now = MediaEngine.shared.brightness() else { return }
        let next = Levels.next(now, up: press.key == .brightnessUp, fine: press.fine)
        guard MediaEngine.shared.setBrightness(next) else { return }
        SystemModel.shared.brightness = next
        lastBrightness = next
        IslandModel.shared.showHUD(.brightness, value: Double(next))
    }

    private func changeVolume(_ press: LevelPress) {
        guard let device = Audio.defaultOutputDevice() else { return }
        if press.key == .mute {
            if !press.held { toggleMute() }
            IslandModel.shared.showHUD(.volume, value: Double(SystemModel.shared.volume))
        } else {
            let next = Levels.next(Audio.snapshot(device).volume, up: press.key == .volumeUp, fine: press.fine)
            setVolume(next)
            IslandModel.shared.showHUD(.volume, value: Double(next))
        }
    }

    func toggleMute() {
        guard let device = Audio.defaultOutputDevice() else { return }
        suppressVolumeHUDUntil = Date().addingTimeInterval(1)
        let s = Audio.snapshot(device)
        if s.muted || s.effectiveVolume < 0.001 {
            _ = Audio.setVolume(s.volume > 0.001 ? s.volume : lastAudibleVolume, on: device)
            _ = Audio.setMuted(false, on: device)
        } else if !Audio.setMuted(true, on: device) {
            _ = Audio.setVolume(0, on: device)
        }
        refreshAudio()
    }

    func setVolume(_ v: Float) {
        guard let device = Audio.defaultOutputDevice() else { return }
        suppressVolumeHUDUntil = Date().addingTimeInterval(1)
        let ok = Audio.setVolume(v, on: device)
        if ok && v > 0 { _ = Audio.setMuted(false, on: device) }
        SystemModel.shared.audioError = ok ? nil : "This output doesn't allow volume changes."
        refreshAudio()
    }
}

// MARK: - Calendar

private final class CalendarQueryStore: @unchecked Sendable { let store = EKEventStore() }

@MainActor
final class CalendarEngine {
    static let shared = CalendarEngine()
    private let store = EKEventStore()
    private let queryStore = CalendarQueryStore()
    private let queue = DispatchQueue(label: "veylit.calendar", qos: .utility)
    private let log = Logger(subsystem: "app.veylit.mac", category: "calendar")
    private var timer: Timer?
    private var observer: NSObjectProtocol?
    private var loading = false
    private var requesting = false
    private var requestSerial = 0
    /// Add Account only opens Internet Accounts. Keep the follow-up until Connect, deny, or a grant.
    private var awaitingAccountReturn = false
    private let accountHint = "Adding an account happens in System Settings. If yours is already listed with Calendars on, use Connect Calendar."
    private let permissionOff = "Calendar access is off. You can turn it on in System Settings."

    func start() {
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { _ in
            Task { @MainActor in CalendarEngine.shared.refresh() }
        }
        refresh()
        let t = Timer(timeInterval: 60, repeats: true) { _ in Task { @MainActor in CalendarEngine.shared.refresh() } }
        t.tolerance = 10
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func refresh() {
        let model = CalendarModel.shared
        guard P.showCalendar else {
            clear(); model.connected = false; model.denied = false; model.status = "Up Next is turned off."; return
        }
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess, .authorized:
            awaitingAccountReturn = false
            model.connected = true; model.denied = false; load()
        case .notDetermined:
            clear(); model.connected = false
            // A failed or unfinished request leaves TCC here. Keep the exit instead of offering Connect again.
            if requesting {
                model.denied = false
                model.status = "Waiting for permission…"
            } else if model.denied {
                if model.status == "Waiting for permission…" || model.status == "Calendar isn't connected yet." || model.status == accountHint {
                    model.status = permissionOff
                }
            } else if awaitingAccountReturn {
                model.denied = false
                model.status = accountHint
            } else {
                model.denied = false
                model.status = "Calendar isn't connected yet."
            }
        default:
            awaitingAccountReturn = false
            clear(); model.connected = false; model.denied = true; model.status = "Calendar access is off in System Settings."
        }
    }

    /// A Google, Outlook or other account added to the Mac shares its calendars with every app that may
    /// read them, so the sign-in stays between macOS and Google. Veylit never sees it.
    static func addAccount() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension") { NSWorkspace.shared.open(url) }
        shared.noteAccountSettingsOpened()
    }

    private func noteAccountSettingsOpened() {
        // Without calendar access Veylit cannot see whether an account is already added, so this is guidance only.
        guard !CalendarModel.shared.connected else { return }
        awaitingAccountReturn = true
        if !CalendarModel.shared.denied { CalendarModel.shared.status = accountHint }
    }

    func connect() {
        guard !requesting else { return }
        requesting = true
        awaitingAccountReturn = false
        requestSerial += 1
        let serial = requestSerial
        let before = EKEventStore.authorizationStatus(for: .event)
        log.info("Connect started, status \(String(describing: before), privacy: .public)")
        CalendarModel.shared.denied = false
        CalendarModel.shared.status = "Waiting for permission…"
        store.requestFullAccessToEvents { granted, error in
            Task { @MainActor in
                CalendarEngine.shared.finishConnect(serial: serial, granted: granted, error: error)
            }
        }
        // Long enough that a prompt the user is still answering is not treated as a failure.
        DispatchQueue.main.asyncAfter(deadline: .now() + 25) {
            Task { @MainActor in CalendarEngine.shared.connectTimedOut(serial: serial) }
        }
    }

    private func finishConnect(serial: Int, granted: Bool, error: Error?) {
        // A late answer still counts, unless a newer request has already started.
        guard serial == requestSerial else { return }
        requesting = false
        let after = EKEventStore.authorizationStatus(for: .event)
        if let error {
            log.error("Connect finished, granted \(granted, privacy: .public), error \(error.localizedDescription, privacy: .public), status \(String(describing: after), privacy: .public)")
        } else {
            log.info("Connect finished, granted \(granted, privacy: .public), status \(String(describing: after), privacy: .public)")
        }
        if granted || after == .fullAccess || after == .authorized {
            CalendarModel.shared.denied = false
            refresh()
            return
        }
        // Stay on the failure UI. refresh() would treat .notDetermined as a fresh Connect prompt.
        clear()
        CalendarModel.shared.connected = false
        CalendarModel.shared.denied = true
        if let error {
            CalendarModel.shared.status = "Couldn't ask for calendar access. \(error.localizedDescription)"
        } else {
            CalendarModel.shared.status = permissionOff
        }
    }

    private func connectTimedOut(serial: Int) {
        guard serial == requestSerial, requesting else { return }
        requesting = false
        let status = EKEventStore.authorizationStatus(for: .event)
        log.error("Connect timed out, status \(String(describing: status), privacy: .public)")
        if status == .fullAccess || status == .authorized {
            CalendarModel.shared.denied = false
            refresh()
            return
        }
        clear()
        CalendarModel.shared.connected = false
        CalendarModel.shared.denied = true
        CalendarModel.shared.status = "The calendar permission request didn't finish."
    }

    private func clear() {
        let m = CalendarModel.shared
        m.title = nil; m.start = nil; m.end = nil; m.id = nil; m.location = nil; m.joinURL = nil
    }

    private func load() {
        guard !loading else { return }
        loading = true
        let queryStore = self.queryStore
        queue.async {
            let store = queryStore.store
            let now = Date()
            let calendars = store.calendars(for: .event)
            let predicate = store.predicateForEvents(withStart: now.addingTimeInterval(-43200), end: now.addingTimeInterval(7 * 86400), calendars: calendars)
            let event = store.events(matching: predicate)
                .filter { !$0.isAllDay && $0.status != .canceled && $0.endDate > now }
                .sorted { $0.startDate < $1.startDate }.first
            let title = event?.title, start = event?.startDate, end = event?.endDate, id = event?.eventIdentifier
            let location = event?.location
            let join = event.flatMap { CalendarEngine.meetingURL(in: [$0.url?.absoluteString, $0.location, $0.notes]) }
            let color = event?.calendar.color
            let name = event?.calendar.title ?? ""
            let count = calendars.count
            Task { @MainActor in
                CalendarEngine.shared.loading = false
                let m = CalendarModel.shared
                if m.title != title { m.title = title }
                if m.start != start { m.start = start }
                if m.end != end { m.end = end }
                if m.id != id { m.id = id }
                if m.location != location { m.location = location }
                if m.joinURL != join { m.joinURL = join }
                if let color { m.color = Color(nsColor: color) }
                m.calendarName = name
                m.status = count == 0 ? "No calendars yet. Add an account in Calendar." : (title == nil ? "Nothing timed in the next seven days." : "Connected to \(count) calendars.")
            }
        }
    }

    /// Finds a video-call link (Zoom, Meet, Teams, Webex, FaceTime) in an event.
    nonisolated static func meetingURL(in fields: [String?]) -> URL? {
        let hosts = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com", "facetime.apple.com", "whereby.com", "around.co"]
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for field in fields.compactMap({ $0 }) {
            let range = NSRange(field.startIndex..., in: field)
            for match in detector.matches(in: field, range: range) {
                if let url = match.url, let host = url.host?.lowercased(), hosts.contains(where: { host.hasSuffix($0) }) { return url }
            }
        }
        return nil
    }
}
