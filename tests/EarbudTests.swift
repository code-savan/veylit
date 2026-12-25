// In-memory Bluetooth peer. No permission or hardware needed.
import Foundation

final class BudPeer: DropLink {
    let isBluetooth = true
    let remoteHost = "test"
    var packets: [BudPacket] = []
    var receive: (([UInt8]) -> Void)?
    var closed = false
    func start(queue: DispatchQueue, onData: @escaping ([UInt8]) -> Void, onClose: @escaping (Error?) -> Void) {
        receive = onData
    }
    func send(_ bytes: [UInt8], completion: @escaping (Error?) -> Void) {
        var reader = BudPacket.Reader()
        packets += reader.append(bytes)
        completion(nil)
    }
    func close() { closed = true }

    func reply(_ command: UInt16, _ data: [UInt8]) {
        guard let last = packets.last, last.command == command else { fatalError("Unexpected request") }
        receive?(BudPacket(command: command | 0x8000, sequence: last.sequence, bytes: data).encoded)
    }
}

@MainActor func exerciseEarbuds() {
    let large = BudPacket(command: 0x8100, sequence: 22, bytes: Array(0...180))
    let small = BudPacket(command: 0x0106, sequence: 4, bytes: [])
    precondition(small.encoded == [0xaa, 7, 0, 0, 6, 1, 4, 0, 0])
    var stream = BudPacket.Reader()
    precondition(stream.append([0, 4] + large.encoded.prefix(8)).isEmpty)
    precondition(stream.append(Array(large.encoded.dropFirst(8)) + small.encoded) == [large, small])
    var device = BTDevice(id: "test", name: "realme Buds Air8", kind: .headphones, connected: false)
    precondition(!EarbudSession.supports(device))
    device.connected = true
    precondition(EarbudSession.supports(device))
    precondition(BudProfile("Unknown headphones") == nil)
    precondition(BudProfile("realme Buds T500 Pro")?.ids == [0x066452])
    let model = DevicesModel()
    model.openControls(device)
    precondition(model.earbudSession == nil)

    let peer = BudPeer(), session = EarbudSession(device)!
    model.devices = [device]
    model.earbudSession = session
    session.start(peer)
    peer.reply(0x100, [0])
    peer.receive?(BudPacket(command: 0x8103, sequence: 99, bytes: [0, 18, 104, 6]).encoded)
    precondition(!session.connected)
    peer.reply(0x103, [0, 18, 104, 6])
    peer.reply(0x106, [0, 3, 1, 82, 2, 79, 3, 183])
    peer.reply(0x10c, [0, 1, 1, 32, 0])
    peer.reply(0x10f, [0, 0])
    peer.reply(0x10d, [0, 5, 6, 0, 27, 0, 4, 1, 17, 0, 38, 0])
    peer.reply(0x108, [0, 2, 1, 1, 2, 1, 2, 1, 2, 3])
    peer.reply(0x200, [0, 3, 1, 2, 3])
    precondition(peer.packets.last?.bytes == [2, 1, 3])
    peer.reply(0x205, [0])
    precondition(session.connected && !session.busy && session.flags.count == 5)
    precondition(session.battery[3]?.percent == 55 && session.battery[3]?.isCharging == true)
    let baseline = peer.packets.count
    session.setFlag(0x18, to: true)
    session.setNoise(999)
    session.setEQ(99)
    precondition(peer.packets.count == baseline)
    session.setNoise(2)
    precondition(peer.packets.last?.bytes == [1, 1, 2])
    peer.reply(0x404, [0])
    peer.reply(0x10c, [0, 1, 1, 2])
    precondition(session.noise == 2 && session.error == nil)
    session.setNoise(1)
    peer.reply(0x404, [14])
    peer.reply(0x10c, [0, 1, 1, 2])
    precondition(session.noise == 2 && session.error != nil)
    session.setEQ(1)
    peer.reply(0x406, [0])
    peer.reply(0x10f, [0, 1])
    precondition(session.eq == 1 && session.error == nil)
    session.setFlag(6, to: true)
    peer.reply(0x403, [0])
    peer.reply(0x10d, [0, 1, 6, 1])
    precondition(session.flags[6] == true)
    session.assign(session.gestures[0], to: 6)
    precondition(peer.packets.last?.bytes == [1, 1, 1, 2, 6])
    peer.reply(0x401, [0])
    peer.reply(0x108, [0, 2, 1, 1, 2, 6, 2, 1, 2, 3])
    precondition(session.gestures.map(\.function) == [6, 3])
    device.single = 80
    model.devices = [device]
    precondition(model.earbudSession === session)
    model.devices = []
    precondition(peer.closed && model.earbudSession == nil && !session.connected)
    let mismatch = BudPeer()
    session.start(mismatch)
    mismatch.reply(0x100, [0])
    mismatch.reply(0x103, [0, 1, 2, 3])
    precondition(mismatch.closed && !session.connected && session.error != nil)
}
MainActor.assumeIsolated { exerciseEarbuds() }
print("Earbud checks passed.")
