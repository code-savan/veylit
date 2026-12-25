// AirPods and Bluetooth devices: connect/disconnect cards with battery rings,
// and a Devices card (opened from the battery button in the island).

import AppKit
import SwiftUI
import IOBluetooth
import CoreBluetooth
import Observation

struct BTDevice: Identifiable, Equatable {
    enum Kind: Equatable { case airpods, airpodsPro, airpodsMax, beats, headphones, speaker, keyboard, mouse, trackpad, gamepad, other }
    let id: String
    var name: String
    var kind: Kind
    var connected: Bool
    var single: Int?
    var left: Int?
    var right: Int?
    var caseLevel: Int?

    var symbol: String {
        switch kind {
        case .airpods: return "airpods"
        case .airpodsPro: return "airpodspro"
        case .airpodsMax: return "airpodsmax"
        case .beats: return "beats.headphones"
        case .headphones: return "headphones"
        case .speaker: return "hifispeaker.fill"
        case .keyboard: return "keyboard"
        case .mouse: return "computermouse.fill"
        case .trackpad: return "rectangle.and.hand.point.up.left.fill"
        case .gamepad: return "gamecontroller.fill"
        case .other: return "dot.radiowaves.left.and.right"
        }
    }
    var isAudio: Bool { [.airpods, .airpodsPro, .airpodsMax, .beats, .headphones, .speaker].contains(kind) }
    var isEarbuds: Bool { [.airpods, .airpodsPro].contains(kind) }
    var hasBattery: Bool { single != nil || left != nil || right != nil || caseLevel != nil }
    /// The lowest reported level — the one that matters.
    var lowest: Int? { [single, left, right].compactMap { $0 }.min() }

    static func kind(name: String, major: BluetoothDeviceClassMajor, minor: BluetoothDeviceClassMinor) -> Kind {
        let n = name.lowercased()
        if n.contains("airpods max") { return .airpodsMax }
        if n.contains("airpods pro") { return .airpodsPro }
        if n.contains("airpods") { return .airpods }
        if n.contains("beats") || n.contains("powerbeats") { return .beats }
        if n.contains("keyboard") { return .keyboard }
        if n.contains("trackpad") { return .trackpad }
        if n.contains("mouse") { return .mouse }
        if n.contains("controller") || n.contains("dualsense") || n.contains("xbox") { return .gamepad }
        if major == UInt32(kBluetoothDeviceClassMajorAudio) {
            let headset: [UInt32] = [UInt32(kBluetoothDeviceClassMinorAudioHeadset), UInt32(kBluetoothDeviceClassMinorAudioHeadphones), UInt32(kBluetoothDeviceClassMinorAudioHandsFree)]
            return headset.contains(minor) ? .headphones : .speaker
        }
        if major == UInt32(kBluetoothDeviceClassMajorPeripheral) { return .mouse }
        return .other
    }
}

@MainActor @Observable
final class DevicesModel {
    static let shared = DevicesModel()
    var devices: [BTDevice] = [] {
        didSet {
            if let selected = earbudSession?.device,
               !devices.contains(where: { $0.id == selected.id && $0.name == selected.name && $0.connected }) {
                earbudSession = nil
            }
        }
    }
    var earbudSession: EarbudSession? {
        didSet { oldValue?.close() }
    }

    func openControls(_ device: BTDevice) {
        guard earbudSession == nil, EarbudSession.supports(device),
              connected.contains(where: { $0.id == device.id && $0.name == device.name }) else { return }
        earbudSession = EarbudSession(device)
        earbudSession?.connect()
    }

    var lastConnected: BTDevice?
    var status = "Bluetooth devices appear here when they connect."

    var connected: [BTDevice] { devices.filter(\.connected) }
    var connectedAudio: BTDevice? { connected.first(where: \.isAudio) }
    var nearbyAudio: [BTDevice] { devices.filter { !$0.connected && $0.isAudio }.prefix(3).map { $0 } }

