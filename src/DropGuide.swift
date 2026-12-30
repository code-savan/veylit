// Veylit Drop — help. The few settings that decide whether a PC or phone can be
// found, in the order most likely to fix what just happened. Shown inside the
// island (it stays open while you walk over to the device) and in Settings.

import SwiftUI

/// Whose settings to describe.
enum DropSystem: Int, CaseIterable, Identifiable {
    case windows11 = 11, windows10 = 10, android = 0
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .windows11: return "Windows 11"
        case .windows10: return "Windows 10"
        case .android: return "Android"
        }
    }
    static let windows: [DropSystem] = [.windows11, .windows10]
}

/// What went wrong, or `setup` when someone just wants the steps.
enum DropTrouble: Equatable {
    case setup, notFound, unreachable, refused, declined, slow, dropped, push

    func title(on system: DropSystem) -> String {
        if system == .android {
            switch self {
            case .setup: return "Send to an Android phone"
            case .notFound: return "Phone not showing up?"
            case .unreachable: return "The phone didn't answer"
            case .refused: return "The phone turned this Mac away"
            case .declined: return "Can't see the request on the phone?"
            case .slow, .dropped, .push: return "The connection dropped"
            }
        }
        switch self {
        case .setup: return "Get your PC ready"
        case .notFound: return "PC not showing up?"
        case .unreachable: return "The PC didn't answer"
        case .refused: return "The PC turned this Mac away"
        case .declined: return "Can't see the request on the PC?"
        case .slow: return "Make it faster with Wi-Fi"
        case .dropped: return "The connection dropped"
        case .push: return "The PC wasn't ready to receive"
        }
    }

    /// Short enough for a transfer's row; nil keeps the original message.
    func summary(on system: DropSystem) -> String? {
        switch self {
        case .unreachable, .dropped, .push: return title(on: system)
        case .refused where system == .android: return nil // The phone says why.
        case .refused: return "The PC refused the connection"
        default: return nil
        }
    }

    func steps(on system: DropSystem) -> [DropStep] {
        if system == .android {
            switch self {
            case .setup, .notFound: return [.scan, .phoneWiFi, .receiveScreen]
            case .unreachable, .refused: return [.phoneWiFi, .scan, .receiveScreen]
            case .declined: return [.unlock, .scan, .phoneWiFi]
            case .slow, .dropped, .push: return [.phoneAwake, .phoneWiFi, .scan]
            }
        }
        switch self {
        case .setup, .notFound, .refused: return [.sharing, .network, .together]
        case .unreachable: return [.network, .sharing, .together]
        case .declined: return [.prompt, .sharing, .network]
        case .slow: return [.network, .together, .sharing]
        case .dropped: return [.awake, .together, .network]
        case .push: return [.receive, .together, .sharing]
        }
    }

    /// Steps that depend on nothing that went wrong, so any system's fit.
    var general: Bool { self == .setup || self == .notFound }

    /// Which help fits a failed send. Nil when the other device has nothing to do with it
    /// (a file that moved, say).
    static func from(_ error: Error, method: DropMethod, during phase: DropTransfer.Phase) -> DropTrouble? {
        if case .io = error as? DropError, !(method == .quickShare && phase == .sending) { return nil }
        if phase == .preparing { return nil }
        // Full, or stopped by hand: the message says it all.
        if method == .quickShare, case .refused = error as? DropError, phase == .waiting || phase == .sending { return nil }
        if phase == .sending { return .dropped }
        if method == .bluetoothPush { return .push }
        if case .refused = error as? DropError { return .refused }
        return phase == .waiting ? .declined : .unreachable
    }
}

enum DropStep: Identifiable {
    case sharing, network, together, prompt, awake, receive
    case scan, phoneWiFi, receiveScreen, unlock, phoneAwake
    var id: Self { self }

