// Veylit models. Each area of the app owns a small @Observable model, so a
// view re-renders only when a value it actually reads changes.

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
    static var idleMeeting: Bool { bool("idleMeeting", true) }
    static var trackPeek: Bool { bool("trackPeek", true) }
    static var idleClock: Bool { bool("idleClock", false) }
    static var launchAtLogin: Bool { bool("launchAtLogin", false) }
    static var lockCard: Bool { bool("lockCards", true) }
    static var lockTitles: Bool { bool("lockTitles", true) }
    static var haptics: Bool { bool("haptics", true) }
    static var alwaysVisible: Bool { bool("alwaysVisible", false) }
    static var preferredDisplay: String { defaults.string(forKey: "preferredDisplay") ?? "automatic" }
    static var style: IslandStyle { IslandStyle(rawValue: defaults.string(forKey: "islandStyle") ?? "") ?? .notch }
    static var compactIsland: Bool { bool("compactIsland", false) }
    static var bluetooth: Bool { bool("bluetoothCards", true) }
    static var clipboard: Bool { bool("clipboardHistory", true) }
    static var autoPrivacyShare: Bool { bool("autoPrivacyShare", true) }
    static var autoPrivacyCamera: Bool { bool("autoPrivacyCamera", false) }
    static var autoPrivacyMirror: Bool { bool("autoPrivacyMirror", true) }
    static var iphoneActivities: Bool { bool("iphoneActivities", true) }
}

// MARK: - Island

/// How the island is drawn.
enum IslandStyle: String, CaseIterable, Identifiable {
    /// Pure black, flush with the top and flared like the hardware notch.
    case notch
    /// Black at rest; opens into a Liquid Glass card.
    case glass
    /// A floating capsule just below the top edge, glass throughout.
    case floating
    var id: String { rawValue }
    var title: String {
        switch self {
        case .notch: return "Notch"
        case .glass: return "Liquid Glass"
        case .floating: return "Floating"
        }
    }
    var detail: String {
        switch self {
        case .notch: return "Black and flush, like the camera housing."
        case .glass: return "Black at rest, glass when open."
        case .floating: return "A glass capsule that hovers below the edge."
        }
    }
}

enum IslandTab: String, CaseIterable, Identifiable {
    case media, today, focus, spaces, shelf, clips, drop, recent, devices, help
    var id: String { rawValue }
    /// Tabs shown in the tab bar. Devices opens from the battery button, help from the ?.
    static var bar: [IslandTab] {
        allCases.filter {
            switch $0 {
            case .spaces: return P.spaces
            case .clips: return P.clipsTab
            case .drop: return P.drop
            case .recent: return P.undo
            case .devices, .help: return false
            default: return true
            }
        }
    }
    var title: String {
        switch self {
        case .media: return "Now Playing"
        case .today: return "Today"
        case .focus: return "Focus"
        case .spaces: return "Desktops"
        case .shelf: return "Shelf"
        case .clips: return "Clipboard"
        case .drop: return "Drop"
        case .recent: return "Undo"
        case .devices: return "Devices"
        case .help: return "Shortcuts"
        }
    }
    var symbol: String {
        switch self {
        case .media: return "play.fill"
        case .today: return "calendar"
        case .focus: return "timer"
        case .spaces: return "square.grid.2x2.fill"
        case .shelf: return "tray.full.fill"
        case .clips: return "doc.on.doc"
        case .drop: return "paperplane.fill"
        case .recent: return "arrow.uturn.backward"
        case .devices: return "headphones"
        case .help: return "questionmark"
        }
    }
}

enum IslandMode: Equatable { case compact, peek, expanded }
enum HUDKind: Equatable { case volume, brightness, battery }
enum PeekKind: Equatable { case track, shelf, device, privacy, activity, drop }
enum CompactKind: Equatable { case idle, privacy, alarm, hud, drop, activity, timer, media, meeting, task, shelf }
enum DragZone: Equatable { case shelf, drop }

struct IslandGeometry: Equatable {
    var hasNotch = false
    var notchWidth: CGFloat = 0
    var barHeight: CGFloat = 24
    /// Width of the "body" between the flares: the hardware notch, or a
    /// virtual notch of the same proportions on Macs without one.
    var baseWidth: CGFloat { hasNotch ? notchWidth : 180 }
}

