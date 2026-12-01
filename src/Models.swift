// Veylit models. Each area of the app owns a small @Observable model, so a
// view re-renders only when a value it actually reads changes. (1.3 used one
// giant ObservableObject; every clock tick, brightness poll and hover check
// redrew the whole island — that was the constant CPU use.)

import AppKit
import SwiftUI
import Observation

// MARK: - Preferences

enum P {
    static let defaults = UserDefaults.standard
    static func bool(_ k: String, _ d: Bool) -> Bool { defaults.object(forKey: k) == nil ? d : defaults.bool(forKey: k) }
    static func double(_ k: String, _ d: Double) -> Double { defaults.object(forKey: k) == nil ? d : defaults.double(forKey: k) }
    static func set(_ v: Any?, _ k: String) { defaults.set(v, forKey: k) }
    static var hoverExpand: Bool { bool("hoverExpand", true) }
    static var hudVolume: Bool { bool("hudVolume", true) }
    static var hudBrightness: Bool { bool("hudBrightness", true) }
    static var hudBattery: Bool { bool("hudBattery", true) }
    static var gestures: Bool { bool("gestures", true) }
    static var showCalendar: Bool { bool("showCalendar", true) }
    static var trackPeek: Bool { bool("trackPeek", true) }
    static var idleClock: Bool { bool("idleClock", false) }
    static var launchAtLogin: Bool { bool("launchAtLogin", false) }
    static var lockCard: Bool { bool("lockCards", true) }
    static var lockTitles: Bool { bool("lockTitles", true) }
    static var haptics: Bool { bool("haptics", true) }
    static var alwaysVisible: Bool { bool("alwaysVisible", false) }
    static var preferredDisplay: String { defaults.string(forKey: "preferredDisplay") ?? "automatic" }
}

// MARK: - Island

enum IslandTab: String, CaseIterable, Identifiable {
    case media, focus, shelf, note, calendar, alerts
    var id: String { rawValue }
    var title: String {
        switch self {
        case .media: return "Now Playing"
        case .focus: return "Focus"
        case .shelf: return "Shelf"
        case .note: return "Note"
        case .calendar: return "Up Next"
        case .alerts: return "Alerts"
        }
    }
    var symbol: String {
        switch self {
        case .media: return "play.circle.fill"
        case .focus: return "timer"
        case .shelf: return "tray.full.fill"
        case .note: return "square.and.pencil"
        case .calendar: return "calendar"
        case .alerts: return "bell.fill"
        }
    }
}

enum IslandMode: Equatable { case compact, peek, expanded }
enum HUDKind: Equatable { case volume, brightness, battery }
enum PeekKind: Equatable { case track, shelf }
enum CompactKind: Equatable { case idle, privacy, alarm, hud, timer, media, task, shelf }

struct IslandGeometry: Equatable {
    var hasNotch = false
    var notchWidth: CGFloat = 0
    var barHeight: CGFloat = 24
    /// Width of the "body" between the flares: the hardware notch, or a
    /// virtual notch of the same proportions on Macs without one.
    var baseWidth: CGFloat { hasNotch ? notchWidth : 184 }
}

@MainActor @Observable
final class IslandModel {
    static let shared = IslandModel()

    var mode: IslandMode = .compact
    var pinned = false
    var tab: IslandTab = .media
    var hovering = false
    var geometry = IslandGeometry()
    var hud: HUDKind?
    var hudValue: Double = 0
    var hudCharging = false
    var peek: PeekKind?
    var dropTargeted = false
    var nudge: CGFloat = 0           // horizontal swipe feedback
    var tabForward = true

    @ObservationIgnored private var hudWork: DispatchWorkItem?
    @ObservationIgnored private var peekWork: DispatchWorkItem?

    static let flare: CGFloat = 7

    /// What the island is actually showing. Notices and track changes "peek"
    /// out of the compact island without the user asking.
    var displayMode: IslandMode {
        if mode == .expanded { return .expanded }
        if Activities.shared.privacy { return .compact }
        if peek != nil || LiveCenter.shared.visible != nil { return .peek }
        return .compact
    }

    var compactKind: CompactKind {
        let a = Activities.shared
        if a.privacy { return .privacy }
        if LiveCenter.shared.alarmRinging { return .alarm }
        if hud != nil { return .hud }
        if a.hasTimer { return .timer }
        if MediaModel.shared.active && MediaModel.shared.playing { return .media }
        if a.taskPinned && !a.task.isEmpty { return .task }
        if !a.files.isEmpty { return .shelf }
        return .idle
    }

    func wing(for kind: CompactKind) -> CGFloat {
        switch kind {
        case .idle, .privacy: return 0
        case .media, .shelf: return 38
        case .alarm: return 44
        case .hud: return 62
        case .timer: return 60
        case .task: return geometry.hasNotch ? 118 : 40
        }
    }

