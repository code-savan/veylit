// The global shortcuts: which keys they use, and the rows in Settings that change them.
//
// Each one starts as ⌃⌥ and a key, except the clipboard, which is ⌥P. Anything that shows a shortcut asks `Keys`, so tips,
// menus and the tour always show the keys that work.

import AppKit
import Carbon
import Observation
import SwiftUI

struct KeyCombo: Codable, Equatable {
    /// The key's position on the keyboard, and Carbon's modifier bits.
    var key: UInt32, mods: UInt32
    /// What the key is called, as it was typed.
    var name: String

    static let all = UInt32(controlKey | optionKey | shiftKey | cmdKey)

    init(key: Int, mods: Int, name: String) { self.key = UInt32(key); self.mods = UInt32(mods); self.name = name }

    /// From a key press. nil when the key has no name to show.
    init?(_ e: NSEvent) {
        guard let name = Self.name(Int(e.keyCode), typed: e.characters(byApplyingModifiers: [])) else { return nil }
        var mods = 0
        if e.modifierFlags.contains(.control) { mods |= controlKey }
        if e.modifierFlags.contains(.option) { mods |= optionKey }
        if e.modifierFlags.contains(.shift) { mods |= shiftKey }
        if e.modifierFlags.contains(.command) { mods |= cmdKey }
        self.init(key: Int(e.keyCode), mods: mods, name: name)
    }

    /// In the order macOS writes them.
    var caps: [String] {
        [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")].filter { mods & UInt32($0.0) != 0 }.map(\.1) + [name]
    }
    var text: String { caps.joined() }
    func sameKeys(as other: KeyCombo) -> Bool { key == other.key && mods == other.mods }

    private static let functionKeys: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10",
        kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]
    private static let named: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_ANSI_KeypadEnter: "⌤", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Escape: "⎋",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
    ]
    static func name(_ key: Int, typed: String?) -> String? {
        if let n = named[key] ?? functionKeys[key] { return n }
        guard let t = typed?.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)), !t.isEmpty else { return nil }
        return t.uppercased()
    }
    var isFunctionKey: Bool { Self.functionKeys[Int(key)] != nil }
}

enum Keys {
    static let clipboard: UInt32 = 4
    /// `id` is the number `HotKeys.perform` knows it by.
    static let actions: [(id: UInt32, title: String)] = [
        (1, "Open or close the island"), (4, "Clipboard history"), (5, "Undo the last thing you closed or moved"), (2, "Floating note"), (3, "Privacy mode"),
    ]
    static let standard: [UInt32: KeyCombo] = [
        1: KeyCombo(key: kVK_Space, mods: controlKey | optionKey, name: "Space"),
        2: KeyCombo(key: kVK_ANSI_N, mods: controlKey | optionKey, name: "N"),
        3: KeyCombo(key: kVK_ANSI_P, mods: controlKey | optionKey, name: "P"),
        4: KeyCombo(key: kVK_ANSI_P, mods: optionKey, name: "P"),
        5: KeyCombo(key: kVK_ANSI_Z, mods: controlKey | optionKey, name: "Z"),
    ]

    private static func place(_ id: UInt32) -> String { "shortcut.\(id)" }
    static func combo(_ id: UInt32, in d: UserDefaults = P.defaults) -> KeyCombo {
        if let data = d.data(forKey: place(id)), let c = try? JSONDecoder().decode(KeyCombo.self, from: data) { return c }
        return standard[id]!
    }
    /// The standard keys aren't stored, so nothing is left behind after going back to them.
    static func set(_ c: KeyCombo, for id: UInt32, in d: UserDefaults = P.defaults) {
        if c.sameKeys(as: standard[id]!) { d.removeObject(forKey: place(id)) } else if let data = try? JSONEncoder().encode(c) { d.set(data, forKey: place(id)) }
    }
    static func text(_ id: UInt32) -> String { combo(id).text }

    /// Why these keys can't be used, or nil when they can.
    static func problem(_ c: KeyCombo, for id: UInt32, in d: UserDefaults = P.defaults, system: [KeyCombo] = systemKeys()) -> String? {
        // One modifier would take ⌘C, or an accented letter, away from every app.
        // The clipboard can have ⌥ alone, like the ⌥P it starts with.
        let mods = c.mods & KeyCombo.all, optionAlone = id == clipboard && mods == UInt32(optionKey)
        guard c.isFunctionKey || optionAlone || mods.nonzeroBitCount >= 2 else {
            return id == clipboard ? "Use ⌥, or at least two of ⌃ ⌥ ⇧ ⌘, with another key." : "Use at least two of ⌃ ⌥ ⇧ ⌘ with another key."
        }
        if let other = actions.first(where: { $0.id != id && combo($0.id, in: d).sameKeys(as: c) }) { return "\(c.text) is already used for “\(other.title)”. Press different keys." }
        if system.contains(where: c.sameKeys) { return "macOS already uses \(c.text). Press different keys." }
        return nil
    }

