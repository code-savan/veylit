// The Spaces tab: your desktops as a grid, with the apps on each. Click one to go there.
//
// macOS has no public way to list or change desktops. Veylit reads them from SkyLight, looked up
// by name so a macOS that drops the calls only loses this tab, and changes them by pressing
// macOS's own "Switch to Desktop N" shortcut, which needs Accessibility.
// Window titles are never read, only where windows are, which needs no Screen Recording.
// Pictures of the desktops do need it. They're optional: see SpacePictures.swift.

import AppKit
import Observation
import SwiftUI

extension P { static var spaces: Bool { bool("spacesTab", false) } }

// MARK: - Reading desktops

private struct SpaceWindow: Equatable, Sendable { let id: Int, pid: pid_t, frame: CGRect, onScreen: Bool }

private struct SkyLight: @unchecked Sendable {
    typealias Connection = @convention(c) () -> Int32
    typealias Displays = @convention(c) (Int32) -> Unmanaged<CFArray>?
    typealias Where = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    typealias DisplayUUID = @convention(c) (UInt32) -> Unmanaged<CFUUID>?

    static let shared = SkyLight()
    private let connection: Int32
    private let displays: Displays
    private let spacesOf: Where

    private init?() {
        guard let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_NOW | RTLD_LOCAL),
              let c = dlsym(h, "SLSMainConnectionID"), let d = dlsym(h, "SLSCopyManagedDisplaySpaces"),
              let w = dlsym(h, "SLSCopySpacesForWindows") else { return nil }
        connection = unsafeBitCast(c, to: Connection.self)()
        displays = unsafeBitCast(d, to: Displays.self)
        spacesOf = unsafeBitCast(w, to: Where.self)
    }

    func desktops(on display: String?) -> [Desktop] { SpaceMap.desktops(all, display: display) }
    func isFullScreen(_ display: String?) -> Bool { SpaceMap.isFullScreen(all, display: display) }
    private var all: [[String: Any]] { (displays(connection)?.takeRetainedValue() as NSArray?) as? [[String: Any]] ?? [] }

    /// The app windows on each desktop, front-most first.
    func windows(on ids: Set<Int>) -> [Int: [SpaceWindow]] {
        guard let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [:] }
        let me = getpid()
        var found: [Int: [SpaceWindow]] = [:]
        for w in list {
            guard (w[kCGWindowLayer as String] as? Int) == 0, (w[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != me,
                  let window = w[kCGWindowNumber as String] as? Int,
                  let box = w[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: box as CFDictionary),
                  // Apps keep tiny helper windows around that nobody sees.
                  frame.width > 80, frame.height > 60,
                  let raw = spacesOf(connection, 7, [window] as CFArray)?.takeRetainedValue(),
                  let spaces = (raw as NSArray) as? [Int] else { continue }
            let one = SpaceWindow(id: window, pid: pid, frame: frame, onScreen: (w[kCGWindowIsOnscreen as String] as? Bool) ?? false)
            for s in spaces where ids.contains(s) { found[s, default: []].append(one) }
        }
        return found
    }

    static func uuid(of display: UInt32) -> String? {
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGDisplayCreateUUIDFromDisplayID"),   // -2 is RTLD_DEFAULT
              let id = unsafeBitCast(sym, to: DisplayUUID.self)(display)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, id) as String?
    }
}

// MARK: - Model

@MainActor @Observable
final class SpacesModel {
    static let shared = SpacesModel()

    struct App: Identifiable { let id: pid_t, name: String, icon: NSImage? }
    /// Something the person has to do before a click can change desktop.
    enum Notice { case shortcuts, access, stuck, carrying, pictures }
    /// A window drawn in the little desktop, placed by fractions of the screen.
    struct Outline: Identifiable, Equatable { let id: Int, pid: pid_t, frame: CGRect }

    private(set) var desktops: [Desktop] = []
    private(set) var apps: [Int: [App]] = [:]
    private(set) var outlines: [Int: [Outline]] = [:]
    private(set) var pictures: [Int: NSImage] = [:]
    /// Width over height of the display, so the little desktops have the right shape.
    private(set) var aspect: CGFloat = 1.6
    private(set) var notice: Notice?
    /// The desktop a dragged window is being held over.
    var target: Int?
    @ObservationIgnored private var found: [Int: [SpaceWindow]] = [:]
    /// Windows that were minimised or invisible when their desktop was showing. From anywhere else they look
    /// like any other window, so they're remembered and left out.
    @ObservationIgnored private var unseen: Set<Int> = []
    @ObservationIgnored private var scanning = false