    var symbol: String {
        switch self {
        case .sharing: return "square.and.arrow.up"
        case .network: return "lock.fill"
        case .together: return "wifi"
        case .prompt: return "bell.fill"
        case .awake: return "sun.max.fill"
        case .receive, .receiveScreen: return "tray.and.arrow.down.fill"
        case .scan: return "qrcode.viewfinder"
        case .phoneWiFi: return "wifi"
        case .unlock: return "lock.open.fill"
        case .phoneAwake: return "sun.max.fill"
        }
    }

    var title: String {
        switch self {
        case .sharing: return "Turn on Nearby sharing"
        case .network: return "Set the PC's network to Private"
        case .together: return "Use the same Wi-Fi"
        case .prompt: return "Look in the PC's notifications"
        case .awake: return "Keep the PC awake and close by"
        case .receive: return "Open Receive files first"
        case .scan: return "Scan the code with the phone's camera"
        case .phoneWiFi: return "Use the same Wi-Fi"
        case .receiveScreen: return "Or open Quick Share on the phone"
        case .unlock: return "Unlock the phone and look for Quick Share"
        case .phoneAwake: return "Keep the phone unlocked and close by"
        }
    }

    func detail(on system: DropSystem) -> String {
        let eleven = system == .windows11
        switch self {
        case .sharing: return eleven ? "Settings › System › Nearby sharing › Everyone nearby" : "Settings › System › Shared experiences › Everyone nearby"
        case .network: return eleven ? "Settings › Network & internet › Wi-Fi › your network › Private" : "Settings › Network & Internet › Wi-Fi › your network › Private"
        case .together: return "Same network on both, with Bluetooth on"
        case .prompt: return eleven ? "Click the clock at the bottom right, then Save" : "Open the action center at the bottom right, then Save"
        case .awake: return "Within about 10 metres (30 feet) of this Mac"
        case .receive: return "Bluetooth icon in the PC's taskbar › Receive a File"
        case .scan: return "Choose Android phone here, then tap the link the camera shows"
        case .phoneWiFi: return "Not a guest network: those keep devices from seeing each other"
        case .receiveScreen: return "On its Receive screen the phone shows up here by name"
        case .unlock: return "The request appears there or in the notifications. The PIN should match"
        case .phoneAwake: return "And stay on the Quick Share screen until it's done"
        }
    }
}

extension DropModel {
    var networkNote: String? { networkBlocked ? "Turn on Veylit in System Settings › Privacy & Security › Local Network." : nil }

    /// Opens the help and keeps the island open, since the next move is on the PC.
    func showGuide(_ trouble: DropTrouble, phone: Bool = false) {
        let island = IslandModel.shared
        if guide == nil { guidePinnedIsland = !island.pinned }
        withAnimation(Motion.pick(Motion.morph)) { guide = trouble; guideForPhone = phone; island.pinned = true }
    }

    func closeGuide() {
        withAnimation(Motion.pick(Motion.morph)) {
            guide = nil
            if guidePinnedIsland { IslandModel.shared.pinned = false }
        }
        guidePinnedIsland = false
    }

    /// Done on the other device: retry the send that failed, or look again.
    func tryAfterGuide() {
        closeGuide()
        if let t = transfers.first(where: { $0.trouble != nil }) { retry(t); return }
        if discovering { rescan() } else {
            beginDiscovery()
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { DropModel.shared.endDiscovery() }
        }
    }
}

struct DropGuide: View {
    let trouble: DropTrouble
    @AppStorage("dropGuideWindows") private var stored = 11

