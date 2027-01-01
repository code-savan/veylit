// iPhone Live Activities on the Mac.
//
// macOS 26 shows your iPhone's Live Activities (a ride arriving, a delivery,
// a score) in the Mac menu bar when iPhone Mirroring is set up. There is no
// public API to read them, so this bridge reads what the system already shows
// through the Accessibility tree of the menu bar — the same text VoiceOver
// reads — and mirrors it into the island. It's best effort: it needs
// Accessibility permission, only sees what macOS displays, and a macOS update
// may change it. Nothing is stored.

import AppKit
import ApplicationServices
import SwiftUI

struct LiveActivity: Identifiable, Equatable {
    enum Source: Equatable { case iphone, shortcut }
    let id: String
    var app: String
    var symbol: String
    var title: String
    var detail: String
    var progress: Double?
    var source: Source
    var updated = Date()

    static func == (a: LiveActivity, b: LiveActivity) -> Bool {
        a.id == b.id && a.app == b.app && a.title == b.title && a.detail == b.detail && a.progress == b.progress && a.symbol == b.symbol
    }

    /// The value worth a glance, when there is one ("4 min", "62%", "2–1").
    var value: String? {
        if let progress, detail.isEmpty { return "\(Int(progress * 100))%" }
        let d = detail.isEmpty ? title : detail
        if let range = d.range(of: #"\d+\s?(min|mins|m|h|hr|sec|s)\b"#, options: .regularExpression) { return String(d[range]) }
        if let range = d.range(of: #"\d{1,3}\s?[–-]\s?\d{1,3}"#, options: .regularExpression) { return String(d[range]) }
        if let range = d.range(of: #"\d{1,3}\s?%"#, options: .regularExpression) { return String(d[range]) }
        return nil
    }

    /// What the compact island shows: the value, or else the words, which the view shortens if they don't fit.
    var shortValue: String { value ?? (detail.isEmpty ? title : detail) }
}

@MainActor
final class IPhoneActivityBridge {
    static let shared = IPhoneActivityBridge()
    private var timer: Timer?
    private let queue = DispatchQueue(label: "veylit.iphone-activities", qos: .utility)
    private var busy = false

    // Processes that draw iPhone Live Activities / Continuity items in the menu bar.
    private static let hosts = ["com.apple.controlcenter", "com.apple.systemuiserver", "com.apple.ScreenContinuity", "com.apple.liveactivitiesui", "com.apple.LiveActivitiesUI"]

    func start() {
        let t = Timer(timeInterval: 4, repeats: true) { _ in MainActor.assumeIsolated { IPhoneActivityBridge.shared.scan() } }
        t.tolerance = 1
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    var available: Bool { AXIsProcessTrusted() }

    private func scan() {
        guard P.iphoneActivities, !busy, AXIsProcessTrusted(), !LockCards.isLocked else { return }
        let pids = NSWorkspace.shared.runningApplications.filter { app in
            guard let id = app.bundleIdentifier else { return false }
            return Self.hosts.contains(where: { $0.caseInsensitiveCompare(id) == .orderedSame }) || id.localizedCaseInsensitiveContains("liveactivit")
        }.map(\.processIdentifier)
        guard !pids.isEmpty else { return }
        busy = true
        queue.async {
            var found: [LiveActivity] = []
            for pid in pids {
                let app = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(app, 0.2)
                guard let bar = Self.value(app, kAXExtrasMenuBarAttribute) else { continue }
                // swiftlint:disable:next force_cast
                let items = Self.value(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] ?? []
                for item in items.prefix(40) {
                    let identifier = (Self.value(item, kAXIdentifierAttribute) as? String) ?? ""
                    let description = (Self.value(item, kAXDescriptionAttribute) as? String) ?? ""
                    let title = (Self.value(item, kAXTitleAttribute) as? String) ?? ""
                    let help = (Self.value(item, kAXHelpAttribute) as? String) ?? ""
                    let all = [identifier, description, title, help].joined(separator: " ")
                    // Only items macOS marks as Live Activities / iPhone activities.
                    guard all.localizedCaseInsensitiveContains("live activit") || all.localizedCaseInsensitiveContains("liveactivit")
                            || identifier.localizedCaseInsensitiveContains("activity") && all.localizedCaseInsensitiveContains("iphone") else { continue }
                    if let activity = Self.activity(identifier: identifier, title: title, description: description) { found.append(activity) }
                }
            }
            let result = found
            Task { @MainActor in
                IPhoneActivityBridge.shared.busy = false
                let live = LiveCenter.shared
                for a in result { live.upsertActivity(a) }
                for old in live.activities where old.source == .iphone && !result.contains(where: { $0.id == old.id }) { live.endActivity(old.id) }
            }
        }
    }

    /// Reads an activity from the text macOS gives its menu bar item.
    nonisolated static func activity(identifier: String, title: String, description: String) -> LiveActivity? {
        let text = [title, description].map(visible).filter { !$0.isEmpty && !$0.localizedCaseInsensitiveContains("live activit") }
        guard let headline = text.first else { return nil }
        let parts = headline.components(separatedBy: CharacterSet(charactersIn: ",·—"))
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let appName = parts.count > 1 ? parts[0] : "iPhone"
        let main = parts.count > 1 ? parts[1] : headline
        let detail = parts.count > 2 ? parts[2...].joined(separator: " · ") : (text.count > 1 && text[1] != headline ? text[1] : "")
        return LiveActivity(id: "iphone:" + (identifier.isEmpty ? appName : identifier), app: appName,
                            symbol: symbol(for: appName + " " + main), title: main, detail: detail, progress: nil, source: .iphone)
    }

    /// Some apps, like WhatsApp, start their name with an invisible text direction mark.
    nonisolated private static func visible(_ text: String) -> String {
        let marks = CharacterSet(charactersIn: "\u{200E}\u{200F}").union(CharacterSet(charactersIn: "\u{202A}"..."\u{202E}")).union(CharacterSet(charactersIn: "\u{2066}"..."\u{2069}"))
        return String(String.UnicodeScalarView(text.unicodeScalars.filter { !marks.contains($0) })).trimmingCharacters(in: .whitespaces)
    }

    nonisolated private static func value(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, key as CFString, &v) == .success ? v : nil
    }

    nonisolated static func symbol(for text: String) -> String {
        let t = text.lowercased()
        if ["uber", "lyft", "bolt", "ride", "driver", "taxi"].contains(where: t.contains) { return "car.fill" }
        if ["food", "eats", "deliver", "doordash", "glovo", "chowdeck", "order"].contains(where: t.contains) { return "bag.fill" }
        if ["flight", "airline", "gate", "board"].contains(where: t.contains) { return "airplane" }
        if ["score", "match", "vs", "goal", "league"].contains(where: t.contains) { return "sportscourt.fill" }
        if ["timer", "alarm"].contains(where: t.contains) { return "timer" }
        if ["workout", "run", "walk"].contains(where: t.contains) { return "figure.run" }
        if ["music", "playing"].contains(where: t.contains) { return "music.note" }
        return "iphone"
    }

    func openIPhoneMirroring() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ScreenContinuity") {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}
