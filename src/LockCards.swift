// Lock-screen widget: a glass now-playing card (or a small status card) shown
// on the macOS lock screen.
//
// Private ABI reference: Lakr233/SkyLightWindow (MIT; licence bundled). The
// window is moved into a SkyLight space that renders above the lock screen.
// Isolated behind symbol checks; it never touches authentication. If the
// private calls fail, the feature switches itself off and says so.

import AppKit
import SwiftUI
import Observation

final class LockStatusPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor @Observable
final class LockCards {
    static let shared = LockCards()
    var status = "Shows your music on the lock screen."

    static var isLocked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    @ObservationIgnored private var panel: LockStatusPanel?
    @ObservationIgnored private var previewPanel: LockStatusPanel?
    @ObservationIgnored private var previewWork: DispatchWorkItem?
    @ObservationIgnored private var backend: LockSpace?
    @ObservationIgnored private var failed = false
    @ObservationIgnored private var shown = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    func start() {
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            observers.append(DistributedNotificationCenter.default().addObserver(forName: Notification.Name(name), object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { LockCards.shared.reconcile() }
            })
        }
    }

    static var showsMedia: Bool { MediaModel.shared.active && !Activities.shared.privacy }
    private var hasContent: Bool {
        Self.showsMedia || Activities.shared.hasTimer || LiveCenter.shared.alarmRinging || LiveCenter.shared.alarmDate != nil
    }

    static let margin: CGFloat = 30
    private static func cardSize() -> CGSize { showsMedia ? CGSize(width: 384 + margin * 2, height: 186 + margin * 2) : CGSize(width: 340 + margin * 2, height: 76 + margin * 2) }

    private func frame(on screen: NSScreen) -> CGRect {
        let size = Self.cardSize()
        // Lower third, above the password field — where iPhone shows Now Playing.
        return CGRect(x: screen.frame.midX - size.width / 2, y: screen.frame.minY + screen.frame.height * 0.26, width: size.width, height: size.height)
    }

    private func makePanel(interactive: Bool) -> LockStatusPanel? {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main ?? NSScreen.screens.first else { return nil }
        let p = LockStatusPanel(contentRect: frame(on: screen), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
        p.ignoresMouseEvents = !interactive
        p.hidesOnDeactivate = false
        p.canBecomeVisibleWithoutLogin = true
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.level = .screenSaver
        let host = NSHostingView(rootView: LockCardView())
        host.sizingOptions = []
        p.contentView = host
        return p
    }

    /// Shows the card on the desktop for eight seconds so people can see it.
    func preview() {
        Ticker.shared.acquire("preview")
        previewPanel?.orderOut(nil)
        previewPanel = makePanel(interactive: true)
        previewPanel?.orderFrontRegardless()
        previewWork?.cancel()
        let work = DispatchWorkItem { LockCards.shared.previewPanel?.orderOut(nil); LockCards.shared.previewPanel = nil; Ticker.shared.release("preview") }
        previewWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: work)
    }

    /// Debug helper: render the card with SwiftUI's renderer (keeps blur and clipping).
    func render(to path: String) {
        let size = Self.cardSize()
        let renderer = ImageRenderer(content: LockCardView().frame(width: size.width, height: size.height).background(
            LinearGradient(colors: [Color(red: 0.16, green: 0.18, blue: 0.32), Color(red: 0.42, green: 0.27, blue: 0.4)], startPoint: .topLeading, endPoint: .bottomTrailing)))
        renderer.scale = 2
        guard let cg = renderer.cgImage else { return }
        try? NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    /// Debug helper: render the card to a PNG without showing it.
    func snapshot(to path: String) {
        guard let p = makePanel(interactive: false), let host = p.contentView else { return }
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    func reconcile() {
        let locked = Self.isLocked
        if locked { previewPanel?.orderOut(nil); previewPanel = nil }
        guard P.lockCard, locked, hasContent else {
            if shown { panel?.orderOut(nil); backend?.hide(); shown = false; Ticker.shared.release("lock") }
            if !P.lockCard { failed = false; setStatus("Off") }
            return
        }
        guard !failed else { return }
        if backend == nil { backend = LockSpace() }
        if panel == nil { panel = makePanel(interactive: true) }
        guard let panel else { return }
        if let screen = panel.screen ?? NSScreen.main {
            let target = frame(on: screen)
            if panel.frame != target { panel.setFrame(target, display: true) }
        }
        if shown { return }
        backend?.show(panel)
        panel.orderFrontRegardless()
        guard let backend, backend.holds(panel) else {
            backend?.hide(); panel.orderOut(nil); failed = true
            setStatus("This macOS version doesn't allow it. Everything else still works.")
            return
        }
        shown = true
        Ticker.shared.acquire("lock")
        setStatus("On. It appears when your Mac is locked.")
    }

    private func setStatus(_ s: String) { if status != s { status = s } }
}

/// A window space above the lock screen. Used by the card and by the charging light.
final class LockSpace {
    typealias Connection = @convention(c) () -> Int32
    typealias Create = @convention(c) (Int32, Int32, Int32) -> Int32
    typealias Level = @convention(c) (Int32, Int32, Int32) -> Int32
    // These three answer nothing. Since macOS 27 what looks like their result is noise
    // (it used to happen to be 0), so success is judged by where the card ends up.
    typealias Spaces = @convention(c) (Int32, CFArray) -> Void
    typealias Move = @convention(c) (Int32, Int32, CFArray, Int32) -> Void
    typealias Where = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private let handle: UnsafeMutableRawPointer
    private let connection: Int32
    private let space: Int32
    private let showSpaces: Spaces
    private let hideSpaces: Spaces
    private let move: Move
    private let spacesOf: Where?
    private var visible = false

    init?() {
        guard let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_NOW | RTLD_LOCAL) else { return nil }
        guard let c = dlsym(h, "SLSMainConnectionID"), let s = dlsym(h, "SLSSpaceCreate"), let l = dlsym(h, "SLSSpaceSetAbsoluteLevel"),
              let show = dlsym(h, "SLSShowSpaces"), let hide = dlsym(h, "SLSHideSpaces"), let m = dlsym(h, "SLSSpaceAddWindowsAndRemoveFromSpaces") else { dlclose(h); return nil }
        handle = h
        connection = unsafeBitCast(c, to: Connection.self)()
        space = unsafeBitCast(s, to: Create.self)(connection, 1, 0)
        showSpaces = unsafeBitCast(show, to: Spaces.self)
        hideSpaces = unsafeBitCast(hide, to: Spaces.self)
        move = unsafeBitCast(m, to: Move.self)
        spacesOf = dlsym(h, "SLSCopySpacesForWindows").map { unsafeBitCast($0, to: Where.self) }
        guard space > 0, unsafeBitCast(l, to: Level.self)(connection, space, 400) == 0 else { dlclose(h); return nil }
    }

    func show(_ panel: NSPanel) {
        showSpaces(connection, [space] as CFArray)
        move(connection, space, [panel.windowNumber] as CFArray, 7)
        visible = true
    }

    /// The card has left the ordinary desktops, so it is in the space above the lock screen.
    func holds(_ panel: NSPanel) -> Bool {
        guard let spacesOf else { return true }
        return (spacesOf(connection, 7, [panel.windowNumber] as CFArray)?.takeRetainedValue() as? [Int] ?? []).isEmpty
    }

    func hide() { if visible { hideSpaces(connection, [space] as CFArray); visible = false } }
}

