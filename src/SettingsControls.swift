// Settings › Gestures & Shortcuts, and Settings › Alerts.

import SwiftUI

struct GesturesPane: View {
    @AppStorage("hoverExpand") private var hover = true
    @AppStorage("gestures") private var gestures = true
    @AppStorage("haptics") private var haptics = true
    var body: some View {
        SettingsForm {
            Section {
                Picker("Open the island by", selection: $hover) {
                    Text("Pointing at it").tag(true)
                    Text("Clicking it").tag(false)
                }
                .setting("Open the island by")
                SettingToggle("Swipe with two fingers", detail: "Skip songs, open, close", isOn: $gestures)
                SettingToggle("Trackpad vibration", plays: .vibration, isOn: $haptics)
            } header: { GroupTitle("Mouse and trackpad") }
            Section {
                shortcut("Open or close the island", "⌃⌥Space")
                shortcut("Clipboard history", "⌃⌥V")
                shortcut("Undo the last thing you closed or moved", "⌃⌥Z")
                if IslandModel.shared.modules.contains(.notes) { shortcut("Floating note", "⌃⌥N") }
                shortcut("Privacy mode", "⌃⌥P")
            } header: { GroupTitle("Keyboard shortcuts") }
        }
    }

    private func shortcut(_ title: String, _ keys: String) -> some View {
        LabeledContent(title) { Text(keys).monospaced() }.setting(title)
    }
}

struct AlertsPane: View {
    @AppStorage("hudVolume") private var volume = true
    @AppStorage("hudBrightness") private var brightness = true
    @AppStorage("hudBattery") private var battery = true
    @AppStorage("bluetoothCards") private var devices = true
    @AppStorage("trackPeek") private var song = true
    @AppStorage("idleMeeting") private var meeting = true
    @AppStorage("mirrorBanners") private var mirror = false
    @AppStorage("allowLocalAlerts") private var local = false
    var body: some View {
        let live = LiveCenter.shared, modules = IslandModel.shared.modules
        SettingsForm {
            Section {
                SettingToggle("Volume", plays: .volume, isOn: $volume)
                SettingToggle("Display brightness", plays: .brightness, isOn: $brightness)
                SettingToggle("Charging", plays: .battery, isOn: $battery)
                SettingToggle("Headphones and devices connecting", detail: "With their battery. Click the battery in the island for all your devices.", plays: .device, isOn: $devices)
                    .onChange(of: devices) { _, on in if on { BluetoothEngine.shared.start() } }
                ConnectedDevices()
                PaneLink("Light effects", .appearance, at: "Light effects")
            } header: { GroupTitle("Your Mac") } footer: {
                Caption("These appear alongside macOS's own indicators; Veylit doesn't replace them.")
            }
            Section {
                SettingToggle("New song", detail: modules.contains(.media) ? nil : "Needs the Now Playing tab.", plays: .song, enabled: modules.contains(.media), isOn: $song)
                SettingToggle("Next meeting, half an hour before", detail: modules.contains(.today) ? nil : "Needs the Today tab.", plays: .meeting, enabled: modules.contains(.today), isOn: $meeting)
            } header: { GroupTitle("Music and meetings") }
            Section {
                LabeledContent("macOS notifications") { Text(live.permission).lineLimit(2) }
                    .setting("macOS notifications")
                Button("Turn On Notifications…") { live.enableNotifications() }
                SettingToggle("Show other apps' banners in the island", isOn: $mirror)
                if mirror {
                    Caption(live.bridgeStatus)
                    if !live.bannerApps.isEmpty {
                        DisclosureGroup("Choose which apps") {
                            ForEach(live.bannerApps, id: \.self) { app in
                                Toggle(app, isOn: Binding(get: { !live.mutedApps.contains(app) }, set: { live.mute(app, !$0) }))
                            }
                        }
                    }
                }
                SettingToggle("Allow alerts from Shortcuts", isOn: $local)
                if local {
                    Text("veylit://notify?title=…&body=…   ·   veylit://activity?id=…&title=…&detail=…&progress=0.5").font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Button("Show a sample alert") { live.post(title: "Your export is ready", detail: "A sample alert from Veylit", kind: "preview", notify: false) }
            } header: { GroupTitle("Other apps") }
        }
    }
}

private struct ConnectedDevices: View {
    var body: some View {
        let connected = DevicesModel.shared.connected
        if connected.isEmpty { LabeledContent("Connected now") { Text("None") } }
        ForEach(connected) { d in
            LabeledContent {
                Text([d.left.map { "L \($0)%" }, d.right.map { "R \($0)%" }, d.caseLevel.map { "Case \($0)%" }, d.single.map { "\($0)%" }].compactMap { $0 }.joined(separator: "  ·  "))
                    .monospacedDigit()
            } label: { Label(d.name, systemImage: d.symbol) }
        }
    }
}
