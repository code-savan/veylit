// Veylit Drop — Bluetooth.
//
// 1. Beacon discovery. With Nearby sharing on, Windows advertises a Microsoft
//    (company id 0x0006) Bluetooth LE beacon carrying its device type, its
//    Bluetooth address and the start of its name. This finds PCs even when
//    they're not on the same network as the Mac.
// 2. RFCOMM. The CDP session can run over Bluetooth Classic (service
//    c7f94713-…), and then ask Windows to move to Wi-Fi/Ethernet (see the
//    upgrade in DropNearShare.swift). Without that upgrade it's slow.
// 3. OBEX Object Push. The classic "Send files via Bluetooth" profile, for
//    PCs already paired with this Mac. Windows only accepts it while
//    "Receive files" is open in its Bluetooth file transfer window.

import Foundation
import CoreBluetooth
import IOBluetooth

// MARK: - Beacon scanning

final class CDPBeaconScanner: NSObject, CBCentralManagerDelegate, @unchecked Sendable {
    struct Found { let name: String; let type: Int; let address: String; let rssi: Int }

    private var central: CBCentralManager?
    private let q = DispatchQueue(label: "app.veylit.drop.ble")
    private var wantScan = false
    var onFound: ((Found) -> Void)?
    var onState: ((CBManagerState) -> Void)?

    /// Scans for beacons. Only asks for Bluetooth permission when `prompt`
    /// is set (the person pressed Allow); otherwise it quietly skips.
    func start(prompt: Bool = false) {
        q.async { [self] in
            wantScan = true
            guard prompt || CBManager.authorization == .allowedAlways else { onState?(.unauthorized); return }
            if central == nil { central = CBCentralManager(delegate: self, queue: q, options: [CBCentralManagerOptionShowPowerAlertKey: false]) }
            else if central?.state == .poweredOn { scan() }
        }
    }

    func stop() {
        q.async { [self] in
            wantScan = false
            if central?.state == .poweredOn { central?.stopScan() }
        }
    }

    private func scan() {
        central?.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        onState?(c.state)
        if c.state == .poweredOn && wantScan { scan() }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        guard let data = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data,
              let beacon = CDPBeaconScanner.parse([UInt8](data)) else { return }
        onFound?(Found(name: beacon.name, type: beacon.type, address: beacon.address, rssi: rssi.intValue))
    }

    /// Manufacturer data = company id (LE) ‖ scenario ‖ device type ‖
    /// version/flags ‖ status ‖ Bluetooth address (reversed) ‖ name.
    static func parse(_ b: [UInt8]) -> (name: String, type: Int, address: String)? {
        guard b.count >= 12, b[0] == UInt8(CDP.microsoftCompanyID & 0xff), b[1] == UInt8(CDP.microsoftCompanyID >> 8) else { return nil }
        guard b[2] == 1 else { return nil }                       // scenario: Bluetooth
        let type = Int(b[3])
        let versionFlags = b[4]
        guard versionFlags >> 5 == 1, versionFlags & 0x1f == 1 else { return nil }   // v1, public
        let mac = b[6..<12].reversed().map { String(format: "%02X", $0) }.joined(separator: "-")
        var nameBytes = Array(b.dropFirst(12))
        if !nameBytes.isEmpty { nameBytes.removeLast() }
        let name = String(decoding: nameBytes, as: UTF8.self)
            .trimmingCharacters(in: .controlCharacters.union(.whitespaces)).replacingOccurrences(of: "\u{FFFD}", with: "")
        guard !name.isEmpty else { return nil }
        return (name, type, mac)
    }
}

// MARK: - RFCOMM link

/// A Bluetooth Classic RFCOMM channel as a byte pipe. IOBluetooth is driven
/// from the main run loop; received bytes are handed to the session queue.
final class RFCOMMLink: NSObject, DropLink, IOBluetoothRFCOMMChannelDelegate, @unchecked Sendable {
    let remoteHost: String
    var isBluetooth: Bool { true }
    private let device: IOBluetoothDevice
    private var channel: IOBluetoothRFCOMMChannel?
    private var openWaiter: CheckedContinuation<Void, Error>?
    private var queue: DispatchQueue?
    private var onData: (([UInt8]) -> Void)?
    private var onClose: ((Error?) -> Void)?
    private var outbox: [(bytes: [UInt8], offset: Int, done: ((Error?) -> Void)?)] = []
    /// Writes handed to IOBluetooth and not yet completed (they complete in order).
    private var inflight: [(buf: UnsafeMutableRawPointer, done: ((Error?) -> Void)?)] = []
    /// A chunk IOBluetooth had no room for; retried after the next completion.
    private var stalled: (buf: UnsafeMutableRawPointer, length: Int, done: ((Error?) -> Void)?)?
    /// Waiting for each MTU-sized write before starting the next left the
    /// radio idle most of the time; keeping a few queued keeps it busy.
    private static let window = 8
    private var closed = false

