// Pets that live in the resting notch.
//
//   PetActor  what a pet does: a short script of steps, played one after another. No drawing and
//             no clock of its own, so it can be tested.
//   PetCanvas draws it. It only runs while something moves. A resting pet costs nothing.
//   PetStage  where it is allowed to be: at home beside the notch when nothing's happening, or
//             strolling through now and then while music or a timer has the notch.
//
// A Mac's camera hides the middle of the notch, so to cross it the notch grows a little and the pet
// walks underneath. That strip never takes clicks from what's behind it.

import AppKit
import Observation
import SwiftUI

extension P {
    static var pet: PetKind? { PetKind(rawValue: defaults.string(forKey: "pet") ?? "") }
    static var petWalks: Bool { bool("petWalks", true) }
}

// MARK: - Behaviour

final class PetActor {
    /// The ground, in the pet's own points from the left. `gap` is what the camera or the clock hides.
    struct World: Equatable {
        var width = 180.0
        var gap: ClosedRange<Double>?
        var walks = true
        /// A short menu bar: leaps and flights stay low.
        var low = false
    }
    enum Gait { case stroll, trot, sprint, prowl, lope, hop, waddle, slide, fly, sidle }
    enum Step {
        case go(Double, Gait)
        case act(Double, (inout PetPose, Double, Double) -> Void)   // seconds; pose, 0…1, seconds so far
        case rest(Double)
        case base((inout PetPose) -> Void)                          // how it holds itself from now on
        case face(Double)
        case floor(Bool)
        case gone
    }

    let kind: PetKind
    var world = World()
    private(set) var pose = PetPose()
    private(set) var x = 20.0
    private(set) var facing = 1.0          // where it's turned to, -1…1, part way while turning
    private(set) var floorDown = false
    private(set) var asleep = false
    private(set) var visiting = false
    private(set) var finished = false      // a visit that has walked off
    /// Seconds until it next has something to do. Nothing needs drawing before then.
    private(set) var pause = 0.0

    var away: () -> Bool = { false }       // nobody's at the Mac
    var lively = false                     // Settings: less resting, more showing off
    var music = false

    private var base = PetPose(), turn = 1.0, speed = 0.0, clock = 0.0, began = 0.0, from = 0.0
    private var steps: [Step] = [], step: Step?
    private var nextWalk = 6.0, lastTrick = -1
    private var dice: any RandomNumberGenerator

    init(_ kind: PetKind, dice: any RandomNumberGenerator = SystemRandomNumberGenerator()) { self.kind = kind; self.dice = dice }

    private func random(_ r: ClosedRange<Double>) -> Double { Double.random(in: r, using: &dice) }
    private func chance(_ p: Double) -> Bool { random(0...1) < p }

    // MARK: places

    /// Half the pet, so it stands clear of the notch's round corners.
    private static let body = 17.0
    private var homes: (Double, Double) {
        guard let gap = world.gap else { return (Self.body, max(Self.body, world.width - Self.body)) }
        return (gap.lowerBound / 2 + 2.5, (gap.upperBound + world.width) / 2 - 2.5)
    }
    private var onLeft: Bool { x < world.width / 2 }

    /// Puts it at home at once, dropping whatever it was doing.
    func settle() {
        steps = []; step = nil; floorDown = false; finished = false; visiting = false; pause = 0; speed = 0
        x = world.gap == nil ? min(max(x, homes.0), homes.1) : (onLeft ? homes.0 : homes.1)
        pose = base
    }
    /// Walks in from one side and out of the other.
    func visit() {
        steps = []; finished = false; visiting = true; asleep = false; base = PetPose(); pose = base; pause = 0; speed = 0
        let left = chance(0.5), start = left ? -22.0 : world.width + 22, end = left ? world.width + 22 : -22
        x = start; turn = left ? 1 : -1; facing = turn; step = nil
        // In, a moment in the middle where you can see it, and out.
        let middle = start + (end - start) * random(0.44...0.56), gaits: (Gait, Gait)
        switch kind {
        case .cat: gaits = (.stroll, .stroll)
        case .dog: gaits = (.sprint, .sprint)
        case .wolf: gaits = (.prowl, .lope)
        case .parrot: gaits = (.fly, .fly)
        case .bunny: gaits = (.hop, .hop)
        case .penguin: gaits = (.waddle, .slide)
        }
        let look = Step.act(1.5) { p, t, s in let h = A.hold(t); p.look = 0.3 * h; p.ears = 0.4 * h; p.wag = sin(s * 9) * 0.5 * h }
        steps = [.floor(true), .go(middle, gaits.0), music ? .act(3.6, dance) : look, .go(end, gaits.1), .floor(false), .gone]
    }
    /// Sitting still, for people who turned motion off.
    func hold() { settle(); base = PetPose(); if kind != .parrot, kind != .penguin { base.sit = 1 }; pose = base; turn = 1; facing = 1; pause = .infinity }
    /// Shows off as soon as it can: it was just chosen.
    func greet() { nextWalk = clock + 1.2 }

    // MARK: time

