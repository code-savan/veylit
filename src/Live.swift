// Alerts: Veylit's own alarm, timely calendar/battery notices, notices from
// local Shortcuts, and optional mirroring of visible notification banners.

import AppKit
import SwiftUI
import UserNotifications
import ApplicationServices
import Observation

struct LiveNotice: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let detail: String
    let kind: String
    let date = Date()

    var symbol: String {
        switch kind {
        case "alarm": return "alarm.fill"
        case "focus": return "checkmark.circle.fill"
        case "calendar": return "calendar"
        case "battery": return "battery.25percent"
        case "notification": return "app.badge.fill"
        case "clipboard": return "doc.on.clipboard.fill"
        default: return "bell.fill"
        }
    }
    @MainActor var tint: Color {
        switch kind {
        case "alarm": return Ink.alarm
        case "focus": return Ink.focus
        case "battery": return .red
        case "calendar": return CalendarModel.shared.color
        default: return .white
        }
    }
}

@MainActor @Observable
final class LiveCenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = LiveCenter()

    var notices: [LiveNotice] = []
    var visible: LiveNotice?
    var alarmDate: Date? = {
        let value = UserDefaults.standard.double(forKey: "alarmDate")
        return value > 0 ? Date(timeIntervalSince1970: value) : nil
    }()
    var alarmRinging = false
    var permission = "Notifications are off until you turn them on."
    var bridgeStatus = "Mirrors visible banners only. Needs Accessibility permission."
    /// Ongoing activities: iPhone Live Activities macOS shows in the menu bar,
    /// and ones pushed by Shortcuts automations (veylit://activity).
    var activities: [LiveActivity] = []

    @ObservationIgnored private var visibleWork: DispatchWorkItem?
    @ObservationIgnored private var lastEventID: String?
    @ObservationIgnored private var lastBatteryLow = false
    @ObservationIgnored private var lastSound = Date.distantPast
    @ObservationIgnored private var bannerTimer: Timer?
    @ObservationIgnored private let bannerQueue = DispatchQueue(label: "veylit.banners", qos: .utility)
    @ObservationIgnored private var bannerBusy = false
    @ObservationIgnored private var bannerFingerprints: [String: Date] = [:]
    @ObservationIgnored private var lastExternalNotice = Date.distantPast
    @ObservationIgnored private var lastPermissionRefresh = Date.distantPast

    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == "app.veylit.mac" ? UNUserNotificationCenter.current() : nil
    }

    func start() {
        center?.delegate = self
        refreshPermission()
        LockCards.shared.start()
        let t = Timer(timeInterval: 1.5, repeats: true) { _ in Task { @MainActor in LiveCenter.shared.scanBanners() } }
        t.tolerance = 0.4
        RunLoop.main.add(t, forMode: .common)
        bannerTimer = t
        if let date = alarmDate, date > Date() { scheduleAlarmNotification(date) }
        IPhoneActivityBridge.shared.start()
    }

    // MARK: live activities

    func upsertActivity(_ activity: LiveActivity, announce: Bool = true) {
        if let i = activities.firstIndex(where: { $0.id == activity.id }) {
            if activities[i] != activity { activities[i] = activity }
        } else {
            withAnimation(Motion.pick(Motion.morph)) { activities.insert(activity, at: 0) }
            if announce { IslandModel.shared.showPeek(.activity, seconds: 3.6) }
        }
    }

    func endActivity(_ id: String) {
        guard activities.contains(where: { $0.id == id }) else { return }
        withAnimation(Motion.pick(Motion.morph)) { activities.removeAll { $0.id == id } }
    }

    /// veylit://activity?id=…&app=…&title=…&detail=…&progress=0.4&symbol=car.fill (and &end=1 to finish)
    func receiveActivity(_ url: URL) {
        guard P.bool("allowLocalAlerts", false),
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return }
        func q(_ n: String) -> String? { items.first { $0.name == n }?.value }
        let id = q("id") ?? q("app") ?? "shortcut"
        if q("end") == "1" { endActivity(id); return }
        guard let title = q("title"), !title.isEmpty else { return }
        upsertActivity(LiveActivity(id: id, app: q("app") ?? "Shortcuts", symbol: q("symbol") ?? "bolt.fill", title: String(title.prefix(80)),
                                    detail: String((q("detail") ?? "").prefix(60)), progress: q("progress").flatMap(Double.init).map { max(0, min(1, $0)) },
                                    source: .shortcut))
    }

    /// Drops Shortcuts activities nobody has updated for two hours.
    private func expireActivities() {
        let stale = activities.filter { $0.source == .shortcut && Date().timeIntervalSince($0.updated) > 7200 }
        for a in stale { endActivity(a.id) }
    }

    func refreshPermission() {
        center?.getNotificationSettings { settings in
            let text = settings.authorizationStatus == .authorized ? "Notifications are on. Lock-screen delivery follows System Settings." : "Notifications are off. Turn them on here or in System Settings."
            Task { @MainActor in if LiveCenter.shared.permission != text { LiveCenter.shared.permission = text } }
        }
    }

    func enableNotifications() {
        center?.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            Task { @MainActor in
                P.set(granted, "liveNotifications"); LiveCenter.shared.refreshPermission()
                if granted, let date = LiveCenter.shared.alarmDate { LiveCenter.shared.scheduleAlarmNotification(date) }
            }
        }
    }

    func post(title: String, detail: String, kind: String, notify: Bool = true) {
        let item = LiveNotice(title: String(title.prefix(100)), detail: String(detail.prefix(240)), kind: kind)
        notices.insert(item, at: 0)
        if notices.count > 12 { notices.removeLast(notices.count - 12) }
        if !Activities.shared.privacy && IslandModel.shared.mode != .expanded {
            withAnimation(Motion.pick(Motion.grow)) { visible = item }
            visibleWork?.cancel()
            let work = DispatchWorkItem { withAnimation(Motion.pick(Motion.shrink)) { LiveCenter.shared.visible = nil } }
            visibleWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + (kind == "alarm" ? 12 : 5), execute: work)
        }
        if notify && P.bool("liveNotifications", false) && !Activities.shared.privacy {
            let content = UNMutableNotificationContent(); content.title = "Veylit"; content.body = title
            center?.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }

    func dismissVisible() { visibleWork?.cancel(); withAnimation(Motion.pick(Motion.shrink)) { visible = nil } }

    static func nextAlarm(time: Date, now: Date = Date()) -> Date {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
        return Calendar.current.nextDate(after: now, matching: parts, matchingPolicy: .nextTime) ?? now.addingTimeInterval(86400)
    }

    func setAlarm(_ date: Date) {
        alarmDate = date; alarmRinging = false
        P.set(date.timeIntervalSince1970, "alarmDate")
        scheduleAlarmNotification(date)
    }

    private func scheduleAlarmNotification(_ date: Date) {
        center?.removePendingNotificationRequests(withIdentifiers: ["veylit.alarm"])
        guard P.bool("liveNotifications", false), date > Date() else { return }
        let content = UNMutableNotificationContent(); content.title = "Veylit alarm"; content.body = "Time's up."; content.sound = .default
        center?.add(UNNotificationRequest(identifier: "veylit.alarm", content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)))
    }

    func stopAlarm() {
        alarmDate = nil; alarmRinging = false; P.set(nil, "alarmDate")
        center?.removePendingNotificationRequests(withIdentifiers: ["veylit.alarm"])
        center?.removeDeliveredNotifications(withIdentifiers: ["veylit.alarm"])
        if visible?.kind == "alarm" { visible = nil }
    }

    func snooze() { stopAlarm(); setAlarm(Date().addingTimeInterval(300)) }

    /// Called once a second by the app clock.
    func tick() {
        let now = Date()
        if let date = alarmDate, date <= now {
            alarmDate = nil; P.set(nil, "alarmDate"); alarmRinging = true; lastSound = now
            post(title: "Alarm", detail: "Snooze for five minutes or stop it.", kind: "alarm", notify: false)
            if !Activities.shared.privacy { NSSound(named: "Glass")?.play() }
        }
        if alarmRinging && now.timeIntervalSince(lastSound) >= 10 && now.timeIntervalSince(notices.first(where: { $0.kind == "alarm" })?.date ?? now) < 120 {
            lastSound = now
            if !Activities.shared.privacy { NSSound(named: "Glass")?.play() }
        }
        let cal = CalendarModel.shared
        if let date = cal.start, let id = cal.id, date.timeIntervalSince(now) <= 300, (cal.end ?? date) > now, lastEventID != id {
            lastEventID = id
            post(title: cal.title ?? "Calendar event", detail: date > now ? "Starts in \(max(1, Int(ceil(date.timeIntervalSince(now) / 60)))) min" : "Happening now", kind: "calendar")
        }
        let sys = SystemModel.shared
        let low = sys.hasBattery && sys.batteryLevel <= 20 && !sys.plugged
        if low && !lastBatteryLow { post(title: "Battery at \(sys.batteryLevel)%", detail: "Connect power when it suits you.", kind: "battery") }
        lastBatteryLow = low
        if now.timeIntervalSince(lastPermissionRefresh) > 60 { lastPermissionRefresh = now; refreshPermission(); expireActivities() }
    }

    func receive(_ url: URL) {
        guard P.bool("allowLocalAlerts", false), Date().timeIntervalSince(lastExternalNotice) >= 2,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let title = components.queryItems?.first(where: { $0.name == "title" })?.value, !title.isEmpty else { return }
        lastExternalNotice = Date()
        post(title: title, detail: components.queryItems?.first(where: { $0.name == "body" })?.value ?? "From a Shortcut", kind: "automation", notify: false)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        Task { @MainActor in IslandController.shared?.open(.today); completionHandler() }
    }

    func requestBannerAccess() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }

    private func scanBanners() {
        guard P.bool("mirrorBanners", false), !Activities.shared.privacy, !LockCards.isLocked, !bannerBusy else { return }
        guard AXIsProcessTrusted() else {
            let s = "Accessibility permission is needed. Use Grant Access below."
            if bridgeStatus != s { bridgeStatus = s }
            return
        }
        let status = "Listening for visible banners. Hidden previews and app databases are never read."
        if bridgeStatus != status { bridgeStatus = status }
        guard let process = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first else { return }
        bannerBusy = true
        let pid = process.processIdentifier
        bannerQueue.async {
            let application = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(application, 0.15)
            func value(_ e: AXUIElement, _ key: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, key as CFString, &v) == .success ? v : nil }
            let windows = value(application, kAXWindowsAttribute) as? [AXUIElement] ?? []
            var items: [[String]] = []
            for window in windows.prefix(4) {
                var size = CGSize.zero
                if let raw = value(window, kAXSizeAttribute), CFGetTypeID(raw) == AXValueGetTypeID() { AXValueGetValue(raw as! AXValue, .cgSize, &size) }
                guard size.width > 0, size.width < 600, size.height > 0, size.height < 300 else { continue }
                var strings: [String] = []; var visited = 0
                func walk(_ e: AXUIElement, _ depth: Int) {
                    guard depth < 9, visited < 80 else { return }; visited += 1
                    if (value(e, kAXRoleAttribute) as? String) == kAXStaticTextRole, let s = value(e, kAXValueAttribute) as? String, !s.isEmpty, !strings.contains(s) { strings.append(String(s.prefix(240))) }
                    for child in (value(e, kAXChildrenAttribute) as? [AXUIElement] ?? []).prefix(20) { walk(child, depth + 1) }
                }
                walk(window, 0)
                if !strings.isEmpty { items.append(strings) }
            }
            let found = items
            Task { @MainActor in
                let live = LiveCenter.shared
                live.bannerBusy = false
                guard P.bool("mirrorBanners", false), !Activities.shared.privacy, !LockCards.isLocked else { return }
                live.bannerFingerprints = live.bannerFingerprints.filter { Date().timeIntervalSince($0.value) < 120 }
                for strings in found where !strings.contains(where: { $0.localizedCaseInsensitiveContains("Veylit") }) {
                    let fingerprint = strings.joined(separator: "|")
                    guard live.bannerFingerprints[fingerprint] == nil else { continue }
                    live.bannerFingerprints[fingerprint] = Date()
                    live.post(title: strings.first ?? "Notification", detail: strings.dropFirst().joined(separator: " · "), kind: "notification", notify: false)
                }
            }
        }
    }
}