    var expandedContentHeight: CGFloat {
        if Activities.shared.privacy && [.note, .calendar, .alerts].contains(tab) { return 92 }
        switch tab {
        case .media: return MediaModel.shared.active ? 124 : 76
        case .focus: return Activities.shared.hasTimer ? 104 : 86
        case .shelf: return Activities.shared.files.isEmpty ? 96 : 128
        case .note: return 126
        case .calendar: return CalendarModel.shared.title == nil ? 76 : 112
        case .alerts: return LiveCenter.shared.notices.isEmpty ? 84 : 118
        }
    }

    var headerInBar: Bool { !geometry.hasNotch }

    var targetSize: CGSize {
        let g = geometry, f = Self.flare
        switch displayMode {
        case .compact:
            let w = g.baseWidth + wing(for: compactKind) * 2
            return CGSize(width: w + f * 2, height: g.barHeight)
        case .peek:
            return CGSize(width: max(g.baseWidth + 150, 360) + f * 2, height: g.barHeight + 54)
        case .expanded:
            let top = headerInBar ? max(g.barHeight, 34) : g.barHeight + 34
            return CGSize(width: 448 + f * 2, height: top + 4 + expandedContentHeight + 18)
        }
    }

    var cornerRadius: CGFloat {
        switch displayMode {
        case .compact: return min(12, geometry.barHeight / 2)
        case .peek: return 22
        case .expanded: return 30
        }
    }

    // MARK: transient states

    func showHUD(_ kind: HUDKind, value: Double, charging: Bool = false, seconds: Double = 1.6) {
        guard mode != .expanded, !Activities.shared.privacy else { return }
        let animate = hud != kind
        if animate { withAnimation(Motion.pick(Motion.morph)) { hud = kind } }
        hudValue = value; hudCharging = charging
        hudWork?.cancel()
        let work = DispatchWorkItem { [weak self] in withAnimation(Motion.pick(Motion.shrink)) { self?.hud = nil } }
        hudWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    func showPeek(_ kind: PeekKind, seconds: Double = 3.2) {
        guard mode != .expanded, !Activities.shared.privacy, !hovering else { return }
        withAnimation(Motion.pick(Motion.grow)) { peek = kind }
        peekWork?.cancel()
        let work = DispatchWorkItem { [weak self] in withAnimation(Motion.pick(Motion.shrink)) { self?.peek = nil } }
        peekWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    func clearPeek() { peekWork?.cancel(); peek = nil }

    func select(_ newTab: IslandTab) {
        guard newTab != tab else { return }
        let all = IslandTab.allCases
        tabForward = (all.firstIndex(of: newTab) ?? 0) > (all.firstIndex(of: tab) ?? 0)
        withAnimation(Motion.pick(Motion.morph)) { tab = newTab }
    }
}

// MARK: - Media

@MainActor @Observable
final class MediaModel {
    static let shared = MediaModel()

    var active = false
    var playing = false
    var title = ""
    var artist = ""
    var album = ""
    var bundleID = ""
    var appName = "Media"
    var appIcon: NSImage?
    var artwork: NSImage?
    var accent = Color.white
    var accentNS = NSColor.white
    var duration: Double = 0
    var elapsedBase: Double = 0
    var stamp = Date()
    var rate: Double = 0
    var canSkip = true
    var supportsSkip15 = false
    var error: String?
    var trackKey = ""

    func elapsed(at date: Date = Date()) -> Double {
        let delta = rate > 0 ? date.timeIntervalSince(stamp) * rate : 0
        let value = elapsedBase + delta
        return max(0, duration > 0 ? min(value, duration) : value)
    }

    func scrub(to seconds: Double) {
        elapsedBase = seconds; stamp = Date()
        MediaEngine.shared.seek(to: seconds)
    }

    func openApp() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    var displayTitle: String { title.isEmpty ? "Now Playing" : title }
    var displayArtist: String { artist.isEmpty ? appName : artist }
}

// MARK: - System

@MainActor @Observable
final class SystemModel {
    static let shared = SystemModel()
    var volume: Float = 0.5
    var muted = false
    var volumeSupported = true
    var muteSupported = false
    var deviceName = ""
    var audioError: String?
    var brightness: Float = 0.8
    var hasBattery = false
    var batteryLevel = 100
    var charging = false
    var plugged = false
    var clock = Date()

    var batterySymbol: String {
        if plugged && charging { return "battery.100percent.bolt" }
        switch batteryLevel {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }
}

// MARK: - Calendar

@MainActor @Observable
final class CalendarModel {
    static let shared = CalendarModel()
    var title: String?
    var start: Date?
    var end: Date?
    var id: String?
    var location: String?
    var joinURL: URL?
    var color = Color.accentColor
    var calendarName = ""
    var connected = false
    var denied = false
    var status = "Connect Calendar to see what's next."
}
