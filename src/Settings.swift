// The Settings window: six sections, a page for each tab, and the parts pages share.

import AppKit
import SwiftUI

enum SettingsPane: String, Identifiable {
    case general, tabs, appearance, gestures, alerts, privacy
    // Under Tabs, named like the tabs
    case clips, shelf, focus, media, today, spaces, drop, recent, notes

    var id: String { rawValue }
    static let sections: [SettingsPane] = [.general, .tabs, .appearance, .gestures, .alerts, .privacy]
    @MainActor static var underTabs: [SettingsPane] { IslandModel.shared.tabOrder.map(\.pane) + [.notes] }
    var tab: IslandTab? { IslandTab(rawValue: rawValue) }
    var isUnderTabs: Bool { !Self.sections.contains(self) }

    var title: String {
        switch self {
        case .general: return "General"
        case .tabs: return "Tabs"
        case .appearance: return "Appearance"
        case .gestures: return "Gestures & Shortcuts"
        case .alerts: return "Alerts"
        case .privacy: return "Privacy & Lock Screen"
        case .notes: return "Notes"
        default: return tab?.title ?? rawValue
        }
    }
    var symbol: String {
        switch self {
        case .general: return "gearshape.fill"
        case .tabs: return "menubar.rectangle"
        case .appearance: return "paintbrush.fill"
        case .gestures: return "hand.draw.fill"
        case .alerts: return "bell.fill"
        case .privacy: return "hand.raised.fill"
        case .notes: return "square.and.pencil"
        default: return tab?.symbol ?? "questionmark"
        }
    }
    var tint: Color {
        switch self {
        case .general: return .gray
        case .tabs: return Color(white: 0.15)
        case .appearance: return .blue
        case .gestures: return .teal
        case .alerts, .today: return .red
        case .privacy: return .indigo
        case .clips, .recent: return .orange
        case .shelf: return .brown
        case .focus: return .green
        case .media: return .pink
        case .spaces: return .purple
        case .drop: return .cyan
        case .notes: return .yellow
        }
    }
}

extension IslandTab {
    var pane: SettingsPane { SettingsPane(rawValue: rawValue) ?? .tabs }
}

/// The page that's open. Settings comes back to it.
@MainActor @Observable
final class SettingsModel {
    static let shared = SettingsModel()
    private(set) var pane = SettingsPane(rawValue: P.defaults.string(forKey: "settingsPane") ?? "") ?? .general
    /// A group or a setting to scroll to once its page is there.
    var target: String?
    /// The row lit up for a moment, so you see it on a full page.
    private(set) var pointed: String?
    @ObservationIgnored private var pointing: Task<Void, Never>?

    func open(_ pane: SettingsPane, at target: String? = nil) {
        self.pane = pane; self.target = target
        P.set(pane.rawValue, "settingsPane")
    }

    func point(at row: String) {
        pointing?.cancel()
        withAnimation(Motion.smooth) { pointed = row }
        pointing = Task {
            guard (try? await Task.sleep(for: .seconds(1.6))) != nil else { return }
            withAnimation(Motion.smooth) { pointed = nil }
        }
    }
}

struct SettingsRoot: View {
    @State private var tabsOpen = true
    @State private var search = ""
    var body: some View {
        let model = SettingsModel.shared
        NavigationSplitView {
            List(selection: Binding(get: { model.pane }, set: { if let pane = $0 { model.open(pane) } })) {
                if search.isEmpty {
                    ForEach(SettingsPane.sections) { pane in
                        if pane == .tabs {
                            DisclosureGroup(isExpanded: $tabsOpen) { ForEach(SettingsPane.underTabs) { PaneRow(pane: $0) } } label: { PaneRow(pane: pane) }
                        } else {
                            PaneRow(pane: pane)
                        }
                    }
                } else {
                    SettingsResults(text: search)
                }
            }
            .listStyle(.sidebar)
            .searchable(text: $search, placement: .sidebar, prompt: "Search")
            .navigationSplitViewColumnWidth(245)
        } detail: {
            page(model.pane).navigationTitle(model.pane.title)
        }
        .frame(minWidth: 780, minHeight: 540)
        .onChange(of: model.pane) { _, pane in if pane.isUnderTabs { tabsOpen = true } }
    }

    @ViewBuilder private func page(_ pane: SettingsPane) -> some View {
        switch pane {
        case .general: GeneralPane()
        case .tabs: TabsPane()
        case .appearance: AppearancePane()
        case .gestures: GesturesPane()
        case .alerts: AlertsPane()
        case .privacy: PrivacyPane()
        case .clips: ClipboardPane()
        case .shelf: ShelfPane()
        case .focus: FocusPane()
        case .media: MediaPane()
        case .today: TodayPane()
        case .spaces: DesktopsPane()
        case .drop: DropPane()
        case .recent: UndoPane()
        case .notes: NotesPane()
        }
    }
}

private struct PaneRow: View {
    let pane: SettingsPane
    var body: some View {
        let hidden = pane.isUnderTabs && !IslandSwitch.isOn(pane)
        Label {
            Text(pane.title).foregroundStyle(hidden ? .secondary : .primary)
        } icon: {
            PaneIcon(pane: pane, size: pane.isUnderTabs ? 18 : 22)
        }
        .badge(hidden ? Text("Off") : nil)
        .tag(pane)
    }
}

