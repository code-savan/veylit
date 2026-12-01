// Settings window, laid out like System Settings: a sidebar of panes, each a
// grouped form.

import AppKit
import SwiftUI
import ServiceManagement

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, island, media, activities, alerts, lockScreen, about
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: return "General"
        case .island: return "Island"
        case .media: return "Media & HUDs"
        case .activities: return "Activities"
        case .alerts: return "Alerts"
        case .lockScreen: return "Lock Screen"
        case .about: return "About"
        }
    }
    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .island: return "capsule.fill"
        case .media: return "play.circle.fill"
        case .activities: return "square.grid.2x2.fill"
        case .alerts: return "bell.badge.fill"
        case .lockScreen: return "lock.fill"
        case .about: return "info.circle.fill"
        }
    }
    var tint: Color {
        switch self {
        case .general: return .gray
        case .island: return .black
        case .media: return .pink
        case .activities: return .blue
        case .alerts: return .red
        case .lockScreen: return .indigo
        case .about: return .gray
        }
    }
}

struct SettingsRoot: View {
    static var initialPane: SettingsPane = .general
    @State private var pane: SettingsPane? = SettingsRoot.initialPane
    var body: some View {
        NavigationSplitView {
            List(SettingsPane.allCases, selection: $pane) { item in
                Label {
                    Text(item.title)
                } icon: {
                    Image(systemName: item.symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(item.tint.gradient))
                }
                .tag(item)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(200)
        } detail: {
            Group {
                switch pane ?? .general {
                case .general: GeneralPane()
                case .island: IslandPane()
                case .media: MediaPane()
                case .activities: ActivitiesPane()
                case .alerts: AlertsPane()
                case .lockScreen: LockPane()
                case .about: AboutPane()
                }
            }
            .navigationTitle((pane ?? .general).title)
        }
        .frame(minWidth: 720, minHeight: 500)
    }
}

private struct PaneHeader: View {
    var symbol: String
    var tint: Color
    var title: String
    var detail: String
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 26, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(tint.gradient))
            Text(title).font(.system(size: 17, weight: .bold))
            Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }
}

private struct GeneralPane: View {
    @AppStorage("preferredDisplay") private var display = "automatic"
    @AppStorage("alwaysVisible") private var alwaysVisible = false
    @AppStorage("haptics") private var haptics = true
    @State private var launch = SMAppService.mainApp.status == .enabled
    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 60, height: 60)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Veylit").font(.system(size: 20, weight: .bold))
                        Text("The island for your Mac. Music, focus, files and what's next — right where you look.").font(.system(size: 12)).foregroundStyle(.secondary)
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
                LabeledContent("Quick note") { Text("⌃⌥N").monospaced() }
                LabeledContent("Privacy mode") { Text("⌃⌥P").monospaced() }
                LabeledContent("Close") { Text("Esc").monospaced() }
            }
        }
        .formStyle(.grouped)
    }
}