/// Spacing scale (points). Everything in the island sits on this grid.
enum Space {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 20
    static let cardTop: CGFloat = 10    // gap between the tab bar and the card
}

@MainActor @Observable
final class IslandModel {
    static let shared = IslandModel()

    var mode: IslandMode = .compact
    var pinned = false
    var tab: IslandTab = .media
    var hovering = false
    var geometry = IslandGeometry()
    var style: IslandStyle = P.style
    /// The smaller size, for people who find the open island a lot.
    var compact = P.compactIsland
    var hideBrowserPlayback = P.bool("hideBrowserPlayback", false) {
        didSet {
            P.set(hideBrowserPlayback, "hideBrowserPlayback")
            if peek == .track && !showsTrackInIsland { clearPeek() }
        }
    }
    // Independent width control for the resting island, not the expanded card.
    var restingWidthScale = P.double("restingWidthScale", 1.0)
    var restingScale: CGFloat { CGFloat(max(0, min(1, restingWidthScale))) }
    var restingBaseWidth: CGFloat {
        geometry.hasNotch ? geometry.baseWidth : max(PetStage.shared.kind == nil ? 36 : 96, 36 + 144 * restingScale)   // a pet needs room to turn
    }
    func restingWing(for kind: CompactKind) -> CGFloat {
        let natural = wing(for: kind)
        return natural == 0 ? 0 : min(natural, max(28, natural * restingScale))
    }
    var restingPadding: CGFloat { 4 + 6 * restingScale }
    /// Space either side of what's in the open island.
    var cardInset: CGFloat { compact ? 14 : 20 }
    /// The Desktops and Clipboard tabs each make the tab bar one icon longer.
    private var expandedWidth: CGFloat { (compact ? 432 : 500) + (P.spaces ? 28 : 0) + (P.clipsTab ? 28 : 0) }
    var hud: HUDKind?
    var hudValue: Double = 0
    var hudCharging = false
    var peek: PeekKind?
    var dropTargeted = false
    var dragZone: DragZone = .drop
    var nudge: CGFloat = 0           // horizontal swipe feedback
    var tabForward = true
    @ObservationIgnored var userChoseTab = false
    /// Now Playing or Clipboard, whichever happened last. It comes first in the tab bar, and the other one second.
    private(set) var lead: IslandTab = .media
    @ObservationIgnored private var copiedAt = Date.distantPast

    @ObservationIgnored private var hudWork: DispatchWorkItem?
    @ObservationIgnored private var peekWork: DispatchWorkItem?

    var flare: CGFloat { style == .floating ? 0 : 7 }

    private var showsTrackInIsland: Bool { !hideBrowserPlayback || !MediaModel.shared.isBrowser }

    /// What the island is actually showing. Notices, devices and new songs
    /// "peek" out of the compact island without being asked.
    var displayMode: IslandMode {
        if mode == .expanded { return .expanded }
        if peek == .privacy { return .peek }
        if Activities.shared.privacy { return .compact }
        if let peek, peek != .track || showsTrackInIsland { return .peek }
        if LiveCenter.shared.visible != nil { return .peek }
        return .compact
    }

    var compactKind: CompactKind {
        let a = Activities.shared
        if a.privacy { return .privacy }
        if LiveCenter.shared.alarmRinging { return .alarm }
        if hud != nil { return .hud }
        if DropModel.shared.activeTransfer != nil || DropModel.shared.link != nil { return .drop }
        if LiveCenter.shared.activities.first != nil { return .activity }
        if a.hasTimer { return .timer }
        if showsTrackInIsland && MediaModel.shared.active && MediaModel.shared.playing { return .media }
        if P.idleMeeting && CalendarModel.shared.minutesAway != nil { return .meeting }
        if a.taskPinned && !a.task.isEmpty { return .task }
        if !a.files.isEmpty { return .shelf }
        return .idle
    }

    func wing(for kind: CompactKind) -> CGFloat {
        switch kind {
        case .idle: return PetStage.shared.needsWings ? PetStage.wing : 0
        case .privacy: return geometry.hasNotch ? 30 : 0
        case .media, .shelf: return 36
        case .meeting: return 52
        case .alarm: return 42
        case .hud: return 60
        case .timer, .drop: return 58
        case .activity: return 64
        case .task: return geometry.hasNotch ? 118 : 36
        }
    }