    /// Moves time on. Returns whether anything changed on screen.
    @discardableResult
    func advance(_ dt: Double) -> Bool {
        clock += dt
        var dt = dt
        if pause > 0 {
            pause = max(0, pause - dt)
            if pause > 0 { return false }
            dt = min(dt, 1.0 / 60)          // the rest of a long wait isn't a leap forward
        }
        var goal = base; goal.phase = pose.phase
        if step == nil { begin(&goal) }
        if let now = step, perform(now, dt, &goal) { step = nil }
        if world.low { goal.lift *= 0.35 }
        pose.ease(to: goal, dt: dt)
        let before = facing
        facing += (turn - facing) * (1 - exp(-dt * 16)); if abs(turn - facing) < 0.02 { facing = turn }
        if case .rest(let s)? = step, facing == before, Self.near(pose, base) {
            pose = base; pause = max(0.01, s - (clock - began))
        }
        return true
    }
    private static func near(_ a: PetPose, _ b: PetPose) -> Bool {
        let d = [a.step - b.step, a.sit - b.sit, a.lie - b.lie, a.curl - b.curl, a.bow - b.bow, a.look - b.look, a.drop - b.drop, a.reach - b.reach, a.tail - b.tail, a.wag - b.wag,
                 a.ears - b.ears, a.paw - b.paw, a.wing - b.wing, a.flap - b.flap, a.slide - b.slide, a.lift - b.lift, a.pitch - b.pitch, a.roll - b.roll, a.squash - b.squash, a.shut - b.shut, a.mouth - b.mouth, a.tongue - b.tongue]
        return d.allSatisfy { abs($0) < 0.012 }
    }

    private func begin(_ goal: inout PetPose) {
        if steps.isEmpty { steps = finished ? [.rest(3600)] : plan() }
        while !steps.isEmpty {
            let next = steps.removeFirst()
            began = clock; from = x; speed = 0
            switch next {
            case .base(let change): base = PetPose(); change(&base); let phase = goal.phase; goal = base; goal.phase = phase
            case .face(let way): turn = way
            case .gone: finished = true
            case .floor(let down): floorDown = down; step = .act(down ? 0.42 : 0.3) { p, t, _ in p.squash = 0.07 * sin(t * .pi) }; return
            default: step = next; return
            }
        }
        step = .rest(0.1)
    }

    private func perform(_ step: Step, _ dt: Double, _ goal: inout PetPose) -> Bool {
        let t = clock - began
        switch step {
        case .rest(let s): return t >= s
        case .act(let s, let play): play(&goal, min(1, t / s), t); return t >= s
        case .go(let to, let gait): return move(to, gait, t, dt, &goal)
        default: return true
        }
    }

    // MARK: getting about

    private var stride: Double {
        switch kind { case .cat: return 2.7; case .dog: return 3.3; case .wolf: return 3.6; case .penguin: return 1.7; default: return 1.5 }
    }

    private func move(_ to: Double, _ gait: Gait, _ t: Double, _ dt: Double, _ p: inout PetPose) -> Bool {
        let left = abs(to - x), way = to >= x ? 1.0 : -1.0, total = max(1, abs(to - from)), done = 1 - left / total
        if gait != .sidle { turn = way }
        // Turn round first, then set off.
        if gait != .sidle, abs(facing - way) > 0.5 { return left < 0.5 }
        var top = 22.0, pull = 90.0
        switch gait {
        case .stroll: top = 23
        case .trot: top = 46; pull = 160
        case .sprint: top = 135; pull = 330
        case .prowl: top = 17; pull = 60
        case .lope: top = 82; pull = 190
        case .waddle: top = 16
        case .slide: top = 105; pull = 105
        case .fly: top = 88; pull = 150
        case .sidle: top = 11
        case .hop:
            // All the travel happens in the air. Each hop is crouch, leap, land.
            let length = 13.0, air = 0.30, cycle = 0.42, n = max(1, (total / length).rounded(.up)), hop = min(n - 1, floor(t / cycle)), f = t - hop * cycle
            let a = min(1, max(0, (f - 0.05) / air)), up = sin(a * .pi)
            x = from + way * total / n * (hop + a)
            p.lift = up * 4.6; p.pitch = a > 0 && a < 1 ? cos(a * .pi) * 0.34 : 0
            p.ears = a > 0 && a < 1 ? -0.35 - 0.6 * (1 - a) : 0.15
            p.squash = a == 0 ? 0.10 : a == 1 ? 0.12 : -0.05
            if t >= n * cycle { x = to; return true }
            return false
        }
        // Speeds up, then slows in time to stop on the spot.
        speed = min(top, speed + pull * dt, (2 * pull * left).squareRoot() + 3)
        let dx = min(left, speed * dt); x += way * dx
        let quick = min(1, speed / top)
        var cycle = 2 * stride / 0.58
        switch gait {
        case .stroll:
            p.step = 0.5 + 0.5 * quick; p.tail = 0.85; p.wag = sin(t * 2.1) * 0.35; p.ears = 0.2
        case .trot:
            p.step = 1.1; p.lift = abs(sin(pose.phase * 2 * .pi)) * 0.55; p.tail = 0.8; p.wag = sin(t * 19) * 0.8; p.ears = 0.12 + sin(pose.phase * 4 * .pi) * 0.12; p.tongue = 0.6; p.mouth = 0.5; cycle *= 1.25
        case .sprint:
            p.step = 1.35; p.bound = 1; p.lift = max(0, sin(pose.phase * 2 * .pi)) * 2.4; p.pitch = cos(pose.phase * 2 * .pi) * 0.11; p.ears = 0.55; p.tongue = 0.9; p.mouth = 0.8; p.tail = 0.4; p.wag = sin(t * 9) * 0.3; cycle *= 3.1
            if left < 26 { p.pitch = 0.17; p.step = 0.3; p.lift = 0; p.ears = -0.1; p.sit = 0.35 }              // skids to a stop
        case .prowl:
            p.step = 0.95; p.drop = 3.4; p.reach = 1.3; p.tail = -0.35; p.ears = 0.35; p.lie = 0.22; p.shut = 0.25; p.wag = sin(t * 1.3) * 0.15
        case .lope:
            p.step = 1.25; p.bound = 0.75; p.lift = max(0, sin(pose.phase * 2 * .pi)) * 1.5; p.pitch = cos(pose.phase * 2 * .pi) * 0.07; p.tail = 0.5; p.reach = 0.7; p.ears = -0.3; cycle *= 2.5
        case .waddle:
            p.step = 1; p.roll = sin(pose.phase * 2 * .pi) * 0.17; p.flap = -0.55 + sin(pose.phase * 4 * .pi) * 0.12
        case .slide:
            p.slide = left > 9 ? 1 : 0; p.flap = -0.75; p.wag = sin(t * 14) * (1 - done); p.look = 0.1; p.lift = t < 0.24 ? sin(t / 0.24 * .pi) * 2.6 : 0
        case .fly:
            p.wing = left > 7 ? 1 : 0.3; p.flap = sin(t * 2 * .pi * 5.2); p.lift = min(1, t * 4) * min(1, left / 16) * (3.0 + sin(done * .pi) * 2.2) + p.flap * -0.5; p.pitch = 0.16 - done * 0.3; p.mouth = done > 0.4 && done < 0.6 ? 0.8 : 0
        case .sidle:
            p.step = 1; p.roll = sin(pose.phase * 2 * .pi) * 0.14; p.drop = abs(sin(pose.phase * 2 * .pi)) * 0.8
        case .hop: break
        }
        pose.phase += dx / (cycle * max(0.4, p.step)); p.phase = pose.phase
        return left - dx < 0.05
    }

