// Settings › Appearance.

import SwiftUI

struct AppearancePane: View {
    @AppStorage("idleClock") private var clock = false
    @AppStorage("compactIsland") private var compact = false
    @AppStorage("restingWidthScale") private var restingWidthScale = 1.0
    @State private var style = P.style
    var body: some View {
        SettingsForm {
            Section {
                HStack(spacing: 12) {
                    ForEach(IslandStyle.allCases) { s in
                        StyleOption(style: s, selected: style == s) {
                            style = s
                            IslandModel.shared.setStyle(s)
                            IslandController.shared?.layout()
                            IslandController.shared?.open(IslandModel.shared.tab, pinned: false)
                        }
                    }
                }
                .padding(.vertical, 6)
                Picker("Size when open", selection: $compact) { Text("Regular").tag(false); Text("Compact").tag(true) }
                    .pickerStyle(.segmented)
                    .setting("Size when open")
                    .onChange(of: compact) { _, on in
                        withAnimation(Motion.pick(Motion.morph)) { IslandModel.shared.compact = on }
                        IslandController.shared?.open(IslandModel.shared.tab, pinned: false)
                    }
                if IslandModel.shared.meetsNotch { PaneLink("Place of the tabs", .tabs, at: "Layout") }
            } header: { GroupTitle("Style") }
            Section {
                LabeledContent("Width") {
                    HStack {
                        Slider(value: $restingWidthScale, in: 0...1, step: 0.05)
                            .frame(width: 160)
                        Text("\(Int(restingWidthScale * 100))%").monospacedDigit()
                    }
                }
                .setting("Width")
                .onChange(of: restingWidthScale) { _, value in
                    withAnimation(Motion.pick(Motion.morph)) {
                        IslandModel.shared.restingWidthScale = value
                    }
                }
                SettingToggle("Show the time when nothing's happening", detail: "On Macs without a notch, where Veylit draws one in the same place.", isOn: $clock)
            } header: { GroupTitle("When it's closed") } footer: {
                Caption("Narrower settings may cut short what it shows beside the notch. The notch itself can't get smaller, and the open island stays the same.")
            }
            PetSection()
            LightSection()
        }
    }
}

private struct LightSection: View {
    @AppStorage("livingLight") private var light = true
    @AppStorage("livingLightPower") private var power = true
    @AppStorage("livingLightLocked") private var locked = true
    @AppStorage("livingLightDark") private var dark = false
    @AppStorage("livingLightWake") private var wake = true
    @AppStorage("livingLightMoments") private var moments = true
    @AppStorage("livingLightCopies") private var copies = true
    @AppStorage("wakeStyle") private var wakeStyle = WakeStyle.silk.rawValue
    var body: some View {
        Section {
            SettingToggle("Show light effects on the screen", isOn: $light)
                .onChange(of: light) { _, on in if on { LivingLight.shared.prepare() } else { LivingLight.shared.finish() } }
            SettingToggle("When you plug in or unplug", plays: .power, enabled: light, isOn: $power)
            SettingToggle("Also on the lock screen", enabled: light && power, isOn: $locked)
            SettingToggle("Even if the screen is off", detail: "Lights it up to show the effect, then turns it off again.", enabled: light && power && locked, isOn: $dark)
            SettingToggle("When your Mac wakes or unlocks", plays: .wake, enabled: light, isOn: $wake)
            Picker("Wake animation", selection: $wakeStyle) {
                ForEach(WakeStyle.allCases, id: \.rawValue) { Text($0.name).tag($0.rawValue) }
                Divider()
                Text("Take turns").tag("rotate")
            }
            .setting("Wake animation").disabled(!light || !wake)
            SettingToggle("When headphones connect or the battery is low", plays: .moment, enabled: light, isOn: $moments)
            SettingToggle("When you copy, undo or use the Shelf", plays: .copies, enabled: light, isOn: $copies)
        } header: { GroupTitle("Light effects") } footer: {
            Caption("Light runs from your charger into the island, and the dark clears when you come back. Charging stays out of full-screen apps. Reduce Motion swaps both for a soft glow.")
        }
    }
}

/// A small live drawing of each island style.
private struct StyleOption: View {
    let style: IslandStyle
    let selected: Bool
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                ZStack(alignment: .top) {
                    LinearGradient(colors: [Color(red: 0.35, green: 0.42, blue: 0.75), Color(red: 0.75, green: 0.45, blue: 0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Rectangle().fill(Color.white.opacity(0.25)).frame(height: 9)
                    preview
                }
                .frame(width: 150, height: 86)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(selected ? Color.accentColor : Color.primary.opacity(hover ? 0.25 : 0.1), lineWidth: selected ? 2.5 : 1))
                VStack(spacing: 1) {
                    Text(style.title).font(.system(size: 12, weight: .semibold))
                    Text(style.detail).font(.system(size: 10.5)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(width: 150)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .scaleEffect(hover && !selected ? 1.02 : 1)
        .animation(Motion.snappy, value: hover)
    }

    @ViewBuilder private var preview: some View {
        switch style {
        case .notch:
            IslandShape(flare: 3, radius: 9).fill(Color.black).frame(width: 96, height: 30)
                .overlay(alignment: .top) { HStack { Circle().fill(.pink).frame(width: 7, height: 7); Spacer(); Capsule().fill(.mint).frame(width: 9, height: 4) }.padding(.horizontal, 10).padding(.top, 4) }
        case .glass:
            IslandShape(flare: 3, radius: 12).fill(Color.black.opacity(0.45)).background(.ultraThinMaterial, in: IslandShape(flare: 3, radius: 12))
                .overlay(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .center).clipShape(IslandShape(flare: 3, radius: 12)))
                .frame(width: 110, height: 52)
        case .floating:
            Capsule().fill(Color.black.opacity(0.5)).background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.35), lineWidth: 0.6))
                .frame(width: 92, height: 14).padding(.top, 3)
                .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
        }
    }
}
