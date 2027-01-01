// Settings › Tabs: show, hide and move them. Each tab's own page is in SettingsTabPages.swift.

import SwiftUI

struct TabsPane: View {
    @AppStorage("nowPlayingFirst") private var nowPlayingFirst = true
    @AppStorage("opensOn") private var opensOn = OpensOn.now
    @AppStorage("headerBelowNotch") private var headerBelow = false
    private static let rowHeight: CGFloat = 46
    var body: some View {
        let island = IslandModel.shared
        SettingsForm {
            Section {
                List {
                    ForEach(island.tabOrder) { tab in
                        TabRow(pane: tab.pane, movable: true)
                            .frame(height: Self.rowHeight - 8)
                            .accessibilityAction(named: "Move Up") { move(tab, by: -1) }
                            .accessibilityAction(named: "Move Down") { move(tab, by: 1) }
                    }
                    .onMove { from, to in
                        var order = island.tabOrder
                        order.move(fromOffsets: from, toOffset: to)
                        IslandTab.arrange(order)
                    }
                }
                .listStyle(.plain).scrollContentBackground(.hidden).scrollDisabled(true)
                .frame(height: CGFloat(island.tabOrder.count) * Self.rowHeight)
                .setting("Order of the tabs")
            } footer: {
                Caption("Drag a tab to move it. You can also right-click a tab in the island.")
            }
            Section {
                SettingToggle("Now Playing first while something plays", isOn: $nowPlayingFirst).disabled(!island.modules.contains(.media))
            } header: { GroupTitle("Order") }
            Section {
                Picker("When the island opens, show", selection: $opensOn) {
                    ForEach(OpensOn.allCases, id: \.self) { Text($0.title) }
                }
                .setting("When the island opens, show")
            } header: { GroupTitle("Opening") }
            if island.meetsNotch {
                Section {
                    Picker("Place of the tabs", selection: $headerBelow) { Text("Beside the notch").tag(false); Text("Below the notch").tag(true) }
                        .pickerStyle(.segmented)
                        .setting("Place of the tabs")
                        .onChange(of: headerBelow) { _, below in
                            withAnimation(Motion.pick(Motion.morph)) { IslandModel.shared.headerBelowNotch = below }
                            IslandController.shared?.open(IslandModel.shared.tab, pinned: false)
                        }
                } header: { GroupTitle("Layout") }
            }
            Section {
                TabRow(pane: .notes, movable: false)
                PaneLink("Headphones and devices", .alerts, at: "Your Mac")
            } header: { GroupTitle("Also in the island") }
        }
    }

    private func move(_ tab: IslandTab, by step: Int) {
        var order = IslandModel.shared.tabOrder
        guard let i = order.firstIndex(of: tab), order.indices.contains(i + step) else { return }
        order.swapAt(i, i + step)
        IslandTab.arrange(order)
    }
}

private struct TabRow: View {
    let pane: SettingsPane
    let movable: Bool
    private var detail: String {
        switch pane {
        case .clips: return "What you copied"
        case .shelf: return "Files you put aside"
        case .focus: return "Tasks and a timer"
        case .media: return "Music and videos"
        case .today: return "Meetings and alarms"
        case .spaces: return "Your desktops as a grid"
        case .drop: return "Send files to a PC or Android phone"
        case .recent: return "What you closed and moved"
        default: return "A button that opens a floating note"
        }
    }
    var body: some View {
        let shown = IslandSwitch(pane: pane)
        HStack(spacing: 10) {
            if movable { Image(systemName: "line.3.horizontal").font(.system(size: 11)).foregroundStyle(.tertiary).accessibilityHidden(true) }
            PaneIcon(pane: pane)
            VStack(alignment: .leading, spacing: 1) {
                Text(pane.title)
                Caption(shown.note ?? detail)
            }
            Spacer()
            Button { SettingsModel.shared.open(pane) } label: {
                HStack(spacing: 3) { Text("Settings"); Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)) }
            }
            .buttonStyle(.borderless).accessibilityLabel("\(pane.title) settings")
            shown.labelsHidden().toggleStyle(.switch).controlSize(.mini)
                .accessibilityLabel("Show \(pane.title) in the island")
        }
    }
}
