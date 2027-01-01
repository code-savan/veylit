// Which tabs the island shows, and in what order.

import Foundation
import SwiftUI

extension P {
    static var focusTab: Bool { bool("focusTab", true) }
    static var shelfTab: Bool { bool("shelfTab", true) }
    static var undoTab: Bool { undo && bool("undoTab", true) }
    static var nowPlayingFirst: Bool { bool("nowPlayingFirst", true) }
    static var opensOn: OpensOn { OpensOn(rawValue: defaults.string(forKey: "opensOn") ?? "") ?? .now }
}

/// The tab the island opens on.
enum OpensOn: String, CaseIterable {
    case now, last, first
    var title: String {
        switch self {
        case .now: return "What's happening now"
        case .last: return "The last tab I used"
        case .first: return "The first tab"
        }
    }
}

extension IslandTab {
    /// The ones you can hide and move. Devices opens from the battery button, help from the … menu.
    static let choices = allCases.filter { $0 != .devices && $0 != .help }

    var isOn: Bool {
        switch self {
        case .clips: return P.clipsTab
        case .shelf: return P.shelfTab
        case .focus: return P.focusTab
        case .media: return P.music
        case .today: return P.today
        case .spaces: return P.spaces
        case .drop: return P.drop
        case .recent: return P.undoTab
        case .devices, .help: return true
        }
    }

    /// Never empty: with everything off, Focus is there.
    static var chosen: Set<IslandTab> {
        let on = switchedOn
        return on.isEmpty ? [.focus] : on
    }

    static var switchedOn: Set<IslandTab> { Set(choices.filter(\.isOn)) }

    /// A hidden tab stays until what's in it is over: a timer, files, an alarm that can only be stopped there.
    @MainActor private var unfinished: Bool {
        switch self {
        case .focus: return Activities.shared.hasTimer
        case .shelf: return !Activities.shared.files.isEmpty
        case .today: return LiveCenter.shared.alarmPending
        default: return false
        }
    }

    @MainActor var available: Bool {
        !Self.choices.contains(self) || IslandModel.shared.tabs.contains(self) || unfinished
    }

    /// Tabs shown in the tab bar.
    @MainActor static var bar: [IslandTab] { IslandModel.shared.tabOrder.filter(\.available) }

    /// Where the island goes when there's nowhere better to be.
    static var home: IslandTab {
        let on = chosen
        return [.media, .focus].first(where: on.contains) ?? order.first(where: on.contains) ?? .focus
    }

    // MARK: order

    static var order: [IslandTab] { order(saved: P.defaults.stringArray(forKey: "tabOrder") ?? []) }

    /// A tab the saved order doesn't know goes after the one it usually follows.
    static func order(saved: [String]) -> [IslandTab] {
        var order: [IslandTab] = []
        for tab in saved.compactMap(IslandTab.init(rawValue:)) where choices.contains(tab) && !order.contains(tab) { order.append(tab) }
        for (i, tab) in choices.enumerated() where !order.contains(tab) {
            let before = i == 0 ? nil : order.firstIndex(of: choices[i - 1])
            order.insert(tab, at: before.map { $0 + 1 } ?? 0)
        }
        return order
    }

    // MARK: changes

    private var key: String? {
        switch self {
        case .clips: return "clipsTab"
        case .shelf: return "shelfTab"
        case .focus: return "focusTab"
        case .spaces: return "spacesTab"
        case .recent: return "undoTab"
        case .media, .today, .drop: return module?.key
        case .devices, .help: return nil
        }
    }

    var module: Module? {
        switch self {
        case .media: return .media
        case .today: return .today
        case .drop: return .drop
        default: return nil
        }
    }

    @MainActor func show(_ on: Bool) {
        guard let key else { return }
        P.set(on, key)
        if let module { module.changed() } else { IslandModel.shared.tabsChanged() }
        if self == .spaces { WindowDrag.shared.sync() }
    }

    @MainActor static func arrange(_ tabs: [IslandTab]) {
        P.set(tabs.map(\.rawValue), "tabOrder")
        IslandModel.shared.tabsChanged()
    }
}