    var cardHeight: CGFloat {
        if earbudSession != nil { return 196 }
        let rows = 1 + connected.count + nearbyAudio.count
        return min(196, CGFloat(rows) * 46 + (nearbyAudio.isEmpty ? 0 : 22))
    }
}

/// Watches Bluetooth connections. IOBluetooth delivers connect/disconnect
/// events; battery levels are read on connect and once a minute while connected.
@MainActor
final class BluetoothEngine: NSObject, CBCentralManagerDelegate {
    static let shared = BluetoothEngine()
    private var connectNote: IOBluetoothUserNotification?
    private var disconnectNotes: [String: IOBluetoothUserNotification] = [:]
    private var timer: Timer?
    private var started = false
    private var central: CBCentralManager?

    /// IOBluetooth blocks the calling thread until the person answers the
    /// Bluetooth permission prompt — which would freeze the island. So check
    /// permission first and ask through CoreBluetooth, which never blocks.
    func start() {
        guard P.bluetooth, !started else { return }
        switch CBManager.authorization {
        case .allowedAlways:
            begin()
        case .notDetermined:
            DevicesModel.shared.status = "Waiting for Bluetooth permission…"
            central = CBCentralManager(delegate: self, queue: nil, options: [CBCentralManagerOptionShowPowerAlertKey: false])
        default:
            DevicesModel.shared.status = "Bluetooth access is off. Allow Veylit in System Settings → Privacy & Security → Bluetooth."
        }
    }

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Task { @MainActor in
            let engine = BluetoothEngine.shared
            if CBManager.authorization == .allowedAlways { engine.begin() }
            else if CBManager.authorization != .notDetermined { DevicesModel.shared.status = "Bluetooth access is off. Allow Veylit in System Settings → Privacy & Security → Bluetooth." }
            engine.central = nil
        }
    }

    private func begin() {
        guard !started else { return }
        started = true
        DevicesModel.shared.status = "Bluetooth devices appear here when they connect."
        connectNote = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(connected(_:device:)))
        refresh(announce: nil)
        let t = Timer(timeInterval: 60, repeats: true) { _ in MainActor.assumeIsolated { BluetoothEngine.shared.refresh(announce: nil) } }
        t.tolerance = 15
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    @objc private func connected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let address = device.addressString ?? UUID().uuidString
        if disconnectNotes[address] == nil {
            disconnectNotes[address] = device.register(forDisconnectNotification: self, selector: #selector(disconnected(_:device:)))
        }
        // Battery values arrive a moment after the link comes up.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { BluetoothEngine.shared.refresh(announce: address) }
    }

    @objc private func disconnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let address = device.addressString ?? ""
        disconnectNotes[address]?.unregister(); disconnectNotes[address] = nil
        refresh(announce: nil)
    }

    private static func level(_ device: IOBluetoothDevice, _ key: String) -> Int? {
        guard device.responds(to: NSSelectorFromString(key)), let n = device.value(forKey: key) as? NSNumber else { return nil }
        let v = n.intValue
        return (1...100).contains(v) ? v : nil
    }

    func refresh(announce address: String?) {
        let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        let list: [BTDevice] = paired.compactMap { d in
            guard let name = d.name, let id = d.addressString else { return nil }
            if d.isConnected(), disconnectNotes[id] == nil {
                disconnectNotes[id] = d.register(forDisconnectNotification: self, selector: #selector(disconnected(_:device:)))
            }
            return BTDevice(id: id, name: name, kind: BTDevice.kind(name: name, major: d.deviceClassMajor, minor: d.deviceClassMinor),
                            connected: d.isConnected(),
                            single: Self.level(d, "batteryPercentSingle") ?? Self.level(d, "batteryPercentCombined"),
                            left: Self.level(d, "batteryPercentLeft"), right: Self.level(d, "batteryPercentRight"),
                            caseLevel: Self.level(d, "batteryPercentCase"))
        }.sorted { ($0.connected ? 0 : 1, $0.name) < ($1.connected ? 0 : 1, $1.name) }
        let model = DevicesModel.shared
        if model.devices != list { model.devices = list }
        if let address, let device = list.first(where: { $0.id == address && $0.connected }) {
            model.lastConnected = device
            if device.isAudio { LivingLight.shared.moment(warm: false) }
            if device.isAudio || device.hasBattery { IslandModel.shared.showPeek(.device, seconds: 4) }
        }
    }

    func connect(_ id: String) {
        guard let device = IOBluetoothDevice(addressString: id) else { return }
        DevicesModel.shared.status = "Connecting to \(device.name ?? "device")…"
        DispatchQueue.global(qos: .userInitiated).async {
            let result = device.openConnection()
            Task { @MainActor in
                DevicesModel.shared.status = result == kIOReturnSuccess ? "Connected." : "Couldn't connect. Is it nearby and switched on?"
                BluetoothEngine.shared.refresh(announce: nil)
            }
        }
    }

    func disconnect(_ id: String) {
        guard let device = IOBluetoothDevice(addressString: id) else { return }
        device.closeConnection()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { BluetoothEngine.shared.refresh(announce: nil) }
    }
}