    // Earbud controls share an existing audio connection with macOS.
    private let keepDeviceConnected: Bool

    private init(device: IOBluetoothDevice, keepDeviceConnected: Bool) {
        self.keepDeviceConnected = keepDeviceConnected
        self.device = device
        remoteHost = device.addressString ?? "Bluetooth"
    }

    /// Finds `service` on the device by SDP and opens its RFCOMM channel.
    @MainActor
    static func open(address: String, service: IOBluetoothSDPUUID, timeout: TimeInterval, keepDeviceConnected: Bool = false) async throws -> RFCOMMLink {
        guard let device = IOBluetoothDevice(addressString: address) else { throw DropError.unreachable("Bad Bluetooth address.") }
        let link = RFCOMMLink(device: device, keepDeviceConnected: keepDeviceConnected)
        try await link.connect(service: service, timeout: timeout)
        return link
    }

    @MainActor
    private func connect(service: IOBluetoothSDPUUID, timeout: TimeInterval) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            openWaiter = c
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
                self?.finishOpen(DropError.timedOut("The PC didn't answer over Bluetooth."))
            }
            self.pendingService = service
            let status = keepDeviceConnected ? device.performSDPQuery(self) : device.performSDPQuery(self, uuids: [service])
            if status != kIOReturnSuccess { finishOpen(DropError.unreachable("Couldn't query the PC over Bluetooth (\(String(format: "0x%x", status)))."), close: false) }
        }
    }
    private var pendingService: IOBluetoothSDPUUID?

    @objc func sdpQueryComplete(_ device: IOBluetoothDevice!, status: IOReturn) {
        guard openWaiter != nil, let service = pendingService else { return }
        guard status == kIOReturnSuccess, let record = device.getServiceRecord(for: service) else {
            finishOpen(DropError.unreachable("The PC isn't offering this over Bluetooth. Check that its Bluetooth sharing is on.")); return
        }
        var channelID: BluetoothRFCOMMChannelID = 0
        guard record.getRFCOMMChannelID(&channelID) == kIOReturnSuccess else { finishOpen(DropError.unreachable("No Bluetooth channel for this service.")); return }
        var ch: IOBluetoothRFCOMMChannel?
        let r = device.openRFCOMMChannelAsync(&ch, withChannelID: channelID, delegate: self)
        if r != kIOReturnSuccess { finishOpen(DropError.unreachable("Couldn't open the Bluetooth channel (\(String(format: "0x%x", r))).")) }
        channel = ch
    }

    func rfcommChannelOpenComplete(_ ch: IOBluetoothRFCOMMChannel!, status: IOReturn) {
        if status == kIOReturnSuccess { channel = ch; finishOpen(nil) }
        else { finishOpen(DropError.unreachable("The Bluetooth channel didn't open (\(String(format: "0x%x", status))).")) }
    }

    private func finishOpen(_ error: Error?, close: Bool = true) {
        guard let w = openWaiter else { return }
        openWaiter = nil
        if let error { if close { closeNow() }; w.resume(throwing: error) } else { w.resume() }
    }

    func start(queue: DispatchQueue, onData: @escaping ([UInt8]) -> Void, onClose: @escaping (Error?) -> Void) {
        self.queue = queue; self.onData = onData; self.onClose = onClose
    }

    func rfcommChannelData(_ ch: IOBluetoothRFCOMMChannel!, data ptr: UnsafeMutableRawPointer!, length: Int) {
        let bytes = [UInt8](UnsafeRawBufferPointer(start: ptr, count: length))
        queue?.async { [weak self] in self?.onData?(bytes) }
    }

    func rfcommChannelClosed(_ ch: IOBluetoothRFCOMMChannel!) {
        guard !closed else { return }
        closed = true
        let cb = onClose
        queue?.async { cb?(DropError.io("Bluetooth disconnected.")) }
    }

    func send(_ bytes: [UInt8], completion: @escaping (Error?) -> Void) {
        DispatchQueue.main.async { [self] in
            guard !closed else { completion(DropError.io("Bluetooth disconnected.")); return }
            outbox.append((bytes, 0, completion))
            pumpWrites()
        }
    }

    /// Keeps up to `window` MTU-sized writes queued with IOBluetooth.
    private func pumpWrites() {
        guard let channel, !closed else { return }
        if let s = stalled {
            guard channel.writeAsync(s.buf, length: UInt16(s.length), refcon: nil) == kIOReturnSuccess else { return }
            stalled = nil
            inflight.append((s.buf, s.done))
        }
        let mtu = max(64, Int(channel.getMTU()))
        while inflight.count < Self.window, !outbox.isEmpty {
            let remaining = outbox[0].bytes.count - outbox[0].offset
            if remaining <= 0 { let item = outbox.removeFirst(); deliver(item.done, nil); continue }
            let n = min(mtu, remaining)
            let buf = UnsafeMutableRawPointer.allocate(byteCount: n, alignment: 1)
            let off = outbox[0].offset
            outbox[0].bytes.withUnsafeBytes { buf.copyMemory(from: $0.baseAddress! + off, byteCount: n) }
            outbox[0].offset += n
            var done: ((Error?) -> Void)?
            if outbox[0].offset >= outbox[0].bytes.count { done = outbox.removeFirst().done }
            if channel.writeAsync(buf, length: UInt16(n), refcon: nil) == kIOReturnSuccess {
                inflight.append((buf, done))
            } else if !inflight.isEmpty {
                stalled = (buf, n, done)      // queue full: try again when one completes
                return
            } else {
                buf.deallocate()
                fail(DropError.io("Bluetooth write failed."), extra: done)
                return
            }
        }
    }

    func rfcommChannelWriteComplete(_ ch: IOBluetoothRFCOMMChannel!, refcon: UnsafeMutableRawPointer!, status: IOReturn) {
        guard !inflight.isEmpty else { return }
        let w = inflight.removeFirst()
        w.buf.deallocate()
        guard status == kIOReturnSuccess else { fail(DropError.io("Bluetooth write failed."), extra: w.done); return }
        deliver(w.done, nil)
        pumpWrites()
    }

    private func deliver(_ done: ((Error?) -> Void)?, _ error: Error?) {
        guard let done else { return }
        if let q = queue { q.async { done(error) } } else { done(error) }
    }

    /// Fails every pending write. Buffers already handed to IOBluetooth are
    /// freed when their completion arrives (or when the channel closes).
    private func fail(_ error: Error, extra: ((Error?) -> Void)?) {
        deliver(extra, error)
        if let s = stalled { s.buf.deallocate(); deliver(s.done, error); stalled = nil }
        for i in inflight.indices { deliver(inflight[i].done, error); inflight[i].done = nil }
        let pending = outbox; outbox.removeAll()
        for item in pending { deliver(item.done, error) }
    }

    func close() { DispatchQueue.main.async { self.closeNow() } }
    private func closeNow() {
        guard !closed else { return }
        closed = true
        channel?.setDelegate(nil)
        channel?.close()
        if !keepDeviceConnected { _ = device.closeConnection() }
        for item in outbox { item.done?(DropError.cancelled) }
        outbox.removeAll()
        for w in inflight { w.done?(DropError.cancelled) }
        if let st = stalled { st.done?(DropError.cancelled) }
        // The stack may still touch queued buffers briefly after close.
        let bufs = inflight.map(\.buf) + (stalled.map { [$0.buf] } ?? [])
        inflight.removeAll(); stalled = nil
        if !bufs.isEmpty { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { bufs.forEach { $0.deallocate() } } }
    }
}

