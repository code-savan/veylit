// Every shortcut and gesture on one card, opened from the … menu in the island.
// After an update that adds something, the card opens by itself once, the first
// time the island is opened, with the new things marked.

import SwiftUI

@MainActor
enum Help {
    /// Change this name when a release adds something people should know about,
    /// and mark its rows with `new: true`. nil when there's nothing to announce.
    nonisolated static let news: (id: String, text: String)? = ("notes-undo-previews", "New: floating notes, undo and clipboard previews")

    struct Shortcut: Identifiable { let id: UInt32, keys: String, name: String, new: Bool }
    /// `id` is the global shortcut's own number, so a click does exactly what the keys do.
    static var shortcuts: [Shortcut] { all.filter { $0.id != 2 || IslandModel.shared.modules.contains(.notes) } }
    private static let all = [
        Shortcut(id: 1, keys: "⌃⌥Space", name: "Open or close", new: false),
        Shortcut(id: 4, keys: "⌃⌥V", name: "Clipboard", new: true),
        Shortcut(id: 2, keys: "⌃⌥N", name: "Floating note", new: true),
        Shortcut(id: 5, keys: "⌃⌥Z", name: "Undo close or move", new: true),
        Shortcut(id: 3, keys: "⌃⌥P", name: "Privacy mode", new: false),
    ]

    struct Gesture: Identifiable { let symbol: String, name: String; var id: String { symbol } }
    /// Only what is switched on, so the card never teaches something that won't work.
    static func gestures(hover: Bool = P.hoverExpand, swipes: Bool = P.gestures, shelf: Bool = P.shelfTab, drop: Bool = P.drop, music: Bool = P.music) -> [Gesture] {
        var all: [Gesture] = []
        if hover { all.append(Gesture(symbol: "cursorarrow", name: "Rest the pointer on the notch to open it")) }
        if swipes {
            if music { all.append(Gesture(symbol: "arrow.left.and.right", name: "Swipe sideways to change song")) }
            all.append(Gesture(symbol: "arrow.up.and.down", name: "Swipe up or down to open or close"))
        }
        let uses = [shelf ? "keep" : nil, drop ? "send" : nil].compactMap { $0 }
        if !uses.isEmpty { all.append(Gesture(symbol: "tray.and.arrow.down", name: "Drag a file in to \(uses.joined(separator: " or ")) it")) }
        all.append(Gesture(symbol: "pin", name: "Pin it to keep it open"))
        return all
    }

    private(set) static var showingNews = false
    static var newsText: String? { IslandModel.shared.modules.contains(.notes) ? news?.text : news.map { _ in "New: undo and clipboard previews" } }

    /// Someone new gets the tour, so there is nothing to announce to them.
    static func launched(knownUser: Bool) {
        if !knownUser, let news { P.set(news.id, "help.seen") }
    }
    nonisolated static func pending(seen: String?, tips: Bool) -> Bool { tips && news != nil && news?.id != seen }

    /// Called as the island opens. True when the card should be what it opens on.
    static func announce() -> Bool {
        guard pending(seen: P.defaults.string(forKey: "help.seen"), tips: P.tips), !Activities.shared.privacy else { return false }
        showingNews = true
        // A pointer passing by opens the island too. Only a real look counts as seen.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            let m = IslandModel.shared
            if m.mode == .expanded, m.tab == .help, let news { P.set(news.id, "help.seen") }
        }
        return true
    }
    static func closed() { showingNews = false }

    private static let row: CGFloat = 25
    static var height: CGFloat { 20 + row * 5 + (showingNews ? 26 : 0) }

    struct Card: View {
        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                if Help.showingNews, let news = Help.newsText {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles").font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.focus)
                        Text(news).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    }
                    .frame(height: 26, alignment: .top)
                }
                HStack(alignment: .top, spacing: Space.xl) {
                    column("Shortcuts") { ForEach(Help.shortcuts) { ShortcutRow(shortcut: $0) } }
                        .frame(width: 208)
                    column("On the notch") {
                        ForEach(Help.gestures(music: IslandModel.shared.modules.contains(.media))) { g in
                            HStack(spacing: 8) {
                                Image(systemName: g.symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.secondary).frame(width: 16)
                                Text(g.name).font(.system(size: 12)).lineLimit(1).minimumScaleFactor(0.85)
                            }
                            .frame(height: Help.row).accessibilityElement(children: .combine)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        private func column<C: View>(_ title: String, @ViewBuilder _ rows: () -> C) -> some View {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.tertiary).frame(height: 20, alignment: .top)
                rows()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private struct ShortcutRow: View {
        let shortcut: Shortcut
        @State private var hover = false
        var body: some View {
            Button { HotKeys.perform(shortcut.id) } label: {
                HStack(spacing: 6) {
                    Text(shortcut.name).font(.system(size: 12)).lineLimit(1)
                    if Help.showingNews && shortcut.new { Circle().fill(Ink.focus).frame(width: 5, height: 5).accessibilityLabel("New") }
                    Spacer(minLength: 4)
                    Text(shortcut.keys).font(.system(size: 11, weight: .medium)).foregroundStyle(hover ? Ink.primary : Ink.secondary)
                        .padding(.horizontal, 7).frame(height: 19)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hover ? Ink.fillHover : Ink.fill))
                }
                .frame(height: Help.row).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .onHover { hover = $0 }
            .animation(.easeOut(duration: 0.14), value: hover)
            .help("Click to do it now")
        }
    }
}