    // MARK: scripts

    /// 0 → 1 → 0, holding in the middle.
    private static func hold(_ t: Double, _ edge: Double = 0.18) -> Double {
        let a = min(1, min(t, 1 - t) / edge); return a * a * (3 - 2 * a)
    }
    private typealias A = PetActor
    private var blink: Step { .act(0.17) { p, _, _ in p.shut = 1 } }

    private func plan() -> [Step] {
        if asleep {
            if away() { return [.act(2.6) { p, t, _ in p.squash = 0.035 * sin(t * .pi) }, .rest(9)] }
            asleep = false
            return waking() + [.rest(1)]
        }
        if !lively, away() {
            asleep = true
            return [.act(1.5) { p, t, _ in p.mouth = A.hold(t, 0.3); p.shut = p.mouth; p.look = 0.3 * p.mouth },
                    .base { [kind] p in
                        p.shut = 1; p.lie = 1; p.ears = -0.3
                        if [.cat, .dog, .wolf].contains(kind) { p.curl = 1 }
                        if kind == .penguin || kind == .parrot { p.lie = 0; p.drop = 1.4; p.look = -0.45; p.squash = 0.06 }
                    }, .rest(4)]
        }
        // About to leave: wait for that, rather than starting something else.
        if world.walks, nextWalk > clock, nextWalk - clock < 1.3 { return [.rest(nextWalk - clock + 0.02)] }
        if world.walks, clock >= nextWalk {
            nextWalk = clock + (lively ? random(3...6) : world.gap == nil ? random(14...34) : random(40...85))
            if world.gap != nil {
                let to = onLeft ? homes.1 : homes.0
                return [.base { _ in }, .floor(true)] + crossing(from: x, to: to) + [.floor(false), .face(to > world.width / 2 ? -1 : 1), .rest(1.5)]
            }
            let span = homes.1 - homes.0
            if span > 60 {
                let to = onLeft ? random((homes.0 + span * 0.6)...homes.1) : random(homes.0...(homes.0 + span * 0.4))
                return [.base { _ in }] + crossing(from: x, to: to) + [.rest(1)]
            }
        }
        if !lively, !chance(0.45) { return [.rest(random(2.5...5.5)), blink] + (chance(0.3) ? [.rest(0.12), blink] : []) }
        let tricks = self.tricks(); var i = Int(random(0...0.999) * Double(tricks.count))
        if i == lastTrick { i = (i + 1) % tricks.count }
        lastTrick = i
        return tricks[i] + [.rest(lively ? random(0.4...1.1) : random(2...6))]
    }

    private func waking() -> [Step] {
        let yawn = Step.act(1.3) { p, t, _ in let h = A.hold(t, 0.3); p.mouth = h; p.shut = h; p.look = 0.35 * h; p.tongue = h * 0.5 }
        let stretch = Step.act(1.6) { p, t, _ in let h = A.hold(t, 0.3); p.bow = h; p.tail = h; p.shut = h }
        switch kind {
        case .cat, .dog, .wolf: return [.base { _ in }, stretch, yawn]
        case .parrot, .penguin: return [.base { _ in }, yawn, .act(1) { p, t, s in p.wing = 0.6 * A.hold(t); p.flap = sin(s * 18); p.ears = A.hold(t) }]
        case .bunny: return [.base { _ in }, yawn, .act(0.8) { p, _, s in p.ears = sin(s * 9) * 0.3 }]
        }
    }