// MARK: - Views

/// A ring that fills with the battery level. Red when low, green when charging.
struct BatteryRing: View {
    var level: Int?
    var symbol: String
    var label: String? = nil
    var charging = false
    var size: CGFloat = 40
    var body: some View {
        VStack(spacing: 5) {
            ZStack {
                Circle().inset(by: 2).stroke(Color.white.opacity(0.12), lineWidth: 3.5)
                if let level {
                    Circle().inset(by: 2).trim(from: 0, to: CGFloat(level) / 100)
                        .stroke(tint(level), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                Image(systemName: symbol).font(.system(size: size * 0.36, weight: .medium)).foregroundStyle(Ink.primary)
            }
            .frame(width: size, height: size)
            Text(level.map { "\($0)%" } ?? (label ?? "—")).font(.system(size: 11, weight: .semibold)).monospacedDigit()
                .foregroundStyle(level == nil ? Ink.tertiary : Ink.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label ?? "") battery \(level.map { "\($0) percent" } ?? "unknown")")
    }
    private func tint(_ level: Int) -> Color {
        if charging { return Ink.focus }
        if level <= 20 { return .red }
        return level <= 40 ? .orange : Ink.focus
    }
}

/// Peek shown when a device connects.
struct DevicePeekRow: View {
    var body: some View {
        if let d = DevicesModel.shared.lastConnected {
            HStack(spacing: Space.m) {
                Image(systemName: d.symbol).font(.system(size: 20, weight: .medium)).frame(width: 36, height: 36)
                    .background(Circle().fill(Ink.fill))
                VStack(alignment: .leading, spacing: 1) {
                    Text(d.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text("Connected").font(.system(size: 12)).foregroundStyle(Ink.secondary)
                }
                Spacer(minLength: 8)
                if d.isEarbuds && (d.left != nil || d.right != nil) {
                    HStack(spacing: 10) {
                        MiniRing(level: d.left, label: "L")
                        MiniRing(level: d.right, label: "R")
                        if d.caseLevel != nil { MiniRing(level: d.caseLevel, label: "Case") }
                    }
                } else if let level = d.single ?? d.lowest {
                    MiniRing(level: level, label: nil)
                }
            }
        }
    }
}

private struct MiniRing: View {
    var level: Int?
    var label: String?
    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.14), lineWidth: 2.5)
                Circle().trim(from: 0, to: CGFloat(level ?? 0) / 100)
                    .stroke((level ?? 100) <= 20 ? Color.red : Ink.focus, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if let label { Text(label == "Case" ? "C" : label).font(.system(size: 8.5, weight: .bold)).foregroundStyle(Ink.secondary) }
            }
            .frame(width: 22, height: 22)
            Text(level.map { "\($0)%" } ?? "—").font(.system(size: 11, weight: .semibold)).monospacedDigit().fixedSize()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label ?? "Battery") \(level.map { "\($0) percent" } ?? "unknown")")
    }
}

