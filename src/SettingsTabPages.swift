// The page of each tab in Settings, and Notes. Drop's is in DropViews.swift.

import SwiftUI

// MARK: Clipboard and Undo

struct ClipboardPane: View {
    @AppStorage("clipboardHistory") private var enabled = true
    @AppStorage("clipWords") private var words = true
    @AppStorage("clipLinkPreviews") private var previews = true
    @AppStorage("clipSources") private var sources = false
    var body: some View {
        SettingsForm {
            Section { PaneHeader(pane: .clips, detail: "What you copied, ready to paste again. ⌃⌥V opens all of it.") }
            Section { IslandSwitch(pane: .clips) }
            Section {
                SettingToggle("Save what I copy", isOn: $enabled)
                    .onChange(of: enabled) { _, _ in IslandModel.shared.tabsChanged() }
                Group {
                    SettingToggle("Search the text in copied images", isOn: $words)
                    SettingToggle("Show previews of copied links", isOn: $previews)
                    SettingToggle("Show where each copy came from", isOn: $sources)
                }
                .disabled(!enabled)
                Button("Open Clipboard History (⌃⌥V)") { ClipboardController.shared.show() }
            } header: { GroupTitle("Copies") } footer: {
                Caption("When you select a copied link, Veylit visits it to show the page or play a few quiet seconds of the video. It never signs in, keeps no cookies, and waits for your click on links that look private. Where a copy came from is kept with the copy, only on this Mac. Private browser windows are left out when Veylit can tell.")
            }
            Section {
                KeepHistoryPicker()
                LabeledContent("Saved now") { Text("\(ClipboardModel.shared.items.count) copies") }
                Button("Clear Copies (Keep Pinned)", role: .destructive) { ClipboardModel.shared.clear(keepPinned: true) }
                    .setting("Clear Copies (Keep Pinned)")
            } header: { GroupTitle("History") } footer: {
                Caption("Stored only on this Mac. Passwords from 1Password, Bitwarden, Passwords and anything marked private are never saved, and nothing is recorded while Privacy is on. Pinned copies stay until you delete them.")
            }
            Section {
                AccessibilityRow(reason: "Lets Veylit paste for you, and see page titles and file names for copies. Without it, clips are copied and you press ⌘V.")
                PaneLink("Ask for Touch ID to open", .privacy, at: "Ask for Touch ID to open")
            } header: { GroupTitle("Related") }
        }
    }
}

struct UndoPane: View {
    @AppStorage("undoHistory") private var enabled = true
    var body: some View {
        SettingsForm {
            Section { PaneHeader(pane: .recent, detail: "Apps you closed and files you moved, ready to bring back.") }
            Section { IslandSwitch(pane: .recent) }
            Section {
                SettingToggle("Save what I close and move", detail: "⌃⌥Z needs it, even when the tab is hidden.", isOn: $enabled)
                    .onChange(of: enabled) { _, _ in RecentsModel.shared.sync(); IslandModel.shared.tabsChanged() }
                KeepHistoryPicker()
                LabeledContent("Saved now") { Text("\(RecentsModel.shared.actions.count) to undo") }
                Button("Clear the Undo List", role: .destructive) { RecentsModel.shared.clear() }
                    .setting("Clear the Undo List")
            } header: { GroupTitle("History") } footer: {
                Caption("⌃⌥Z reopens the last app you quit, or puts back the last file you moved, renamed or trashed in Finder. It works for your Desktop, Documents, Downloads, Pictures, Music, Movies and iCloud Drive. Stored only on this Mac: names and places, never what's inside a file. Nothing is recorded while Privacy is on.")
            }
        }
    }
}

private struct KeepHistoryPicker: View {
    @AppStorage("historyHours") private var hours = 24.0
    var body: some View {
        Picker(selection: $hours) {
            Text("24 hours").tag(24.0); Text("7 days").tag(168.0); Text("30 days").tag(720.0)
        } label: {
            Text("Keep history for")
            Text("The same for Clipboard and Undo")
        }
        .setting("Keep history for")
        .onChange(of: hours) { _, _ in RecentsModel.shared.prune(); ClipboardModel.shared.prune() }
    }
}