    static let tile: CGFloat = 84
    static let noticeHeight: CGFloat = 36
    var cardHeight: CGFloat {
        guard !desktops.isEmpty else { return 88 }
        return Self.tile * 2 + Space.s + (notice == nil ? 0 : Self.noticeHeight)
    }

    static func isFullScreen(_ display: UInt32) -> Bool { SkyLight.shared?.isFullScreen(SkyLight.uuid(of: display)) ?? false }

    func refresh() {
        guard let sky = SkyLight.shared else { return }
        let screen = IslandController.shared?.panel.screen ?? NSScreen.main
        let display = screen.map { IslandController.displayID($0) } ?? CGMainDisplayID()
        let bounds = CGDisplayBounds(display)
        if bounds.height > 0, aspect != bounds.width / bounds.height { aspect = bounds.width / bounds.height }
        let now = sky.desktops(on: SkyLight.uuid(of: display))
        if now != desktops { withAnimation(Motion.pick(Motion.morph)) { desktops = now } }
        // Once the person has done what was asked, the line goes away by itself.
        if notice == .access, AXIsProcessTrusted() { show(nil) }
        if notice == .shortcuts {
            let table = Self.shortcuts()
            if now.allSatisfy({ SpaceMap.chord($0.number, in: table) != nil }) { show(nil) }
        }

        guard !scanning, !now.isEmpty else { return }
        scanning = true
        let ids = Set(now.map(\.id))
        Task {
            let new = await Task.detached(priority: .userInitiated) { sky.windows(on: ids) }.value
            scanning = false
            // Halfway through a change of desktop nothing is where it seems, so don't learn from that.
            let still = sky.desktops(on: SkyLight.uuid(of: display))
            if still != now { return }
            if let here = now.first(where: { $0.current }) {
                for w in new[here.id] ?? [] { if w.onScreen { unseen.remove(w.id) } else { unseen.insert(w.id) } }
            }
            guard new != found else { return }
            found = new
            let every = Set(new.values.flatMap { $0.map(\.id) })
            unseen.formIntersection(every)
            apps = new.mapValues { list in
                var seen = Set<pid_t>()
                return list.map(\.pid).filter { seen.insert($0).inserted }.compactMap { pid in
                    guard let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular else { return nil }
                    return App(id: pid, name: app.localizedName ?? "App", icon: app.icon)
                }
            }
            let shown = new.mapValues { list in
                list.filter { !unseen.contains($0.id) }.compactMap { w in
                    SpaceMap.outline(w.frame, on: bounds).map { Outline(id: w.id, pid: w.pid, frame: $0) }
                }
            }
            if shown != outlines { outlines = shown }
        }
    }

    func icon(_ pid: pid_t, on desktop: Int) -> NSImage? { apps[desktop]?.first { $0.id == pid }?.icon }

    /// Takes a picture of the desktop that's showing, if pictures are on.
    func look() {
        guard P.spacesPictures else {
            if !pictures.isEmpty { pictures = [:] }
            if notice == .pictures { show(nil) }
            return
        }
        guard SpacePictures.allowed else { if notice == nil { show(.pictures) }; return }
        if notice == .pictures { show(nil) }
        guard let here = desktops.first(where: { $0.current }) else { return }
        let display = (IslandController.shared?.panel.screen ?? NSScreen.main).map { IslandController.displayID($0) } ?? CGMainDisplayID()
        Task {
            guard let image = await SpacePictures.take(of: display) else { return }
            // If the desktop changed meanwhile, the picture is of some of each.
            refresh()
            guard desktops.first(where: { $0.current })?.id == here.id else { return }
            pictures[here.id] = image
            let known = Set(desktops.map(\.id))
            pictures = pictures.filter { known.contains($0.key) }
        }
    }

    /// The desktop changed. Once macOS has finished sliding, see what's on it.
    func arrived() {
        guard P.spaces else { return }
        Task {
            try? await Task.sleep(for: .seconds(0.9))
            refresh()
            if P.spacesPictures, SpacePictures.allowed { look() }
        }
    }

