// Reset Settings: how Veylit looks and what's in it go back to how they came.
// Every setting is in one of these two lists, and a test checks that.

import SwiftUI

enum Preferences {
    static let reset = Module.allCases.map(\.key) + [
        "clipsTab", "shelfTab", "focusTab", "undoTab", "tabOrder", "nowPlayingFirst", "opensOn", "settingsPane", "preferredDisplay", "alwaysVisible", "haptics", "islandStyle", "compactIsland", "headerBelowNotch", "restingWidthScale", "pet", "petWalks",
        "hoverExpand", "trackPeek", "gestures", "idleMeeting", "tips", "idleClock",
        "spacesTab", "spacesDrag", "spacesPictures",
        "livingLight", "livingLightPower", "livingLightWake", "livingLightMoments", "livingLightCopies", "livingLightLocked", "livingLightDark", "wakeStyle",
        "showMediaVisualizer", "stillBrowserVisualizer", "hideBrowserPlayback",
        "hudVolume", "hudBrightness", "hudBattery", "showCalendar", "iphoneActivities", "bluetoothCards",
        "notesStart", "dropAutoDiscover", "dropPreference", "dropNotify", "dropLinkMinutes", "dropGuideWindows",
    ]
    /// What you keep, who can see it, and what leaves this Mac. Going back to the
    /// usual here could delete something or show it to someone.
    static let kept = [
        "clipboardHistory", "clipWords", "clipLinkPreviews", "clipSources", "undoHistory", "historyHours", "clearShelf",
        "autoPrivacyShare", "autoPrivacyMirror", "autoPrivacyCamera", "lockCards", "lockTitles",
        "mirrorBanners", "allowLocalAlerts", "dropLink", "dropBluetoothPush", "dropKeepHistory", "dropSendAhead", "dropKnownOnly",
        "updateAutoCheck", "updateAutoDownload", "shareAnonymousStats",
    ]

    static func forget() { for key in reset { P.set(nil, key) } }

    @MainActor static func resetAll() {
        let hadLight = P.bool("livingLight", true), hadDevices = P.bluetooth
        forget()
        Module.allCases.forEach { $0.changed() }
        let island = IslandModel.shared
        island.setStyle(P.style)
        withAnimation(Motion.pick(Motion.morph)) {
            island.compact = P.compactIsland; island.headerBelowNotch = P.headerBelowNotch; island.restingWidthScale = 1; island.hideBrowserPlayback = false
            PetStage.shared.choose(nil); PetStage.shared.setWalks(true)
        }
        FocusTasks.shared.minutes = FocusTasks.usualMinutes
        WindowDrag.shared.sync()
        if !hadLight { LivingLight.shared.prepare() }
        if !hadDevices { BluetoothEngine.shared.start() }
        IslandController.shared?.layout()
        IslandController.shared?.scheduleFullscreenCheck()
    }
}