    var expandedContentHeight: CGFloat {
        if dropTargeted && P.drop { return 104 }
        if Activities.shared.privacy && [.today, .recent, .spaces, .clips].contains(tab) { return 92 }
        switch tab {
        case .media: return MediaModel.shared.active ? (compact ? 116 : 138) + (SecondPlayer.shared.shown == nil ? 0 : (compact ? 43 : 48)) : 72
        case .today: return TodayLayout.height
        case .focus: return Activities.shared.hasTimer ? 104 : 88
        case .spaces: return SpacesModel.shared.cardHeight
        case .shelf: return Activities.shared.files.isEmpty ? 100 : 128
        case .drop: return DropModel.shared.cardHeight
        case .recent: return RecentCard.height
        case .clips: return ClipsCard.height
        case .devices: return DevicesModel.shared.cardHeight
        case .help: return Help.height
        }
    }

    /// Distance from the top of the screen to the top of the island.
    var topInset: CGFloat {
        guard style == .floating else { return 0 }
        return displayMode == .compact ? 3 : geometry.barHeight + 6
    }

    var headerInBar: Bool { !geometry.hasNotch && style != .floating }

    /// From the top of the open island to the bottom of its header.
    var expandedTop: CGFloat { style == .floating ? 44 : (headerInBar ? max(geometry.barHeight, 36) : geometry.barHeight + 36) }

    /// How tall the closed island is when no pet is walking under it.
    var restHeight: CGFloat { style == .floating ? geometry.barHeight - 6 : geometry.barHeight }

    /// The part that answers the pointer. A walking pet never gets in the way of what's below it.
    var touchSize: CGSize {
        let size = targetSize
        return displayMode == .compact ? CGSize(width: size.width, height: restHeight) : size
    }

    var targetSize: CGSize {
        let g = geometry, f = flare
        switch displayMode {
        case .compact:
            let w = restingBaseWidth + restingWing(for: compactKind) * 2
            return CGSize(width: w + f * 2, height: restHeight + PetStage.shared.floor)
        case .peek:
            let top = style == .floating ? 0 : g.barHeight
            return CGSize(width: (compact ? max(g.baseWidth + 120, 320) : max(g.baseWidth + 160, 372)) + f * 2, height: top + 60)
        case .expanded:
            let top = expandedTop
            return CGSize(width: expandedWidth + f * 2, height: top + Space.cardTop + expandedContentHeight + (Tips.shared.current == nil ? 0 : Tips.height) + Space.l + 2)
        }
    }

    var cornerRadius: CGFloat {
        switch displayMode {
        case .compact: return style == .floating ? (geometry.barHeight - 6) / 2 : min(12, geometry.barHeight / 2)
        case .peek: return style == .floating ? 26 : 24
        case .expanded: return 32
        }
    }

    /// The tab that best matches what's happening right now.
    var relevantTab: IslandTab {
        if LiveCenter.shared.alarmRinging || !LiveCenter.shared.activities.isEmpty { return .today }
        if let start = CalendarModel.shared.start, start.timeIntervalSinceNow < 600, (CalendarModel.shared.end ?? start) > Date() { return .today }
        if freshLead() == .clips, Date().timeIntervalSince(copiedAt) < Self.copyLeads { return .clips }
        if Activities.shared.hasTimer && !MediaModel.shared.playing { return .focus }
        if MediaModel.shared.playing { return .media }
        if Activities.shared.hasTimer { return .focus }
        return tab == .devices || tab == .help ? .media : tab
    }

    // MARK: the first tab

    /// How long a copy stays ahead of something that's playing.
    static let copyLeads = 120.0

    /// The tabs in the order they show.
    var bar: [IslandTab] {
        let all = IslandTab.bar, front: [IslandTab] = lead == .clips ? [.clips, .media] : [.media, .clips]
        return front.filter(all.contains) + all.filter { !front.contains($0) }
    }

    func freshLead(now: Date = Date()) -> IslandTab {
        let media = MediaModel.shared
        guard P.clipsTab, !Activities.shared.privacy, copiedAt > media.startedAt else { return .media }
        let playing = media.playing || SecondPlayer.shared.shown?.playing == true
        return playing && now.timeIntervalSince(copiedAt) >= Self.copyLeads ? .media : .clips
    }

    func copied(at date: Date = Date()) { copiedAt = date; reorder() }

