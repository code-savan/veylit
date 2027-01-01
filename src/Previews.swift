// The ▶ beside a setting: shows its effect once, even while it's off. Nothing is saved.

import AppKit
import SwiftUI

enum EffectPreview {
    case power, wake, moment, copies
    case volume, brightness, battery, device, song, meeting, bars
    case vibration, lockScreen

    private var inIsland: Bool {
        switch self {
        case .volume, .brightness, .battery, .device, .song, .meeting, .bars: return true
        case .power, .wake, .moment, .copies, .vibration, .lockScreen: return false
        }
    }

    /// Privacy keeps the island quiet, Reduce Motion has no wake animation, and some Macs have no battery.
    @MainActor var available: Bool {
        if self == .wake { return !Motion.reduceMotion }
        if self == .battery, !SystemModel.shared.hasBattery { return false }
        return !inIsland || !Activities.shared.privacy
    }

    @MainActor func play() {
        let island = IslandModel.shared, system = SystemModel.shared
        if inIsland { IslandController.shared?.collapse(); island.clearPreviews() }
        switch self {
        case .power: LivingLight.shared.previewPower()
        case .wake: LivingLight.shared.previewWake()
        case .moment: LivingLight.shared.preview(.glow(warm: false))
        case .copies: LivingLight.shared.preview(.pulse(.copy))
        case .volume: island.showHUD(.volume, value: system.muted ? 0 : Double(system.volume))
        case .brightness: island.showHUD(.brightness, value: Double(system.brightness))
        case .battery: island.showHUD(.battery, value: Double(system.batteryLevel) / 100, charging: true, seconds: 2.4)
        case .device: island.showPeek(.sampleDevice)
        case .song: island.showPeek(.sampleSong)
        case .meeting: island.showSample(.meeting)
        case .bars: island.showSample(.bars)
        case .vibration: vibrate()
        case .lockScreen: LockCards.shared.preview()
        }
    }
}

struct PreviewButton: View {
    let effect: EffectPreview
    let name: String
    var body: some View {
        Button { effect.play() } label: {
            Image(systemName: "play.fill").font(.system(size: 9)).frame(width: 22, height: 18).contentShape(Rectangle())
        }
        .buttonStyle(.borderless).disabled(!effect.available)
        .help("See it").accessibilityLabel("Preview \(name)")
    }
}

// MARK: - Made-up examples

/// What sits beside the notch.
enum IslandSample: Equatable { case meeting, bars }

extension BTDevice {
    static let sample = BTDevice(id: "sample", name: "Your headphones", kind: .airpodsPro, connected: true, single: nil, left: 82, right: 76, caseLevel: 54)
}

struct SampleSongRow: View {
    var body: some View {
        HStack(spacing: Space.m) {
            SampleCover(size: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text("A new song").font(.system(size: 13, weight: .semibold))
                Text("Its artist").font(.system(size: 12)).foregroundStyle(Ink.secondary)
            }
            Spacer(minLength: 8)
            Waveform(playing: true, color: .pink).frame(width: 20, height: 16)
        }
    }
}

struct SampleLeading: View {
    let sample: IslandSample?
    var body: some View {
        if sample == .meeting {
            Image(systemName: "calendar").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.red)
        } else {
            SampleCover(size: 18)
        }
    }
}

struct SampleTrailing: View {
    let sample: IslandSample?
    var body: some View {
        if sample == .meeting {
            Text("25m").font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(Ink.secondary)
        } else {
            Waveform(playing: true, color: .pink).frame(width: 16, height: 12)
        }
    }
}

private struct SampleCover: View {
    let size: CGFloat
    var body: some View {
        RoundedRectangle(cornerRadius: size / 4, style: .continuous).fill(LinearGradient(colors: [.pink, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay { Image(systemName: "music.note").font(.system(size: size * 0.45, weight: .semibold)) }
            .frame(width: size, height: size)
    }
}
