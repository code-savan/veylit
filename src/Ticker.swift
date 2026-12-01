// A shared clock for timelines. SwiftUI's TimelineView pauses when macOS
// thinks a window isn't visible — which is exactly what happens to the
// lock-screen card — so progress bars read time from this ticker instead.
// It only runs while something on screen needs it, and while music plays it
// re-syncs with the player every 15 s so the position can't drift.

import Foundation
import Observation

@MainActor @Observable
final class Ticker {
    static let shared = Ticker()
    var now = Date()

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var users = Set<String>()
    @ObservationIgnored private var lastResync = Date.distantPast

    func acquire(_ user: String) {
        users.insert(user)
        now = Date()
        MediaEngine.shared.resync()
        lastResync = Date()
        guard timer == nil else { return }
        let t = Timer(timeInterval: 0.5, repeats: true) { _ in MainActor.assumeIsolated { Ticker.shared.tick() } }
        t.tolerance = 0.05
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func release(_ user: String) {
        users.remove(user)
        if users.isEmpty { timer?.invalidate(); timer = nil }
    }

    private func tick() {
        now = Date()
        if MediaModel.shared.playing && now.timeIntervalSince(lastResync) > 15 {
            lastResync = now
            MediaEngine.shared.resync()
        }
    }
}
