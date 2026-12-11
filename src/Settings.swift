// Settings window, laid out like System Settings: a sidebar of panes, each a
// grouped form.

import AppKit
import SwiftUI
import ServiceManagement

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, island, media, today, devices, drop, clipboard, privacy, lockScreen, about
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: return "General"
        case .island: return "Island"
        case .media: return "Now Playing"
        case .today: return "Today & Alerts"
        case .devices: return "Devices"
        case .drop: return "Drop"
        case .clipboard: return "Clipboard"
        case .privacy: return "Privacy"
        case .lockScreen: return "Lock Screen"
        case .about: return "About"
        }
    }
    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .island: return "capsule.fill"
        case .media: return "play.fill"
        case .today: return "calendar"
        case .devices: return "headphones"
        case .drop: return "paperplane.fill"
        case .clipboard: return "doc.on.clipboard.fill"
        case .privacy: return "hand.raised.fill"
        case .lockScreen: return "lock.fill"
        case .about: return "info.circle.fill"
        }
    }
    var tint: Color {
        switch self {
        case .general: return .gray
        case .island: return Color(white: 0.15)
        case .media: return .pink
        case .today: return .red
        case .devices: return .blue
        case .drop: return .cyan
        case .clipboard: return .orange
        case .privacy: return .indigo
        case .lockScreen: return .purple
        case .about: return .gray
        }
    }
}

struct SettingsRoot: View {
    static var initialPane: SettingsPane = .general
    @State private var pane: SettingsPane? = SettingsRoot.initialPane
    var body: some View {
        NavigationSplitView {
            List(selection: $pane) {
                Section { ForEach([SettingsPane.general, .island]) { row($0) } }
                Section { ForEach([SettingsPane.media, .today, .devices, .drop, .clipboard]) { row($0) } }
                Section { ForEach([SettingsPane.privacy, .lockScreen, .about]) { row($0) } }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(210)
        } detail: {
            Group {
                switch pane ?? .general {
                case .general: GeneralPane()
                case .island: IslandPane()
                case .media: MediaPane()
                case .today: TodayPane()
                case .devices: DevicesPane()
                case .drop: DropPane()
                case .clipboard: ClipboardPane()
                case .privacy: PrivacyPane()
                case .lockScreen: LockPane()
                case .about: AboutPane()
                }
            }
            .navigationTitle((pane ?? .general).title)
        }
        .frame(minWidth: 760, minHeight: 540)
    }

    private func row(_ item: SettingsPane) -> some View {
        Label {
            Text(item.title)
        } icon: {
            Image(systemName: item.symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(item.tint.gradient))
        }
        .tag(item)
    }
}

struct PaneHeader: View {
    var pane: SettingsPane
    var detail: String
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: pane.symbol).font(.system(size: 26, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 58, height: 58)
                .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(pane.tint.gradient))
            Text(pane.title).font(.system(size: 17, weight: .bold))
            Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }
}