    func go(to desktop: Desktop) {
        if desktop.current { IslandController.shared?.collapse(); return }
        guard let chord = SpaceMap.chord(desktop.number, in: Self.shortcuts()) else { show(.shortcuts); return }
        guard AXIsProcessTrusted() else { show(.access); return }
        haptic()
        let before = desktops.first { $0.current }?.id
        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(chord.key), keyDown: down)
            e?.flags = CGEventFlags(rawValue: UInt64(chord.flags))
            e?.post(tap: .cghidEventTap)
        }
        // The island closes itself when the desktop changes. If it's the same a second later, say why.
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            refresh()
            let after = desktops.first { $0.current }?.id
            show(after == before ? .stuck : nil)
        }
    }

    /// Only ever from the button that says so: this changes System Settings › Keyboard › Shortcuts.
    func turnOnShortcuts() {
        let all = SpaceMap.enabling(desktops.map(\.number), in: Self.shortcuts())
        CFPreferencesSetAppValue(Self.key, all as CFDictionary, Self.domain)
        guard CFPreferencesAppSynchronize(Self.domain) else { return }
        // Makes the change count now rather than at the next login.
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings")
        p.arguments = ["-u"]
        try? p.run()
        show(AXIsProcessTrusted() ? nil : .access)
    }

    func askForAccess() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }

    func openMissionControl() {
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Mission Control.app"), configuration: NSWorkspace.OpenConfiguration())
    }

    /// Explains what to do while a window is being dragged over the grid.
    func dragging(_ on: Bool) {
        if on { refresh(); show(.carrying) } else if notice == .carrying { show(nil) }
    }

    func show(_ new: Notice?) {
        if notice != new { withAnimation(Motion.pick(Motion.morph)) { notice = new } }
    }

    private static let domain = "com.apple.symbolichotkeys" as CFString
    private static let key = "AppleSymbolicHotKeys" as CFString
    private static func shortcuts() -> [String: Any]? {
        CFPreferencesAppSynchronize(domain)
        return CFPreferencesCopyAppValue(key, domain) as? [String: Any]
    }
}

// MARK: - Card

struct SpacesCard: View {
    var body: some View {
        let m = SpacesModel.shared
        Group {
            if m.desktops.isEmpty {
                EmptyCard(symbol: "square.grid.2x2", title: "No desktops to show", detail: "This macOS version doesn't share them with Veylit.")
            } else {
                VStack(spacing: 0) {
                    grid(m.desktops)
                    if let notice = m.notice { NoticeLine(notice: notice).frame(height: SpacesModel.noticeHeight, alignment: .bottom).transition(.opacity) }
                }
            }
        }
        .task {
            // Keeps up with changes only while the tab is open.
            m.refresh()
            m.look()
            while !Task.isCancelled {
                m.refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func grid(_ desktops: [Desktop]) -> some View {
        let columns = SpaceMap.columns(desktops.count)
        return VStack(spacing: Space.s) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: Space.s) {
                    ForEach(0..<columns, id: \.self) { column in
                        let i = row * columns + column
                        if desktops.indices.contains(i) {
                            DesktopTile(desktop: desktops[i], columns: columns)
                        } else {
                            AddTile()
                        }
                    }
                }
            }
        }
    }
}

private struct DesktopTile: View {
    let desktop: Desktop
    let columns: Int
    @State private var hover = false
    var body: some View {
        let model = SpacesModel.shared
        let apps = model.apps[desktop.id] ?? []
        let target = model.target == desktop.id
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        // With four or fewer there's room for the name and apps beside the little desktop.
        let wide = columns == 2
        let across: CGFloat = wide ? 118 : (columns == 3 ? 138 : 100)
        let mini: CGSize = SpaceMap.miniature(aspect: model.aspect, within: CGSize(width: across, height: SpacesModel.tile - 14))
        let fill: Color = desktop.current ? Ink.selected : (hover ? Ink.fillHover : Ink.fill)
        let side: Alignment = wide ? .leading : .center
        Button { model.go(to: desktop) } label: {
            HStack(spacing: 10) {
                MiniDesktop(desktop: desktop, size: mini, numbered: !wide)
                if wide { details(apps, bright: desktop.current || hover || target) }
            }
            .padding(.horizontal, wide ? 7 : 0)
            .frame(maxWidth: .infinity, alignment: side)
            .frame(height: SpacesModel.tile)
            .background(shape.fill(fill))
            .overlay {
                if target { shape.strokeBorder(Ink.focus, lineWidth: 2) }
                else if desktop.current { shape.strokeBorder(Ink.quaternary, lineWidth: 1) }
            }
            .scaleEffect(target ? 1.03 : 1)
            .contentShape(shape)
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.14), value: hover)
        .animation(Motion.snappy, value: target)
        .accessibilityLabel((["Desktop \(desktop.number)"] + apps.map(\.name)).joined(separator: ", "))
        .accessibilityAddTraits(desktop.current ? .isSelected : [])
    }

    private func details(_ apps: [SpacesModel.App], bright: Bool) -> some View {
        let shown = apps.count > 4 ? 3 : apps.count
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Text("Desktop \(desktop.number)").font(.system(size: 11, weight: .semibold)).lineLimit(1)
                    .foregroundStyle(bright ? Ink.primary : Ink.secondary)
                if desktop.current { Circle().fill(Ink.focus).frame(width: 6, height: 6) }
            }
            HStack(spacing: 3) {
                ForEach(apps.prefix(shown)) { app in AppIconView(icon: app.icon, size: 20).help(app.name) }
                if apps.count > shown {
                    Text("+\(apps.count - shown)").font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(Ink.secondary)
                }
                if apps.isEmpty { Text("Empty").font(.system(size: 11)).foregroundStyle(Ink.tertiary) }
            }
            .frame(height: 20)
        }
    }
}

