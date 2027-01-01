// Touch ID in front of the clipboard history and notes, for people who want it. Off by default.
//
// macOS does the asking and only answers yes or no; Veylit never sees a fingerprint or password.
// This keeps someone at an unlocked Mac out of the two windows. It doesn't encrypt the files behind
// them: that's FileVault's job.

import AppKit
import LocalAuthentication

@MainActor
final class Unlock {
    static let shared = Unlock()

    enum Place: String, CaseIterable {
        case clips = "touchIDClips", notes = "touchIDNotes"
        var on: Bool { P.bool(rawValue, false) }
        var reason: String { self == .clips ? "show your clipboard history" : "open your notes" }
    }

    /// One yes covers both for a few minutes, unless the Mac locks or sleeps first.
    nonisolated static let grace: TimeInterval = 300
    private(set) var lastYes: Date?
    private var asking = false
    private var watching = false
    /// Replaced in tests.
    var ask: (_ reason: String, _ done: @escaping @MainActor (Bool) -> Void) -> Void = { reason, done in
        // Touch ID or Apple Watch when there is one, the Mac's password when there isn't.
        LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in
            Task { @MainActor in done(ok) }
        }
    }

    nonisolated static func fresh(_ last: Date?, now: Date = Date()) -> Bool {
        guard let last else { return false }
        let age = now.timeIntervalSince(last)
        return age >= 0 && age < grace
    }

    func locks(_ place: Place) -> Bool { place.on && !Self.fresh(lastYes) }

    /// Runs `then` right away when nothing is locked, or after a yes. A no does nothing.
    func open(_ place: Place, then: @escaping @MainActor () -> Void) {
        if !locks(place) { return then() }
        confirm(place.reason) { if $0 { then() } }
    }

    /// Turning the lock on or off. Off asks first, or anyone could.
    func set(_ place: Place, on: Bool, done: @escaping @MainActor (Bool) -> Void) {
        if on { P.defaults.set(true, forKey: place.rawValue); watch(); lastYes = nil; return done(true) }
        confirm("turn this lock off") { ok in
            if ok { P.defaults.set(false, forKey: place.rawValue) }
            done(!ok)
        }
    }

    private func confirm(_ reason: String, _ done: @escaping @MainActor (Bool) -> Void) {
        guard !asking else { return }
        asking = true
        ask(reason) { ok in
            self.asking = false
            if ok { self.lastYes = Date() }
            done(ok)
        }
    }

    /// Locking or sleeping the Mac locks these again, and puts away whatever was open.
    func watch() {
        guard !watching, Place.allCases.contains(where: \.on) else { return }
        watching = true
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Unlock.shared.relock() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Unlock.shared.relock() }
        }
    }

    func relock() {
        lastYes = nil
        if Place.clips.on { ClipboardController.shared.hide() }
        if Place.notes.on { NoteWindow.shared.hide() }
    }
}
