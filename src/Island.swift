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

extension NSWindow {
    /// Really on the screen you're looking at, not only open somewhere.
    var inSight: Bool { isVisible && isOnActiveSpace && occlusionState.contains(.visible) }
}

final class IslandPanel: NSPanel {
    /// It belongs to no desktop, so it's on all of them. See StillSpace.swift.
    var still = false
    var here: Bool { still || isOnActiveSpace }
    var onEscape: (() -> Void)?
    private var yielding = false
    override var canBecomeKey: Bool { !yielding }
    override var canBecomeMain: Bool { false }
    private static let taker: NSPanel = {
        final class Taker: NSPanel { override var canBecomeKey: Bool { true } }
        let p = Taker(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.alphaValue = 0; p.ignoresMouseEvents = true; p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        return p
    }()
    /// Gives the keyboard back to the app in front. AppKit only lets go of it when the window
    /// holding it leaves the screen, so an invisible one takes it and leaves; the island never does.
    func yieldKeyboard() {
        guard isKeyWindow else { return }
        yielding = true
        Self.taker.makeKeyAndOrderFront(nil); Self.taker.orderOut(nil)
        yielding = false
    }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = Activities.shared }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) { panel.dataSource = nil }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command), let key = event.charactersIgnoringModifiers {
            let t = FocusTasks.shared
            if key == "z", !event.modifierFlags.contains(.shift), IslandModel.shared.tab == .focus, t.gone != nil, t.draft.isEmpty, t.editing == nil { t.undo(); return true }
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
    static let canvas = CGSize(width: 1040, height: 440)
    private var canvas: CGSize { Self.canvas }
    private var centerX: CGFloat = 0
    private var monitors: [Any] = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var pollTimer: Timer?
    private var intent = HoverIntent()
    private var collapseWork: DispatchWorkItem?
    private var inside = false
    private var fullscreen = false
    private var hiddenForFullscreen = false
    private var locked = false
    private var suppressHoverUntil = Date.distantPast
    private var scrollX: CGFloat = 0
    private var scrollY: CGFloat = 0
    private var scrollConsumed = false
    private var menuOpen = false

    init() {
        screen = NSScreen.main ?? NSScreen.screens[0]
        panel = IslandPanel(contentRect: NSRect(origin: .zero, size: Self.canvas), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        spansFullscreen = P.alwaysVisible
        panel.collectionBehavior = Self.behavior(spansFullscreen)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        host = IslandHostingView(rootView: IslandRoot())
        host.sizingOptions = []          // never let SwiftUI resize the window
        host.frame = NSRect(origin: .zero, size: Self.canvas)
        panel.contentView = host
        IslandController.shared = self

        host.hitRect = { [weak self] in self?.localPillRect() ?? .zero }
        host.onScroll = { [weak self] event in self?.scroll(event) }
        panel.onEscape = { [weak self] in self?.collapse() }

        layout()
        if !LockCards.isLocked { panel.orderFrontRegardless(); keepStill() }
        installMonitors()
        installObservers()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { IslandController.shared?.scheduleFullscreenCheck() }
        LivingLight.shared.prepare()
        // An update can reopen Veylit while the Mac is locked.
        if LockCards.isLocked { setLocked(true) }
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
            if DebugFlags.notch { g.hasNotch = true; g.notchWidth = 185; g.barHeight = 32 }
        }
        if model.geometry != g { model.geometry = g }
        panel.setFrame(NSRect(x: (centerX - canvas.width / 2).rounded(), y: screen.frame.maxY - canvas.height, width: canvas.width, height: canvas.height), display: true)
    }

    /// The island's rect in screen coordinates (using its target size, so hit
    /// testing responds immediately rather than waiting for the animation).
    private var pillRect: CGRect { rect(model.touchSize) }
    private func rect(_ size: CGSize) -> CGRect {
        let top = model.topInset
        return CGRect(x: centerX - size.width / 2, y: screen.frame.maxY - top - size.height, width: size.width, height: size.height)
    }

    // What the living light needs to know.
    var lightScreen: NSScreen { screen }
    var lightPill: CGRect { rect(model.targetSize).insetBy(dx: model.flare, dy: 0) }   // the straight sides, without the flared top
    var fullscreenForLight: Bool { fullscreen }
    /// Nobody can see the island right now.
    var quietForPet: Bool { locked || hiddenForFullscreen || !panel.here }
    var quietForLight: Bool { fullscreen || locked || CGDisplayIsAsleep(Self.displayID(screen)) != 0 }

    // MARK: windows dragged to the notch

    /// The notch at its resting size, up to the top of the screen.
    func overNotch(_ p: CGPoint) -> Bool {
        guard !locked, !fullscreen else { return false }
        let half = model.restingBaseWidth / 2 + 24
        return abs(p.x - centerX) <= half && p.y >= screen.frame.maxY - model.geometry.barHeight - 4 && p.y <= screen.frame.maxY
    }

    /// The desktop under the pointer in the Spaces tab. macOS sends no hover while a window is being
    /// dragged, so this goes by where the grid is drawn.
    func desktopTile(at p: CGPoint) -> Desktop? {
        guard model.mode == .expanded, model.tab == .spaces else { return nil }
        let pill = pillRect, inset = model.cardInset + model.flare
        let local = CGPoint(x: p.x - pill.minX - inset, y: pill.maxY - p.y - model.expandedTop - Space.cardTop)
        let desktops = SpacesModel.shared.desktops
        return SpaceMap.slot(at: local, width: pill.width - inset * 2, count: desktops.count, tile: SpacesModel.tile, gap: Space.s).map { desktops[$0] }
    }

    private func localPillRect() -> CGRect {
        let size = model.touchSize, top = model.topInset
        let x = (canvas.width - size.width) / 2
        let y = host.isFlipped ? top : canvas.height - top - size.height
        // Include the strip above a floating island so the pointer can travel up into it.
        return CGRect(x: x, y: host.isFlipped ? 0 : y, width: size.width, height: size.height + top).insetBy(dx: -4, dy: -4)
    }

    // MARK: pointer

    /// Near enough to the island to count, right up to the top edge of its screen (so a fling to the top
    /// always finds it, and so does the gap above a floating one). Never past the edge: with another
    /// screen above, those points are the bottom of that screen.
    nonisolated static func isInside(_ p: CGPoint, pill: CGRect, screenTop: CGFloat) -> Bool {
        p.x >= pill.minX - 4 && p.x <= pill.maxX + 4 && p.y >= pill.minY - 4 && p.y <= screenTop
    }

    private func installMonitors() {
        let moved: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: moved, handler: { _ in MainActor.assumeIsolated { IslandController.shared?.pointerMoved() } }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: moved, handler: { e in MainActor.assumeIsolated { IslandController.shared?.pointerMoved() }; return e }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { _ in MainActor.assumeIsolated { IslandController.shared?.clickedOutside() } }) { monitors.append(m) }
    }

    private func pointerMoved() {
        LivingLight.shared.failsafe()
        guard !locked else { return }
        let p = NSEvent.mouseLocation
        let nowInside = Self.isInside(p, pill: pillRect, screenTop: screen.frame.maxY)
        if fullscreen && !P.alwaysVisible {
            let reveal = nowInside || model.mode == .expanded || (screen.frame.contains(p) && p.y >= screen.frame.maxY - 2)
            setFullscreenHidden(!reveal)
        }
        if nowInside != inside { inside = nowInside; pointerChanged() }
        let pill = pillRect, overBars = inside && model.barsZone?.contains(CGPoint(x: p.x - pill.minX, y: pill.maxY - p.y)) == true
        if model.overBars != overBars { model.overBars = overBars }
        if overBars { intent = HoverIntent() } else if inside { considerOpening(p) }
    }

    private func pointerChanged() {
        panel.ignoresMouseEvents = !inside
        if model.hovering != inside { model.hovering = inside }
        if inside {
            collapseWork?.cancel()
            startPolling()
            intent = HoverIntent()
        } else {
            stopPolling()
            closeSoon()
        }
    }

    private var busy: Bool { model.pinned || model.dropTargeted || menuOpen || (model.tab == .focus && FocusTasks.shared.holding) }
    /// Closes the island if the pointer has left it and nothing is keeping it open.
    func closeSoon() {
        guard model.mode == .expanded, !inside, !busy else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.busy else { return }
            self.collapse()
        }
        collapseWork?.cancel(); collapseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32, execute: work)
    }

    /// Opens for a pointer that has come to rest, not for one on its way to a tab or a menu.
    private func considerOpening(_ p: CGPoint) {
        guard P.hoverExpand, model.mode != .expanded, Date() > suppressHoverUntil, NSEvent.pressedMouseButtons == 0 else { return }
        let pill = pillRect
        if intent.wants(p, across: pill.minX...pill.maxX, top: screen.frame.maxY, peeking: model.displayMode == .peek, now: ProcessInfo.processInfo.systemUptime) { expand(pinned: false) }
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
        collapseWork?.cancel()
        model.orderTabs()
        if model.mode != .expanded {
            // Open on whatever matters right now, unless the person just picked a tab.
            if !model.userChoseTab {
                var tab = model.peek == .device ? IslandTab.devices : (model.peek == .activity ? .today : model.relevantTab)
                if model.peek == nil, tab != .today, Help.announce() { tab = .help }
                if !tab.available { tab = .home }
                if model.tab != tab { model.tab = tab }
            }
            model.clearPeek()
            LiveCenter.shared.dismissVisible()
            withAnimation(Motion.pick(Motion.grow)) { model.mode = .expanded; if model.tab != .help { Tips.shared.consider() } }
            haptic(.levelChange)
        }
        if pinned { model.pinned = true }
        panel.ignoresMouseEvents = false
        setFullscreenHidden(false)
        if still == nil, !panel.isOnActiveSpace { revealOverFullscreen() }
    }

    func open(_ wanted: IslandTab, pinned: Bool = true) {
        let tab = wanted.available ? wanted : .home
        model.tab = tab
        model.userChoseTab = true
        expand(pinned: pinned)
        if pinned && (tab == .focus || tab == .today) { panel.makeKey() }
    }

    /// When the note or clipboard window closes, AppKit hands the keyboard to the notch, which has
    /// nothing to type in while it's closed. This passes it on to the app you were in.
    func passKeyboardOn() { if model.mode != .expanded { panel.yieldKeyboard() } }

    /// A right click doesn't bring the keyboard to the island by itself.
    func takeKeyboard() { panel.makeKey() }

    func toggle() {
        if model.mode == .expanded { return collapse() }
        if Help.announce() { return open(.help) }
        open(model.tab == .help ? model.relevantTab : model.tab)
    }

    func collapse() {
        collapseWork?.cancel()
        guard model.mode == .expanded else { return }
        let wasKey = panel.isKeyWindow
        withAnimation(Motion.pick(Motion.shrink)) {
            model.mode = .compact
            model.pinned = false
        }
        Tips.shared.hide(); Help.closed()
        Activities.shared.lightShelf()
        model.userChoseTab = false
        suppressHoverUntil = Date().addingTimeInterval(0.5)
        if wasKey { panel.yieldKeyboard() }
        if !inside { panel.ignoresMouseEvents = true }
    }

    // MARK: gestures

    private func scroll(_ event: NSEvent) {
        guard P.gestures, event.momentumPhase.isEmpty else { return }
        if model.mode == .expanded && (model.tab == .recent || model.tab == .clips || model.tab == .shelf || model.tab == .today || model.tab == .devices) { return }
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
                scrollConsumed = true; Tips.used("swipe")
                Players.shared.skip(scrollX < 0 ? .next : .previous)
                haptic(.alignment)
                withAnimation(Motion.pick(Motion.morph)) { model.nudge = 0 }
            }
        } else if model.mode == .expanded && model.tab == .focus && FocusCard.scrolls {
            return
        } else if model.mode == .expanded && model.tab == .media && Players.shared.scrolls {
            return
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
        add(nc, NSMenu.didBeginTrackingNotification) { IslandController.shared?.menuOpen = true }
        add(nc, NSMenu.didEndTrackingNotification) { IslandController.shared?.menuOpen = false; IslandController.shared?.closeSoon() }
        add(ws, NSWorkspace.activeSpaceDidChangeNotification) { IslandController.shared?.collapse(); IslandController.shared?.scheduleFullscreenCheck(); SpacesModel.shared.arrived() }
        add(ws, NSWorkspace.didActivateApplicationNotification) { IslandController.shared?.scheduleFullscreenCheck() }
        add(ws, NSWorkspace.willSleepNotification) { IslandController.shared?.collapse() }
        add(ws, NSWorkspace.didWakeNotification) {
            IslandController.shared?.layout(); MediaEngine.shared.retry()
            IslandController.shared?.scheduleFullscreenCheck()
        }
        // The display went dark without locking (or before it locks): veil it now, lift it on wake.
        add(ws, NSWorkspace.screensDidSleepNotification) { LivingLight.shared.cover() }
        add(ws, NSWorkspace.screensDidWakeNotification) {
            LivingLight.lock.screenLit()
            if !LockCards.isLocked { LivingLight.shared.uncover() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { MainActor.assumeIsolated { LivingLight.shared.failsafe() } }
        }
        add(dnc, Notification.Name("com.apple.screenIsLocked")) { IslandController.shared?.setLocked(true) }
        add(dnc, Notification.Name("com.apple.screenIsUnlocked")) { IslandController.shared?.setLocked(false) }
    }

    private func setLocked(_ value: Bool) {
        locked = value
        if !value { LivingLight.lock.finish() }
        if value { collapse(); panel.orderOut(nil); LivingLight.shared.cover() }
        else { layout(); LivingLight.shared.uncover(); panel.orderFrontRegardless(); keepStill() }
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
        keepStill()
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
        // Below a notch neither clue works: the window starts under it and the menu bar still counts as there.
        let fs = SpacesModel.isFullScreen(Self.displayID(screen)) || coveredFully || (!menuBarShowing && coveredTop && !alwaysHidesMenuBar)
        fullscreen = fs
        if P.alwaysVisible { setSpansFullscreen(true) }
        // Never hide it out from under the pointer.
        setFullscreenHidden(fs && !P.alwaysVisible && model.mode != .expanded && !inside)
    }

    private func setFullscreenHidden(_ hide: Bool) {
        guard hide != hiddenForFullscreen else { return }
        hiddenForFullscreen = hide
        if still != nil { return fade(to: hide ? 0 : 1) }   // over every desktop, so fading is all it takes
        if !spansFullscreen && !panel.isOnActiveSpace {
            // A full-screen Space the island isn't part of: nothing to hide, and it only comes when asked for.
            if !hide && fullscreen { revealOverFullscreen() }
            return
        }
        fade(to: hide ? 0 : 1) { [weak self] in
            guard let self, self.hiddenForFullscreen else { return }
            // Out of sight, so step out of this Space. The island then waits on the desktop,
            // fully drawn, and is already there while the desktop slides in.
            self.setSpansFullscreen(false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                if self.hiddenForFullscreen, !self.panel.isOnActiveSpace { self.panel.alphaValue = 1 }
            }
        }
    }

    private func fade(to alpha: CGFloat, then done: @escaping @MainActor () -> Void = {}) {
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = Motion.reduceMotion ? 0 : 0.18
            panel.animator().alphaValue = alpha
        }, completionHandler: { MainActor.assumeIsolated { done() } })
    }

    private var still: StillSpace?   // nil: macOS didn't allow it, so the island rides on the desktops as before
    private var triedStill = false
    private func keepStill() {
        if !triedStill, panel.isVisible {
            triedStill = true
            if let space = StillSpace(), space.hold(panel) { still = space }
        }
        panel.still = still?.hold(panel) ?? false
    }
    private var spansFullscreen = false
    private static func behavior(_ spans: Bool) -> NSWindow.CollectionBehavior {
        [.canJoinAllSpaces, .stationary, .ignoresCycle, spans ? .fullScreenAuxiliary : .fullScreenNone]
    }
    /// macOS ignores a direct switch between the two. Going by way of a single Space, for a moment, works
    /// without taking the window off screen. Call it while the island can't be seen.
    private func setSpansFullscreen(_ on: Bool) {
        guard still == nil, on != spansFullscreen else { return }   // changing this would put it back on the desktops
        spansFullscreen = on
        panel.collectionBehavior = on ? [.moveToActiveSpace, .fullScreenAuxiliary] : [.fullScreenNone]
        if on && !locked { panel.orderFrontRegardless() }
        DispatchQueue.main.asyncAfter(deadline: .now() + (on ? 0.03 : 0.1)) { [weak self] in
            guard let self, self.spansFullscreen == on else { return }
            self.panel.collectionBehavior = Self.behavior(on)
            if on && !self.locked { self.panel.orderFrontRegardless() }
        }
    }
    private func revealOverFullscreen() {
        hiddenForFullscreen = false
        guard !spansFullscreen else { return }
        panel.alphaValue = 0
        setSpansFullscreen(true)
        fade(to: 1)
    }

    // MARK: debug snapshots (developer builds: `defaults write app.veylit.mac debugURLs -bool YES`)

    var debugState: String { "still=\(still?.holds(panel) ?? false) fullscreen=\(fullscreen) hidden=\(hiddenForFullscreen) spans=\(spansFullscreen) here=\(panel.isOnActiveSpace) alpha=\(panel.alphaValue) inside=\(inside) playing=\(MediaModel.shared.playing) elapsed=\(String(format: "%.1f", MediaModel.shared.elapsed()))" }

    /// The very first open has to load fonts, symbols and controls, which showed as a hitch.
    /// Laying the open island out once, and closing it again before anything reaches the screen, gets that done early.
    func warmUp() {
        guard model.mode == .compact, !model.hovering, model.tab != .drop else { return }
        var still = Transaction(); still.disablesAnimations = true
        withTransaction(still) { model.mode = .expanded }
        host.layoutSubtreeIfNeeded()
        withTransaction(still) { model.mode = .compact }
        host.layoutSubtreeIfNeeded()
    }

    /// How long the main thread is busy opening each tab, and searching the clipboard.
    func bench() -> String {
        func ms(_ n: Int, _ before: () -> Void = {}, _ work: () -> Void) -> String {
            var all: [Double] = []
            for _ in 0..<n { before(); let t = CACurrentMediaTime(); work(); all.append((CACurrentMediaTime() - t) * 1000) }
            let first = all[0]; all.sort()
            return String(format: "first %.1f  median %.1f  worst %.1f ms", first, all[n / 2], all[n - 1])
        }
        func draw() { host.layoutSubtreeIfNeeded(); host.displayIfNeeded(); CATransaction.flush() }
        var out = ""
        for tab in IslandTab.allCases {
            out += "\(tab.title): " + ms(15, { model.mode = .compact; model.tab = tab; draw() }, { model.mode = .expanded; draw() }) + "\n"
        }
        model.mode = .compact
        let clips = ClipboardModel.shared, was = clips.query
        out += "Clipboard search (\(clips.items.count) items): " + ms(15, { clips.query = clips.query == "the" ? "th" : "the" }, { for _ in 0..<3 { _ = clips.filtered } })
        clips.query = was
        return out
    }

    /// A folder of numbered pictures, 30 a second, of the top of the canvas.
    func film(to folder: String, seconds: Double) {
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let area = NSRect(x: (canvas.width - 380) / 2, y: host.isFlipped ? 0 : canvas.height - 70, width: 380, height: 70)
        var n = 0, last = CACurrentMediaTime()
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [host] t in
            MainActor.assumeIsolated {
                n += 1
                let pet = PetStage.shared.canvas, now = CACurrentMediaTime()
                if Double(n) > seconds * 30 { pet?.wake(); return t.invalidate() }
                pet?.stop(); pet?.play(min(0.05, now - last)); last = now       // works with the screen off, too
                guard let rep = host.bitmapImageRepForCachingDisplay(in: area) else { return }
                host.cacheDisplay(in: area, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder + String(format: "/%04d.png", n)))
            }
        }
        RunLoop.main.add(t, forMode: .common)
    }

    func snapshot(to path: String) {
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}

/// Works out whether a pointer over the closed island means to open it, or one over a tab to read its name.
struct HoverIntent {
    static let pause = 0.26
    private var at: CGPoint?, since = 0.0

    /// The very top edge is a place you throw the pointer to, so it opens fast. Lower down, where tabs and
    /// menus sit just behind, it has to stop first. The few points of slack at the sides never open it.
    mutating func wants(_ p: CGPoint, across: ClosedRange<CGFloat>, top: CGFloat, peeking: Bool, now: Double) -> Bool {
        guard across.contains(p.x) else { at = nil; return false }
        guard let last = at else { at = p; since = now; return false }
        let thrown = p.y >= top - 2
        if hypot(p.x - last.x, p.y - last.y) > (thrown ? 24 : 3) { at = p; since = now; return false }
        return now - since >= (thrown ? 0.1 : peeking ? 0.12 : Self.pause)
    }
}
