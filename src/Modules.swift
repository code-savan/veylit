// The parts of Veylit you switch on when you want them: Now Playing, Today, Drop
// and Notes.

import AppKit
import SwiftUI

extension P {
    static var music: Bool { Module.media.isOn }
    static var today: Bool { Module.today.isOn }
    static var drop: Bool { Module.drop.isOn }
    static var notes: Bool { Module.notes.isOn }
}

enum Module: CaseIterable {
    case media, today, drop, notes

    var key: String {
        switch self {
        case .media: return "mediaTab"
        case .today: return "todayTab"
        case .drop: return "dropEnabled"
        case .notes: return "notesEnabled"
        }
    }
    static let onByDefault = false
    var isOn: Bool { P.bool(key, Self.onByDefault) }
    static var enabled: Set<Module> { Set(allCases.filter(\.isOn)) }

    /// These used to be on for everyone, with the Clipboard tab off and the tabs below the notch.
    /// People who already use Veylit keep it that way.
    static func launched(knownUser: Bool) {
        guard !P.bool("modulesSettled", false) else { return }
        P.set(true, "modulesSettled")
        guard knownUser else { return }
        for module in allCases { keep(true, module.key) }
        keep(false, "clipsTab"); keep(true, "headerBelowNotch")
    }
    private static func keep(_ value: Bool, _ key: String) {
        if P.defaults.object(forKey: key) == nil { P.set(value, key) }
    }

    /// Call after the setting changes.
    @MainActor func changed() {
        let on = isOn
        switch self {
        case .media: on ? MediaEngine.shared.resume() : MediaEngine.shared.pause()
        case .today:
            if !on { LiveCenter.shared.endActivities() }
            CalendarEngine.shared.refresh()
        case .drop: if !on { DropModel.shared.switchOff() }
        case .notes:
            if !on { NoteWindow.shared.hide() }
            AppDelegate.shared?.syncHotKeys()
        }
        Tips.shared.hide()
        withAnimation(Motion.pick(Motion.morph)) { IslandModel.shared.modules = Self.enabled }
        IslandModel.shared.leaveIfOff()
    }
}

extension IslandTab {
    /// Where the island goes when there's nowhere better to be.
    static var home: IslandTab { P.music ? .media : .focus }

    @MainActor var available: Bool {
        switch self {
        case .media: return IslandModel.shared.modules.contains(.media)
        // An alarm can only be stopped in Today, so it stays until the alarm is done.
        case .today: return IslandModel.shared.modules.contains(.today) || LiveCenter.shared.alarmPending
        case .drop: return IslandModel.shared.modules.contains(.drop)
        case .spaces: return P.spaces
        case .clips: return IslandModel.shared.clips
        case .recent: return P.undo
        case .focus, .shelf, .devices, .help: return true
        }
    }
}
