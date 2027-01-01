// Tips: one quiet line under what you're already doing, like a game's loading
// screen. At most one a day, never for something you already use, and each one
// stops after two showings. What you've used is remembered only on this Mac.

import AppKit
import Observation
import SwiftUI

extension P { static var tips: Bool { bool("tips", true) } }

@MainActor @Observable
final class Tips {
    static let shared = Tips()
    struct Tip: Equatable { let id: String, symbol: String, text: String }
    static let height: CGFloat = 26

    private(set) var current: Tip?
    /// A new feature's name goes here once per release.
    static let all: [Tip] = [
        Tip(id: "swipe", symbol: "hand.draw", text: "Swipe sideways on the notch with two fingers to change song"),
        Tip(id: "clipboard", symbol: "doc.on.clipboard", text: "⌃⌥V shows everything you copied"),
        Tip(id: "note", symbol: "square.and.pencil", text: "The pencil up here opens a floating note. So does ⌃⌥N"),
        Tip(id: "undo", symbol: "arrow.uturn.backward", text: "⌃⌥Z brings back the last thing you closed or moved"),
        Tip(id: "drop", symbol: "paperplane", text: "Drag a file onto the notch to send it to a Windows PC or Android phone"),
        Tip(id: "pet", symbol: "pawprint", text: "A small pet can live up here. Choose one in Settings, Appearance"),
    ]

    static func used(_ id: String) {
        P.set(true, "tip.\(id).used")
        if shared.current?.id == id { shared.hide() }
    }
    static func isUsed(_ id: String) -> Bool { P.bool("tip.\(id).used", false) }

    /// Picks by what's going on now. Pure, so it can be tested.
    static func pick(musicPlaying: Bool, recentCopies: Int, undoable: Bool, drop: Bool, notes: Bool = P.notes, pet: Bool = false, shown: (String) -> Int, used: (String) -> Bool) -> Tip? {
        var fits: [String] = []
        if recentCopies >= 3 { fits += notes ? ["clipboard", "note"] : ["clipboard"] }
        if undoable { fits.append("undo") }
        if musicPlaying { fits.append("swipe") }
        if drop { fits.append("drop") }
        if pet { fits.append("pet") }
        return fits.first { !used($0) && shown($0) < 2 }.flatMap { id in all.first { $0.id == id } }
    }

    /// Called when the notch opens.
    func consider() {
        guard P.tips, current == nil, !Activities.shared.privacy, Date().timeIntervalSince1970 - P.double("tip.last", 0) > 86_400 else { return }
        let soon = Date().addingTimeInterval(-300)
        guard let tip = Self.pick(musicPlaying: MediaModel.shared.playing && P.gestures, recentCopies: ClipboardModel.shared.items.filter { $0.date > soon }.count,
                                  undoable: P.undo && !RecentsModel.shared.actions.isEmpty, drop: P.drop && DropModel.shared.history.isEmpty, pet: P.pet == nil,
                                  shown: { Int(P.double("tip.\($0).shown", 0)) }, used: Self.isUsed) else { return }
        P.set(Date().timeIntervalSince1970, "tip.last")
        P.set(P.double("tip.\(tip.id).shown", 0) + 1, "tip.\(tip.id).shown")
        current = tip
    }

    func hide() { withAnimation(Motion.pick(Motion.morph)) { current = nil } }
}

struct TipLine: View {
    var body: some View {
        if let tip = Tips.shared.current {
            HStack(spacing: 6) {
                Image(systemName: tip.symbol).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Ink.focus)
                Text(tip.text).font(.system(size: 12)).foregroundStyle(Ink.secondary).lineLimit(1)
                Button { Tips.shared.hide() } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Ink.tertiary) }
                    .buttonStyle(IconButtonStyle(size: 18)).accessibilityLabel("Hide tip")
            }
            .frame(height: Tips.height)
            .transition(.opacity)
        }
    }
}