private struct IslandPane: View {
    @AppStorage("hoverExpand") private var hover = true
    @AppStorage("idleClock") private var clock = false
    @AppStorage("trackPeek") private var peek = true
    @AppStorage("gestures") private var gestures = true
    var body: some View {
        Form {
            Section { PaneHeader(symbol: "capsule.fill", tint: .black, title: "The island", detail: "Hover to open it, or click to keep it open. Two-finger swipe left or right to change songs, down to open, up to close.") }
            Section("Behaviour") {
                Toggle("Open when the pointer rests on it", isOn: $hover)
                Toggle("Peek when a new song starts", isOn: $peek)
                Toggle("Swipe gestures", isOn: $gestures)
            }
            Section("Macs without a notch") {
                Toggle("Show the time in the island when idle", isOn: $clock)
                Text("On Macs without a notch Veylit draws a virtual one in the same place, so it always feels like part of the display.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Button("Show the island") { IslandController.shared?.open(.media) }
            }
        }
        .formStyle(.grouped)
    }
}

private struct MediaPane: View {
    @AppStorage("hudVolume") private var volume = true
    @AppStorage("hudBrightness") private var brightness = true
    @AppStorage("hudBattery") private var battery = true
    var body: some View {
        Form {
            Section { PaneHeader(symbol: "play.circle.fill", tint: .pink, title: "Now Playing", detail: "Works with Music, Spotify, Podcasts, browsers and most players. The island shows which app is playing.") }
            Section("Status in the island") {
                Toggle("Volume", isOn: $volume)
                Toggle("Display brightness", isOn: $brightness)
                Toggle("Charging", isOn: $battery)
                Text("Veylit shows these alongside macOS's own indicators; it doesn't replace them.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Connection") {
                LabeledContent("Status") { Text(MediaModel.shared.error ?? (MediaModel.shared.active ? "Playing from \(MediaModel.shared.appName)" : "Ready")).foregroundStyle(.secondary) }
                Button("Reconnect") { MediaEngine.shared.retry() }
            }
        }
        .formStyle(.grouped)
    }
}

private struct ActivitiesPane: View {
    @AppStorage("showCalendar") private var calendar = true
    @AppStorage("clearShelf") private var clearShelf = true
    var body: some View {
        let cal = CalendarModel.shared
        Form {
            Section { PaneHeader(symbol: "square.grid.2x2.fill", tint: .blue, title: "Activities", detail: "Focus timer, Shelf, Quick Note and Up Next. Everything stays on this Mac.") }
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
            Section("Shelf") {
                Toggle("Clear the shelf after an hour", isOn: $clearShelf)
                Text("The shelf only keeps shortcuts. Your files never move.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct AlertsPane: View {
    @AppStorage("mirrorBanners") private var mirror = false
    @AppStorage("allowLocalAlerts") private var local = false
    var body: some View {
        let live = LiveCenter.shared
        Form {
            Section { PaneHeader(symbol: "bell.badge.fill", tint: .red, title: "Alerts", detail: "Alarms, finished focus sessions, meetings about to start and low battery appear in the island.") }
            Section("Notifications") {
                LabeledContent("macOS notifications") { Text(live.permission).foregroundStyle(.secondary).lineLimit(2) }
                Button("Turn On Notifications…") { live.enableNotifications() }
            }
            Section("More sources") {
                Toggle("Show other apps' banners in the island", isOn: $mirror)
                if mirror {
                    Text(live.bridgeStatus).font(.caption).foregroundStyle(.secondary)
                    Button("Grant Accessibility Access…") { live.requestBannerAccess() }
                }
                Toggle("Allow alerts from Shortcuts (veylit://notify)", isOn: $local)
            }
            Section("Try it") {
                HStack {
                    Button("Show a sample alert") { live.post(title: "Your export is ready", detail: "A sample alert from Veylit", kind: "preview", notify: false) }
                    Button("Ring an alarm in 10 seconds") { live.setAlarm(Date().addingTimeInterval(10)) }.disabled(live.alarmDate != nil || live.alarmRinging)
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct LockPane: View {
    @AppStorage("lockCards") private var enabled = true
    @AppStorage("lockTitles") private var titles = true
    var body: some View {
        Form {
            Section { PaneHeader(symbol: "lock.fill", tint: .indigo, title: "Lock Screen", detail: "See what's playing and control it without unlocking. When nothing is playing, you'll see your focus timer or alarm.") }
            Section {
                Toggle("Show Veylit on the lock screen", isOn: $enabled).onChange(of: enabled) { _, _ in LockCards.shared.reconcile() }
                Toggle("Show song titles", isOn: $titles).disabled(!enabled)
                LabeledContent("Status") { Text(LockCards.shared.status).foregroundStyle(.secondary) }
                Button("Preview on the desktop") { LockCards.shared.preview() }
            }
            Section {
                Text("Uses a private macOS window layer, so a future macOS update could turn it off. Veylit never touches your password or sign-in.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct AboutPane: View {
    var body: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 112, height: 112)
                .shadow(color: .black.opacity(0.2), radius: 12, y: 6)
            Text("Veylit").font(.system(size: 28, weight: .bold))
            Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.0")").foregroundStyle(.secondary)
            Text("A Dynamic Island for your Mac. Local, private and open source.")
                .font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, 4)
            HStack(spacing: 10) {
                Link("Media engine (BSD-3)", destination: URL(string: "https://github.com/ungive/mediaremote-adapter")!)
                Text("·").foregroundStyle(.tertiary)
                Link("SkyLightWindow (MIT)", destination: URL(string: "https://github.com/Lakr233/SkyLightWindow")!)
            }
            .font(.system(size: 11)).padding(.top, 8)
            Spacer()
            Text("Veylit is MIT licensed. No accounts, no tracking, no servers.").font(.system(size: 11)).foregroundStyle(.tertiary).padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