// MARK: - Card

struct LockCardView: View {
    var body: some View {
        Group {
            if LockCards.showsMedia { LockMediaCard() } else { LockStatusCard() }
        }
        .environment(\.colorScheme, .dark)
        .padding(LockCards.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Glass stained by the album art: the cover's own colours bleed through a
/// frosted pane, its dominant colour tints it, and a bright bevelled rim
/// catches the light.
private struct StainedGlass: View {
    var image: NSImage?
    var tint: Color
    var radius: CGFloat
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            if !DebugFlags.solidGlass { shape.fill(.ultraThinMaterial) } else { shape.fill(Color(white: 0.18)) }
            if let image {
                // Colour.clear takes the card's size, so the oversized blurred art can't stretch it.
                Color.clear.overlay {
                    Image(nsImage: image).resizable().scaledToFill()
                        .scaleEffect(1.9).blur(radius: 46).saturation(1.7).opacity(0.62)
                }
            }
            shape.fill(tint.opacity(0.34))
            shape.fill(Color.black.opacity(0.22))
            // Light falling on the top edge, and a glow of colour from the top-left.
            shape.fill(LinearGradient(stops: [
                .init(color: Color.white.opacity(0.20), location: 0),
                .init(color: Color.white.opacity(0.04), location: 0.35),
                .init(color: .clear, location: 0.7),
            ], startPoint: .top, endPoint: .bottom))
            shape.fill(RadialGradient(colors: [tint.opacity(0.45), .clear], center: UnitPoint(x: 0.1, y: 0.05), startRadius: 0, endRadius: 260))
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(0.65), Color.white.opacity(0.14), tint.opacity(0.4), Color.white.opacity(0.28)],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.3))
        .overlay(shape.inset(by: 1.3).strokeBorder(Color.white.opacity(0.07), lineWidth: 1))
        .shadow(color: tint.opacity(0.38), radius: 26, y: 12)
        .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
    }
}