    /// Allowed, but worth knowing: a global shortcut wins over the app in front.
    static func warning(_ c: KeyCombo) -> String? {
        guard c.mods == UInt32(shiftKey | cmdKey) else { return nil }
        let known = [kVK_ANSI_Z: "Redo", kVK_ANSI_V: "Paste Without Formatting", kVK_ANSI_N: "New Folder or New Private Window", kVK_ANSI_S: "Save As",
                     kVK_ANSI_T: "Reopen Closed Tab", kVK_ANSI_P: "Page Setup or New Private Window", kVK_ANSI_Q: "Log Out"]
        return known[Int(c.key)].map { "Many apps use \(c.text) for \($0). It will do this instead, everywhere." }
    }

    /// The shortcuts switched on in System Settings, such as the ones for screenshots.
    static func systemKeys() -> [KeyCombo] {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let all = list?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return all.compactMap { k in
            guard k[kHISymbolicHotKeyEnabled as String] as? Bool == true, let code = (k[kHISymbolicHotKeyCode as String] as? NSNumber)?.intValue,
                  let mods = (k[kHISymbolicHotKeyModifiers as String] as? NSNumber)?.intValue, code != 0xFFFF else { return nil }
            return KeyCombo(key: code, mods: mods & Int(KeyCombo.all), name: "")
        }
    }
}

/// Listens for new keys while a row in Settings is waiting for them.
@MainActor @Observable
final class KeyRecorder {
    static let shared = KeyRecorder()
    private(set) var recording: UInt32?
    private(set) var combos: [UInt32: KeyCombo] = KeyRecorder.read()
    private(set) var problem: (id: UInt32, text: String)?
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var observer: NSObjectProtocol?

    private static func read() -> [UInt32: KeyCombo] { Dictionary(uniqueKeysWithValues: Keys.actions.map { ($0.id, Keys.combo($0.id)) }) }
    var changed: Bool { Keys.actions.contains { combos[$0.id] != Keys.standard[$0.id] } }

    func toggle(_ id: UInt32) {
        let same = recording == id
        stop(); problem = nil
        guard !same else { return }
        recording = id
        HotKeys.shared.pause()      // so pressing a shortcut in use reaches Settings
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            // A message can appear or go, which moves the rows below it.
            MainActor.assumeIsolated { withAnimation(Motion.pick(Motion.smooth)) { KeyRecorder.shared.pressed(e) } }
            return nil
        }
        observer = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { KeyRecorder.shared.stop() }
        }
    }

    func stop() {
        guard recording != nil else { return }
        recording = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        monitor = nil; observer = nil
        HotKeys.shared.resume()
    }

    private func pressed(_ e: NSEvent) {
        guard let id = recording, !e.isARepeat else { return }
        if Int(e.keyCode) == kVK_Escape, e.modifierFlags.isDisjoint(with: [.control, .option, .shift, .command]) { problem = nil; return stop() }
        guard let c = KeyCombo(e) else { return }
        if let why = Keys.problem(c, for: id) { problem = (id, why); return }     // keep listening
        let old = Keys.combo(id)
        problem = nil
        Keys.set(c, for: id)
        stop()
        if HotKeys.shared.refused.contains(id) {
            Keys.set(old, for: id)
            HotKeys.shared.resume()
            problem = (id, "Another app is using \(c.text).")
        }
        refresh()
    }

    func reset() {
        stop(); problem = nil
        for a in Keys.actions { Keys.set(Keys.standard[a.id]!, for: a.id) }
        HotKeys.shared.resume()
        refresh()
    }

    private func refresh() {
        combos = Self.read()
        AppDelegate.shared?.refreshMenu()
    }
}

struct ShortcutSection: View {
    var body: some View {
        let r = KeyRecorder.shared
        Section {
            ForEach(Keys.actions, id: \.id) { ShortcutRow(id: $0.id, title: $0.title) }
            if r.changed { Button("Use the Standard Shortcuts") { withAnimation(Motion.pick(Motion.smooth)) { r.reset() } } }
        } footer: {
            Text("Esc cancels. Keys that Veylit or macOS already uses can't be chosen.").font(.caption).foregroundStyle(.secondary)
        }
        .onDisappear { r.stop() }
    }
}

/// One shortcut. Click it and press the new keys; it says why when they can't be used.
struct ShortcutRow: View {
    let id: UInt32
    let title: String

    var body: some View {
        let r = KeyRecorder.shared, waiting = r.recording == id, combo = r.combos[id]!
        return LabeledContent {
            Button { withAnimation(Motion.pick(Motion.smooth)) { r.toggle(id) } } label: {
                // Both are laid out, so the button keeps its size when it starts listening.
                ZStack {
                    Text("Press keys…").foregroundStyle(.secondary).opacity(waiting ? 1 : 0)
                    Text(combo.text).monospaced().opacity(waiting ? 0 : 1)
                }
                .frame(minWidth: 92)
            }
            .accessibilityLabel("\(title), \(combo.text)")
            .accessibilityHint("Click, then press the new keys")
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let p = r.problem, p.id == id { Text(p.text).font(.caption).foregroundStyle(.red) }
                else if let w = Keys.warning(combo) { Text(w).font(.caption).foregroundStyle(.orange) }
            }
        }
    }
}