// MARK: - Paired computers

enum DropBluetoothDevices {
    struct Paired { let name: String; let address: String; let connected: Bool }

    /// Computers already paired with this Mac (Bluetooth class "Computer").
    static func pairedComputers() -> [Paired] {
        guard CBManager.authorization == .allowedAlways else { return [] }
        let devices = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        return devices.compactMap { d in
            guard d.deviceClassMajor == BluetoothDeviceClassMajor(kBluetoothDeviceClassMajorComputer), let addr = d.addressString else { return nil }
            return Paired(name: d.name ?? d.nameOrAddress ?? addr, address: addr.uppercased().replacingOccurrences(of: ":", with: "-"), connected: d.isConnected())
        }
    }
}

// MARK: - OBEX Object Push

/// The OBEX Object Push client, over any byte link (RFCOMM in practice).
final class OBEXPushClient: @unchecked Sendable {
    enum Op { static let connect: UInt8 = 0x80, disconnect: UInt8 = 0x81, put: UInt8 = 0x02, putFinal: UInt8 = 0x82, abort: UInt8 = 0xFF }
    enum Header { static let name: UInt8 = 0x01, type: UInt8 = 0x42, body: UInt8 = 0x48, endOfBody: UInt8 = 0x49, length: UInt8 = 0xC3 }