private struct AccessibilityRow: View {
    var reason: String
    @State private var trusted = AXIsProcessTrusted()
    var body: some View {
        LabeledContent {
            if trusted { Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            else {
                Button("Allow…") {
                    _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Accessibility")
                Text(reason).font(.caption).foregroundStyle(.secondary)
            }
        }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in trusted = AXIsProcessTrusted() }
    }
}

// MARK: General

private struct GeneralPane: View {
    @AppStorage("preferredDisplay") private var display = "automatic"
    @AppStorage("alwaysVisible") private var alwaysVisible = false
    @AppStorage("haptics") private var haptics = true
    @State private var launch = SMAppService.mainApp.status == .enabled
    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 62, height: 62)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Veylit").font(.system(size: 20, weight: .bold))
                        Text("The island for your Mac. Music, focus, files and what's next, right where you look.").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
            Section {
                Toggle("Open Veylit at login", isOn: $launch)
                    .onChange(of: launch) { _, value in AppDelegate.shared?.syncLaunchAtLogin(value); launch = SMAppService.mainApp.status == .enabled }
                Toggle("Gentle trackpad feedback", isOn: $haptics)
            }
            Section("Display") {
                Picker("Show the island on", selection: $display) {
                    Text("Automatic (built-in display)").tag("automatic")
                    ForEach(NSScreen.screens, id: \.self) { screen in
                        Text(screen.localizedName).tag(String(IslandController.displayID(screen)))
                    }
                }
                .onChange(of: display) { _, _ in IslandController.shared?.layout() }
                Toggle("Stay visible over full-screen apps", isOn: $alwaysVisible)
                    .onChange(of: alwaysVisible) { _, _ in IslandController.shared?.scheduleFullscreenCheck() }
            }
            Section("Keyboard") {
                LabeledContent("Open or close the island") { Text("⌃⌥Space").monospaced() }
                LabeledContent("Clipboard history") { Text("⌃⌥V").monospaced() }
                LabeledContent("Quick note") { Text("⌃⌥N").monospaced() }
                LabeledContent("Privacy mode") { Text("⌃⌥P").monospaced() }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: Island

private struct IslandPane: View {
    @AppStorage("hoverExpand") private var hover = true
    @AppStorage("idleClock") private var clock = false
    @AppStorage("trackPeek") private var peek = true
    @AppStorage("gestures") private var gestures = true
    @State private var style = P.style
    var body: some View {
        Form {
            Section("Style") {
                HStack(spacing: 12) {
                    ForEach(IslandStyle.allCases) { s in
                        StyleOption(style: s, selected: style == s) {
                            style = s
                            IslandModel.shared.setStyle(s)
                            IslandController.shared?.layout()
                            IslandController.shared?.open(IslandModel.shared.tab, pinned: false)
                        }
                    }
                }
                .padding(.vertical, 6)
            }
            Section("Behaviour") {
                Toggle("Open when the pointer rests on it", isOn: $hover)
                Toggle("Peek when a new song starts", isOn: $peek)
                Toggle("Two-finger swipes (skip songs, open, close)", isOn: $gestures)
            }
            Section("Macs without a notch") {
                Toggle("Show the time when nothing's happening", isOn: $clock)
                Text("Veylit draws a virtual notch in the same place, so it always feels like part of the display.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// A small live drawing of each island style.
private struct StyleOption: View {
    let style: IslandStyle
    let selected: Bool
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                ZStack(alignment: .top) {
                    LinearGradient(colors: [Color(red: 0.35, green: 0.42, blue: 0.75), Color(red: 0.75, green: 0.45, blue: 0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Rectangle().fill(Color.white.opacity(0.25)).frame(height: 9)
                    preview
                }
                .frame(width: 150, height: 86)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(selected ? Color.accentColor : Color.primary.opacity(hover ? 0.25 : 0.1), lineWidth: selected ? 2.5 : 1))
                VStack(spacing: 1) {
                    Text(style.title).font(.system(size: 12, weight: .semibold))
                    Text(style.detail).font(.system(size: 10.5)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(width: 150)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .scaleEffect(hover && !selected ? 1.02 : 1)
        .animation(Motion.snappy, value: hover)
    }

    @ViewBuilder private var preview: some View {
        switch style {
        case .notch:
            IslandShape(flare: 3, radius: 9).fill(Color.black).frame(width: 96, height: 30)
                .overlay(alignment: .top) { HStack { Circle().fill(.pink).frame(width: 7, height: 7); Spacer(); Capsule().fill(.mint).frame(width: 9, height: 4) }.padding(.horizontal, 10).padding(.top, 4) }
        case .glass:
            IslandShape(flare: 3, radius: 12).fill(Color.black.opacity(0.45)).background(.ultraThinMaterial, in: IslandShape(flare: 3, radius: 12))
                .overlay(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .center).clipShape(IslandShape(flare: 3, radius: 12)))
                .frame(width: 110, height: 52)
        case .floating:
            Capsule().fill(Color.black.opacity(0.5)).background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.35), lineWidth: 0.6))
                .frame(width: 92, height: 14).padding(.top, 3)
                .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
        }
    }
}

// MARK: Now Playing

private struct MediaPane: View {
    @AppStorage("hudVolume") private var volume = true
    @AppStorage("hudBrightness") private var brightness = true
    @AppStorage("hudBattery") private var battery = true
    var body: some View {
        Form {
            Section { PaneHeader(pane: .media, detail: "Works with Music, Spotify, Podcasts, browsers and most players. The island shows which app is playing.") }
            Section("Show in the island") {
                Toggle("Volume", isOn: $volume)
                Toggle("Display brightness", isOn: $brightness)
                Toggle("Charging", isOn: $battery)
                Text("These appear alongside macOS's own indicators; Veylit doesn't replace them.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Connection") {
                LabeledContent("Status") { Text(MediaModel.shared.error ?? (MediaModel.shared.active ? "Playing from \(MediaModel.shared.appName)" : "Ready")).foregroundStyle(.secondary) }
                Button("Reconnect") { MediaEngine.shared.retry() }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: Today & Alerts

private struct TodayPane: View {
    @AppStorage("showCalendar") private var calendar = true
    @AppStorage("mirrorBanners") private var mirror = false
    @AppStorage("allowLocalAlerts") private var local = false
    @AppStorage("iphoneActivities") private var iphone = true
    @AppStorage("clearShelf") private var clearShelf = true
    var body: some View {
        let cal = CalendarModel.shared, live = LiveCenter.shared
        Form {
            Section { PaneHeader(pane: .today, detail: "Your next meeting with a one-click Join, alarms, iPhone Live Activities, and alerts that matter.") }
            Section("Up Next") {
                Toggle("Show my next meeting", isOn: $calendar).onChange(of: calendar) { _, _ in CalendarEngine.shared.refresh() }
                LabeledContent("Calendar") { Text(cal.status).foregroundStyle(.secondary).lineLimit(2) }
                if !cal.connected {
                    Button(cal.denied ? "Open Privacy Settings…" : "Connect Calendar…") {
                        if cal.denied, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") { NSWorkspace.shared.open(url) }
                        else { CalendarEngine.shared.connect() }
                    }
                }
            }
            Section {
                Toggle("Show iPhone Live Activities", isOn: $iphone)
                AccessibilityRow(reason: "Lets Veylit read the Live Activities macOS shows in the menu bar.")
            } header: {
                Text("iPhone Live Activities")
            } footer: {
                Text("Rides, deliveries, scores and timers from your iPhone appear in the island when macOS shows them on this Mac (iPhone Mirroring set up). Best effort — macOS has no public API for this.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Alerts") {
                LabeledContent("macOS notifications") { Text(live.permission).foregroundStyle(.secondary).lineLimit(2) }
                Button("Turn On Notifications…") { live.enableNotifications() }
                Toggle("Show other apps' banners in the island", isOn: $mirror)
                if mirror { Text(live.bridgeStatus).font(.caption).foregroundStyle(.secondary) }
                Toggle("Allow Shortcuts to post alerts and activities", isOn: $local)
                if local {
                    Text("veylit://notify?title=…&body=…   ·   veylit://activity?id=…&title=…&detail=…&progress=0.5").font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                }
                HStack {
                    Button("Show a sample alert") { live.post(title: "Your export is ready", detail: "A sample alert from Veylit", kind: "preview", notify: false) }
                    Button("Ring an alarm in 10 seconds") { live.setAlarm(Date().addingTimeInterval(10)) }.disabled(live.alarmDate != nil || live.alarmRinging)
                }
            }
            Section("Shelf") {
                Toggle("Clear the shelf after an hour", isOn: $clearShelf)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: Devices

private struct DevicesPane: View {
    @AppStorage("bluetoothCards") private var enabled = true
    var body: some View {
        let model = DevicesModel.shared
        Form {
            Section { PaneHeader(pane: .devices, detail: "When AirPods or other Bluetooth devices connect, the island shows them with their battery. Click the battery in the island for all your devices.") }
            Section {
                Toggle("Show devices when they connect", isOn: $enabled).onChange(of: enabled) { _, v in if v { BluetoothEngine.shared.start() } }
            }
            Section("Connected") {
                if model.connected.isEmpty { Text("Nothing connected right now.").foregroundStyle(.secondary) }
                ForEach(model.connected) { d in
                    LabeledContent {
                        Text([d.left.map { "L \($0)%" }, d.right.map { "R \($0)%" }, d.caseLevel.map { "Case \($0)%" }, d.single.map { "\($0)%" }].compactMap { $0 }.joined(separator: "  ·  "))
                            .foregroundStyle(.secondary).monospacedDigit()
                    } label: { Label(d.name, systemImage: d.symbol) }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: Clipboard

private struct ClipboardPane: View {
    @AppStorage("clipboardHistory") private var enabled = true
    var body: some View {
        Form {
            Section { PaneHeader(pane: .clipboard, detail: "Press ⌃⌥V for everything you've copied. Arrow keys to choose, Return to paste, type to search.") }
            Section {
                Toggle("Keep clipboard history", isOn: $enabled)
                Button("Open Clipboard History") { ClipboardController.shared.show() }
                AccessibilityRow(reason: "Lets Veylit paste for you. Without it, clips are copied and you press ⌘V.")
            }
            Section {
                LabeledContent("Saved clips") { Text("\(ClipboardModel.shared.items.count)").foregroundStyle(.secondary) }
                Button("Clear History…", role: .destructive) { ClipboardModel.shared.clear(keepPinned: true) }
            } header: { Text("Your history") } footer: {
                Text("Stored only on this Mac. Passwords from 1Password, Bitwarden, Passwords and anything marked private are never saved, and nothing is recorded while Privacy is on.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: Privacy

private struct PrivacyPane: View {
    @AppStorage("autoPrivacyShare") private var share = true
    @AppStorage("autoPrivacyMirror") private var mirror = true
    @AppStorage("autoPrivacyCamera") private var camera = false
    var body: some View {
        Form {
            Section { PaneHeader(pane: .privacy, detail: "Privacy hides song titles, notes, meetings and alerts, and pauses clipboard history. Veylit can turn it on for you.") }
            Section("Turn Privacy on automatically when") {
                Toggle("My screen is being shared or watched", isOn: $share)
                Toggle("I'm presenting (display mirroring)", isOn: $mirror)
                Toggle("My camera is on", isOn: $camera)
            }
            Section {
                LabeledContent("Right now") {
                    Text(Activities.shared.privacy ? (PrivacyGuard.shared.reason.map { "On · \($0)" } ?? "On") : "Off").foregroundStyle(.secondary)
                }
                Button(Activities.shared.privacy ? "Turn Privacy Off" : "Turn Privacy On") {
                    PrivacyGuard.shared.manualToggle(); withAnimation { Activities.shared.privacy.toggle() }
                }
            } footer: {
                Text("Screen sharing is detected for macOS Screen Sharing and Zoom, Webex and Teams screen shares. Browser-based sharing may not be detected — use ⌃⌥P.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: Lock Screen

private struct LockPane: View {
    @AppStorage("lockCards") private var enabled = true
    @AppStorage("lockTitles") private var titles = true
    var body: some View {
        Form {
            Section { PaneHeader(pane: .lockScreen, detail: "See what's playing and control it without unlocking. When nothing is playing, you'll see your focus timer or alarm.") }
            Section {
                Toggle("Show Veylit on the lock screen", isOn: $enabled).onChange(of: enabled) { _, _ in LockCards.shared.reconcile() }
                Toggle("Show song titles", isOn: $titles).disabled(!enabled)
                LabeledContent("Status") { Text(LockCards.shared.status).foregroundStyle(.secondary) }
                Button("Preview on the desktop") { LockCards.shared.preview() }
            } footer: {
                Text("Uses a private macOS window layer, so a future update could turn it off. Veylit never touches your password or sign-in.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: About

private struct AboutPane: View {
    @AppStorage("updateAutoCheck") private var autoCheck = true
    @AppStorage("updateAutoDownload") private var autoDownload = true
    @AppStorage("shareAnonymousStats") private var shareStats = true
    var body: some View {
        let u = Updater.shared
        VStack(spacing: 10) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 112, height: 112)
                .shadow(color: .black.opacity(0.2), radius: 12, y: 6)
            Text("Veylit").font(.system(size: 28, weight: .bold))
            Text("Version \(Updater.currentVersion)").foregroundStyle(.secondary)
            Text("A Dynamic Island for your Mac. Local, private and open source.")
                .font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, 4)
            UpdateBox().padding(.top, 10)
            HStack(spacing: 16) {
                Toggle("Check for updates automatically", isOn: $autoCheck)
                Toggle("Download and install them", isOn: $autoDownload).disabled(!autoCheck)
            }
            .toggleStyle(.checkbox).font(.system(size: 12)).padding(.top, 2)
            Toggle("Count this Mac anonymously", isOn: $shareStats)
                .toggleStyle(.checkbox).font(.system(size: 12))
                .help("Once a day Veylit sends a random ID, its version, the macOS version and the chip type, so we know how many Macs use it. Nothing about you or what you do.")
            HStack(spacing: 10) {
                Link("Source on GitHub", destination: URL(string: "https://github.com/code-savan/veylit")!)
                Text("·").foregroundStyle(.tertiary)
                Link("Support Veylit", destination: URL(string: "https://selar.com/showlove/veylit?currency=USD")!)
                Text("·").foregroundStyle(.tertiary)
                Link("Media engine (BSD-3)", destination: URL(string: "https://github.com/ungive/mediaremote-adapter")!)
                Text("·").foregroundStyle(.tertiary)
                Link("SkyLightWindow (MIT)", destination: URL(string: "https://github.com/Lakr233/SkyLightWindow")!)
            }
            .font(.system(size: 11)).padding(.top, 8)
            Spacer()
            Text("MIT licensed. No accounts, no ads, nothing about you leaves this Mac. Update checks ask GitHub once a day; the anonymous count sends a random ID and version numbers.")
                .multilineTextAlignment(.center).frame(maxWidth: 520)
                .font(.system(size: 11)).foregroundStyle(.tertiary).padding(.bottom, 16)
            let _ = u.state
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Update status with one clear action.
private struct UpdateBox: View {
    var body: some View {
        let u = Updater.shared
        HStack(spacing: 10) {
            switch u.state {
            case .checking:
                ProgressView().controlSize(.small); Text("Checking for updates…").foregroundStyle(.secondary)
            case .downloading(let p):
                ProgressView(value: p).frame(width: 140); Text("Downloading update…").foregroundStyle(.secondary)
            case .available(let v):
                Text("Veylit \(v) is available.")
                Button("Download") { u.download() }
            case .ready(let v):
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Veylit \(v) is ready.")
                Button("Restart to Update") { u.installAndRelaunch() }.buttonStyle(.borderedProminent)
            case .upToDate:
                Image(systemName: "checkmark.circle").foregroundStyle(.secondary)
                Text("Veylit is up to date.").foregroundStyle(.secondary)
                Button("Check Again") { u.check(userInitiated: true) }
            case .failed(let m):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(m).foregroundStyle(.secondary).lineLimit(2)
                Button("Try Again") { u.check(userInitiated: true) }
            case .idle:
                Button("Check for Updates") { u.check(userInitiated: true) }
                if let d = u.lastChecked { Text("Last checked \(d.formatted(.relative(presentation: .named)))").foregroundStyle(.tertiary) }
            }
        }
        .font(.system(size: 12))
        .frame(height: 28)
    }
}