private struct LockMediaCard: View {
    var body: some View {
        let media = MediaModel.shared, icon = P.lockTitles ? media.icon : media.appIcon
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                ArtworkView(image: P.lockTitles ? media.picture : media.artwork, appIcon: icon, size: 58, radius: 14, badge: false)
                    .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
                VStack(alignment: .leading, spacing: 2) {
                    Text(P.lockTitles ? media.displayTitle : "Now Playing").font(.system(size: 15.5, weight: .semibold)).tracking(-0.2)
                        .lineLimit(1).truncationMode(.tail)
                    Text(P.lockTitles ? media.displayArtist : media.appName).font(.system(size: 13)).foregroundStyle(Color.white.opacity(0.72))
                        .lineLimit(1).truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 8) {
                    if media.artwork != nil { AppIconView(icon: icon, fallback: nil, size: 20) }
                    MediaVisualizer(width: 18, height: 13, color: .white.opacity(0.9))
                }
            }
            if media.duration > 0 {
                let e = media.elapsed(at: Ticker.shared.now)
                VStack(spacing: 5) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.24))
                            Capsule().fill(Color.white.opacity(0.95))
                                .frame(width: max(5, geo.size.width * min(1, e / max(1, media.duration))))
                                .animation(.linear(duration: 0.5), value: e)
                        }
                    }
                    .frame(height: 5)
                    HStack {
                        Text(clockText(e))
                        Spacer()
                        Text("−" + clockText(media.duration - e))
                    }
                    .font(.system(size: 10.5, weight: .semibold)).monospacedDigit().foregroundStyle(Color.white.opacity(0.62))
                }
            }
            HStack(spacing: 46) {
                Button { MediaEngine.shared.previous() } label: { Image(systemName: "backward.fill").font(.system(size: 19)) }
                    .buttonStyle(IconButtonStyle(size: 38)).disabled(!media.canSkip)
                Button { MediaEngine.shared.toggle() } label: {
                    Image(systemName: media.playing ? "pause.fill" : "play.fill").font(.system(size: 26)).contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(IconButtonStyle(size: 44))
                Button { MediaEngine.shared.next() } label: { Image(systemName: "forward.fill").font(.system(size: 19)) }
                    .buttonStyle(IconButtonStyle(size: 38)).disabled(!media.canSkip)
            }
            .disabled(media.isStandIn).opacity(media.isStandIn ? 0 : 1)
        }
        .foregroundStyle(Ink.primary)
        .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 12)
        .background(StainedGlass(image: media.artwork, tint: media.artwork == nil ? Color(white: 0.5) : media.accent, radius: 32))
    }

    private func clockText(_ s: Double) -> String { let n = Int(max(0, s)); return String(format: "%d:%02d", n / 60, n % 60) }
}

private struct LockStatusCard: View {
    var body: some View {
        let a = Activities.shared, live = LiveCenter.shared, sys = SystemModel.shared
        HStack(spacing: 12) {
            Group {
                if live.alarmRinging {
                    Image(systemName: "alarm.waves.left.and.right.fill").foregroundStyle(Ink.alarm)
                    Text("Alarm — unlock to stop")
                } else if a.hasTimer {
                    ProgressRing(progress: a.progress, tint: Ink.focus, lineWidth: 3).frame(width: 18, height: 18)
                    Text(a.completed ? "Focus complete" : "Focus · \(a.timerText)").monospacedDigit()
                } else if let alarm = live.alarmDate {
                    Image(systemName: "alarm.fill").foregroundStyle(Ink.alarm)
                    Text("Alarm " + alarm.formatted(date: .omitted, time: .shortened))
                } else {
                    Image(systemName: "moon.fill").foregroundStyle(Ink.secondary)
                    Text("All quiet")
                }
            }
            .font(.system(size: 14, weight: .semibold))
            Spacer()
            if sys.hasBattery {
                Label("\(sys.batteryLevel)%", systemImage: sys.batterySymbol).font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.secondary)
            }
        }
        .foregroundStyle(Ink.primary)
        .padding(.horizontal, 18)
        .frame(maxHeight: .infinity)
        .background(StainedGlass(image: nil, tint: Color(white: 0.55), radius: 24))
    }
}
