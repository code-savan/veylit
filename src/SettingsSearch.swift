// Finding a setting by its name, by the name it had before, or by an everyday word.

import SwiftUI

struct Setting: Identifiable {
    let pane: SettingsPane, title: String
    /// Other names for it, never shown.
    var words = ""
    /// The row on its page, when it isn't called like the result.
    var row: String?

    var id: String { "\(pane.rawValue)/\(title)" }
    var target: String { row ?? title }
    var path: String { pane.isUnderTabs ? "Tabs › \(pane.title)" : pane.title }

    private func matches(_ typed: [Substring], in text: String) -> Bool {
        let words = text.split { !$0.isLetter && !$0.isNumber }
        return typed.allSatisfy { word in
            words.contains { $0.range(of: word, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }

    /// The ones whose title matches come first.
    @MainActor static func find(_ text: String) -> [Setting] {
        let typed = text.split { !$0.isLetter && !$0.isNumber }
        guard !typed.isEmpty else { return [] }
        let byTitle = all.filter { $0.matches(typed, in: $0.title) }
        let byOther = all.filter { !$0.matches(typed, in: $0.title) && $0.matches(typed, in: "\($0.title) \($0.path) \($0.words)") }
        return byTitle + byOther
    }

    @MainActor static var all: [Setting] {
        let shown = SettingsPane.underTabs.map {
            Setting(pane: $0, title: "Show \($0.title) in the island", words: "hide turn on off enable disable remove tab \(contents($0))", row: "Show in the island")
        }
        return shown + listed.filter { $0.title != "Place of the tabs" || IslandModel.shared.meetsNotch }
    }

    private static func contents(_ pane: SettingsPane) -> String {
        switch pane {
        case .focus: return "timer tasks pomodoro"
        case .today: return "alarm calendar meetings"
        case .spaces: return "my spaces"
        case .drop: return "veylit send files windows android"
        case .notes: return "floating"
        case .media: return "music"
        default: return ""
        }
    }

    static let listed: [Setting] = [
        .init(pane: .general, title: "Open Veylit at login", words: "start startup launch boot"),
        .init(pane: .general, title: "Show tips", words: "tip now and then help"),
        .init(pane: .general, title: "Show the island on", words: "display monitor screen external"),
        .init(pane: .general, title: "Show over full-screen apps", words: "stay visible fullscreen video"),
        .init(pane: .general, title: "Check for updates automatically", words: "version upgrade"),
        .init(pane: .general, title: "Download and install them", words: "updates version upgrade"),
        .init(pane: .general, title: "About", words: "version github source licence license support"),
        .init(pane: .general, title: "Reset Settings…", words: "default restore"),

        .init(pane: .tabs, title: "Order of the tabs", words: "move arrange sort drag reorder"),
        .init(pane: .tabs, title: "Now Playing first while something plays", words: "order music"),
        .init(pane: .tabs, title: "When the island opens, show", words: "default tab opening start first last"),
        .init(pane: .tabs, title: "Place of the tabs", words: "when open layout beside below notch"),

        .init(pane: .appearance, title: "Style", words: "notch liquid glass floating theme look"),
        .init(pane: .appearance, title: "Size when open", words: "compact regular small big"),
        .init(pane: .appearance, title: "Width", words: "size narrow resting closed"),
        .init(pane: .appearance, title: "Show the time when nothing's happening", words: "clock hour idle macs without a notch"),
        .init(pane: .appearance, title: "Pet", words: "animal cat dog wolf parrot bunny rabbit penguin"),
        .init(pane: .appearance, title: "Let it go for walks", words: "pet animal stroll"),
        .init(pane: .appearance, title: "Show light effects on the screen", words: "living light glow animation let the react to your mac"),
        .init(pane: .appearance, title: "When you plug in or unplug", words: "light plugging and unplugging charger charging power battery"),
        .init(pane: .appearance, title: "Also on the lock screen", words: "light charging"),
        .init(pane: .appearance, title: "Even if the screen is off", words: "to show it then turn off again light up a dark screen charging"),
        .init(pane: .appearance, title: "When your Mac wakes or unlocks", words: "light waking and unlocking sleep"),
        .init(pane: .appearance, title: "Wake animation", words: "light silk"),
        .init(pane: .appearance, title: "When headphones connect or the battery is low", words: "light airpods connecting and"),
        .init(pane: .appearance, title: "When you copy, undo or use the Shelf", words: "light copying and pulse"),

        .init(pane: .gestures, title: "Open the island by", words: "resting the pointer on it clicking hover click pointing"),
        .init(pane: .gestures, title: "Swipe with two fingers", words: "open close gestures finger swipes skip songs"),
        .init(pane: .gestures, title: "Trackpad vibration", words: "haptic gentle feedback"),
        .init(pane: .gestures, title: "Keyboard shortcuts", words: "floating note keys hotkey control option space"),

        .init(pane: .alerts, title: "Volume", words: "sound hud indicator"),
        .init(pane: .alerts, title: "Display brightness", words: "screen hud indicator"),
        .init(pane: .alerts, title: "Charging", words: "battery power hud"),
        .init(pane: .alerts, title: "Headphones and devices connecting", words: "airpods bluetooth show when they connect"),
        .init(pane: .alerts, title: "New song", words: "peek when a starts music track"),
        .init(pane: .alerts, title: "Next meeting, half an hour before", words: "show the when it's within calendar event reminder"),
        .init(pane: .alerts, title: "macOS notifications", words: "sample alert alerts turn on"),
        .init(pane: .alerts, title: "Show other apps' banners in the island", words: "notifications mirror"),
        .init(pane: .alerts, title: "Allow alerts from Shortcuts", words: "to post and activities veylit url automation"),

        .init(pane: .privacy, title: "Turn Privacy On", words: "hide mode", row: "Privacy mode"),
        .init(pane: .privacy, title: "My screen is being shared", words: "or watched zoom teams sharing"),
        .init(pane: .privacy, title: "I'm presenting", words: "display mirroring projector"),
        .init(pane: .privacy, title: "My camera is on", words: "webcam video call"),
        .init(pane: .privacy, title: "Show Veylit on the lock screen", words: "locked card"),
        .init(pane: .privacy, title: "Show song titles", words: "lock screen music"),
        .init(pane: .privacy, title: "Ask for Touch ID to open", words: "history password fingerprint lock clipboard notes"),
        .init(pane: .privacy, title: "Accessibility", words: "permission allow"),
        .init(pane: .privacy, title: "Calendar", words: "permission allow"),
        .init(pane: .privacy, title: "Notifications", words: "permission allow"),
        .init(pane: .privacy, title: "Bluetooth", words: "permission allow"),
        .init(pane: .privacy, title: "Screen Recording", words: "permission allow"),
        .init(pane: .privacy, title: "Automation", words: "permission allow"),
        .init(pane: .privacy, title: "Local Network", words: "permission allow wifi"),
        .init(pane: .privacy, title: "Clear Everything (Keep Pinned)", words: "delete erase history your data"),
        .init(pane: .privacy, title: "Count this Mac anonymously", words: "statistics telemetry analytics tracking"),

        .init(pane: .clips, title: "Save what I copy", words: "keep clipboard history record"),
        .init(pane: .clips, title: "Search the text in copied images", words: "find words inside ocr picture"),
        .init(pane: .clips, title: "Show previews of copied links", words: "website url"),
        .init(pane: .clips, title: "Show where each copy came from", words: "remember copies source"),
        .init(pane: .clips, title: "Keep history for", words: "days hours duration"),
        .init(pane: .clips, title: "Clear Copies (Keep Pinned)", words: "delete erase history"),

        .init(pane: .recent, title: "Save what I close and move", words: "remember record history"),
        .init(pane: .recent, title: "Keep history for", words: "days hours duration"),
        .init(pane: .recent, title: "Clear the Undo List", words: "delete erase history"),

        .init(pane: .shelf, title: "Clear the shelf after an hour", words: "empty delete files"),

        .init(pane: .media, title: "Show sound bars", words: "audio visualizer waveform music"),
        .init(pane: .media, title: "Keep them still for browser sound", words: "bars in visualizer browsers youtube"),
        .init(pane: .media, title: "Hide browser videos and music when the island is closed", words: "playback in compact youtube chrome safari"),
        .init(pane: .media, title: "Reconnect", words: "connection spotify fix"),

        .init(pane: .today, title: "Show my next meeting in this tab", words: "calendar up next"),
        .init(pane: .today, title: "Use Google Calendar", words: "add account gmail"),
        .init(pane: .today, title: "Show iPhone Live Activities", words: "phone rides deliveries scores"),

        .init(pane: .spaces, title: "Drag a window to the notch to take it to another desktop", words: "move spaces"),
        .init(pane: .spaces, title: "Show a picture of each desktop", words: "small thumbnail spaces"),

        .init(pane: .drop, title: "Find nearby devices automatically", words: "look for discover"),
        .init(pane: .drop, title: "Connect using", words: "veylit wifi bluetooth network"),
        .init(pane: .drop, title: "Tell me when files are sent", words: "show a send finishes notification"),
        .init(pane: .drop, title: "Send by Bluetooth to paired PCs", words: "file transfer windows"),
        .init(pane: .drop, title: "Send with a download link", words: "links qr code browser"),
        .init(pane: .drop, title: "Links stop working after", words: "expire download"),
        .init(pane: .drop, title: "Show only devices I've used", words: "sent to before hidden"),
        .init(pane: .drop, title: "Remembered devices", words: "all forget"),
        .init(pane: .drop, title: "Keep a list of sent files", words: "transfer history"),

        .init(pane: .notes, title: "Open with", words: "start with new last note"),
        .init(pane: .notes, title: "Save notes in Apple Notes", words: "to sync icloud"),
    ]
}

/// What the sidebar lists while you type.
struct SettingsResults: View {
    let text: String
    var body: some View {
        let found = Setting.find(text)
        if found.isEmpty { Text("No settings found").foregroundStyle(.secondary) }
        ForEach(found) { setting in
            Button { SettingsModel.shared.open(setting.pane, at: setting.target) } label: {
                Label {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(setting.title).foregroundStyle(Color.primary).lineLimit(2)
                        Caption(setting.path)
                    }
                } icon: { PaneIcon(pane: setting.pane) }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}
