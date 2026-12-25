import CoreBluetooth
import IOBluetooth
import Observation

@MainActor @Observable
final class EarbudSession {
    struct Charge {
        let percent: Int
        let isCharging: Bool
    }
    struct Touch: Identifiable, Equatable {
        let side, action, function: UInt8
        var id: Int { Int(side) * 256 + Int(action) }
        var label: String {
            let gesture: [UInt8: String] = [1: "Single tap", 2: "Double tap", 3: "Triple tap",
                4: "Press and hold (1s)", 5: "Press and hold (2s)", 6: "Press and hold (3s)"]
            return (side == 1 ? "Left" : "Right") + " · " + (gesture[action] ?? "Hold")
        }
    }
    let device: BTDevice
    let profile: BudProfile
    private(set) var connected = false
    private(set) var busy = false
    private(set) var error: String?
    private(set) var battery: [UInt8: Charge] = [:]
    private(set) var noise: Int?
    private(set) var eq: UInt8?
    private(set) var flags: [UInt8: Bool] = [:]
    private(set) var gestures: [Touch] = []

    @ObservationIgnored private var link: DropLink?
    @ObservationIgnored private var reader = BudPacket.Reader()
    @ObservationIgnored private var next: UInt8 = 1
    @ObservationIgnored private var pending: BudPacket?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var queue: [(UInt16, [UInt8])] = []
    @ObservationIgnored private var expected: (() -> Bool)?

    static func supports(_ device: BTDevice) -> Bool {
        device.connected && BudProfile(device.name) != nil
    }

    init?(_ device: BTDevice) {
        guard device.connected, let profile = BudProfile(device.name) else { return nil }
        self.device = device
        self.profile = profile
    }

    func connect() {
        guard !busy, !connected else { return }
        guard CBManager.authorization == .allowedAlways,
              let paired = IOBluetoothDevice(addressString: device.id),
              paired.isConnected(), paired.name == device.name else {
            error = "Connect the earbuds and allow Bluetooth in System Settings."
            return
        }
        let service = UUID(uuidString: "0000079A-D102-11E1-9B23-00025B00A5A5")!
        let uuid = IOBluetoothSDPUUID(data: withUnsafeBytes(of: service.uuid) { Data($0) })
        error = nil
        busy = true
        let token = generation
        Task {
            do {
                let pipe = try await RFCOMMLink.open(address: device.id, service: uuid, timeout: 6, keepDeviceConnected: true)
                guard generation == token else { pipe.close(); return }
                start(pipe)
            } catch {
                if generation == token { close("Couldn’t open the control channel. Quit other earbud controllers and retry.") }
            }
        }
    }

    func start(_ pipe: DropLink) {
        link = pipe
        let token = generation
        pipe.start(queue: .main, onData: { [weak self] bytes in
            guard let self, self.generation == token else { return }
            self.receive(bytes)
        }, onClose: { [weak self] _ in
            guard let self, self.generation == token else { return }
            self.close("The control channel closed.")
        })
        busy = true
        queue = [(0x0100, []), (0x0103, [])]
        advance()
    }

    func close(_ reason: String? = nil) {
        generation += 1
        timer?.cancel()
        link?.close()
        link = nil
        pending = nil
        expected = nil
        queue.removeAll()
        reader = BudPacket.Reader()
        error = reason
        busy = false
        connected = false
        noise = nil; eq = nil
        flags = [:]; gestures = []; battery = [:]
    }

    func refresh() {
        guard connected, !busy else { return }
        error = nil
        enqueueReads()
        advance()
    }

    private func enqueueReads() {
        queue.append((0x0106, []))
        if !profile.modes.isEmpty { queue.append((0x010c, [1, 1])) }
        if !profile.eq.isEmpty { queue.append((0x010f, [])) }
        queue.append((0x010d, [UInt8(profile.flags.count)] + profile.flags))
        queue.append((0x0108, []))
    }

