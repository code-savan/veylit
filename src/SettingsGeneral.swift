// Settings › General.

import AppKit
import ServiceManagement
import SwiftUI

struct GeneralPane: View {
    @AppStorage("preferredDisplay") private var display = "automatic"
    @AppStorage("alwaysVisible") private var alwaysVisible = false
    @AppStorage("tips") private var tips = true
    @AppStorage("updateAutoCheck") private var autoCheck = true
    @AppStorage("updateAutoDownload") private var autoDownload = true
    @State private var launch = SMAppService.mainApp.status == .enabled
    @State private var resetting = false
    var body: some View {
        SettingsForm {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 62, height: 62)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Veylit").font(.system(size: 20, weight: .bold))
                        Text("The island for your Mac. Your tasks, copies and files, right where you look.").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
            Section {
                SettingToggle("Open Veylit at login", isOn: $launch)
                    .onChange(of: launch) { _, value in AppDelegate.shared?.syncLaunchAtLogin(value); launch = SMAppService.mainApp.status == .enabled }
                SettingToggle("Show tips", isOn: $tips)
            }
            Section {
                Picker("Show the island on", selection: $display) {
                    Text("Automatic (built-in display)").tag("automatic")
                    ForEach(NSScreen.screens, id: \.self) { screen in
                        Text(screen.localizedName).tag(String(IslandController.displayID(screen)))
                    }
                }
                .setting("Show the island on")
                .onChange(of: display) { _, _ in IslandController.shared?.layout() }
                SettingToggle("Show over full-screen apps", isOn: $alwaysVisible)
                    .onChange(of: alwaysVisible) { _, _ in IslandController.shared?.scheduleFullscreenCheck() }
            } header: { GroupTitle("Screen") }
            Section {
                LabeledContent("Version \(Updater.currentVersion)") { UpdateBox() }
                SettingToggle("Check for updates automatically", isOn: $autoCheck)
                SettingToggle("Download and install them", isOn: $autoDownload).disabled(!autoCheck)
            } header: { GroupTitle("Updates") }
            Section {
                Link("Source on GitHub", destination: URL(string: "https://github.com/code-savan/veylit")!)
                Link("Support Veylit", destination: URL(string: "https://www.tryveylit.com/support")!)
                Link("Media engine (BSD-3)", destination: URL(string: "https://github.com/ungive/mediaremote-adapter")!)
                Link("SkyLightWindow (MIT)", destination: URL(string: "https://github.com/Lakr233/SkyLightWindow")!)
            } header: { GroupTitle("About") } footer: {
                Caption("MIT licensed. No accounts, no ads, nothing about you leaves this Mac. Update checks ask GitHub once a day.")
            }
            Section {
                Button("Reset Settings…") { resetting = true }
                    .setting("Reset Settings…")
                    .confirmationDialog("Reset Veylit's settings?", isPresented: $resetting) {
                        Button("Reset", role: .destructive) { Preferences.resetAll() }
                    } message: {
                        Text("Now Playing, Today, Drop and Notes will be off, and the island goes back to its usual look."
                             + (DropModel.shared.activeTransfer == nil ? "" : " Files still being sent will stop."))
                    }
            } footer: {
                Caption("Your tasks, notes and copies stay, and so do your choices about privacy, history and updates.")
            }
        }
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
