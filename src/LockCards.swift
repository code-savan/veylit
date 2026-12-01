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

    private static func cardSize() -> CGSize { showsMedia ? CGSize(width: 372, height: 150) : CGSize(width: 340, height: 76) }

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
        previewPanel?.orderOut(nil)
        previewPanel = makePanel(interactive: true)
        previewPanel?.orderFrontRegardless()
        previewWork?.cancel()
        let work = DispatchWorkItem { LockCards.shared.previewPanel?.orderOut(nil); LockCards.shared.previewPanel = nil }
        previewWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: work)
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
            if shown { panel?.orderOut(nil); backend?.hide(); shown = false }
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
        guard let backend, backend.show(panel) else {
            panel.orderOut(nil); failed = true
            setStatus("This macOS version doesn't allow it. Everything else still works.")
            return
        }
        panel.orderFrontRegardless()
        shown = true
        setStatus("On. It appears when your Mac is locked.")
    }

    private func setStatus(_ s: String) { if status != s { status = s } }
}

private final class LockSpace {
    typealias Connection = @convention(c) () -> Int32
    typealias Create = @convention(c) (Int32, Int32, Int32) -> Int32
    typealias Level = @convention(c) (Int32, Int32, Int32) -> Int32
    typealias Spaces = @convention(c) (Int32, CFArray) -> Int32
    typealias Move = @convention(c) (Int32, Int32, CFArray, Int32) -> Int32
    private let handle: UnsafeMutableRawPointer
    private let connection: Int32
    private let space: Int32
    private let showSpaces: Spaces
    private let hideSpaces: Spaces
    private let move: Move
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
        guard space > 0, unsafeBitCast(l, to: Level.self)(connection, space, 400) == 0 else { dlclose(h); return nil }
    }

    func show(_ panel: NSPanel) -> Bool {
        guard showSpaces(connection, [space] as CFArray) == 0, move(connection, space, [panel.windowNumber] as CFArray, 7) == 0 else { return false }
        visible = true; return true
    }

    func hide() { if visible { _ = hideSpaces(connection, [space] as CFArray); visible = false } }
}

// MARK: - Card

struct LockCardView: View {
    var body: some View {
        Group {
            if LockCards.showsMedia { LockMediaCard() } else { LockStatusCard() }
        }
        .environment(\.colorScheme, .dark)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct GlassBackdrop: View {
    var image: NSImage?
    var radius: CGFloat
    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().scaledToFill().blur(radius: 34).saturation(1.5).scaleEffect(1.6)
            } else {
                LinearGradient(colors: [Color(white: 0.28), Color(white: 0.12)], startPoint: .top, endPoint: .bottom)
            }
            Color.black.opacity(0.32)
            LinearGradient(colors: [Color.white.opacity(0.10), .clear], startPoint: .top, endPoint: .center)
        }
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 0.6))
    }
}

private struct LockMediaCard: View {
    var body: some View {
        let media = MediaModel.shared
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                ArtworkView(image: media.artwork, appIcon: media.appIcon, size: 50, radius: 10, badge: false)
                VStack(alignment: .leading, spacing: 1) {
                    Text(P.lockTitles ? media.displayTitle : "Playing").font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(P.lockTitles ? media.displayArtist : media.appName).font(.system(size: 12.5)).foregroundStyle(Ink.secondary).lineLimit(1)
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 6) {
                    if media.artwork != nil { AppIconView(icon: media.appIcon, fallback: nil, size: 20) }
                    Waveform(playing: media.playing, color: media.accent).frame(width: 18, height: 13)
                }
            }
            if media.duration > 0 {
                TimelineView(.animation(minimumInterval: 1, paused: !media.playing)) { ctx in
                    let e = media.elapsed(at: ctx.date)
                    HStack(spacing: 8) {
                        Text(clockText(e)).frame(width: 34, alignment: .leading)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.22))
                                Capsule().fill(Color.white.opacity(0.9)).frame(width: max(4, geo.size.width * e / max(1, media.duration)))
                            }
                        }.frame(height: 4)
                        Text("−" + clockText(media.duration - e)).frame(width: 38, alignment: .trailing)
                    }
                    .font(.system(size: 10, weight: .medium)).monospacedDigit().foregroundStyle(Ink.secondary)
                }
            }
            HStack(spacing: 26) {
                Button { MediaEngine.shared.previous() } label: { Image(systemName: "backward.fill").font(.system(size: 16)) }
                    .buttonStyle(IconButtonStyle(size: 34)).disabled(!media.canSkip)
                Button { MediaEngine.shared.toggle() } label: {
                    Image(systemName: media.playing ? "pause.fill" : "play.fill").font(.system(size: 22)).contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(IconButtonStyle(size: 40))
                Button { MediaEngine.shared.next() } label: { Image(systemName: "forward.fill").font(.system(size: 16)) }
                    .buttonStyle(IconButtonStyle(size: 34)).disabled(!media.canSkip)
            }
        }
        .foregroundStyle(Ink.primary)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(GlassBackdrop(image: media.artwork, radius: 26))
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
        .background(GlassBackdrop(image: nil, radius: 22))
    }
}