    var body: some View {
        let m = DropModel.shared
        let choices = m.guideForPhone ? [.android] : trouble.general ? DropSystem.allCases : DropSystem.windows
        let system = choices.first { $0.rawValue == stored } ?? choices[0]
        let steps = trouble.steps(on: system)
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Text(trouble.title(on: system)).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 4)
                if choices.count > 1 { SystemPicker(choices: choices, selected: system) { stored = $0.rawValue } }
                Button { m.closeGuide() } label: { Image(systemName: "xmark").font(.system(size: 9.5, weight: .bold)) }
                    .buttonStyle(IconButtonStyle(size: 24, filled: true)).help("Close").accessibilityLabel("Close help")
            }
            .frame(height: 26)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(steps.enumerated()), id: \.element) { i, step in
                    StepRow(number: i + 1, step: step, system: system, likely: i == 0 && trouble != .setup)
                }
            }
            HStack(spacing: Space.s) {
                if steps.contains(.network) {
                    Text("Use Private only on Wi-Fi you trust, like home or work.")
                        .font(.system(size: 11)).foregroundStyle(Ink.tertiary).lineLimit(1)
                }
                Spacer(minLength: 4)
                if system == .android && !m.staged.isEmpty {
                    Button("Show Code") { m.closeGuide(); m.invitePhone() }.buttonStyle(ChipButtonStyle(prominent: true))
                } else if !m.transfers.contains(where: { $0.active }) {
                    Button(m.transfers.contains { $0.trouble != nil } ? "Try Again" : "Look Again") { m.tryAfterGuide() }
                        .buttonStyle(ChipButtonStyle(prominent: true))
                }
            }
            .frame(height: 26)
        }
    }

    private struct StepRow: View {
        let number: Int
        let step: DropStep
        let system: DropSystem
        let likely: Bool
        var body: some View {
            HStack(spacing: Space.m) {
                Image(systemName: step.symbol).font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(likely ? .color(Color.black) : Ink.primary)
                    .frame(width: 30, height: 30).background(Circle().fill(likely ? Ink.drop : Ink.fill))
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(step.title).font(.system(size: 12, weight: .semibold))
                        if likely { Text("Try this first").font(.system(size: 10, weight: .semibold)).foregroundStyle(Ink.drop) }
                    }
                    Text(step.detail(on: system)).font(.system(size: 11)).foregroundStyle(Ink.secondary)
                        .lineLimit(1).minimumScaleFactor(0.85).contentTransition(.opacity)
                }
                Spacer(minLength: 0)
            }
            .frame(height: 36)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Step \(number). \(step.title). \(step.detail(on: system))")
        }
    }
}

private struct SystemPicker: View {
    let choices: [DropSystem], selected: DropSystem
    let pick: (DropSystem) -> Void
    @Namespace private var ns
    var body: some View {
        HStack(spacing: 2) {
            ForEach(choices) { v in
                Button { withAnimation(Motion.pick(Motion.snappy)) { pick(v) } } label: {
                    Text(v.title).font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(selected == v ? Ink.primary : Ink.tertiary)
                        .padding(.horizontal, 8).frame(height: 20)
                        .background { if selected == v { Capsule().fill(Color.white.opacity(0.16)).matchedGeometryEffect(id: "system", in: ns) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityAddTraits(selected == v ? .isSelected : [])
            }
        }
        .padding(2).background(Capsule().fill(Ink.fill))
    }
}

/// The same steps for Settings › Drop.
struct DropSetupSection: View {
    @AppStorage("dropGuideWindows") private var stored = 11
    var body: some View {
        let system = DropSystem(rawValue: stored) ?? .windows11
        Section {
            Picker("Send to", selection: $stored) {
                ForEach(DropSystem.allCases) { Text($0.title).tag($0.rawValue) }
            }.pickerStyle(.segmented)
            ForEach(DropTrouble.setup.steps(on: system)) { step in
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(step.title)
                        Text(step.detail(on: system)).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                } icon: { Image(systemName: step.symbol) }
            }
        } header: { Text(DropTrouble.setup.title(on: system)) } footer: {
            Text(system == .android
                 ? "Drag files onto the island, drop them on Drop and choose Android phone. Scan the code and the files go over by themselves. A phone on its Quick Share › Receive screen shows up by name instead, and asks before it takes anything. Uses Android's own Quick Share, so there is nothing to install."
                 : "Then drag files onto the island, drop them on Drop and pick the PC. Use Private only on Wi-Fi you trust, like home or work: on a Public network Windows hides the PC. Needs Windows 10 (1803 or later) or Windows 11. In Finder you can also right-click files › Services › Send with Veylit Drop.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
