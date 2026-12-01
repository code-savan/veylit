// The island window and everything about where it sits and how it reacts to
// the pointer.
//
// Design notes:
//  • The window never resizes. It is a fixed transparent canvas pinned to the
//    top centre of the chosen display; the island animates inside it. Resizing
//    windows on every state change was a source of jank and drift in 1.3.
//  • Pointer tracking is event-driven (global mouse monitors). A short poll
//    runs only while the pointer is over the island, to notice it leaving.
//  • The island is anchored to the hardware notch centre when there is one,
//    otherwise to the screen centre, and is flush with the top edge.

import AppKit
import SwiftUI
import QuickLookUI

final class IslandPanel: NSPanel {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = Activities.shared }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = nil }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command), let key = event.charactersIgnoringModifiers {
            let map = ["a": "selectAll:", "c": "copy:", "v": "paste:", "x": "cut:", "z": event.modifierFlags.contains(.shift) ? "redo:" : "undo:"]
            if let sel = map[key], NSApp.sendAction(NSSelectorFromString(sel), to: nil, from: self) { return true }
        }
        return super.performKeyEquivalent(with: event)
    }
}

final class IslandHostingView<Content: View>: NSHostingView<Content> {
    var hitRect: () -> CGRect = { .zero }
    var onScroll: ((NSEvent) -> Void)?
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard hitRect().contains(local) else { return nil }
        return super.hitTest(point)
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func scrollWheel(with event: NSEvent) { onScroll?(event); super.scrollWheel(with: event) }
}

@MainActor
final class IslandController {
    static var shared: IslandController?

    let panel: IslandPanel
    private let host: IslandHostingView<IslandRoot>
    private let model = IslandModel.shared
    private var screen: NSScreen
    private let canvas = CGSize(width: 760, height: 380)
    private var centerX: CGFloat = 0
    private var monitors: [Any] = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var pollTimer: Timer?
    private var expandWork: DispatchWorkItem?
    private var collapseWork: DispatchWorkItem?
    private var inside = false
    private var fullscreen = false
    private var hiddenForFullscreen = false
    private var locked = false
    private var suppressHoverUntil = Date.distantPast
    private var scrollX: CGFloat = 0
    private var scrollY: CGFloat = 0
    private var scrollConsumed = false

    init() {
        screen = NSScreen.main ?? NSScreen.screens[0]
        panel = IslandPanel(contentRect: NSRect(origin: .zero, size: canvas), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        host = IslandHostingView(rootView: IslandRoot())
        host.sizingOptions = []          // never let SwiftUI resize the window
        host.frame = NSRect(origin: .zero, size: canvas)
        panel.contentView = host
        IslandController.shared = self

        host.hitRect = { [weak self] in self?.localPillRect() ?? .zero }
        host.onScroll = { [weak self] event in self?.scroll(event) }
        panel.onEscape = { [weak self] in self?.collapse() }

        layout()
        panel.orderFrontRegardless()
        installMonitors()
        installObservers()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { IslandController.shared?.scheduleFullscreenCheck() }
    }

    // MARK: geometry

    private func chosenScreen() -> NSScreen {
        let preferred = P.preferredDisplay
        if let match = NSScreen.screens.first(where: { String(Self.displayID($0)) == preferred }) { return match }
        return NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main ?? NSScreen.screens[0]
    }

    static func displayID(_ screen: NSScreen) -> UInt32 {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    func layout() {
        screen = chosenScreen()
        var g = IslandGeometry()
        let notchHeight = screen.safeAreaInsets.top
        if notchHeight > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            g.hasNotch = true
            g.notchWidth = max(120, right.minX - left.maxX)
            g.barHeight = notchHeight
            centerX = (left.maxX + right.minX) / 2
        } else {
            let measured = screen.frame.maxY - screen.visibleFrame.maxY
            // visibleFrame excludes the menu bar only when it is showing; fall back to the system thickness.
            g.barHeight = (measured >= 20 && measured <= 44) ? measured : max(22, NSStatusBar.system.thickness)
            centerX = screen.frame.midX
        }
        if model.geometry != g { model.geometry = g }
        panel.setFrame(NSRect(x: (centerX - canvas.width / 2).rounded(), y: screen.frame.maxY - canvas.height, width: canvas.width, height: canvas.height), display: true)
    }

    /// The island's rect in screen coordinates (using its target size, so hit
    /// testing responds immediately rather than waiting for the animation).
    private var pillRect: CGRect {
        let size = model.targetSize, top = model.topInset
        return CGRect(x: centerX - size.width / 2, y: screen.frame.maxY - top - size.height, width: size.width, height: size.height)
    }

    private func localPillRect() -> CGRect {
        let size = model.targetSize, top = model.topInset
        let x = (canvas.width - size.width) / 2
        let y = host.isFlipped ? top : canvas.height - top - size.height
        // Include the strip above a floating island so the pointer can travel up into it.
        return CGRect(x: x, y: host.isFlipped ? 0 : y, width: size.width, height: size.height + top).insetBy(dx: -4, dy: -4)
    }

    // MARK: pointer

    private func installMonitors() {
        let moved: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: moved, handler: { _ in MainActor.assumeIsolated { IslandController.shared?.pointerMoved() } }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: moved, handler: { e in MainActor.assumeIsolated { IslandController.shared?.pointerMoved() }; return e }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { _ in MainActor.assumeIsolated { IslandController.shared?.clickedOutside() } }) { monitors.append(m) }
    }

