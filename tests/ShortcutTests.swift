// The global shortcuts: what can be chosen, what is kept, and how it is written.
// Keeps to a preferences domain of its own and registers nothing with macOS.

import AppKit
import Carbon

var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "  ok  \(what)" : "  FAIL \(what)"); if !ok { failures += 1 } }

let domain = "app.veylit.shortcut-tests"
let d = UserDefaults(suiteName: domain)!
d.removePersistentDomain(forName: domain)
defer { d.removePersistentDomain(forName: domain) }
func combo(_ key: Int, _ mods: Int, _ name: String) -> KeyCombo { KeyCombo(key: key, mods: mods, name: name) }
func press(_ key: Int, _ typed: String, _ flags: NSEvent.ModifierFlags) -> KeyCombo? {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                     characters: typed, charactersIgnoringModifiers: typed, isARepeat: false, keyCode: UInt16(key)).flatMap(KeyCombo.init)
}

check(Set(Keys.actions.map(\.id)) == Set(Keys.standard.keys), "every action has standard keys")
check(Keys.combo(4, in: d).text == "⌥P" && Keys.combo(1, in: d).text == "⌃⌥Space", "the standard keys are used until they're changed")

let shiftCommandV = combo(kVK_ANSI_V, shiftKey | cmdKey, "V")
check(Keys.problem(shiftCommandV, for: 4, in: d, system: []) == nil, "⇧⌘V can be chosen")
Keys.set(shiftCommandV, for: 4, in: d)
check(Keys.combo(4, in: d) == shiftCommandV, "a choice is remembered")
check(Keys.combo(5, in: d) == Keys.standard[5], "the others stay as they were")
check(Keys.problem(shiftCommandV, for: 2, in: d, system: []) != nil, "two actions can't share keys")
check(Keys.problem(shiftCommandV, for: 4, in: d, system: []) == nil, "choosing the same keys again is fine")
check(Keys.problem(Keys.standard[4]!, for: 4, in: d, system: []) == nil, "⌥P can be chosen again for the clipboard")
check(Keys.problem(Keys.standard[4]!, for: 2, in: d, system: []) != nil, "but one modifier is refused for anything else")
let optionV = combo(kVK_ANSI_V, optionKey, "V")
check(Keys.problem(optionV, for: 4, in: d, system: []) == nil && Keys.problem(optionV, for: 2, in: d, system: []) != nil, "⌥ alone is only for the clipboard")
check(Keys.problem(Keys.standard[3]!, for: 4, in: d, system: [])?.contains("Privacy mode") == true, "keys in use are refused, naming what has them")
Keys.set(combo(kVK_F6, 0, "F6"), for: 5, in: d)
check(Keys.problem(Keys.standard[5]!, for: 2, in: d, system: []) == nil, "keys that were given up are free")
Keys.set(Keys.standard[5]!, for: 5, in: d)
Keys.set(Keys.standard[4]!, for: 4, in: d)
check(d.persistentDomain(forName: domain)?.isEmpty ?? true, "going back to the standard keys leaves nothing behind")
d.set(Data("nonsense".utf8), forKey: "shortcut.4")
check(Keys.combo(4, in: d) == Keys.standard[4], "a damaged setting falls back to the standard keys")

check(Keys.problem(combo(kVK_ANSI_C, cmdKey, "C"), for: 4, in: d, system: []) != nil, "⌘C is refused")
check(Keys.problem(combo(kVK_ANSI_E, 0, "E"), for: 4, in: d, system: []) != nil, "a plain letter is refused")
check(Keys.problem(combo(kVK_F6, 0, "F6"), for: 4, in: d, system: []) == nil, "a function key can stand alone")
let screenshot = combo(kVK_ANSI_4, shiftKey | cmdKey, "4")
check(Keys.problem(screenshot, for: 4, in: d, system: [combo(kVK_ANSI_4, shiftKey | cmdKey, "")]) != nil, "keys macOS uses are refused")
check(Keys.warning(combo(kVK_ANSI_Z, shiftKey | cmdKey, "Z")) != nil, "⇧⌘Z warns about Redo")
check(Keys.standard.values.allSatisfy { Keys.warning($0) == nil }, "the standard keys warn about nothing")

check(combo(kVK_ANSI_K, controlKey | optionKey | shiftKey | cmdKey, "K").text == "⌃⌥⇧⌘K", "modifiers are written in macOS's order")
check(KeyCombo.name(kVK_Space, typed: " ") == "Space" && KeyCombo.name(kVK_LeftArrow, typed: "\u{F702}") == "←", "keys without a letter have names")
check(KeyCombo.name(kVK_ANSI_Q, typed: "a") == "A", "a letter is named by what it types, not where it is")
check(KeyCombo.name(200, typed: "") == nil, "a key with no name is ignored")
check(press(kVK_Space, " ", [.shift, .command])?.text == "⇧⌘Space", "a key press is read")

let listed = SettingsPane.groups.flatMap { $0 }
check(listed.count == SettingsPane.allCases.count && Set(listed) == Set(SettingsPane.allCases), "every Settings section is in the sidebar, once")
check(listed.contains { $0.title == "Keyboard Shortcuts" }, "shortcuts have a section of their own")
check(SettingsPane.allCases.allSatisfy { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: nil) != nil }, "every section has an icon")

print(failures == 0 ? "All shortcut tests passed" : "\(failures) shortcut test(s) failed")
if failures > 0 { d.removePersistentDomain(forName: domain); exit(1) }