    /// Each pet has its own way across.
    private func crossing(from a: Double, to b: Double) -> [Step] {
        func at(_ f: Double) -> Double { a + (b - a) * f }
        let way: [Step]
        switch kind {
        case .cat:          // unhurried, and stops half way because it can
            way = [.go(at(random(0.42...0.56)), .stroll), .base { $0.sit = 1; $0.tail = 0.2 },
                   .act(2.2) { p, t, s in p.look = 0.34 * A.hold(t); p.ears = 0.3; p.wag = sin(s * 3.2) * 0.5; p.shut = t > 0.62 && t < 0.7 ? 1 : 0 },
                   .base { _ in }, .go(b, .stroll)]
        case .dog:          // no brakes
            way = [.act(0.55) { p, t, s in p.bow = A.hold(t, 0.35); p.wag = sin(s * 26); p.tail = 1; p.tongue = 1; p.mouth = 0.8 }, .go(b, .sprint),
                   .act(0.7) { p, _, s in p.wag = sin(s * 24); p.tail = 0.8; p.tongue = 1; p.mouth = 0.7 }]
        case .wolf:         // low and quiet, stops to listen, then goes
            way = [.go(at(0.40), .prowl), .act(1.7) { p, t, _ in let h = A.hold(t, 0.12); p.look = sin(t * 2 * .pi) * 0.22; p.ears = 0.6 * h; p.drop = -0.6 * h; p.tail = 0.1 }, .go(b, .lope)]
        case .parrot:
            way = [.act(0.4) { p, t, _ in p.squash = 0.13 * A.hold(t, 0.4); p.drop = p.squash * 12; p.ears = 1 }, .go(b, .fly),
                   .act(0.45) { p, t, s in p.wing = 0.55 * (1 - t); p.flap = sin(s * 24); p.squash = 0.08 * (1 - t); p.ears = 1 - t }]
        case .bunny:        // bursts, with a leap for no reason
            way = [.go(at(0.30), .hop), .act(0.9) { p, _, s in p.mouth = sin(s * 46) * 0.5 + 0.5; p.ears = sin(s * 5) * 0.22 }, .go(at(0.62), .hop), binky, .go(b, .hop)]
        case .penguin:      // too slow, so it lies down
            way = [.go(at(0.22), .waddle), .act(0.35) { p, t, _ in p.squash = 0.12 * t; p.flap = 0.7 * t }, .go(at(0.90), .slide),
                   .act(0.7) { p, t, s in p.roll = sin(s * 30) * 0.12 * (1 - t); p.flap = sin(s * 26) * (1 - t) }, .go(b, .waddle)]
        }
        return way
    }

    /// On the beat, more or less.
    private var dance: (inout PetPose, Double, Double) -> Void {
        { [kind] p, t, s in
            let h = A.hold(t, 0.1), beat = s * 2 * .pi * 1.95
            p.squash = (0.07 + 0.07 * sin(beat)) * h; p.look = sin(beat / 2) * 0.24 * h; p.wag = sin(beat) * 0.8 * h; p.tail = 0.7 * h
            p.ears = (0.3 + 0.3 * sin(beat)) * h; p.shut = 0.75 * h
            if kind == .parrot { p.drop = (1 + sin(beat)) * 1.5 * h; p.shut = 0 }
            if kind == .penguin { p.flap = sin(beat) * h; p.roll = sin(beat / 2) * 0.17 * h }
        }
    }
    private var binky: Step {
        .act(0.62) { p, t, _ in
            let a = min(1, max(0, (t - 0.12) / 0.72)), up = sin(a * .pi)
            p.lift = up * 6.4; p.roll = sin(a * 2 * .pi) * 0.75; p.pitch = up * 0.35; p.ears = -0.7 * up; p.squash = a == 0 || a == 1 ? 0.14 : -0.07
        }
    }