    private func pointerMoved() {
        guard !locked else { return }
        let p = NSEvent.mouseLocation
        var rect = pillRect.insetBy(dx: -4, dy: -4)
        rect.size.height += model.topInset   // the gap above a floating island counts as inside
        // The top pixel row counts as inside so a fling to the top edge always finds the island.
        let atTopEdge = p.y >= screen.frame.maxY - 2 && abs(p.x - centerX) <= rect.width / 2
        let nowInside = rect.contains(p) || atTopEdge
        if fullscreen && !P.alwaysVisible {
            let reveal = nowInside || model.mode == .expanded || (screen.frame.contains(p) && p.y >= screen.frame.maxY - 2)
            setFullscreenHidden(!reveal)
        }
        guard nowInside != inside else { return }
        inside = nowInside
        pointerChanged()
    }

    private func pointerChanged() {
        panel.ignoresMouseEvents = !inside
        if model.hovering != inside { model.hovering = inside }
        if inside {
            collapseWork?.cancel()
            startPolling()
            if P.hoverExpand && model.mode != .expanded && Date() > suppressHoverUntil {
                let work = DispatchWorkItem { [weak self] in
                    guard let self, self.inside else { return }
                    self.expand(pinned: false)
                }
                expandWork?.cancel(); expandWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + (model.displayMode == .peek ? 0.08 : 0.16), execute: work)
            }
        } else {
            stopPolling()
            expandWork?.cancel()
            if model.mode == .expanded && !model.pinned && !model.dropTargeted {
                let work = DispatchWorkItem { [weak self] in self?.collapse() }
                collapseWork?.cancel(); collapseWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.32, execute: work)
            }
        }
    }

    /// While the pointer is over the island our window receives the events, so
    /// the global monitor goes quiet; poll lightly to notice the exit.
    private func startPolling() {
        guard pollTimer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { _ in MainActor.assumeIsolated { IslandController.shared?.pointerMoved() } }
        RunLoop.main.add(t, forMode: .common)
        pollTimer = t
    }
    private func stopPolling() { pollTimer?.invalidate(); pollTimer = nil }

    private func clickedOutside() {
        guard model.mode == .expanded, !pillRect.contains(NSEvent.mouseLocation) else { return }
        if NSApp.keyWindow is QLPreviewPanel { return }
        collapse()
    }

    // MARK: state changes

    func expand(pinned: Bool) {
        guard !locked else { return }
        expandWork?.cancel(); collapseWork?.cancel()
        if model.mode != .expanded {
            // Open on whatever matters right now, unless the person just picked a tab.
            if !model.userChoseTab {
                let tab = model.peek == .device ? IslandTab.devices : (model.peek == .activity ? .today : model.relevantTab)
                if model.tab != tab { model.tab = tab }
            }
            model.clearPeek()
            LiveCenter.shared.dismissVisible()
            withAnimation(Motion.pick(Motion.grow)) { model.mode = .expanded }
            haptic(.levelChange)
        }
        if pinned { model.pinned = true }
        panel.ignoresMouseEvents = false
        setFullscreenHidden(false)
    }

    func open(_ tab: IslandTab, pinned: Bool = true) {
        model.tab = tab
        model.userChoseTab = true
        expand(pinned: pinned)
        if pinned && (tab == .note || tab == .focus || tab == .today) { panel.makeKey() }
    }

    func toggle() { model.mode == .expanded ? collapse() : open(model.tab) }

    func collapse() {
        expandWork?.cancel(); collapseWork?.cancel()
        guard model.mode == .expanded else { return }
        let wasKey = panel.isKeyWindow
        withAnimation(Motion.pick(Motion.shrink)) {
            model.mode = .compact
            model.pinned = false
        }
        model.userChoseTab = false
        suppressHoverUntil = Date().addingTimeInterval(0.5)
        if wasKey {
            // Hand keyboard focus back to whatever the person was using.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self, self.model.mode != .expanded else { return }
                self.panel.orderOut(nil); self.panel.orderFrontRegardless()
            }
        }
        if !inside { panel.ignoresMouseEvents = true }
    }

    // MARK: gestures

    private func scroll(_ event: NSEvent) {
        guard P.gestures, event.momentumPhase.isEmpty else { return }
        if model.mode == .expanded && (model.tab == .note || model.tab == .shelf || model.tab == .today || model.tab == .devices) { return }
        if event.phase == .began || event.phase == .mayBegin { scrollX = 0; scrollY = 0; scrollConsumed = false }
        if event.phase == .ended || event.phase == .cancelled {
            withAnimation(Motion.pick(Motion.smooth)) { model.nudge = 0 }
            return
        }
        guard !scrollConsumed else { return }
        scrollX += event.scrollingDeltaX; scrollY += event.scrollingDeltaY
        let media = MediaModel.shared
        if abs(scrollX) > abs(scrollY) * 1.4 && media.active {
            // Rubber-band the island toward the swipe, then commit past the threshold.
            let pull = scrollX * 18 / (18 + abs(scrollX) * 0.35)
            model.nudge = pull
            if abs(scrollX) > 70 {
                scrollConsumed = true
                if scrollX < 0 { MediaEngine.shared.next() } else { MediaEngine.shared.previous() }
                haptic(.alignment)
                withAnimation(Motion.pick(Motion.morph)) { model.nudge = 0 }
            }
        } else if abs(scrollY) > 60 && abs(scrollY) > abs(scrollX) * 1.4 {
            scrollConsumed = true
            if scrollY < 0 { expand(pinned: true) } else { collapse() }
        }
    }

    // MARK: system events

    private func installObservers() {
        let nc = NotificationCenter.default
        let ws = NSWorkspace.shared.notificationCenter
        let dnc = DistributedNotificationCenter.default()
        func add(_ center: NotificationCenter, _ name: Notification.Name, _ block: @escaping @MainActor () -> Void) {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { _ in MainActor.assumeIsolated { block() } }))
        }
        add(nc, NSApplication.didChangeScreenParametersNotification) { IslandController.shared?.layout(); IslandController.shared?.scheduleFullscreenCheck() }
        add(ws, NSWorkspace.activeSpaceDidChangeNotification) { IslandController.shared?.collapse(); IslandController.shared?.scheduleFullscreenCheck() }
        add(ws, NSWorkspace.didActivateApplicationNotification) { IslandController.shared?.scheduleFullscreenCheck() }
        add(ws, NSWorkspace.willSleepNotification) { IslandController.shared?.collapse() }
        add(ws, NSWorkspace.didWakeNotification) {
            IslandController.shared?.layout(); MediaEngine.shared.retry()
            IslandController.shared?.scheduleFullscreenCheck()
        }
        add(dnc, Notification.Name("com.apple.screenIsLocked")) { IslandController.shared?.setLocked(true) }
        add(dnc, Notification.Name("com.apple.screenIsUnlocked")) { IslandController.shared?.setLocked(false) }
    }

    private func setLocked(_ value: Bool) {
        locked = value
        if value { collapse(); panel.orderOut(nil) }
        else { layout(); panel.orderFrontRegardless() }
        LockCards.shared.reconcile()
    }

    private var fullscreenWork: [DispatchWorkItem] = []
    private var fullscreenTimer: Timer?

    /// Checks right away and again as the full-screen animation finishes (it
    /// takes most of a second), then keeps a light 1.5 s watch for cases with
    /// no notification at all — like a video going full screen inside Chrome.
    func scheduleFullscreenCheck() {
        fullscreenWork.forEach { $0.cancel() }
        fullscreenWork = [0.15, 0.6, 1.2, 2.0].map { delay in
            let work = DispatchWorkItem { IslandController.shared?.checkFullscreen() }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            return work
        }
        if fullscreenTimer == nil {
            let t = Timer(timeInterval: 2, repeats: true) { _ in MainActor.assumeIsolated { IslandController.shared?.checkFullscreen() } }
            t.tolerance = 0.5
            RunLoop.main.add(t, forMode: .common)
            fullscreenTimer = t
        }
    }

    /// Reads the on-screen window list (about a millisecond).
    private func checkFullscreen() {
        guard !locked else { return }
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return }
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY
        let bounds = CGRect(x: screen.frame.minX, y: primaryTop - screen.frame.maxY, width: screen.frame.width, height: screen.frame.height)
        let me = ProcessInfo.processInfo.processIdentifier
        var coveredTop = false       // an app's windows fill the very top of this display
        var coveredFully = false     // one window fills the whole display
        var menuBarShowing = false   // the system menu bar is on this display
        for w in windows {
            guard let raw = w[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: raw as CFDictionary),
                  frame.intersects(bounds) else { continue }
            let layer = (w[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            let owner = w[kCGWindowOwnerName as String] as? String ?? ""
            if owner == "Window Server" && (w[kCGWindowName as String] as? String) == "Menubar" && frame.height > 0 && frame.minY <= bounds.minY + 1 {
                menuBarShowing = true
            }
            guard layer == 0, (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value != me else { continue }
            let spansWidth = abs(frame.minX - bounds.minX) < 2 && frame.width >= bounds.width - 2
            if spansWidth && abs(frame.minY - bounds.minY) < 2 {
                coveredTop = true
                if frame.height >= bounds.height - 2 { coveredFully = true }
            }
        }
        // A full-screen Space hides the menu bar, and the app's windows reach the top
        // edge. (Chrome, for one, draws its full-screen tab strip as separate windows,
        // so no single window covers the whole display.) If the person hides the menu
        // bar all the time, only trust a window that truly fills the screen.
        let alwaysHidesMenuBar = UserDefaults(suiteName: UserDefaults.globalDomain)?.bool(forKey: "_HIHideMenuBar") ?? false
        let fs = coveredFully || (!menuBarShowing && coveredTop && !alwaysHidesMenuBar)
        fullscreen = fs
        // Never hide it out from under the pointer.
        setFullscreenHidden(fs && !P.alwaysVisible && model.mode != .expanded && !inside)
    }

    private func setFullscreenHidden(_ hide: Bool) {
        guard hide != hiddenForFullscreen else { return }
        hiddenForFullscreen = hide
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Motion.reduceMotion ? 0 : 0.18
            panel.animator().alphaValue = hide ? 0 : 1
        }
    }

    // MARK: debug snapshots (developer builds: `defaults write app.veylit.mac debugURLs -bool YES`)

    var debugState: String { "fullscreen=\(fullscreen) hidden=\(hiddenForFullscreen) alpha=\(panel.alphaValue) inside=\(inside) playing=\(MediaModel.shared.playing) elapsed=\(String(format: "%.1f", MediaModel.shared.elapsed()))" }

    func snapshot(to path: String) {
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
