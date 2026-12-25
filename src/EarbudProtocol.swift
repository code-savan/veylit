// Classic Bluetooth OPO control packets. Protocol reference:
// https://github.com/spizganed/QuickBuds/blob/main/docs/OPPO-PROTOCOL.md
import Foundation

struct BudPacket: Equatable {
    let command: UInt16
    let sequence: UInt8
    let bytes: [UInt8]

    var encoded: [UInt8] {
        let n = bytes.count
        var length = n + 7
        var result: [UInt8] = [0xaa]
        while length >= 128 {
            result.append(UInt8(length & 127) | 128)
            length >>= 7
        }
        result += [UInt8(length), 0, 0, UInt8(truncatingIfNeeded: command),
                   UInt8(command >> 8), sequence, UInt8(n & 255), UInt8(n >> 8)]
        return result + bytes
    }

    // An RFCOMM callback may contain part of a frame or several frames.
    struct Reader {
        private var buffer: [UInt8] = []

        mutating func append(_ input: [UInt8]) -> [BudPacket] {
            buffer += input
            var packets: [BudPacket] = []
            var pos = 0
            defer { buffer.removeFirst(pos) }
            while pos + 1 < buffer.count {
                guard buffer[pos] == 0xaa else { pos += 1; continue }
                let first = buffer[pos + 1]
                let head = pos + (first < 128 ? 2 : 3)
                guard head + 7 <= buffer.count else { break }
                let n = Int(first & 127) + (first < 128 ? 0 : Int(buffer[pos + 2]) * 128)
                let payload = Int(buffer[head + 5]) + 256 * Int(buffer[head + 6])
                guard n == payload + 7, n <= 4096, buffer[head] == 0 else { pos += 1; continue }
                guard head + n <= buffer.count else { break }
                let id = UInt16(buffer[head + 2]) | UInt16(buffer[head + 3]) << 8
                packets.append(BudPacket(command: id, sequence: buffer[head + 4],
                                         bytes: Array(buffer[(head + 7)..<(head + n)])))
                pos = head + n
            }
            return packets
        }
    }
}

// Match the Bluetooth name first and then verify the product number on the wire.
// Restrict commands to the layout used by that product family.
struct BudProfile {
    enum Noise { case standard, realme, simple, none }
    let ids: [Int]
    let noise: Noise
    let eq: [UInt8]
    let flags: [UInt8]
    var air8: Bool { ids.contains(0x066812) }

