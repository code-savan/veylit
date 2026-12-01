// Automatic privacy mode. When the screen is being shared or recorded, the
// display is mirrored to a projector, or (optionally) the camera is on,
// Veylit hides titles, notes and alerts by itself — and brings them back when
// it's over. Turning privacy on by hand always wins.

import AppKit
import CoreMediaIO
import SwiftUI
import Observation

@MainActor @Observable
final class PrivacyGuard {
    static let shared = PrivacyGuard()

    /// Why privacy turned on automatically, or nil.
    var reason: String?

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var watcherPresent: (@convention(c) () -> Bool)?
    @ObservationIgnored private var autoEnabled = false
    /// Kept up to date from launch/quit notifications, so the 2 s check never lists every app.
    @ObservationIgnored private var helperRunning = false

    // Helper apps that only run while a meeting app is sharing the screen.
    fileprivate static let shareHelpers: Set<String> = ["us.zoom.CptHost", "us.zoom.caphost", "com.cisco.webexmeetingsapp.sharing", "com.microsoft.teams2.sharing"]

    func start() {
        if let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_LAZY),
           let sym = dlsym(h, "SLSIsScreenWatcherPresent") {
            watcherPresent = unsafeBitCast(sym, to: (@convention(c) () -> Bool).self)
        }
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(ws.addObserver(forName: name, object: nil, queue: .main) { note in
                let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                MainActor.assumeIsolated {
                    guard let id, PrivacyGuard.shareHelpers.contains(id) else { return }
                    PrivacyGuard.shared.refreshHelpers()
                    PrivacyGuard.shared.evaluate()
                }
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { PrivacyGuard.shared.evaluate() }
        })
        // Screen watchers and the camera have no change notification we can rely
        // on everywhere, so check every two seconds. Each check costs microseconds.
        let t = Timer(timeInterval: 2, repeats: true) { _ in MainActor.assumeIsolated { PrivacyGuard.shared.evaluate() } }
        t.tolerance = 0.5
        RunLoop.main.add(t, forMode: .common)
        timer = t
        refreshHelpers()
        evaluate()
    }

    private func refreshHelpers() {
        helperRunning = NSWorkspace.shared.runningApplications.contains { Self.shareHelpers.contains($0.bundleIdentifier ?? "") }
    }

    func evaluate() {
        let detected = detect()
        let a = Activities.shared
        if let detected {
            if !a.privacy {
                autoEnabled = true
                withAnimation(Motion.pick(Motion.smooth)) { a.privacy = true }
                reason = detected
                IslandController.shared?.collapse()
                IslandModel.shared.showPeek(.privacy, seconds: 2.6)
            } else if autoEnabled, reason != detected {
                reason = detected
            }
        } else if autoEnabled {
            autoEnabled = false
            reason = nil
            withAnimation(Motion.pick(Motion.smooth)) { a.privacy = false }
        }
    }

    /// Call when the person toggles privacy themselves, so we don't undo it.
    func manualToggle() { autoEnabled = false; reason = nil }

    private func detect() -> String? {
        if P.autoPrivacyShare {
            if watcherPresent?() == true { return "Screen sharing" }
            if helperRunning { return "Screen sharing" }
        }
        if P.autoPrivacyMirror, Self.isMirroring() { return "Presenting" }
        if P.autoPrivacyCamera, Self.cameraInUse() { return "Camera on" }
        return nil
    }

    static func isMirroring() -> Bool {
        var count: UInt32 = 0
        CGGetOnlineDisplayList(0, nil, &count)
        guard count > 1 else { return false }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetOnlineDisplayList(count, &ids, &count)
        return ids.contains { CGDisplayIsInMirrorSet($0) != 0 }
    }

    static func cameraInUse() -> Bool {
        var addr = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
                                             mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                             mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, &size) == 0, size > 0 else { return false }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &addr, 0, nil, size, &used, &ids) == 0 else { return false }
        for id in ids {
            var a = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                                              mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
                                              mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard))
            var running: UInt32 = 0
            var u: UInt32 = 0
            if CMIOObjectGetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &u, &running) == 0, running != 0 { return true }
        }
        return false
    }
}