// MARK: Shelf and Focus

struct ShelfPane: View {
    @AppStorage("clearShelf") private var clears = true
    var body: some View {
        SettingsForm {
            Section { PaneHeader(pane: .shelf, detail: "Drop files on the island and pick them up anywhere. Originals never move.") }
            Section { IslandSwitch(pane: .shelf) }
            Section { SettingToggle("Clear the shelf after an hour", isOn: $clears) } header: { GroupTitle("Files") }
        }
    }
}

struct FocusPane: View {
    var body: some View {
        SettingsForm {
            Section { PaneHeader(pane: .focus, detail: "A short task list, and a timer for the one you're on.") }
            Section { IslandSwitch(pane: .focus) } footer: { Caption("You choose how long a session lasts in the tab itself.") }
        }
    }
}

// MARK: Now Playing

struct MediaPane: View {
    @AppStorage("showMediaVisualizer") private var showVisualizer = true
    @AppStorage("stillBrowserVisualizer") private var stillInBrowsers = false
    var body: some View {
        @Bindable var island = IslandModel.shared
        let media = MediaModel.shared, on = island.modules.contains(.media)
        SettingsForm {
            Section { PaneHeader(pane: .media, detail: "Works with Music, Spotify, Podcasts, browsers and most players. The island shows which app is playing.") }
            Section { IslandSwitch(pane: .media) } footer: { Caption("The volume slider and sound output are in this tab too.") }
            Section {
                SettingToggle("Show sound bars", plays: .bars, enabled: on, isOn: $showVisualizer)
                SettingToggle("Keep them still for browser sound", enabled: on && showVisualizer, isOn: $stillInBrowsers)
            } header: { GroupTitle("Sound bars") } footer: {
                Caption("The browser setting includes YouTube and music sites. Hiding the bars keeps artwork and playback controls visible.")
            }
            Group {
                Section {
                    SettingToggle("Hide browser videos and music when the island is closed", isOn: $island.hideBrowserPlayback)
                } header: { GroupTitle("Browsers") } footer: {
                    Caption("Hides the browser icon, artwork, and automatic track previews. Open the island to see playback controls.")
                }
                Section {
                    LabeledContent("Status") { Text(media.error ?? (media.active ? "Playing from \(media.appName)" : "Ready")) }
                    Button("Reconnect") { MediaEngine.shared.retry() }.setting("Reconnect")
                } header: { GroupTitle("Connection") }
            }
            .disabled(!on)
            Section {
                PaneLink("New song", .alerts, at: "Music and meetings")
                PaneLink("Lock screen", .privacy, at: "Lock screen")
            } header: { GroupTitle("Related") }
        }
    }
}

// MARK: Today

struct TodayPane: View {
    @AppStorage("showCalendar") private var calendar = true
    @AppStorage("iphoneActivities") private var iphone = true
    var body: some View {
        let cal = CalendarModel.shared, live = LiveCenter.shared, on = IslandModel.shared.modules.contains(.today)
        SettingsForm {
            Section { PaneHeader(pane: .today, detail: "Your next meeting with a one-click Join, alarms, iPhone Live Activities, and alerts that matter.") }
            Section { IslandSwitch(pane: .today) }
            Section {
                SettingToggle("Show my next meeting in this tab", isOn: $calendar).onChange(of: calendar) { _, _ in CalendarEngine.shared.refresh() }
                LabeledContent("Calendar") { Text(cal.status).lineLimit(3) }
                if !cal.connected { CalendarButton() }
                LabeledContent {
                    Button("Add Account…") { CalendarEngine.addAccount() }
                } label: {
                    Text("Use Google Calendar")
                    Text("If the account is already added with Calendars on, use Connect Calendar. Otherwise choose Google, sign in, and leave Calendars on.")
                }
                .setting("Use Google Calendar")
            } header: { GroupTitle("Calendar") }
            .disabled(!on)
            Section {
                SettingToggle("Show iPhone Live Activities", isOn: $iphone).disabled(!on)
                AccessibilityRow(reason: "Lets Veylit read the Live Activities macOS shows in the menu bar.")
            } header: { GroupTitle("iPhone") } footer: {
                Caption("Rides, deliveries, scores and timers from your iPhone appear in the island when macOS shows them on this Mac (iPhone Mirroring set up). Best effort — macOS has no public API for this.")
            }
            Section {
                PaneLink("Next meeting", .alerts, at: "Music and meetings")
                Button("Ring an alarm in 10 seconds") { live.setAlarm(Date().addingTimeInterval(10)) }.disabled(!on || live.alarmPending)
            } header: { GroupTitle("Related") }
        }
    }
}

