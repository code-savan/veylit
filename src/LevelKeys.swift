// The volume and brightness keys. Veylit takes them before macOS does, changes the level itself and shows it in
// the island, so the macOS slider has no reason to appear. Anything it can't do the key goes on to macOS as usual.

import AppKit

enum LevelKey: Int {
    // NX_KEYTYPE_… in IOKit's ev_keymap.h
    case volumeUp = 0, volumeDown = 1, brightnessUp = 2, brightnessDown = 3, mute = 7
    var isBrightness: Bool { self == .brightnessUp || self == .brightnessDown }
}

/// One of those keys going down or up, read from a "system defined" event.
struct LevelPress: Equatable {
    static let subtype = 8   // NX_SUBTYPE_AUX_CONTROL_BUTTONS
    let key: LevelKey, down: Bool, held: Bool, fine: Bool, shift: Bool

    /// nil for every other key, and for combinations macOS has its own use for (⌥ opens Settings).
    init?(data1: Int, flags: NSEvent.ModifierFlags) {
        guard let key = LevelKey(rawValue: (data1 & 0xFFFF0000) >> 16) else { return nil }
        let mods = flags.intersection([.option, .shift, .command, .control])
        guard mods.isEmpty || mods == .shift || mods == [.option, .shift] else { return nil }
        self.key = key
        down = (data1 & 0xFF00) >> 8 == 0xA
        held = data1 & 1 == 1
        fine = mods == [.option, .shift]
        shift = mods == .shift
    }
}

enum Levels {
    static let steps: Float = 16, fineSteps: Float = 64
    /// How far off a step a level may be and still count as on it. Headphones round theirs.
    private static let slack: Float = 0.3

    static func next(_ value: Float, up: Bool, fine: Bool) -> Float {
        let n = fine ? fineSteps : steps, at = value * n
        return max(0, min(1, (up ? floor(at + slack) + 1 : ceil(at - slack) - 1) / n))
    }
}

@MainActor
final class LevelKeys {
    static let shared = LevelKeys()
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var taken: Set<LevelKey> = []
    private lazy var tick = NSSound(contentsOfFile: "/System/Library/LoginPlugins/BezelServices.loginPlugin/Contents/Resources/volume.aiff", byReference: true)

    /// Follows the setting and the Accessibility permission, which can change while Veylit runs.
    func sync() {
        let wanted = P.replaceLevels && (P.hudVolume || P.hudBrightness) && AXIsProcessTrusted()
        if wanted, tap == nil { start() } else if !wanted, tap != nil { stop() }
    }

    private func start() {
        let systemDefined = CGEventMask(1) << CGEventMask(NSEvent.EventType.systemDefined.rawValue)
        // The source is on the main run loop, so this is always called on the main thread.
        let callback: CGEventTapCallBack = { _, type, event, _ in
            MainActor.assumeIsolated { LevelKeys.shared.received(type, event) } ? nil : Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: systemDefined, callback: callback, userInfo: nil) else { return }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        self.tap = tap; self.source = source
    }

    private func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil; source = nil; taken = []
    }

    /// True when the key is Veylit's, and macOS shouldn't see it.
    private func received(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        guard let e = NSEvent(cgEvent: event), e.type == .systemDefined, Int(e.subtype.rawValue) == LevelPress.subtype,
              let press = LevelPress(data1: e.data1, flags: e.modifierFlags) else { return false }
        guard press.down else {
            guard taken.remove(press.key) != nil else { return false }
            if !press.key.isBrightness { feedback(press) }
            return true
        }
        guard !LockCards.isLocked, IslandController.shared != nil, SystemMonitor.shared.canChange(press.key) else { return false }
        taken.insert(press.key)
        // Talking to headphones can take a moment, and the key must not wait for that.
        DispatchQueue.main.async { SystemMonitor.shared.change(press) }
        return true
    }

    /// The pop macOS makes, for people who have it on. ⇧ does the opposite, as it does there.
    private func feedback(_ press: LevelPress) {
        let on = UserDefaults.standard.bool(forKey: "com.apple.sound.beep.feedback")
        guard on != press.shift, press.key != .mute || !SystemModel.shared.muted else { return }
        tick?.stop(); tick?.play()
    }
}
