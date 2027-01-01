// Settings › Privacy & Lock Screen.

import AppKit
import ApplicationServices
import CoreBluetooth
import EventKit
import SwiftUI

struct PrivacyPane: View {
    @AppStorage("autoPrivacyShare") private var share = true
    @AppStorage("autoPrivacyMirror") private var mirror = true
    @AppStorage("autoPrivacyCamera") private var camera = false
    @AppStorage("lockCards") private var lockCards = true
    @AppStorage("lockTitles") private var lockTitles = true
    @AppStorage("shareAnonymousStats") private var shareStats = true
    var body: some View {
        let privacy = Activities.shared.privacy, lock = LockCards.shared
        SettingsForm {
            Section {
                LabeledContent("Right now") { Text(privacy ? (PrivacyGuard.shared.reason.map { "On · \($0)" } ?? "On") : "Off") }
                Button(privacy ? "Turn Privacy Off" : "Turn Privacy On") {
                    PrivacyGuard.shared.manualToggle(); withAnimation { Activities.shared.privacy.toggle() }
                }
                .setting("Turn Privacy On")
            } header: { GroupTitle("Privacy mode") } footer: {
                Caption("Hides song titles, notes, meetings and alerts, and pauses clipboard history. ⌃⌥P turns it on and off.")
            }
            Section {
                SettingToggle("My screen is being shared", isOn: $share)
                SettingToggle("I'm presenting", detail: "With display mirroring", isOn: $mirror)
                SettingToggle("My camera is on", isOn: $camera)
            } header: { GroupTitle("Turn it on automatically when") } footer: {
                Caption("Screen sharing is detected for macOS Screen Sharing and Zoom, Webex and Teams screen shares. Browser-based sharing may not be detected — use ⌃⌥P.")
            }
            Section {
                SettingToggle("Show Veylit on the lock screen", detail: "What's playing, or your focus timer or alarm, without unlocking.", plays: .lockScreen, isOn: $lockCards)
                    .onChange(of: lockCards) { _, _ in lock.reconcile() }
                SettingToggle("Show song titles", isOn: $lockTitles).disabled(!lockCards)
                LabeledContent("Status") { Text(lock.status) }
            } header: { GroupTitle("Lock screen") } footer: {
                Caption("Uses a private macOS window layer, so a future update could turn it off. Veylit never touches your password or sign-in.")
            }
            Section {
                LockToggle(title: "Clipboard history", place: .clips)
                LockToggle(title: "Notes", place: .notes).disabled(!IslandSwitch.isOn(.notes))
            } header: { GroupTitle("Ask for Touch ID to open") } footer: {
                Caption("Asks for Touch ID or your Mac's password before opening them. One yes lasts five minutes, or until your Mac locks. macOS does the check; Veylit never sees your fingerprint or password.")
            }
            PermissionsSection()
            Section {
                LabeledContent("Saved now") { Text("\(ClipboardModel.shared.items.count) copies, \(RecentsModel.shared.actions.count) to undo") }
                Button("Clear Everything (Keep Pinned)", role: .destructive) { ClipboardModel.shared.clear(keepPinned: true); RecentsModel.shared.clear() }
                    .setting("Clear Everything (Keep Pinned)")
                PaneLink("Files you sent and devices", .drop, at: "Remembered devices")
                SettingToggle("Count this Mac anonymously", isOn: $shareStats)
            } header: { GroupTitle("Your data") } footer: {
                Caption("Once a day Veylit sends a random ID, its version, the macOS version and the chip type, so we know how many Macs use it. Nothing about you or what you do.")
            }
        }
    }
}

// MARK: Permissions

/// The pages of System Settings where macOS keeps what it lets Veylit do.
enum SystemSettings: String {
    case calendars = "Calendars", automation = "Automation", bluetooth = "Bluetooth", localNetwork = "LocalNetwork"
    static func open(_ page: SystemSettings) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(page.rawValue)")!)
    }
}

private struct PermissionsSection: View {
    var body: some View {
        let live = LiveCenter.shared
        Section {
            AccessibilityRow(reason: "Pastes for you, changes desktop and reads Live Activities.")
            PermissionRow(title: "Calendar", reason: "Shows your next meeting.", allowed: EKEventStore.authorizationStatus(for: .event) == .fullAccess) { CalendarButton() }
            PermissionRow(title: "Notifications", reason: live.permission) { Button("Turn On…") { live.enableNotifications() } }
            PermissionRow(title: "Bluetooth", reason: "Shows your headphones, and finds PCs for Drop.", allowed: CBManager.authorization == .allowedAlways) { open(.bluetooth) }
            PermissionRow(title: "Screen Recording", reason: "Shows pictures of your desktops.", allowed: SpacePictures.allowed) { Button("Allow…") { SpacePictures.ask() } }
            PermissionRow(title: "Automation", reason: "Controls what's playing, and saves to Apple Notes.") { open(.automation) }
            PermissionRow(title: "Local Network", reason: "Sends files with Drop.") { open(.localNetwork) }
        } header: { GroupTitle("Permissions") } footer: {
            Caption("macOS asks when a feature first needs one. It doesn't tell Veylit what you chose for Automation and Local Network.")
        }
    }

    private func open(_ page: SystemSettings) -> some View { Button("Open System Settings…") { SystemSettings.open(page) } }
}

private struct PermissionRow<Action: View>: View {
    let title: String, reason: String
    var allowed = false
    @ViewBuilder let action: Action
    var body: some View {
        LabeledContent {
            if allowed { Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green) } else { action }
        } label: {
            Text(title)
            Text(reason)
        }
        .setting(title)
    }
}

struct AccessibilityRow: View {
    var reason: String
    @State private var trusted = AXIsProcessTrusted()
    var body: some View {
        PermissionRow(title: "Accessibility", reason: reason, allowed: trusted) {
            Button("Allow…") {
                _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
            }
        }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in trusted = AXIsProcessTrusted() }
    }
}

private struct LockToggle: View {
    let title: String, place: Unlock.Place
    @State private var on: Bool
    init(title: String, place: Unlock.Place) { self.title = title; self.place = place; _on = State(initialValue: place.on) }
    var body: some View {
        SettingToggle(title, isOn: Binding(get: { on }, set: { want in Unlock.shared.set(place, on: want) { on = $0 } }))
    }
}