    /// Tabs never move under the pointer. They wait for the next time the island opens.
    func reorder(now: Date = Date()) {
        let next = freshLead(now: now)
        guard next != lead, !(mode == .expanded && hovering) else { return }
        withAnimation(Motion.pick(Motion.morph)) { lead = next }
    }

    // MARK: transient states

    func showHUD(_ kind: HUDKind, value: Double, charging: Bool = false, seconds: Double = 1.6) {
        guard mode != .expanded, !Activities.shared.privacy else { return }
        let animate = hud != kind
        if animate { withAnimation(Motion.pick(Motion.morph)) { hud = kind } }
        hudValue = value; hudCharging = charging
        hudWork?.cancel()
        let work = DispatchWorkItem { withAnimation(Motion.pick(Motion.shrink)) { IslandModel.shared.hud = nil } }
        hudWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    func showPeek(_ kind: PeekKind, seconds: Double = 3.2) {
        guard mode != .expanded, !hovering else { return }
        if kind != .privacy && Activities.shared.privacy { return }
        if kind == .track && !showsTrackInIsland { return }
        withAnimation(Motion.pick(Motion.grow)) { peek = kind }
        peekWork?.cancel()
        let work = DispatchWorkItem { withAnimation(Motion.pick(Motion.shrink)) { IslandModel.shared.peek = nil } }
        peekWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    func clearPeek() { peekWork?.cancel(); peek = nil }

    func select(_ newTab: IslandTab) {
        guard newTab != tab else { return }
        let all = bar
        tabForward = (all.firstIndex(of: newTab) ?? all.count) > (all.firstIndex(of: tab) ?? all.count)
        userChoseTab = true
        withAnimation(Motion.pick(Motion.morph)) { tab = newTab }
    }

    func setStyle(_ newStyle: IslandStyle) {
        P.set(newStyle.rawValue, "islandStyle")
        withAnimation(Motion.pick(Motion.morph)) { style = newStyle }
    }
}

// MARK: - Media

@MainActor @Observable
final class MediaModel {
    static let shared = MediaModel()

    var active = false
    var playing = false {
        didSet {
            guard playing != oldValue else { return }
            // The short silence between two songs isn't a new start.
            if !playing { stoppedAt = Date() } else if Date().timeIntervalSince(stoppedAt) > 2 { startedAt = Date(); IslandModel.shared.reorder() }
        }
    }
    @ObservationIgnored private(set) var startedAt = Date.distantPast
    @ObservationIgnored private var stoppedAt = Date.distantPast
    var title = ""
    var artist = ""
    var album = ""
    var bundleID = ""
    var appName = "Media"
    var appIcon: NSImage?
    var artwork: NSImage?
    /// Browsers often send their own logo when a page has no picture.
    var artworkIsIcon = false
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

    // Match the Now Playing source, even when a different app is in front.
    // Browser variants and their helpers often append a dotted suffix.
    private static let browserIDs = [
        "com.apple.safari", "com.apple.safaritechnologypreview", "com.google.chrome",
        "org.chromium.chromium", "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition",
        "org.mozilla.nightly", "com.brave.browser", "com.microsoft.edgemac",
        "company.thebrowser.browser", "company.thebrowser.dia", "app.zen-browser.zen",
        "com.vivaldi.vivaldi", "com.operasoftware.opera", "com.operasoftware.operagx",
        "com.kagi.kagimacos", "com.duckduckgo.macos.browser"
    ]

    var isBrowser: Bool {
        let id = bundleID.lowercased()
        return Self.browserIDs.contains { id == $0 || id.hasPrefix($0 + ".") }
    }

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
    var deviceID: UInt32 = 0
    var outputs: [AudioOutput] = []
    var audioError: String?
    var brightness: Float = 0.8
    var hasBattery = false
    var batteryLevel = 100
    var charging = false
    var plugged = false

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
    /// Minutes until the next meeting, once it's within half an hour. 0 means it's starting.
    private(set) var minutesAway: Int?

    static func minutesAway(_ start: Date?, now: Date = Date()) -> Int? {
        guard let s = start?.timeIntervalSince(now), s > -120, s <= 1800 else { return nil }
        return max(0, Int((s / 60).rounded(.up)))
    }
    func tick() {
        let m = Self.minutesAway(start)
        if m != minutesAway { withAnimation(Motion.pick(Motion.morph)) { minutesAway = m } }
    }
}