struct DevicesCard: View {
    /// Asking macOS for this can take a moment, so it is asked once.
    private static let macName = Host.current().localizedName ?? "This Mac"
    var body: some View {
        let model = DevicesModel.shared
        let sys = SystemModel.shared
        ScrollView(showsIndicators: false) {
            if let session = model.earbudSession {
                EarbudPanel(session: session).padding(.horizontal, 8).environment(\.colorScheme, .dark)
            } else {
                deviceList(model, sys)
            }
        }
    }

    private func deviceList(_ model: DevicesModel, _ sys: SystemModel) -> some View {
        VStack(spacing: 4) {
            DeviceRow(symbol: "laptopcomputer", name: Self.macName,
                      detail: sys.plugged ? (sys.charging ? "Charging" : "Connected to power") : "On battery") {
                if sys.hasBattery { LevelPill(level: sys.batteryLevel, charging: sys.plugged) }
            }
            ForEach(model.connected) { d in
                DeviceRow(symbol: d.symbol, name: d.name, detail: d.isAudio ? "Connected · audio" : "Connected") {
                    HStack(spacing: 6) {
                        if d.isEarbuds && (d.left != nil || d.right != nil) {
                            LevelPill(level: d.left, label: "L"); LevelPill(level: d.right, label: "R")
                            if d.caseLevel != nil { LevelPill(level: d.caseLevel, label: "Case") }
                        } else if let level = d.single ?? d.lowest { LevelPill(level: level) }
                        if EarbudSession.supports(d) {
                            Button("Controls") { model.openControls(d) }.buttonStyle(ChipButtonStyle())
                        }
                        Button { BluetoothEngine.shared.disconnect(d.id) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Ink.secondary) }
                            .buttonStyle(IconButtonStyle(size: 22)).help("Disconnect")
                    }
                }
            }
            if !model.nearbyAudio.isEmpty {
                HStack {
                    Text("Other devices").font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.tertiary)
                    Spacer()
                }.padding(.top, 4).padding(.leading, 8)
                ForEach(model.nearbyAudio) { d in
                    DeviceRow(symbol: d.symbol, name: d.name, detail: "Not connected", dimmed: true) {
                        Button("Connect") { BluetoothEngine.shared.connect(d.id) }.buttonStyle(ChipButtonStyle())
                    }
                }
            }
        }
    }
}

private struct DeviceRow<Accessory: View>: View {
    var symbol: String
    var name: String
    var detail: String
    var dimmed = false
    @ViewBuilder var accessory: () -> Accessory
    @State private var hover = false
    var body: some View {
        HStack(spacing: Space.m) {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium)).frame(width: 32, height: 32)
                .background(Circle().fill(Ink.fill))
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(detail).font(.system(size: 11)).foregroundStyle(Ink.tertiary)
            }
            Spacer(minLength: 8)
            accessory()
        }
        .opacity(dimmed ? 0.85 : 1)
        .padding(.horizontal, 8).frame(height: 42)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(hover ? Ink.fill : .clear))
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.14), value: hover)
    }
}

struct LevelPill: View {
    var level: Int?
    var label: String? = nil
    var charging = false
    var body: some View {
        HStack(spacing: 4) {
            if let label { Text(label).foregroundStyle(Ink.tertiary) }
            // Left, right and case say what they are, so they skip the battery picture and always fit.
            if label == nil {
                Image(systemName: charging ? "bolt.fill" : batteryGlyph).font(.system(size: 11)).symbolRenderingMode(.hierarchical)
                    .foregroundStyle(charging ? Ink.focus : (low ? Color.red : Ink.secondary))
            }
            Text(level.map { "\($0)%" } ?? "—").monospacedDigit().foregroundStyle(low && label != nil ? Color.red : Ink.primary)
        }
        .font(.system(size: 11, weight: .semibold))
        .padding(.horizontal, 8).frame(height: 22)
        .background(Capsule().fill(Ink.fill))
        .fixedSize()
    }
    private var low: Bool { (level ?? 100) <= 20 }
    private var batteryGlyph: String {
        switch level ?? 100 {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }
}
