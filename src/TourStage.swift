// The small moving pictures in the welcome tour: a Mac screen in miniature, with a
// pointer that does the thing step by step, the way you would. Every picture is
// worked out from the time alone, so any moment can be drawn, checked or exported.

import AppKit
import SwiftUI

enum TourScene: String, CaseIterable, Identifiable {
    case music, copies, note, undo, send, shelf, focus, meeting, desktops, devices, privacy, light, login
    var id: String { rawValue }

    /// The features on the last card, in the order they play.
    static var everything: [TourScene] {
        [.copies, .shelf, .focus, .music, .meeting, .desktops, .send, .undo, .note, .devices, .privacy, .light].filter(\.isOn)
    }
    /// The island opening on what it usually opens on.
    static var opening: TourScene { P.music ? .music : P.focusTab ? .focus : .copies }
    /// Nothing about a part that's switched off. Undo and Desktops have something to show without their tab.
    var isOn: Bool {
        switch self {
        case .music: P.music
        case .send: P.drop
        case .note: P.notes
        case .meeting: P.today
        case .shelf: P.shelfTab
        case .focus: P.focusTab
        default: true
        }
    }

    var name: String {
        switch self {
        case .music: "Music"
        case .copies: "Copies"
        case .note: "Notes"
        case .undo: "Undo"
        case .send: "Send"
        case .shelf: "Shelf"
        case .focus: "Focus"
        case .meeting: "Meetings"
        case .desktops: "Desktops"
        case .devices: "Batteries"
        case .privacy: "Privacy"
        case .light: "Light"
        case .login: "Ready"
        }
    }
    var symbol: String {
        switch self {
        case .music: "play.fill"
        case .copies: "doc.on.doc"
        case .note: "square.and.pencil"
        case .undo: "arrow.uturn.backward"
        case .send: "paperplane.fill"
        case .shelf: "square.dashed"
        case .focus: "checklist"
        case .meeting: "calendar"
        case .desktops: "square.grid.2x2.fill"
        case .devices: "battery.75percent"
        case .privacy: "eye.slash.fill"
        case .light: "sparkles"
        case .login: "power"
        }
    }
    var detail: String {
        switch self {
        case .music: "Play, skip and scrub, whatever is playing"
        case .copies: "⌃⌥V opens everything you copied today"
        case .note: "⌃⌥N for a note over anything"
        case .undo: "⌃⌥Z brings back a closed app or moved file"
        case .send: "Files to Windows and Android, no app there"
        case .shelf: "Park files in the notch while you work"
        case .focus: "Your tasks, and a timer that stays in sight"
        case .meeting: "Your next meeting, from Apple or Google Calendar"
        case .desktops: "Every desktop, and windows between them"
        case .devices: "Headphones, mouse and Mac at a glance"
        case .privacy: "⌃⌥P hides it all before you share a screen"
        case .light: "The screen answers when you plug in"
        case .login: "Ready when your Mac is"
        }
    }

    /// What each step says, and when it starts.
    var steps: [(at: Double, text: String)] {
        switch self {
        case .music: [(0, "Move the pointer up to the notch"), (1.6, "It opens on whatever is playing"), (3.1, "Skip, pause or scrub from there")]
        case .send: [(0, "Pick up a file in Finder"), (1.2, "Drag it to the notch and let go on Drop"), (3.7, "Choose the PC"), (5.2, "Click Save on the PC. It needs no app"), (8.5, "For a phone, choose Android phone and scan the code")]
        case .shelf: [(0, "Pick up a file in Finder"), (1.2, "Drag it to the notch and let go on Shelf"), (4.1, "It waits there while you do something else"), (6.6, "Drag it out where you need it")]
        case .copies: [(0, "Copy things the way you always do"), (3.1, "Press ⌃⌥V to see everything you copied"), (5.0, "Pick one with the arrows, even from this morning"), (6.8, "Press Return and it pastes where you were typing")]
        case .note: [(0, "Press ⌃⌥N in any app"), (1.7, "Type. It saves by itself"), (5.6, "Esc puts it away")]
        case .undo: [(0, "Quit an app by accident?"), (2.2, "Press ⌃⌥Z and it comes back"), (4.6, "The Undo tab keeps the rest, moved files too")]
        case .focus: [(0, "Open Focus in the notch"), (1.8, "Pick a time and press Start"), (3.0, "The time stays in the notch while you work")]
        case .meeting: [(0, "The notch counts down to your next meeting"), (1.7, "Open it and click Join"), (4.0, "You're in. Google Calendar works too")]
        case .desktops: [(0, "Hold a window by its title bar"), (1.2, "Drag it up to the notch"), (2.6, "Let go on another desktop"), (4.6, "Click that desktop to go there")]
        case .devices: [(0, "Click the battery in the notch"), (2.5, "Headphones, mouse and Mac in one place")]
        case .privacy: [(0, "About to share your screen?"), (1.5, "Press ⌃⌥P. Titles and notes are hidden"), (5.0, "Press it again when you're done")]
        case .light: [(0, "Plug your Mac in"), (1.4, "The edge of the screen lights up, and the notch shows your battery")]
        case .login: [(0, "Turn your Mac on"), (2.0, "Veylit is already there")]
        }
    }
    /// One time through, in seconds.
    var length: Double {
        switch self {
        case .music: 7.4
        case .send: 12.6
        case .shelf: 10.8
        case .copies: 9.6
        case .note: 7.4
        case .undo: 8.8
        case .focus: 7.6
        case .meeting: 7.4
        case .desktops: 8.6
        case .devices: 6.4
        case .privacy: 7
        case .light: 5.6
        case .login: 6
        }
    }
    /// The one moment that says the most, for people who prefer no motion.
    var rest: Double {
        switch self {
        case .music: 3
        case .send: 3.1
        case .shelf: 3.1
        case .copies: 6
        case .note: 5
        case .undo: 6.8
        case .focus: 2.2
        case .meeting: 2.6
        case .desktops: 3.6
        case .devices: 4
        case .privacy: 3
        case .light: 3
        case .login: 4
        }
    }
}

/// The screen and the line under it that says what is happening. Plays its scene over and over.
struct TourStage: View {
    let scene: TourScene
    var body: some View { Player(scene: scene).id(scene) }

    private struct Player: View {
        let scene: TourScene
        @State private var began = Date()
        var body: some View {
            Group {
                if Motion.reduceMotion { TourFrame(scene: scene, t: scene.rest) }
                else {
                    TimelineView(.animation) { now in
                        TourFrame(scene: scene, t: max(0, now.date.timeIntervalSince(began)).truncatingRemainder(dividingBy: scene.length))
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(scene.steps.map(\.text).joined(separator: ". "))
        }
    }
}