struct CalendarButton: View {
    var body: some View {
        let denied = CalendarModel.shared.denied
        Button(denied ? "Open Privacy Settings…" : "Connect Calendar…") {
            if denied { SystemSettings.open(.calendars) } else { CalendarEngine.shared.connect() }
        }
    }
}

// MARK: Desktops

struct DesktopsPane: View {
    @AppStorage("spacesDrag") private var drag = true
    @AppStorage("spacesPictures") private var pictures = false
    var body: some View {
        SettingsForm {
            Section { PaneHeader(pane: .spaces, detail: "Your desktops as a grid, with the windows on each. Click one to go there.") }
            Section { IslandSwitch(pane: .spaces) }
            Section {
                SettingToggle("Drag a window to the notch to take it to another desktop", isOn: $drag)
                    .onChange(of: drag) { _, _ in WindowDrag.shared.sync() }
                SettingToggle("Show a picture of each desktop", isOn: $pictures)
                    .onChange(of: pictures) { _, on in if on, !SpacePictures.allowed { SpacePictures.ask() }; SpacesModel.shared.look() }
                AccessibilityRow(reason: "Lets the Desktops tab change desktop.")
            } header: { GroupTitle("Windows and pictures") } footer: {
                Caption("While this is on, Veylit notices when you press and drag, so it can tell you're carrying a window to the notch. Off, it doesn't listen at all. Pictures need Screen Recording. They stay in memory on this Mac, and show each desktop as you last saw it.")
            }
            .disabled(!IslandSwitch.isOn(.spaces))
        }
    }
}

// MARK: Notes

struct NotesPane: View {
    @AppStorage("notesStart") private var start = "new"
    var body: some View {
        let m = NotesModel.shared
        SettingsForm {
            Section { PaneHeader(pane: .notes, detail: "A small floating note you can open over anything. Type, or paste a picture.") }
            Section { IslandSwitch(pane: .notes) }
            Group {
                Section {
                    Button("Open a Note (⌃⌥N)") { NoteWindow.shared.show() }
                    Picker("Open with", selection: $start) { Text("A new note").tag("new"); Text("My last note").tag("last") }
                        .setting("Open with")
                } header: { GroupTitle("Notes") } footer: {
                    Caption("If you close the note and come back within five minutes, you carry on where you were.")
                }
                Section {
                    SettingToggle("Save notes in Apple Notes", isOn: Binding(get: { m.connected }, set: { $0 ? m.connect() : m.disconnect() }))
                    if m.refused { Button("Allow in System Settings…") { m.openPermission() } }
                } header: { GroupTitle("Apple Notes") } footer: {
                    Caption("New notes go to your Notes app, and you can open your existing ones from the side panel. macOS asks once. Notes with checklists, tables, scans or sharing open in Apple Notes instead, so nothing in them is lost. Without this, notes stay in Veylit on this Mac.")
                }
            }
            .disabled(!IslandSwitch.isOn(.notes))
            Section { PaneLink("Ask for Touch ID to open", .privacy, at: "Ask for Touch ID to open") } header: { GroupTitle("Related") }
        }
    }
}