    init?(_ name: String) {
        let key = name.lowercased().filter { !$0.isWhitespace }
        let common: [UInt8] = [6, 0x1b, 4, 0x11]
        let basic: [UInt8] = [0, 1, 2]
        let four: [UInt8] = [0, 1, 2, 3]
        let row: ([Int], Noise, [UInt8], [UInt8])
        switch key {
        case "realmebudsair8", "budsair8": row = ([0x066812, 0x065812], .realme, four, common + [0x26])
        case "realmebudst500pro": row = ([0x066452], .realme, four, common)
        case "realmebudsair8pro": row = ([0x066c12, 0x065c12], .realme, four, common)
        case "realmebudsair7pro": row = ([0x064c12], .realme, four, common + [0x26])
        case "realmebudsair7": row = ([0x064812], .realme, four, common)
        case "realmebudsair6pro": row = ([0x063012], .realme, four, common)
        case "realmebudsair6": row = ([0x063412], .realme, four, [6, 4])
        case "realmebudsair5pro": row = ([0x061c12], .realme, four, common)
        case "realmebudsair5": row = ([0x062012], .realme, four, [6, 4])
        case "realmebudst310": row = ([0x063c12], .realme, four, [6, 0x11, 0x1b])
        case "realmebudst300": row = ([0x062412], .simple, four, [6, 0x1b])
        case "realmebudst200": row = ([0x065452], .simple, four, [6, 0x11, 0x1b])
        case "realmebudst200x": row = ([0x065852], .simple, four, [6, 0x11])
        case "realmebudst200lite": row = ([0x065052], .none, four, [6, 0x11])
        case "realmebudst110": row = ([0x062812], .none, [], [6])
        case "oneplusbuds3": row = ([0x063c14], .standard, basic, common)
        case "oneplusbuds4": row = ([0x065414], .standard, basic, common)
        case "oneplusbudspro2": row = ([0x062014], .standard, four, [6, 4, 0x11])
        case "oneplusbudspro3": row = ([0x064014], .standard, four, [6, 4, 0x11])
        case "oneplusnordbuds3pro": row = ([0x064414], .standard, [3, 4, 5], common)
        case "oneplusnordbuds4": row = ([0x067014], .standard, basic, common)
        case "oneplusnordbuds4pro": row = ([0x066814], .standard, basic, common)
        case "oneplusnordbuds3r": row = ([0x065854], .none, basic, [6, 0x11, 0x1b])
        case "oneplusnordbuds2r": row = ([0x062c14], .none, basic, [6])
        case "oneplusnordbuds": row = ([0x061414], .none, four, [6])
        case "oppoencoair5pro", "encoair5pro": row = ([0x06c410], .standard, basic, common)
        case "oppoencoair5": row = ([0x06d810], .standard, basic, common)
        case "oppoencoair4pro": row = ([0x067c10], .standard, basic, common)
        case "oppoencoair3pro": row = ([0x065c10], .standard, basic, common)
        case "oppoencofree3": row = ([0x066010], .standard, basic, common)
        case "oppoencox2": row = ([0x063c10], .standard, four, [6, 4, 0x11])
        case "oppoencox4": row = ([0x06ec10], .standard, four, common)
        case "oppoencobuds2": row = ([0x064810], .none, basic, [6])
        case "oppoencobuds3": row = ([0x06a450], .none, basic, [6, 0x11, 0x1b])
        case "oppoencobuds3pro": row = ([0x06a850], .none, basic, [6, 0x11])
        default: return nil
        }
        (ids, noise, eq, flags) = row
    }

    struct Mode: Identifiable {
        let title: String
        let id: Int  // reported bits
        let write: UInt8
        init(_ title: String, _ id: Int, _ write: UInt8) {
            self.title = title; self.id = id; self.write = write
        }
    }

    var modes: [Mode] {
        switch noise {
        case .none: return []
        case .standard:
            return [Mode("Off", 8, 1), Mode("Transparency", 256, 4), Mode("Noise cancelling (Smart)", 128, 128),
                    Mode("Deep", 16, 16), Mode("Medium", 32, 32), Mode("Light", 64, 64)]
        case .simple, .realme:
            var modes = [Mode("Off", 1, 1), Mode("Transparency", 2, 2)]
            if noise == .simple { return modes + [Mode("Noise cancelling", 8, 8)] }
            if !ids.contains(0x063c12) { modes.append(Mode("Noise cancelling (Smart)", 32, 32)) }
            return modes + [Mode("Deep", 8, 8), Mode("Medium", 16, 16), Mode("Light", 4, 4)]
        }
    }

    func preset(_ id: UInt8) -> String {
        if air8 && id < 4 { return ["Nature Balance", "Bass Boost", "Clear Vocals", "Clear Bass"][Int(id)] }
        guard let index = eq.firstIndex(of: id) else { return "Custom" }
        return "Preset \(index + 1)"
    }

    // Offer only the main-button gestures that are also present in the device response.
    func functions(_ action: UInt8) -> [UInt8] {
        if air8 && (2...6).contains(action) { return [0, 1, 3, 5, 6, 8, 11, 12, 13, 17] }
        if ids.contains(0x066452) {
            if action == 2 { return [0, 1, 3, 6] }
            if action == 3 { return [0, 3, 5, 6, 11, 12, 17] }
        }
        if noise == .standard {
            if action == 2 { return [0, 1, 5, 6] }
            if action == 3 { return [0, 5, 6] }
        }
        return []
    }
}