    private let link: DropLink
    private let q = DispatchQueue(label: "app.veylit.drop.obex", autoreleaseFrequency: .workItem)
    private var buffer: [UInt8] = []
    private var waiter: CheckedContinuation<(UInt8, [UInt8]), Error>?
    private var closedError: Error?
    private var maxPacket = 255
    private var cancelled = false

    init(link: DropLink) {
        self.link = link
        link.start(queue: q, onData: { [weak self] in self?.receive($0) }, onClose: { [weak self] e in self?.closed(e) })
    }

    // MARK: packets

    static func packet(_ op: UInt8, _ body: [UInt8]) -> [UInt8] {
        let n = body.count + 3
        return [op, UInt8(n >> 8), UInt8(n & 0xff)] + body
    }
    static func connectPacket(maxPacket: UInt16) -> [UInt8] { packet(Op.connect, [0x10, 0x00, UInt8(maxPacket >> 8), UInt8(maxPacket & 0xff)]) }
    static func nameHeader(_ name: String) -> [UInt8] {
        var b: [UInt8] = []
        for u in name.utf16 { b.append(UInt8(u >> 8)); b.append(UInt8(u & 0xff)) }
        b += [0, 0]
        let n = b.count + 3
        return [Header.name, UInt8(n >> 8), UInt8(n & 0xff)] + b
    }
    static func lengthHeader(_ v: UInt32) -> [UInt8] { [Header.length, UInt8(v >> 24), UInt8((v >> 16) & 0xff), UInt8((v >> 8) & 0xff), UInt8(v & 0xff)] }
    static func bodyHeader(_ data: ArraySlice<UInt8>, final: Bool) -> [UInt8] {
        let n = data.count + 3
        return [final ? Header.endOfBody : Header.body, UInt8(n >> 8), UInt8(n & 0xff)] + data
    }

    // MARK: exchange

    private func receive(_ bytes: [UInt8]) {
        buffer += bytes
        guard buffer.count >= 3 else { return }
        let n = Int(buffer[1]) << 8 | Int(buffer[2])
        guard n >= 3, buffer.count >= n else { return }
        let code = buffer[0]
        let body = Array(buffer[3..<n])
        buffer.removeFirst(n)
        if let w = waiter { waiter = nil; w.resume(returning: (code, body)) }
    }

    private func closed(_ e: Error?) {
        closedError = e ?? DropError.io("Bluetooth disconnected.")
        if let w = waiter { waiter = nil; w.resume(throwing: closedError!) }
    }