struct PaneIcon: View {
    let pane: SettingsPane
    var size: CGFloat = 22
    var body: some View {
        Image(systemName: pane.symbol).font(.system(size: size / 2, weight: .semibold)).foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).fill(pane.tint.gradient))
    }
}

// MARK: - Parts of a page

/// A page of settings that scrolls to what a link asked for.
struct SettingsForm<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        let model = SettingsModel.shared
        ScrollViewReader { proxy in
            Form { content }
                .formStyle(.grouped)
                .task(id: model.target) {
                    guard let target = model.target else { return }
                    // The page has to be laid out first.
                    guard (try? await Task.sleep(for: .milliseconds(80))) != nil else { return }
                    withAnimation(Motion.smooth) { proxy.scrollTo(target, anchor: .center) }
                    model.target = nil
                    model.point(at: target)
                }
        }
    }
}

struct PaneHeader: View {
    var pane: SettingsPane
    var detail: String
    var body: some View {
        VStack(spacing: 8) {
            PaneIcon(pane: pane, size: 58)
            Text(pane.title).font(.system(size: 17, weight: .bold))
            Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }
}

/// A group's title, which links can point to.
struct GroupTitle: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View { Text(title).setting(title) }
}

struct Caption: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.caption).foregroundStyle(.secondary) }
}

struct SettingToggle: View {
    let title: String
    var detail: String?
    /// What ▶ shows. Grey out the switch with `enabled`, which leaves ▶ alone.
    var plays: EffectPreview?
    var enabled = true
    @Binding var isOn: Bool
    init(_ title: String, detail: String? = nil, plays: EffectPreview? = nil, enabled: Bool = true, isOn: Binding<Bool>) {
        self.title = title; self.detail = detail; self.plays = plays; self.enabled = enabled; _isOn = isOn
    }
    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                if let plays { PreviewButton(effect: plays, name: title) }
                Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.mini).disabled(!enabled)
            }
        } label: {
            Text(title)
            if let detail { Text(detail) }
        }
        .setting(title)
    }
}

extension View {
    /// Names a row, so a link or a search can point to it.
    func setting(_ title: String) -> some View { modifier(PointedRow(title: title)) }
}

private struct PointedRow: ViewModifier {
    let title: String
    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.accentColor.opacity(SettingsModel.shared.pointed == title ? 0.35 : 0))
                    .padding(.horizontal, -7).padding(.vertical, -5)
            }
            .id(title)
    }
}

/// Goes to a setting that lives on another page.
struct PaneLink: View {
    let title: String, pane: SettingsPane
    var target: String?
    init(_ title: String, _ pane: SettingsPane, at target: String? = nil) { self.title = title; self.pane = pane; self.target = target }
    var body: some View {
        Button { SettingsModel.shared.open(pane, at: target) } label: {
            HStack {
                Text(title)
                Spacer()
                Text(pane.title).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Shows or hides a tab, or the Notes button. The same switch on every page.
struct IslandSwitch: View {
    let pane: SettingsPane
    @AppStorage("clipboardHistory") private var copies = true
    @AppStorage("undoHistory") private var undo = true

    @MainActor static func isOn(_ pane: SettingsPane) -> Bool {
        let island = IslandModel.shared
        guard let tab = pane.tab else { return island.modules.contains(.notes) }
        return island.tabsOn.contains(tab)
    }

    @MainActor static func isLast(_ pane: SettingsPane) -> Bool { isOn(pane) && pane.tab.map { IslandModel.shared.tabs == [$0] } ?? false }

    private var recorded: Bool { pane == .clips ? copies : pane == .recent ? undo : true }

    /// Why it's greyed out, or still there after being turned off.
    var note: String? {
        if !recorded { return pane == .clips ? "Needs “Save what I copy”." : "Needs “Save what I close and move”." }
        if Self.isLast(pane) { return "The island needs at least one tab." }
        if pane == .notes { return "The button in the island, and ⌃⌥N." }
        guard !Self.isOn(pane), let tab = pane.tab, tab.available else { return nil }
        if IslandModel.shared.tabs == [tab] { return "The island needs at least one tab, so this one is there." }
        switch pane {
        case .focus: return "Focus stays until your timer is over."
        case .shelf: return "Shelf stays until it's empty."
        case .today: return "Today stays until your alarm is done."
        default: return nil
        }
    }

    var body: some View {
        Toggle(isOn: Binding(get: { Self.isOn(pane) }, set: { Self.set(pane, $0) })) {
            Text("Show in the island")
            if let note { Text(note) }
        }
        .setting("Show in the island")
        .disabled(!recorded || Self.isLast(pane))
    }

    @MainActor static func set(_ pane: SettingsPane, _ on: Bool) {
        if !on, pane == .drop, DropModel.shared.activeTransfer != nil, !confirmed() { return }
        if let tab = pane.tab { tab.show(on) } else { P.set(on, Module.notes.key); Module.notes.changed() }
    }

    @MainActor private static func confirmed() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Files are still being sent."
        alert.informativeText = "Hiding Drop stops them."
        alert.addButton(withTitle: "Keep Sending")
        alert.addButton(withTitle: "Stop Sending and Hide Drop").hasDestructiveAction = true
        IslandController.shared?.collapse()   // it would sit above the alert
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertSecondButtonReturn
    }
}