/// A desktop drawn small: its picture if there is one, and a box where each window is.
private struct MiniDesktop: View {
    let desktop: Desktop
    let size: CGSize
    /// Shows the desktop's number in the corner, where there's no room for its name.
    let numbered: Bool
    var body: some View {
        let model = SpacesModel.shared
        let picture = model.pictures[desktop.id]
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        // The front-most window is first, and what's drawn last ends up on top.
        let windows = Array((model.outlines[desktop.id] ?? []).prefix(12).reversed())
        ZStack(alignment: .topLeading) {
            if let picture {
                Image(nsImage: picture).resizable().interpolation(.high).frame(width: size.width, height: size.height)
            } else {
                Color.white.opacity(0.06)
            }
            ForEach(windows) { w in WindowBox(desktop: desktop.id, outline: w, size: size, clear: picture != nil) }
            if numbered {
                let dot: Color = desktop.current ? Color.green.opacity(0.8) : Color.black.opacity(0.6)
                Text("\(desktop.number)").font(.system(size: 10, weight: .bold)).monospacedDigit().foregroundStyle(Color.white)
                    .frame(width: 16, height: 16).background(Circle().fill(dot))
                    .padding(4)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
        .accessibilityHidden(true)
    }
}

private struct WindowBox: View {
    let desktop: Int
    let outline: SpacesModel.Outline
    let size: CGSize
    /// Over a picture the window is already there to see, so only its edge is drawn.
    let clear: Bool
    var body: some View {
        let width: CGFloat = max(6, outline.frame.width * size.width)
        let height: CGFloat = max(5, outline.frame.height * size.height)
        let icon: CGFloat = min(16, min(width, height) * 0.6)
        let edge: Color = Color.white.opacity(clear ? 0.7 : 0.42)
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        ZStack {
            shape.fill(clear ? Color.clear : Color(white: 0.24))
            shape.strokeBorder(edge, lineWidth: 1)
            if !clear, icon >= 8, let image = SpacesModel.shared.icon(outline.pid, on: desktop) {
                Image(nsImage: image).resizable().interpolation(.high).frame(width: icon, height: icon)
            }
        }
        .frame(width: width, height: height)
        .offset(x: outline.frame.minX * size.width, y: outline.frame.minY * size.height)
    }
}

/// An unused place in the grid. macOS only lets a person add desktops, in Mission Control.
private struct AddTile: View {
    @State private var hover = false
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Button { SpacesModel.shared.openMissionControl() } label: {
            Image(systemName: "plus").font(.system(size: 13, weight: .semibold)).foregroundStyle(hover ? Ink.primary : Ink.tertiary)
                .frame(maxWidth: .infinity).frame(height: SpacesModel.tile)
                .background(shape.strokeBorder(hover ? Ink.tertiary : Ink.quaternary, style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
                .contentShape(shape)
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hover = $0 }
        .help("Add a desktop in Mission Control").accessibilityLabel("Add a desktop in Mission Control")
    }
}

private struct NoticeLine: View {
    let notice: SpacesModel.Notice
    var body: some View {
        let m = SpacesModel.shared
        HStack(spacing: 8) {
            switch notice {
            case .shortcuts:
                line("Needs macOS's ⌃1, ⌃2… desktop shortcuts")
                Button("Turn On") { m.turnOnShortcuts() }.buttonStyle(ChipButtonStyle())
            case .access:
                line("Needs Accessibility to change desktop")
                Button("Allow…") { m.askForAccess() }.buttonStyle(ChipButtonStyle())
            case .pictures:
                line("Needs Screen Recording to show pictures")
                Button("Not Now") { P.set(false, "spacesPictures"); m.look() }.buttonStyle(ChipButtonStyle())
                Button("Allow…") { SpacePictures.ask() }.buttonStyle(ChipButtonStyle())
            case .carrying:
                line("Hold over a desktop to take the window there, then let go")
            case .stuck:
                line("macOS didn't switch. Logging out and back in once usually fixes it.")
            }
        }
    }
    private func line(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Ink.secondary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
    }
}