    // Keep exactly one request outstanding. Only a matching reply can complete it.
    private func advance() {
        timer?.cancel()
        pending = nil
        guard let link, !queue.isEmpty else {
            if error == nil, expected?() == false { error = "The earbuds didn’t confirm the change. Try refreshing." }
            expected = nil
            busy = false
            return
        }
        busy = true
        let (op, payload) = queue.removeFirst()
        let packet = BudPacket(command: op, sequence: next, bytes: payload)
        next = next == 254 ? 1 : next + 1
        pending = packet
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self, self.pending == packet else { return }
            if op == 0x0103 { self.close("The earbuds didn’t identify themselves."); return }
            if self.expected != nil { self.error = "The earbuds didn’t confirm the change. Try refreshing." }
            self.advance()
        }
        link.send(packet.encoded) { [weak self] fault in
            if fault != nil, self?.pending == packet { self?.close("Couldn’t send the request.") }
        }
    }

    private func receive(_ bytes: [UInt8]) {
        for frame in reader.append(bytes) {
            guard let link else { return }
            let data = frame.bytes
            func answer(_ body: [UInt8]) {
                link.send(BudPacket(command: frame.command | 0x8000, sequence: frame.sequence, bytes: body).encoded) { _ in }
            }
            switch frame.command {
            case 0x0500:
                let clock = UInt32(Date().timeIntervalSince1970).littleEndian
                answer([0] + withUnsafeBytes(of: clock) { Array($0) })
            case 0x0204 where connected:
                if data.first == 1 { apply(0x0106, Array(data.dropFirst())) }
                if data.first == 3 { apply(0x010c, Array(data.dropFirst())) }
                if data.first == 0xf2 { answer([0, 0xf2]) }
            case 0x0504 where connected:
                apply(0x010f, data)
                answer([0])
            default:
                guard let query = pending, frame.command == (query.command | 0x8000),
                      frame.sequence == query.sequence else { continue }
                let body = Array(data.dropFirst())
                if query.command == 0x0103 {
                    guard data.first == 0, body.count >= 3,
                          profile.ids.contains(Int(body[0]) + Int(body[1]) * 256 + Int(body[2]) * 65536) else {
                        close("The product ID doesn’t match this model.")
                        return
                    }
                    connected = true
                    enqueueReads()
                    queue.append((0x0200, []))
                } else if data.first == 0 {
                    apply(query.command, body)
                } else if expected != nil {
                    error = data.first == 14 ? "Put a bud in your ear and try again." : "The earbuds refused the change."
                }
                advance()
            }
        }
    }

    private func apply(_ op: UInt16, _ data: [UInt8]) {
        switch op {
        case 0x0106, 0x010d:
            guard let count = data.first, data.count == 1 + 2 * Int(count) else { return }
            for i in stride(from: 1, to: data.count, by: 2) {
                let key = data[i], value = data[i + 1]
                if op == 0x0106 && (1...3).contains(key) {
                    let level = Int(value & 127)
                    battery[key] = (1...100).contains(level) ? Charge(percent: level, isCharging: value >= 128) : nil
                } else if op == 0x010d && profile.flags.contains(key) && value < 2 {
                    flags[key] = value == 1
                }
            }
        case 0x010c:
            guard data.count >= 3, data.starts(with: [1, 1]) else { return }
            noise = Int(data[2]) + (data.count > 3 ? Int(data[3]) * 256 : 0)
        case 0x010f: eq = data.first
        case 0x0108:
            guard let count = data.first, data.count == 1 + 4 * Int(count) else { return }
            var rows: [Touch] = []
            for i in stride(from: 1, to: data.count, by: 4) where data[i + 1] == 1 {
                let touch = Touch(side: data[i], action: data[i + 2], function: data[i + 3])
                if (1...2).contains(touch.side), !profile.functions(touch.action).isEmpty,
                   !rows.contains(where: { $0.id == touch.id }) { rows.append(touch) }
            }
            gestures = rows.sorted { $0.id < $1.id }
        case 0x0200:
            guard let count = data.first, data.count == Int(count) + 1 else { return }
            let events = [UInt8(1), 3].filter { data.dropFirst().contains($0) }
            if !events.isEmpty { queue.append((0x0205, [UInt8(events.count)] + events)) }
        default: break
        }
    }

    // Follow each write with a read. Don't change the displayed value on a failed write.
    private func change(_ op: UInt16, _ payload: [UInt8], read: UInt16, args: [UInt8] = [], confirm: @escaping (EarbudSession) -> Bool) {
        guard connected, !busy else { return }
        error = nil
        expected = { [weak self] in self.map(confirm) ?? false }
        queue = [(op, payload), (read, args)]
        advance()
    }

    func setNoise(_ value: Int) {
        guard noise != nil, let mode = profile.modes.first(where: { $0.id == value }) else { return }
        change(0x0404, [1, 1, mode.write], read: 0x010c, args: [1, 1]) { $0.noise == value }
    }

    func setEQ(_ id: UInt8) {
        guard eq != nil, profile.eq.contains(id) else { return }
        change(0x0406, [id], read: 0x010f) { $0.eq == id }
    }

    func setFlag(_ id: UInt8, to on: Bool) {
        guard flags[id] != nil, profile.flags.contains(id) else { return }
        change(0x0403, [id, on ? 1 : 0], read: 0x010d, args: [1, id]) { $0.flags[id] == on }
    }

    func assign(_ touch: Touch, to function: UInt8) {
        guard gestures.contains(touch), profile.functions(touch.action).contains(function) else { return }
        change(0x0401, [1, touch.side, 1, touch.action, function], read: 0x0108) {
            $0.gestures.contains { $0.id == touch.id && $0.function == function }
        }
    }
}