    /// Little habits, for when it's at home.
    private func tricks() -> [[Step]] {
        switch kind {
        case .cat: return [
            [.base { $0.sit = 1; $0.tail = 0.1 }, .rest(0.4), .act(3.4) { p, t, s in                                 // washes a paw, then behind the ear
                let h = A.hold(t, 0.12); p.paw = h * (0.86 + 0.14 * sin(s * 9)); p.look = -0.26 * h + sin(s * 9) * 0.07 * h; p.tongue = h * max(0, sin(s * 9)); p.shut = 0.8 * h }],
            [.base { _ in }, .act(2.0) { p, t, _ in let h = A.hold(t, 0.3); p.bow = h; p.tail = 1.1 * h; p.shut = h; p.mouth = h * 0.8 }],
            [.base { $0.lie = 1; $0.tail = -0.2 }, .act(3.0) { p, _, s in p.wag = sin(s * 1.7) * 0.7 }, blink],
            [.base { $0.sit = 1; $0.tail = 0.1 }, .act(2.6) { p, t, s in p.look = 0.5 * A.hold(t, 0.14); p.ears = 0.4; p.wag = t > 0.5 ? sin(s * 11) * 0.5 : 0 }],   // sees something
        ]
        case .dog: return [
            [.base { $0.sit = 1 }, .act(2.4) { p, _, s in p.wag = sin(s * 21); p.tail = 0.6; p.tongue = 0.8 + 0.2 * sin(s * 16); p.mouth = 0.6 + 0.2 * sin(s * 16); p.squash = 0.012 * sin(s * 16) }],
            [.base { $0.sit = 1 }, .act(1.8) { p, t, _ in p.look = (t < 0.5 ? 0.34 : -0.26) * A.hold(t < 0.5 ? t * 2 : t * 2 - 1, 0.25); p.ears = 0.8 }],               // what was that?
            [.base { _ in }] + (0..<5).map { _ in Step.face(0) }.enumerated().flatMap { i, _ -> [Step] in                // tail!
                [.face(i % 2 == 0 ? -turn : turn), .act(0.24) { p, t, _ in p.step = 1; p.look = -0.25; p.wag = 1; p.tail = 1; p.lift = sin(t * .pi) * 1.4; p.mouth = 0.8 }] }
                + [.base { $0.sit = 1 }, .act(0.9) { p, _, s in p.roll = sin(s * 9) * 0.09; p.tongue = 1; p.mouth = 0.7 }],
            [.base { _ in }, .act(1.5) { p, t, s in p.bow = A.hold(t); p.wag = sin(s * 25); p.tail = 1; p.tongue = 1; p.mouth = 0.8 }],
            [.base { $0.lie = 1 }, .act(2.0) { p, _, s in p.wag = sin(s * 6) * 0.6 }, blink],
        ]
        case .wolf: return [
            [.base { $0.sit = 1; $0.tail = -0.1 }, .rest(0.35), .act(3.3) { p, t, s in                                 // the howl
                let h = A.hold(t, 0.2); p.look = 0.98 * h; p.mouth = h * (0.85 + 0.15 * sin(s * 22)); p.shut = h; p.ears = -0.9 * h; p.squash = -0.05 * h; p.reach = -0.8 * h }],
            [.base { _ in }, .act(2.4) { p, t, s in let h = A.hold(t); p.drop = 5.2 * h; p.reach = 1.4 * h; p.look = -0.32 * h + sin(s * 12) * 0.04 * h; p.tail = -0.2 }],  // a scent
            [.base { $0.sit = 1; $0.tail = -0.1 }, .act(2.2) { p, t, _ in p.look = sin(t * 2 * .pi) * 0.2; p.ears = 0.55 * A.hold(t) }],
            [.base { $0.lie = 1; $0.tail = -0.4 }, .act(1.4) { p, t, _ in p.shut = 0.5 * A.hold(t); p.wag = sin(t * .pi) * 0.4 }],
        ]
        case .parrot: return [
            [.base { _ in }, .act(2.6) { p, t, s in p.drop = (1 - cos(s * 8.5)) * 1.7; p.reach = p.drop * 0.25; p.ears = A.hold(t); p.wag = sin(s * 8.5) * 0.3 }],         // head-bobbing
            [.base { _ in }, .act(2.4) { p, t, s in let h = A.hold(t, 0.14); p.look = -1.25 * h + sin(s * 13) * 0.1 * h; p.drop = 2.6 * h; p.reach = -1.6 * h; p.mouth = h * max(0, sin(s * 13)) * 0.6; p.shut = 0.7 * h }],
            [.base { _ in }, .act(1.1) { p, t, s in let h = A.hold(t); p.wing = 0.9 * h; p.flap = sin(s * 26); p.lift = h * 1.2; p.ears = h }],
            [.base { _ in }, .act(1.7) { p, t, s in p.mouth = max(0, sin(s * 15)) * A.hold(t); p.look = sin(s * 5) * 0.13; p.ears = 0.8 * A.hold(t) }],                    // telling you about it
            [.base { _ in }, .go(min(max(x + (onLeft ? 5 : -5), homes.0 - 3), homes.1 + 3), .sidle), .rest(0.5), .go(onLeft ? homes.0 : homes.1, .sidle)],
        ]
        case .bunny: return [
            [.base { _ in }, .act(1.6) { p, _, s in p.mouth = 0.5 + 0.5 * sin(s * 44) }],
            [.base { $0.sit = 1 }, .rest(0.25), .act(2.6) { p, t, s in let h = A.hold(t, 0.12); p.paw = h * (0.75 + 0.25 * sin(s * 14)); p.look = -0.16 * h + sin(s * 14) * 0.07; p.shut = h; p.ears = -0.25 * h }],
            [.base { $0.sit = 1 }, .act(2.2) { p, t, s in p.look = 0.18 * A.hold(t); p.ears = sin(s * 4) * 0.25; p.mouth = 0.5 + 0.5 * sin(s * 40) }],                     // up on its toes
            [.base { _ in }, binky, .rest(0.2)],
            [.base { $0.lie = 1; $0.ears = -0.55 }, .rest(3), blink],
        ]
        case .penguin: return [
            [.base { _ in }, .act(1.7) { p, t, s in let h = A.hold(t); p.flap = -1 + h + h * sin(s * 21); p.squash = -0.05 * h; p.look = 0.25 * h; p.mouth = 0.7 * h }],
            [.base { _ in }, .act(2.3) { p, t, s in let h = A.hold(t); p.look = -0.75 * h + sin(s * 11) * 0.07 * h; p.drop = 1.2 * h; p.shut = 0.8 * h; p.reach = 0.4 }],
            [.base { _ in }, .act(1.6) { p, _, s in p.roll = sin(s * 7) * 0.13; p.flap = -0.6 + sin(s * 7) * 0.3 }],
            [.base { _ in }, .act(0.5) { p, t, _ in p.lift = sin(t * .pi) * 2.6; p.flap = sin(t * .pi); p.squash = t < 0.1 || t > 0.9 ? 0.1 : 0 }, .rest(0.15), blink],
            [.base { _ in }, .act(2.2) { p, t, _ in p.look = sin(t * 2 * .pi) * 0.3 }],
        ]
        }
    }
}

