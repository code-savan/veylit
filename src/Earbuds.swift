import SwiftUI

struct EarbudPanel: View {
    let session: EarbudSession
    var detailed = false
    private var busy: Bool { session.busy }
    private let names: [UInt8: String] = [6: "Game mode", 27: "Spatial audio", 4: "In-ear detection",
                                         17: "Dual connection", 38: "Dynamic audio"]
    private let actions: [UInt8: String] = [0: "None", 1: "Play / pause", 3: "Voice assistant",
        5: "Previous track", 6: "Next track", 8: "Cycle noise control", 11: "Volume up",
        12: "Volume down", 13: "Switch devices", 17: "Game mode"]

    var body: some View {
        VStack(alignment: .leading, spacing: detailed ? 10 : 6) {
            HStack(spacing: 8) {
                Button { DevicesModel.shared.earbudSession = nil } label: {
                    Image(systemName: "chevron.left.circle.fill").font(.title3)
                }
                .buttonStyle(.plain).help("Back to devices and close earbud controls")
                .accessibilityLabel("Back to devices")
                Text(session.device.name).font(.headline).lineLimit(1)
                Spacer(minLength: 0)
                if busy { ProgressView().controlSize(.small) }
                if session.connected {
                    Button { session.refresh() } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.plain).disabled(busy).help("Refresh settings").accessibilityLabel("Refresh settings")
                }
            }
            if session.connected {
                HStack(spacing: 12) {
                    if !session.battery.isEmpty {
                        battery("L", session.battery[1])
                        battery("R", session.battery[2])
                        battery("Case", session.battery[3])
                    }
                    Spacer(minLength: 0)
                    Text("Experimental").foregroundStyle(.orange)
                }.font(.caption).monospacedDigit()
                if let error = session.error {
                    Text(error).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                controls.disabled(busy)
            } else {
                Text(session.error ?? "Connecting…").fixedSize(horizontal: false, vertical: true)
                if !busy {
                    Text("Check Bluetooth and quit other earbud controllers before retrying.").font(.caption)
                    Button("Retry") { session.connect() }
                }
            }
        }
        .controlSize(.small)
        .font(detailed ? .body : .system(size: 12))
        .padding(.vertical, 4)
    }

    @ViewBuilder private func battery(_ label: String, _ bud: EarbudSession.Charge?) -> some View {
        if let bud {
            HStack(spacing: 3) {
                Text(label).foregroundStyle(.secondary)
                Text("\(bud.percent)%")
                if bud.isCharging { Image(systemName: "bolt.fill").foregroundStyle(.green) }
            }
        }
    }

    @ViewBuilder private var controls: some View {
        let profile = session.profile
        if let noise = session.noise, !profile.modes.isEmpty {
            HStack {
                Text("Noise control")
                Spacer()
                Menu(profile.modes.first { $0.id == noise }?.title ?? "Choose") {
                    ForEach(profile.modes) { mode in
                        Button(mode.title) { session.setNoise(mode.id) }
                    }
                }.fixedSize()
            }
        }
        if let eq = session.eq, !profile.eq.isEmpty {
            HStack {
                Text("Equalizer")
                Spacer()
                Menu(profile.preset(eq)) {
                    ForEach(profile.eq, id: \.self) { preset in
                        Button(profile.preset(preset)) { session.setEQ(preset) }
                    }
                }.fixedSize()
            }
        }
        let switches = profile.flags.filter { session.flags[$0] != nil }
        let columns = detailed ? 1 : 2
        ForEach(Array(stride(from: 0, to: switches.count, by: columns)), id: \.self) { start in
            HStack(spacing: 20) {
                ForEach(switches[start...].prefix(columns), id: \.self) { option in
                    HStack(spacing: 4) {
                        Text(names[option] ?? "Feature")
                        Spacer(minLength: 0)
                        Toggle(names[option] ?? "Feature", isOn: Binding(
                            get: { session.flags[option] == true },
                            set: { enabled in session.setFlag(option, to: enabled) }
                        )).labelsHidden().toggleStyle(.switch)
                    }.frame(maxWidth: .infinity)
                }
                if !detailed && start + 1 == switches.count { Color.clear.frame(height: 1) }
            }
        }
        if detailed {
            ForEach(session.gestures) { touch in
                HStack {
                    Text(touch.label)
                    Spacer()
                    Menu(actions[touch.function] ?? "Other") {
                        ForEach(profile.functions(touch.action), id: \.self) { action in
                            Button(actions[action] ?? "Other") { session.assign(touch, to: action) }
                        }
                    }.fixedSize()
                }
            }
        }
        if !busy && session.noise == nil && session.eq == nil && switches.isEmpty {
            Text("No quick settings reported. Try refreshing.").font(.caption)
        }
    }
}
