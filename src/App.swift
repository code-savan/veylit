// App lifecycle: menu-bar item, global shortcuts, URL actions, settings window.

import AppKit
import CoreBluetooth
import IOBluetooth
import SwiftUI
import Carbon
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var shared: AppDelegate?
    private var island: IslandController?
    private var settingsWindow: NSWindow?
    private var statusItem: NSStatusItem?
    private var clock: Timer?
    private let hotKeys = HotKeys()
    private var showedWindowOnLaunch = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(handleOpenApplication(_:withReplyEvent:)),
                                                     forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEOpenApplication))
    }

    private let dropServices = DropServices()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let knownUser = P.bool("onboarded", false) || P.defaults.object(forKey: "updateLastChecked") != nil
        Module.launched(knownUser: knownUser); Help.launched(knownUser: knownUser)
        let env = ProcessInfo.processInfo.environment
        island = env["VEYLIT_SKIP_PANEL"] == nil ? IslandController() : nil
        SecondPlayer.shared.start()
        MediaEngine.shared.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.island?.warmUp() }
        if env["VEYLIT_SKIP_MONITOR"] == nil { SystemMonitor.shared.start(); SystemMonitor.shared.refreshAudio() }
        if env["VEYLIT_SKIP_CAL"] == nil { CalendarEngine.shared.start() }
        LiveCenter.shared.start()
        Activities.shared.restoreShelf()
        _ = FocusTasks.shared
        if env["VEYLIT_SKIP_BT"] == nil { BluetoothEngine.shared.start() }
        ClipboardModel.shared.start()
        PetStage.shared.schedule(first: true)
        RecentsModel.shared.start()
        PrivacyGuard.shared.start(); WindowDrag.shared.sync(); Unlock.shared.watch()
        NSApp.servicesProvider = dropServices
        NSUpdateDynamicServices()
        if env["VEYLIT_SKIP_UPDATES"] == nil { Updater.shared.start() }
        if env["VEYLIT_SKIP_STATS"] == nil { Stats.shared.start() }

        // One gentle 1 Hz clock for timers and alarms. Views that show live
        // time use their own TimelineViews, so this never redraws the island.
        let t = Timer(timeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated {
                Activities.shared.tick()
                LiveCenter.shared.tick()
            }
        }
        t.tolerance = 0.2
        RunLoop.main.add(t, forMode: .common)
        clock = t

        if P.launchAtLogin && Bundle.main.bundleURL.path.hasPrefix("/Applications/") && SMAppService.mainApp.status == .notRegistered {
            syncLaunchAtLogin(true)
        }
        setupStatusItem()
        hotKeys.start()
        VeylitShortcuts.updateAppShortcutParameters()
    }

    // A manual launch sends "open application"; show settings the first time
    // only when Veylit isn't set to start at login.
    @objc private func handleOpenApplication(_ event: NSAppleEventDescriptor, withReplyEvent: NSAppleEventDescriptor) {
        DispatchQueue.main.async {
            guard let me = AppDelegate.shared, !me.showedWindowOnLaunch else { return }
            me.showedWindowOnLaunch = true
            if !P.launchAtLogin && !P.bool("onboarded", false) { P.set(true, "onboarded"); Tour.show() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { openSettings(); return true }
    func applicationWillTerminate(_ notification: Notification) {
        Updater.shared.installOnQuitIfReady()
        MediaEngine.shared.stop(); Players.shared.stop(); Activities.shared.awake = false
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
                NSColor.black.set()
                let pill = NSBezierPath(roundedRect: NSRect(x: 1.5, y: 5.5, width: 15, height: 7), xRadius: 3.5, yRadius: 3.5)
                pill.lineWidth = 1.4; pill.stroke()
                NSBezierPath(ovalIn: NSRect(x: 10.6, y: 7.6, width: 2.8, height: 2.8)).fill()
                return true
            }
            image.isTemplate = true
            button.image = image
            button.setAccessibilityLabel("Veylit")
        }
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, _ key: String = "") { let m = menu.addItem(withTitle: title, action: action, keyEquivalent: key); m.target = self }
        add("Show Island", #selector(showIsland))
        add("Clipboard History", #selector(showClipboard))
        add("Undo Last Close or Move", #selector(undoLast))
        add("Open a Note", #selector(quickNote))
        add("Start Focus (25 min)", #selector(startFocus))
        add("Privacy Mode", #selector(togglePrivacy))
        for (i, shortcut) in ["⌃⌥Space", "⌃⌥V", "⌃⌥Z", "⌃⌥N", "", "⌃⌥P"].enumerated() where !shortcut.isEmpty {
            // Show the global shortcuts as hints beside each item.
            let attributed = NSMutableAttributedString(string: menu.items[i].title + "  ")
            attributed.append(NSAttributedString(string: shortcut, attributes: [.foregroundColor: NSColor.tertiaryLabelColor]))
            menu.items[i].attributedTitle = attributed
        }
        menu.addItem(.separator())
        add("Check for Updates…", #selector(checkForUpdates))
        add("Take the Tour", #selector(showTour))
        add("Settings…", #selector(openSettingsAction), ",")
        menu.addItem(.separator())
        add("Quit Veylit", #selector(quit), "q")
        item.menu = menu
        statusItem = item
    }

    @objc private func openSettingsAction() { openSettings() }
    @objc private func checkForUpdates() {
        if case .ready = Updater.shared.state { Updater.shared.installAndRelaunch(); return }
        Updater.shared.check(userInitiated: true)
        openSettings(pane: .about)
    }

    func openSettings(pane: SettingsPane? = nil) {
        if let pane { SettingsRoot.initialPane = pane; resetSettingsWindow() }
        if settingsWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 540),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "Veylit"
            w.titlebarAppearsTransparent = true
            w.toolbarStyle = .unified
            w.contentView = NSHostingView(rootView: SettingsRoot())
            w.setContentSize(NSSize(width: 760, height: 540))
            w.center()
            w.isReleasedWhenClosed = false
            // Without this, a menu bar app's window opens on top of whatever app is
            // full screen. This sends it to the desktop, and macOS follows it there.
            w.collectionBehavior = [.managed, .fullScreenNone]
            w.setFrameAutosaveName("VeylitSettings")
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func resetSettingsWindow() { settingsWindow?.close(); settingsWindow = nil }

    func snapshotSettings(to path: String) {
        guard let view = settingsWindow?.contentView?.superview ?? settingsWindow?.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme == "veylit" {
            switch url.host {
            case "timer": Activities.shared.start(); island?.open(.focus)
            case "alarm": island?.open(.today)
            case "notify": LiveCenter.shared.receive(url)
            case "activity": LiveCenter.shared.receiveActivity(url)
            case "clipboard": ClipboardController.shared.show()
            case "shelf": island?.open(.shelf)
            case "note": NoteWindow.shared.show()
            case "recent": island?.open(.recent)
            case "clips": if P.clipsTab { island?.open(.clips) }
            case "spaces": if P.spaces { island?.open(.spaces) }
            case "drop":
                // veylit://drop?path=/Users/me/file.pdf&path=…  stages files and opens Drop.
                let paths = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.filter { $0.name == "path" }.compactMap(\.value) ?? []
                if P.drop { DropModel.shared.stage(paths.map { URL(fileURLWithPath: $0) }); island?.open(.drop) }
            case "privacy": PrivacyGuard.shared.manualToggle(); Activities.shared.privacy = true
            case "settings": openSettings()
            case "debug": if P.bool("debugURLs", false) { Debug.handle(url) }
            default: island?.open(IslandModel.shared.tab)
            }
        }
    }

    @objc func showIsland() { if IslandModel.shared.mode != .expanded { island?.toggle() } }
    @objc func undoLast() { RecentsModel.shared.undoLast() }
    @objc func showTour() { Tour.show() }
    func syncHotKeys() { hotKeys.sync() }
    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard item.action == #selector(quickNote) else { return true }
        item.toolTip = P.notes ? nil : "Notes is turned off in Settings."
        return P.notes
    }

    @objc func quickNote() { NoteWindow.shared.toggle() }
    @objc func startFocus() { Activities.shared.start(); island?.open(.focus) }
    @objc func togglePrivacy() { PrivacyGuard.shared.manualToggle(); withAnimation(Motion.smooth) { Activities.shared.privacy.toggle() } }
    @objc func showClipboard() { ClipboardController.shared.toggle() }
    @objc func quit() { NSApp.terminate(nil) }

    func syncLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't change Open at Login"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
        P.set(SMAppService.mainApp.status == .enabled, "launchAtLogin")
    }
}

// MARK: - Global shortcuts (⌃⌥Space, ⌃⌥N, ⌃⌥P, ⌃⌥V, ⌃⌥Z)

final class HotKeys {
    private var handler: EventHandlerRef?
    private var keys: [UInt32: EventHotKeyRef] = [:]

    static func perform(_ id: UInt32) {
        Task { @MainActor in
            switch id {
            case 1: IslandController.shared?.toggle()
            case 2: NoteWindow.shared.toggle()
            case 3: PrivacyGuard.shared.manualToggle(); withAnimation(Motion.smooth) { Activities.shared.privacy.toggle() }
            case 4: ClipboardController.shared.toggle()
            case 5: RecentsModel.shared.undoLast()
            default: break
            }
        }
    }

    /// The test copy adds ⇧⌘, so it never answers for the real one.
    private static let modifiers = UInt32(controlKey | optionKey) | (P.testCopy ? UInt32(shiftKey | cmdKey) : 0)

    func start() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            HotKeys.perform(id.id)
            return noErr
        }, 1, &spec, nil, &handler)
        sync()
    }

    /// A shortcut that's switched off is given back, so other apps can have it.
    func sync() {
        for (id, key) in [(UInt32(1), UInt32(kVK_Space)), (2, UInt32(kVK_ANSI_N)), (3, UInt32(kVK_ANSI_P)), (4, UInt32(kVK_ANSI_V)), (5, UInt32(kVK_ANSI_Z))] {
            let wanted = id != 2 || P.notes
            if !wanted, let ref = keys.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
            guard wanted, keys[id] == nil else { continue }
            var ref: EventHotKeyRef?
            if RegisterEventHotKey(key, Self.modifiers, EventHotKeyID(signature: 0x56594C54, id: id), GetApplicationEventTarget(), 0, &ref) == noErr, let ref { keys[id] = ref }
        }
    }

    deinit { for key in keys.values { UnregisterEventHotKey(key) }; if let handler { RemoveEventHandler(handler) } }
}

// MARK: - Developer helpers
// Enable with: defaults write app.veylit.mac debugURLs -bool YES
// Then e.g.  open "veylit://debug/demo"   or   open "veylit://debug/snapshot?path=/tmp/island.png&mode=expanded&tab=media"

@MainActor
enum Debug {
    static func handle(_ url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func q(_ name: String) -> String? { items.first { $0.name == name }?.value }
        let model = IslandModel.shared
        if let solid = q("solid") { DebugFlags.solidGlass = solid == "1" }
        if let tab = q("tab").flatMap(IslandTab.init(rawValue:)) { model.tab = tab; model.userChoseTab = true }
        if let style = q("style").flatMap(IslandStyle.init(rawValue:)) { model.setStyle(style); IslandController.shared?.layout() }
        if let hud = q("hud") {
            model.showHUD(hud == "brightness" ? .brightness : (hud == "battery" ? .battery : .volume), value: Double(q("value") ?? "0.6") ?? 0.6, charging: true, seconds: 60)
        }
        switch q("mode") {
        case "expanded": model.clearPeek(); model.mode = .expanded; model.pinned = true
        case "peek": model.mode = .compact; model.showPeek(.track, seconds: 60)
        case "compact": model.mode = .compact; model.clearPeek()
        default: break
        }
        switch url.path {
        case "/demo":
            demoMedia(playing: q("playing") != "0")
            if let other = q("second") { SecondPlayer.shared.heard("com.spotify.client", title: other, artist: "Bonobo", state: "Playing") }
        case "/clear": MediaModel.shared.active = false; MediaModel.shared.playing = false
        case "/notice": LiveCenter.shared.post(title: q("title") ?? "Your export is ready", detail: q("detail") ?? "Sample alert", kind: q("kind") ?? "preview", notify: false)
        case "/files":
            let files = (q("paths") ?? "").split(separator: ",").map { URL(fileURLWithPath: String($0)) }
            Activities.shared.files = files.filter { FileManager.default.fileExists(atPath: $0.path) }
        case "/activity":
            LiveCenter.shared.upsertActivity(LiveActivity(id: "demo", app: q("app") ?? "Uber", symbol: q("symbol") ?? "car.fill",
                                                          title: q("title") ?? "Tunde is arriving", detail: q("detail") ?? "Toyota Corolla · 4 min away",
                                                          progress: q("progress").flatMap(Double.init), source: .iphone))
        case "/endactivity": LiveCenter.shared.endActivity("demo")
        case "/device":
            let d = BTDevice(id: "demo", name: q("name") ?? "Eric's AirPods Pro", kind: .airpodsPro, connected: true, single: nil, left: 82, right: 76, caseLevel: 54)
            DevicesModel.shared.lastConnected = d
            if !DevicesModel.shared.devices.contains(where: { $0.id == "demo" }) { DevicesModel.shared.devices.insert(d, at: 0) }
            if q("peek") != "0" { model.showPeek(.device, seconds: 60) }
        case "/privacy":
            withAnimation { Activities.shared.privacy = q("on") != "0" }
            if q("on") != "0" { model.showPeek(.privacy, seconds: 60) }
        case "/clips":
            DebugFlags.solidGlass = q("solid") == "1"
            ClipboardController.shared.show()
            if let i = q("select").flatMap(Int.init) { ClipboardModel.shared.selection = i }
            if let path = q("path") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { ClipboardController.shared.snapshot(to: path) }
            }
        case "/light":
            switch q("play") {
            case "unplug": LivingLight.shared.play(.unplug)
            case "wake": LivingLight.shared.play(.wake(q("style").flatMap(WakeStyle.init(rawValue:)) ?? .silk))
            case "glow": LivingLight.shared.play(.glow(warm: q("warm") == "1"))
            default: LivingLight.shared.previewPower()
            }
        case "/tourframes":
            guard let scene = TourScene(rawValue: q("scene") ?? ""), let path = q("path") else { break }
            let fps = Double(q("fps") ?? "") ?? 0
            if let wall = q("wall").flatMap({ NSImage(contentsOfFile: $0) }) { TourWallpaper.picture = wall }
            let times = fps > 0 ? (0..<Int(scene.length * fps)).map { Double($0) / fps } : (q("at") ?? "").split(separator: ",").compactMap { Double($0) }
            Tour.frames(of: scene, at: times, to: path, scale: CGFloat(Double(q("scale") ?? "") ?? 2))
        case "/tour": Tour.show(); if let path = q("path") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { Tour.snapshot(to: path, step: Int(q("step") ?? "0") ?? 0, after: Double(q("after") ?? "") ?? 1.6, scene: TourScene(rawValue: q("scene") ?? "")) } }
        case "/note":
            NoteWindow.shared.show()
            if q("sidebar") != nil { NotesModel.shared.sidebar = q("sidebar") == "1" }
            if let path = q("path") { DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { NoteWindow.shared.snapshot(to: path) } }
        case "/bench": if let path = q("path") { try? (IslandController.shared?.bench() ?? "").write(toFile: path, atomically: true, encoding: .utf8) }
        case "/state":
            // What each floating window says about itself, to check the shortcuts against.
            guard let path = q("path") else { break }
            let lines = NSApp.windows.filter { $0 is NSPanel && $0.isVisible }.map { "\(type(of: $0)) key=\($0.isKeyWindow) space=\($0.isOnActiveSpace) seen=\($0.occlusionState.contains(.visible)) alpha=\($0.alphaValue)" }
            try? (["app active=\(NSApp.isActive) front=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "none") clips=\(ClipboardModel.shared.visible) mode=\(model.mode)"] + lines).joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        case "/undo": RecentsModel.shared.undoLast()
        case "/toggle": HotKeys.perform(1)
        case "/hideclips": ClipboardController.shared.hide()
        case "/drop":
            // Stage files, and optionally add a receiver at host:port (e.g. the
            // simulated PC from tests/DropTests.swift --simulate-pc).
            let files = (q("paths") ?? "").split(separator: ",").map { URL(fileURLWithPath: String($0)) }
            if !files.isEmpty { DropModel.shared.stage(files) }
            if let host = q("host") { DropModel.shared.addDebugDevice(name: q("name") ?? "SIMULATED-PC", host: host, port: UInt16(q("port") ?? "5040") ?? 5040, type: Int(q("type") ?? "15") ?? 15) }
            if let port = q("phoneport").flatMap(UInt16.init) { DropModel.shared.addDebugPhone(name: q("name") ?? "Test Phone", host: q("phonehost") ?? "127.0.0.1", port: port) }
            if q("invite") == "1" { DropModel.shared.invitePhone() }
            if q("guide") != nil { DropModel.shared.showGuide(q("guide") == "setup" ? .setup : .notFound, phone: q("guide") == "phone") }
            if q("send") == "1", let d = DropModel.shared.devices.first { DropModel.shared.send(to: d) }
            if q("link") == "1" { DropModel.shared.shareLink() }
            if q("drag") != nil { model.dropTargeted = true; model.dragZone = q("drag") == "shelf" ? .shelf : .drop }
            if q("drag") == "off" { model.dropTargeted = false }
            if let path = q("probe") {
                // Lists a paired computer's Bluetooth services (read-only SDP query).
                Task { @MainActor in
                    var out = ""
                    for d in (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []) where d.deviceClassMajor == 1 {
                        let addr = d.addressString ?? ""
                        out += "\(d.name ?? "?") \(addr) connected=\(d.isConnected())\n"
                        let r = await DropProbe.services(address: addr)
                        out += r + "\n"
                    }
                    if out.isEmpty { out = "no paired computers; Bluetooth authorization=\(CBManager.authorization.rawValue), paired total=\((IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice])?.map { "\($0.name ?? "?") major=\($0.deviceClassMajor)" } ?? [])" }
                    try? out.write(toFile: path, atomically: true, encoding: .utf8)
                }
            }
            if let path = q("linkurl") { try? (DropModel.shared.link?.url.absoluteString ?? "").write(toFile: path, atomically: true, encoding: .utf8) }
            if let path = q("pane") {
                // Render the Drop settings pane offscreen (the real window's sidebar can't be cached).
                let host = NSHostingView(rootView: DropPane().frame(width: 600, height: 1500))
                let w = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: 600, height: 1500), styleMask: [.borderless], backing: .buffered, defer: false)
                w.contentView = host; w.orderFront(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                        host.cacheDisplay(in: host.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                    }
                    w.orderOut(nil)
                }
            }
        case "/state":
            let path = q("path") ?? NSTemporaryDirectory() + "veylit-state.txt"
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                try? (IslandController.shared?.debugState ?? "no island").write(toFile: path, atomically: true, encoding: .utf8)
            }
        case "/focus": Activities.shared.start(minutes: Int(q("minutes") ?? "25") ?? 25)
        case "/pet":
            if q("awake") == "1" { DebugFlags.awake = true }
            if let on = q("notch") { DebugFlags.notch = on == "1"; IslandController.shared?.layout() }
            if let kind = q("kind") { withAnimation(Motion.pick(Motion.morph)) { PetStage.shared.choose(PetKind(rawValue: kind)) } }
            if q("visit") == "1" { PetStage.shared.tryVisit(force: true) }
            if let path = q("film") { IslandController.shared?.film(to: path, seconds: Double(q("seconds") ?? "5") ?? 5) }
            if let path = q("frames") { try? "\(PetStage.shared.canvas?.frames ?? -1) \(PetStage.shared.floor)".write(toFile: path, atomically: true, encoding: .utf8) }
        case "/endfocus": Activities.shared.reset()
        case "/snapshot":
            let path = q("path") ?? NSTemporaryDirectory() + "veylit-island.png"
            DispatchQueue.main.asyncAfter(deadline: .now() + (Double(q("delay") ?? "0.9") ?? 0.9)) { IslandController.shared?.snapshot(to: path) }
        case "/lock":
            DebugFlags.solidGlass = q("solid") == "1"
            let path = q("path") ?? NSTemporaryDirectory() + "veylit-lock.png"
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { q("render") == "1" ? LockCards.shared.render(to: path) : LockCards.shared.snapshot(to: path) }
        case "/settings":
            if let pane = q("pane").flatMap(SettingsPane.init(rawValue:)) { SettingsRoot.initialPane = pane; AppDelegate.shared?.resetSettingsWindow() }
            AppDelegate.shared?.openSettings()
            if let path = q("path") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { AppDelegate.shared?.snapshotSettings(to: path) }
            }
        default: break
        }
    }

    static func demoMedia(playing: Bool) {
        let m = MediaModel.shared
        let art = NSImage(size: NSSize(width: 300, height: 300), flipped: false) { rect in
            NSGradient(colors: [NSColor(srgbRed: 0.98, green: 0.36, blue: 0.42, alpha: 1), NSColor(srgbRed: 0.42, green: 0.22, blue: 0.86, alpha: 1)])?.draw(in: rect, angle: -45)
            NSColor.white.withAlphaComponent(0.85).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 110, dy: 110)).fill()
            return true
        }
        m.title = "Midnight City"; m.artist = "M83"; m.album = "Hurry Up, We're Dreaming"
        m.bundleID = "com.apple.Music"; m.appName = "Music"
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Music") { m.appIcon = NSWorkspace.shared.icon(forFile: url.path) }
        m.artwork = art
        if let accent = art.islandAccent() { m.accentNS = accent; m.accent = Color(nsColor: accent) }
        m.duration = 244; m.elapsedBase = 62; m.stamp = Date(); m.rate = playing ? 1 : 0
        m.active = true; m.playing = playing; m.trackKey = "demo"
    }
}