// MARK: - Drawing

final class PetCanvas: NSView {
    private final class Sprite: CALayer {
        var kind = PetKind.cat, pose = PetPose(), facing = 1.0, size = 1.0
        override init() { super.init() }
        override init(layer: Any) { super.init(layer: layer); if let s = layer as? Sprite { kind = s.kind; pose = s.pose; facing = s.facing; size = s.size } }
        required init?(coder: NSCoder) { fatalError() }
        override func action(forKey event: String) -> (any CAAction)? { nil }
        override func draw(in c: CGContext) {
            c.translateBy(x: -PetArt.box.minX * size, y: -PetArt.box.minY * size); c.scaleBy(x: size, y: size)
            c.scaleBy(x: abs(facing) < 0.12 ? (facing < 0 ? -0.12 : 0.12) : facing, y: 1)       // turning round
            PetArt.draw(kind, pose, in: c)
        }
    }

    var actor: PetActor
    /// Called after every frame that moved.
    var onStep: ((PetActor) -> Void)?
    /// Out of sight: locked, or behind a full-screen app.
    var outOfSight: () -> Bool = { false }
    var still = false { didSet { if still != oldValue { still ? actor.hold() : actor.settle(); wake() } } }
    /// The ground the pet has, and how big it's drawn, from the size of the view.
    var layoutWorld: (CGSize) -> (PetActor.World, scale: Double) = { (.init(width: $0.width), 1) }

    private let sprite = Sprite()
    private var link: CADisplayLink?
    private var last = 0.0
    private var sleeping: Timer?
    private var scale = 1.0
    private(set) var frames = 0

    init(_ actor: PetActor) {
        self.actor = actor
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(sprite)
        sprite.kind = actor.kind; sprite.anchorPoint = .zero
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stop() } else { wake() }
    }
    override func layout() {
        super.layout()
        guard bounds.width > 1 else { return }
        let (world, size) = layoutWorld(bounds.size)
        // A new song title can nudge the width while it's passing through. That's no reason to stop.
        let moved = actor.visiting ? false : abs(world.width - actor.world.width) > 0.6 || (world.gap == nil) != (actor.world.gap == nil)
        actor.world = world; scale = size
        if moved { still ? actor.hold() : actor.settle() }
        draw()
        wake()
    }

    func stop() { link?.invalidate(); link = nil; sleeping?.invalidate(); sleeping = nil }

    func wake() {
        guard window != nil else { return }
        sleeping?.invalidate(); sleeping = nil
        if still { return draw() }
        if link == nil {
            let l = displayLink(target: self, selector: #selector(tick))
            l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            l.add(to: .main, forMode: .common); link = l
        }
        last = CACurrentMediaTime(); link?.isPaused = false
    }

    @objc private func tick() {
        let now = CACurrentMediaTime(), dt = min(0.05, max(0, now - last)); last = now
        guard window?.occlusionState.contains(.visible) == true, !outOfSight() else { return doze(3, advancing: false) }
        play(dt)
        if actor.pause > 0.05 { doze(actor.pause, advancing: true) }
    }
    func play(_ dt: Double) { if actor.advance(dt) { frames += 1; draw(); onStep?(actor) } }
    /// Nothing moves for a while, so no frames either.
    private func doze(_ seconds: Double, advancing: Bool) {
        link?.isPaused = true
        guard seconds.isFinite else { return }
        let t = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { guard let self else { return }; if advancing { self.actor.advance(seconds) }; self.wake() }
        }
        t.tolerance = seconds * 0.1
        RunLoop.main.add(t, forMode: .common); sleeping?.invalidate(); sleeping = t
    }

    private func draw() {
        let dpr = window?.backingScaleFactor ?? 2, box = PetArt.box
        if sprite.contentsScale != dpr || sprite.size != scale || sprite.bounds.isEmpty {
            sprite.contentsScale = dpr; sprite.size = scale
            sprite.bounds = CGRect(x: 0, y: 0, width: (box.width * scale).rounded(.up), height: (box.height * scale).rounded(.up))
        }
        // The curve at the bottom of the notch eats the last point, so stand just above it.
        sprite.position = CGPoint(x: (actor.x + box.minX) * scale, y: box.minY * scale + 1.5)
        sprite.kind = actor.kind; sprite.pose = actor.pose; sprite.facing = actor.facing
        sprite.setNeedsDisplay()
    }
}

// MARK: - The island's pet