    private func request(_ packet: [UInt8], timeout: TimeInterval = 120) async throws -> (UInt8, [UInt8]) {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<(UInt8, [UInt8]), Error>) in
            q.async { [self] in
                if let e = closedError { c.resume(throwing: e); return }
                waiter = c
                link.send(packet) { [weak self] err in
                    guard let self, let err else { return }
                    self.q.async { if let w = self.waiter { self.waiter = nil; w.resume(throwing: err) } }
                }
                q.asyncAfter(deadline: .now() + timeout) { [weak self] in
                    guard let self, let w = self.waiter else { return }
                    self.waiter = nil
                    w.resume(throwing: DropError.timedOut("The PC stopped answering over Bluetooth."))
                }
            }
        }
    }

    static func describe(_ code: UInt8) -> DropError {
        switch code & 0x7f {
        case 0x43, 0x41: return .declined                                         // forbidden / unauthorized
        case 0x53: return .refused("The PC isn't ready. Open “Receive files” in its Bluetooth settings first.")
        case 0x4D: return .refused("The file is too big for the PC to accept over Bluetooth.")
        case 0x4F: return .refused("The PC doesn't accept this kind of file over Bluetooth.")
        default: return .refused(String(format: "The PC refused the file (OBEX 0x%02X).", code))
        }
    }

    func connect() async throws {
        let (code, body) = try await request(OBEXPushClient.connectPacket(maxPacket: 0xFFFE), timeout: 30)
        guard code == 0xA0 else { throw OBEXPushClient.describe(code) }
        if body.count >= 4 { maxPacket = max(255, min(0xFFFE, Int(body[2]) << 8 | Int(body[3]))) }
    }

    /// Sends one file; `progress` gets bytes sent so far for this file.
    func put(_ file: DropSendFile, progress: @escaping (UInt64) -> Void) async throws {
        var headers = OBEXPushClient.nameHeader(file.name)
        if file.size <= UInt64(UInt32.max) { headers += OBEXPushClient.lengthHeader(UInt32(file.size)) }
        var offset: UInt64 = 0
        var first = true
        repeat {
            if cancelled { throw DropError.cancelled }
            let prefix = first ? headers : []
            let room = maxPacket - 3 - prefix.count - 3
            let n = Int(min(UInt64(max(room, 0)), file.size - offset))
            var chunk = [UInt8](repeating: 0, count: n)
            if n > 0 { try chunk.withUnsafeMutableBytes { try file.read(at: offset, count: n, into: $0) } }
            offset += UInt64(n)
            let last = offset >= file.size
            let packet = OBEXPushClient.packet(last ? Op.putFinal : Op.put, prefix + OBEXPushClient.bodyHeader(chunk[...], final: last))
            let (code, _) = try await request(packet, timeout: first ? 90 : 30)   // the first reply waits for the person on the PC
            if last { guard code == 0xA0 else { throw OBEXPushClient.describe(code) } }
            else { guard code == 0x90 else { throw OBEXPushClient.describe(code) } }
            progress(offset)
            first = false
        } while offset < file.size
    }

    func disconnect() async {
        _ = try? await request(OBEXPushClient.packet(Op.disconnect, []), timeout: 3)
        link.close()
    }

    func cancel() {
        cancelled = true
        q.async { [self] in
            link.send(OBEXPushClient.packet(Op.abort, [])) { _ in }
            if let w = waiter { waiter = nil; w.resume(throwing: DropError.cancelled) }
            link.close()
        }
    }
}


/// Developer probe: which services does a Bluetooth device advertise?
@MainActor
final class DropProbe: NSObject {
    private var cont: CheckedContinuation<String, Never>?
    static func services(address: String) async -> String {
        guard let d = IOBluetoothDevice(addressString: address) else { return "bad address" }
        let p = DropProbe()
        return await withCheckedContinuation { c in
            p.cont = c
            let r = d.performSDPQuery(p)
            if r != kIOReturnSuccess { p.finish(String(format: "SDP query failed 0x%x", r)) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { p.finish("timed out (PC off or out of range)") }
            p.device = d
        }
    }
    private var device: IOBluetoothDevice?
    private func finish(_ s: String) { if let c = cont { cont = nil; c.resume(returning: s) } }
    @objc func sdpQueryComplete(_ device: IOBluetoothDevice!, status: IOReturn) {
        guard status == kIOReturnSuccess else { finish(String(format: "SDP status 0x%x", status)); return }
        let recs = (device.services as? [IOBluetoothSDPServiceRecord]) ?? []
        var lines: [String] = []
        for r in recs {
            var ch: BluetoothRFCOMMChannelID = 0
            let rf = r.getRFCOMMChannelID(&ch) == kIOReturnSuccess ? " rfcomm=\(ch)" : ""
            lines.append("  - \(r.getServiceName() ?? "?")\(rf)")
        }
        let cdp = withUnsafeBytes(of: UUID(uuidString: CDP.rfcommServiceUUID)!.uuid) { Data($0) }
        let hasCDP = device.getServiceRecord(for: IOBluetoothSDPUUID(data: cdp)) != nil
        let hasOPP = device.getServiceRecord(for: IOBluetoothSDPUUID(uuid16: 0x1105)) != nil
        finish("CDP (Nearby sharing) service: \(hasCDP), OBEX Object Push: \(hasOPP)\n" + lines.joined(separator: "\n"))
    }
}