@MainActor @Observable
final class PetStage {
    static let shared = PetStage()
    /// Room for a pet on each side of the notch.
    static let wing: CGFloat = 42
    /// Headroom under the camera. A hopping bunny needs more, for its ears.
    private var strip: CGFloat { kind == .bunny ? 27 : 21 }
    private static let company: Set<CompactKind> = [.media, .timer, .meeting, .task, .shelf]

    private(set) var kind: PetKind? = P.pet
    private(set) var walks = P.petWalks
    /// How far the notch has grown to let the pet under it.
    private(set) var floor: CGFloat = 0
    private(set) var visiting = false
    @ObservationIgnored private var actor: PetActor?
    @ObservationIgnored private var visitTimer: Timer?
    @ObservationIgnored weak var canvas: PetCanvas?

    private var clock: Bool { !IslandModel.shared.geometry.hasNotch && P.idleClock }
    /// Something sits in the middle, so the pet lives beside it.
    var needsWings: Bool { kind != nil && (IslandModel.shared.geometry.hasNotch || clock) }
    var home: Bool { kind != nil && IslandModel.shared.compactKind == .idle }
    var onStage: Bool { kind != nil && (home || (visiting && Self.company.contains(IslandModel.shared.compactKind))) }

    func choose(_ new: PetKind?) {
        P.set(new?.rawValue ?? "", "pet"); if new != nil { Tips.used("pet") }
        leave(); actor = nil; kind = new
        current?.greet(); schedule(first: true)
    }
    func setWalks(_ on: Bool) { P.set(on, "petWalks"); walks = on; canvas?.needsLayout = true; if !on { leave() }; schedule(first: true) }

    var current: PetActor? {
        guard let kind else { return nil }
        if let actor, actor.kind == kind { return actor }
        let a = PetActor(kind)
        a.away = { !DebugFlags.awake && CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) > 180 }
        actor = a; return a
    }

    func world(_ size: CGSize) -> (PetActor.World, scale: Double) {
        let m = IslandModel.shared, room = m.restHeight
        let middle = (size.width - m.restingBaseWidth) / 2
        let scale = min(1, Double(room - 3) / 19.5)
        let gap = !visiting && needsWings && middle > 10 ? (Double(middle) / scale)...(Double(size.width - middle) / scale) : nil
        return (.init(width: size.width / scale, gap: gap, walks: walks, low: !visiting && Double(room) / scale < 27), scale)
    }

    func stepped(_ a: PetActor) {
        // The music stopped half way across: it lives here now.
        if visiting, home { leave(); canvas?.needsLayout = true; return schedule() }
        let down: CGFloat = a.floorDown ? strip : 0
        if floor != down { floor = down }
        if a.finished { leave(); schedule() }
    }

    /// The island opened, or something else needs it.
    func leave() {
        if visiting { visiting = false }
        if floor != 0 { floor = 0 }
        actor?.settle()
    }

    // MARK: passing through while the notch is busy

    func schedule(first: Bool = false) {
        visitTimer?.invalidate(); visitTimer = nil
        guard kind != nil, walks, !Motion.reduceMotion else { return }
        let t = Timer(timeInterval: first ? 20 : .random(in: 60...110), repeats: false) { _ in MainActor.assumeIsolated { PetStage.shared.tryVisit() } }
        t.tolerance = 5
        RunLoop.main.add(t, forMode: .common); visitTimer = t
    }
    func tryVisit(force: Bool = false) {
        let m = IslandModel.shared
        guard let a = current, !visiting, m.displayMode == .compact, force || IslandController.shared?.quietForPet == false, Self.company.contains(m.compactKind), !m.hovering else { return schedule() }
        a.music = m.compactKind == .media
        visiting = true
        a.world = world(CGSize(width: m.targetSize.width - m.flare * 2, height: m.restHeight)).0
        a.visit()
    }
}

struct PetIsland: NSViewRepresentable {
    var kind: PetKind?
    func makeNSView(context: Context) -> PetCanvas {
        let stage = PetStage.shared, view = PetCanvas(stage.current ?? PetActor(kind ?? .cat))
        view.layoutWorld = { PetStage.shared.world($0) }
        view.onStep = { [weak view] a in if PetStage.shared.canvas === view { PetStage.shared.stepped(a) } }
        view.outOfSight = { IslandController.shared?.quietForPet ?? false }
        stage.canvas?.stop(); stage.canvas = view
        view.still = context.environment.accessibilityReduceMotion
        return view
    }
    func updateNSView(_ view: PetCanvas, context: Context) {
        if let a = PetStage.shared.current, a !== view.actor { view.actor = a; view.needsLayout = true; view.wake() }
        view.still = context.environment.accessibilityReduceMotion
    }
    static func dismantleNSView(_ view: PetCanvas, coordinator: ()) {
        view.stop()
        guard PetStage.shared.canvas === view else { return }
        PetStage.shared.canvas = nil
        // Not while SwiftUI is still taking views apart.
        DispatchQueue.main.async { if PetStage.shared.canvas == nil { PetStage.shared.leave(); PetStage.shared.schedule() } }
    }
}

// MARK: - Settings

struct PetSection: View {
    @State private var chosen = P.pet
    @State private var walks = P.petWalks
    var body: some View {
        Section {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 12) {
                PetOption(kind: nil, selected: chosen == nil) { pick(nil) }
                ForEach(PetKind.allCases) { k in PetOption(kind: k, selected: chosen == k) { pick(k) } }
            }
            .padding(.vertical, 6)
            SettingToggle("Let it go for walks", isOn: $walks).disabled(chosen == nil)
                .onChange(of: walks) { _, on in PetStage.shared.setWalks(on) }
            Text(chosen?.about ?? "A small companion for a quiet notch. Each one moves and behaves in its own way.")
                .font(.caption).foregroundStyle(.secondary)
        } header: { GroupTitle("Pet") }
    }
    private func pick(_ k: PetKind?) { chosen = k; withAnimation(Motion.pick(Motion.morph)) { PetStage.shared.choose(k) } }
}

private extension PetKind {
    var about: String { "\(detail) It curls up when you're away, and strolls past now and then while music plays." }
}

private struct PetOption: View {
    let kind: PetKind?
    let selected: Bool
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack(alignment: .top) {
                    LinearGradient(colors: [Color(red: 0.35, green: 0.42, blue: 0.75), Color(red: 0.75, green: 0.45, blue: 0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    IslandShape(flare: 4, radius: 11).fill(.black).padding(.horizontal, 8).frame(height: kind == nil ? 16 : 40)
                    if let kind { PetPreview(kind: kind).padding(.horizontal, 14).frame(height: 40) }
                }
                .frame(height: 60).frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(selected ? Color.accentColor : Color.primary.opacity(hover ? 0.25 : 0.1), lineWidth: selected ? 2.5 : 1))
                Text(kind?.title ?? "None").font(.system(size: 12, weight: selected ? .semibold : .regular))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .scaleEffect(hover && !selected && !Motion.reduceMotion ? 1.02 : 1)
        .animation(Motion.pick(Motion.snappy), value: hover)
        .accessibilityLabel(kind?.title ?? "No pet").accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct PetPreview: NSViewRepresentable {
    let kind: PetKind
    var scale = 1.35
    func makeNSView(context: Context) -> PetCanvas {
        let a = PetActor(kind); a.lively = true
        let view = PetCanvas(a), scale = scale
        view.layoutWorld = { (.init(width: $0.width / scale), scale) }
        view.layer?.masksToBounds = true
        view.still = context.environment.accessibilityReduceMotion
        return view
    }
    func updateNSView(_ view: PetCanvas, context: Context) { view.still = context.environment.accessibilityReduceMotion }
    static func dismantleNSView(_ view: PetCanvas, coordinator: ()) { view.stop() }
}

// MARK: - The welcome card

/// The notch up close, with the chosen pet living in it. Until one is chosen, they take turns.
struct PetTourStage: View {
    let chosen: PetKind?
    @State private var turn = 0
    private var shown: PetKind { chosen ?? PetKind.allCases[turn % PetKind.allCases.count] }
    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                TourWallpaper()
                IslandShape(flare: 12, radius: 34).fill(.black).frame(width: 372, height: 142)
                    .shadow(color: .black.opacity(0.35), radius: 14, y: 5)
                PetPreview(kind: shown, scale: 3.6).frame(width: 316, height: 136)
                    .id(shown).transition(.opacity)
            }
            .frame(width: TourFrame.screen.width, height: TourFrame.screen.height).clipped()
            Text("\(shown.title). \(shown.detail)")
                .font(.system(size: 12.5, weight: .semibold)).lineLimit(1).contentTransition(.opacity)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: TourFrame.size.width, height: TourFrame.size.height)
        .background(Color(white: 0.09))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.14)))
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .animation(Motion.pick(Motion.snappy), value: shown)
        .task(id: chosen) {
            guard chosen == nil, !Motion.reduceMotion else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(7)) } catch { return }
                turn += 1
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(shown.title). \(shown.detail)")
    }
}

/// No pet, or one of the six. It moves in as soon as it's picked.
struct PetTourPicker: View {
    @Binding var chosen: PetKind?
    var body: some View {
        HStack(spacing: 7) {
            tile(nil)
            ForEach(PetKind.allCases) { tile($0) }
        }
        .frame(width: TourFrame.size.width)
    }
    private func tile(_ kind: PetKind?) -> some View {
        let on = chosen == kind
        return Button {
            guard !on else { return }
            withAnimation(Motion.pick(Motion.snappy)) { chosen = kind }
            withAnimation(Motion.pick(Motion.morph)) { PetStage.shared.choose(kind) }
        } label: {
            VStack(spacing: 5) {
                Group {
                    if let kind { PetPortrait(kind: kind) }
                    else { Image(systemName: "nosign").font(.system(size: 17, weight: .medium)).foregroundStyle(.white.opacity(0.55)) }
                }
                .frame(maxWidth: .infinity).frame(height: 46)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.black))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(on ? Color.accentColor : .white.opacity(0.12), lineWidth: on ? 2.5 : 1))
                Text(kind?.title ?? "No pet").font(.system(size: 11, weight: on ? .semibold : .regular)).foregroundStyle(on ? .primary : .secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(kind.map { "\($0.title). \($0.detail)" } ?? "No pet").accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A pet standing still.
private struct PetPortrait: View {
    let kind: PetKind
    var body: some View {
        Canvas { context, size in
            context.withCGContext { c in
                c.translateBy(x: size.width / 2, y: size.height - 8); c.scaleBy(x: 1.45, y: -1.45)
                PetArt.draw(kind, PetPose(), in: c)
            }
        }
    }
}
