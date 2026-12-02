// Veylit Drop — wire formats for Windows Nearby Sharing.
//
// Windows' built-in "Nearby sharing" speaks the Connected Devices Platform
// protocol (MS-CDP, published by Microsoft under the Open Specifications
// Promise) plus a small file-transfer app on top of it ("NearSharePlatform")
// whose messages are Bond-encoded ValueSets. This file holds the byte-level
// pieces: big-endian framing, Bond compact binary, the CDP common header,
// session crypto (ECDH P-256 → AES-128-CBC + HMAC-SHA256) and the
// self-signed device certificate CDP authenticates with.
//
// Written from the MS-CDP specification and from studying the open-source
// nearby-sharing project (GPL-3.0, github.com/nearby-sharing). No code was
// copied; protocol facts and byte layouts are re-implemented here in Swift.

import Foundation
import CryptoKit
import CommonCrypto

enum DropError: LocalizedError, Equatable {
    case truncated
    case malformed(String)
    case security(String)
    case refused(String)
    case declined
    case cancelled
    case timedOut(String)
    case unreachable(String)
    case io(String)

    var errorDescription: String? {
        switch self {
        case .truncated: return "The other device sent an incomplete message."
        case .malformed(let s): return "Unexpected reply from the other device (\(s))."
        case .security(let s): return "The connection wasn't secure: \(s)."
        case .refused(let s): return s
        case .declined: return "Declined on the other device."
        case .cancelled: return "Cancelled."
        case .timedOut(let s): return s
        case .unreachable(let s): return s
        case .io(let s): return s
        }
    }
}

// MARK: - Big-endian bytes

struct WireWriter {
    var bytes: [UInt8] = []
    init(capacity: Int = 64) { bytes.reserveCapacity(capacity) }
    mutating func u8(_ v: UInt8) { bytes.append(v) }
    mutating func u16(_ v: UInt16) { bytes.append(UInt8(v >> 8)); bytes.append(UInt8(v & 0xff)) }
    mutating func i16(_ v: Int16) { u16(UInt16(bitPattern: v)) }
    mutating func u32(_ v: UInt32) { for s in stride(from: 24, through: 0, by: -8) { bytes.append(UInt8((v >> UInt32(s)) & 0xff)) } }
    mutating func i32(_ v: Int32) { u32(UInt32(bitPattern: v)) }
    mutating func u64(_ v: UInt64) { for s in stride(from: 56, through: 0, by: -8) { bytes.append(UInt8((v >> UInt64(s)) & 0xff)) } }
    mutating func u64le(_ v: UInt64) { for s in stride(from: 0, through: 56, by: 8) { bytes.append(UInt8((v >> UInt64(s)) & 0xff)) } }
    mutating func raw<C: Collection>(_ b: C) where C.Element == UInt8 { bytes.append(contentsOf: b) }
    /// u16 length + bytes.
    mutating func lengthPrefixed(_ b: [UInt8]) { u16(UInt16(clamping: b.count)); raw(b) }
    /// u16 byte length + UTF-8 + a trailing NUL (the NUL isn't counted).
    mutating func string(_ s: String) { let b = Array(s.utf8); u16(UInt16(clamping: b.count)); raw(b); u8(0) }
}

struct WireReader {
    let bytes: [UInt8]
    var pos: Int
    init(_ bytes: [UInt8], at pos: Int = 0) { self.bytes = bytes; self.pos = pos }
    var remaining: Int { bytes.count - pos }
    mutating func u8() throws -> UInt8 { guard remaining >= 1 else { throw DropError.truncated }; defer { pos += 1 }; return bytes[pos] }
    mutating func u16() throws -> UInt16 { guard remaining >= 2 else { throw DropError.truncated }; defer { pos += 2 }; return UInt16(bytes[pos]) << 8 | UInt16(bytes[pos + 1]) }
    mutating func i16() throws -> Int16 { Int16(bitPattern: try u16()) }
    mutating func u32() throws -> UInt32 { guard remaining >= 4 else { throw DropError.truncated }; var v: UInt32 = 0; for i in 0..<4 { v = v << 8 | UInt32(bytes[pos + i]) }; pos += 4; return v }
    mutating func i32() throws -> Int32 { Int32(bitPattern: try u32()) }
    mutating func u64() throws -> UInt64 { guard remaining >= 8 else { throw DropError.truncated }; var v: UInt64 = 0; for i in 0..<8 { v = v << 8 | UInt64(bytes[pos + i]) }; pos += 8; return v }
    mutating func take(_ n: Int) throws -> [UInt8] { guard n >= 0, remaining >= n else { throw DropError.truncated }; defer { pos += n }; return Array(bytes[pos..<pos + n]) }
    mutating func lengthPrefixed() throws -> [UInt8] { try take(Int(try u16())) }
    mutating func string() throws -> String {
        let n = Int(try u16())
        let b = try take(n)
        if remaining > 0 { _ = try u8() } // trailing NUL
        return String(decoding: b, as: UTF8.self)
    }
    mutating func rest() -> [UInt8] { defer { pos = bytes.count }; return Array(bytes[pos...]) }
}

// MARK: - Bond compact binary (v1)

enum BondType: UInt8 {
    case stop = 0, stopBase = 1, bool = 2, uint8 = 3, uint16 = 4, uint32 = 5, uint64 = 6
    case float = 7, double = 8, string = 9, structure = 10, list = 11, set = 12, map = 13
    case int8 = 14, int16 = 15, int32 = 16, int64 = 17, wstring = 18
}

/// Bond compact binary is little-endian with LEB128 varints and zig-zag for
/// signed integers.
struct BondWriter {
    var bytes: [UInt8] = []
    init(capacity: Int = 256) { bytes.reserveCapacity(capacity) }

    mutating func field(_ type: BondType, _ id: UInt16) {
        let t = type.rawValue
        if id <= 5 { bytes.append(t | UInt8(id) << 5) }
        else if id <= 0xff { bytes.append(t | 0xc0); bytes.append(UInt8(id)) }
        else { bytes.append(t | 0xe0); bytes.append(UInt8(id & 0xff)); bytes.append(UInt8(id >> 8)) }
    }
    mutating func varint(_ value: UInt64) {
        var v = value
        while v >= 0x80 { bytes.append(UInt8(v & 0x7f) | 0x80); v >>= 7 }
        bytes.append(UInt8(v))
    }
    mutating func int32(_ v: Int32) { varint(UInt64(UInt32(bitPattern: (v << 1) ^ (v >> 31)))) }
    mutating func list(_ count: Int, of type: BondType) { bytes.append(type.rawValue); varint(UInt64(count)) }
    mutating func map(_ count: Int, key: BondType, value: BondType) { bytes.append(key.rawValue); bytes.append(value.rawValue); varint(UInt64(count)) }
    mutating func string(_ s: String) { let b = Array(s.utf8); varint(UInt64(b.count)); bytes.append(contentsOf: b) }
    mutating func wstring(_ s: String) {
        let units = Array(s.utf16)
        varint(UInt64(units.count))
        for u in units { bytes.append(UInt8(u & 0xff)); bytes.append(UInt8(u >> 8)) }
    }
    mutating func end() { bytes.append(BondType.stop.rawValue) }
}

/// A decoded Bond value, enough to read the ValueSets Windows sends.
indirect enum BondValue: Equatable {
    case unsigned(UInt64)
    case signed(Int64)
    case real(Double)
    case text(String)
    case list([BondValue])
    case bytes([UInt8])
    case structure([UInt16: BondValue])
    case map([(BondValue, BondValue)])

    static func == (a: BondValue, b: BondValue) -> Bool {
        switch (a, b) {
        case let (.unsigned(x), .unsigned(y)): return x == y
        case let (.signed(x), .signed(y)): return x == y
        case let (.real(x), .real(y)): return x == y
        case let (.text(x), .text(y)): return x == y
        case let (.list(x), .list(y)): return x == y
        case let (.bytes(x), .bytes(y)): return x == y
        case let (.structure(x), .structure(y)): return x == y
        case let (.map(x), .map(y)): return x.count == y.count && zip(x, y).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
        default: return false
        }
    }
    var number: UInt64? {
        switch self { case .unsigned(let v): return v; case .signed(let v): return UInt64(bitPattern: v); default: return nil }
    }
}

struct BondReader {
    let bytes: [UInt8]
    var pos: Int
    var depth = 0
    init(_ bytes: [UInt8], at pos: Int = 0) { self.bytes = bytes; self.pos = pos }

    mutating func byte() throws -> UInt8 { guard pos < bytes.count else { throw DropError.truncated }; defer { pos += 1 }; return bytes[pos] }
    mutating func varint() throws -> UInt64 {
        var result: UInt64 = 0, shift: UInt64 = 0
        while true {
            let b = try byte()
            result |= UInt64(b & 0x7f) << shift
            if b & 0x80 == 0 { return result }
            shift += 7
            if shift > 63 { throw DropError.malformed("varint") }
        }
    }
    mutating func fieldHeader() throws -> (BondType, UInt16) {
        let b = try byte()
        guard let type = BondType(rawValue: b & 0x1f) else { throw DropError.malformed("bond type \(b & 0x1f)") }
        switch b >> 5 {
        case 6: return (type, UInt16(try byte()))
        case 7: let lo = UInt16(try byte()); let hi = UInt16(try byte()); return (type, hi << 8 | lo)
        default: return (type, UInt16(b >> 5))
        }
    }
    mutating func structure() throws -> [UInt16: BondValue] {
        depth += 1; defer { depth -= 1 }
        guard depth < 32 else { throw DropError.malformed("bond depth") }
        var fields: [UInt16: BondValue] = [:]
        while true {
            let (type, id) = try fieldHeader()
            if type == .stop { return fields }
            if type == .stopBase { continue }
            fields[id] = try value(type)
        }
    }
    mutating func value(_ type: BondType) throws -> BondValue {
        switch type {
        case .bool, .uint8: return .unsigned(UInt64(try byte()))
        case .int8: return .signed(Int64(Int8(bitPattern: try byte())))
        case .uint16, .uint32, .uint64: return .unsigned(try varint())
        case .int16, .int32, .int64:
            let z = try varint()
            return .signed(Int64(bitPattern: (z >> 1) ^ (0 &- (z & 1))))
        case .float:
            guard pos + 4 <= bytes.count else { throw DropError.truncated }
            var bits: UInt32 = 0; for i in 0..<4 { bits |= UInt32(bytes[pos + i]) << (8 * UInt32(i)) }; pos += 4
            return .real(Double(Float(bitPattern: bits)))
        case .double:
            guard pos + 8 <= bytes.count else { throw DropError.truncated }
            var bits: UInt64 = 0; for i in 0..<8 { bits |= UInt64(bytes[pos + i]) << (8 * UInt64(i)) }; pos += 8
            return .real(Double(bitPattern: bits))
        case .string:
            let n = Int(try varint())
            guard n >= 0, pos + n <= bytes.count else { throw DropError.truncated }
            defer { pos += n }
            return .text(String(decoding: bytes[pos..<pos + n], as: UTF8.self))
        case .wstring:
            let n = Int(try varint())
            guard n >= 0, pos + n * 2 <= bytes.count else { throw DropError.truncated }
            var units: [UInt16] = []; units.reserveCapacity(n)
            for i in 0..<n { units.append(UInt16(bytes[pos + 2 * i]) | UInt16(bytes[pos + 2 * i + 1]) << 8) }
            pos += n * 2
            return .text(String(decoding: units, as: UTF16.self))
        case .structure: return .structure(try structure())
        case .list, .set:
            guard let elem = BondType(rawValue: try byte() & 0x1f) else { throw DropError.malformed("list type") }
            let count = Int(try varint())
            guard count <= bytes.count - pos + 1 else { throw DropError.truncated }
            if elem == .uint8 || elem == .int8 {
                guard pos + count <= bytes.count else { throw DropError.truncated }
                defer { pos += count }
                return .bytes(Array(bytes[pos..<pos + count]))
            }
            var items: [BondValue] = []; items.reserveCapacity(min(count, 4096))
            for _ in 0..<count { items.append(try value(elem)) }
            return .list(items)
        case .map:
            guard let k = BondType(rawValue: try byte() & 0x1f), let v = BondType(rawValue: try byte() & 0x1f) else { throw DropError.malformed("map types") }
            let count = Int(try varint())
            guard count <= bytes.count - pos + 1 else { throw DropError.truncated }
            var pairs: [(BondValue, BondValue)] = []
            for _ in 0..<count { pairs.append((try value(k), try value(v))) }
            return .map(pairs)
        case .stop, .stopBase: throw DropError.malformed("unexpected stop")
        }
    }
}

// MARK: - ValueSet (Windows.Foundation.Collections.ValueSet over Bond)

/// The property kinds NearShare uses. Raw values are Windows' PropertyType.
enum PropertyValue: Equatable {
    case uint32(UInt32)
    case uint64(UInt64)
    case string(String)
    case guid(UUID)
    case uint32Array([UInt32])
    case uint64Array([UInt64])
    case stringArray([String])
    case bytes([UInt8])
    case unknown(Int32)

    var typeCode: Int32 {
        switch self {
        case .uint32: return 5
        case .uint64: return 7
        case .guid: return 15
        case .bytes: return 20
        case .uint32Array: return 24
        case .uint64Array: return 26
        case .string: return 39
        case .stringArray: return 40
        case .unknown(let t): return t
        }
    }
}

/// An ordered string → value dictionary, serialized as Bond
/// `struct { 1: map<wstring, PropertyValue> }`.
struct ValueSet: Equatable {
    var entries: [(key: String, value: PropertyValue)] = []

    init(_ entries: [(String, PropertyValue)] = []) { self.entries = entries.map { (key: $0.0, value: $0.1) } }
    static func == (a: ValueSet, b: ValueSet) -> Bool { a.entries.count == b.entries.count && zip(a.entries, b.entries).allSatisfy { $0.key == $1.key && $0.value == $1.value } }

    subscript(key: String) -> PropertyValue? { entries.first { $0.key == key }?.value }
    func uint(_ key: String) -> UInt64? {
        switch self[key] { case .uint32(let v): return UInt64(v); case .uint64(let v): return v; default: return nil }
    }

    func encode(into w: inout BondWriter) {
        guard !entries.isEmpty else { w.end(); return }
        w.field(.map, 1)
        w.map(entries.count, key: .wstring, value: .structure)
        for (key, value) in entries {
            w.wstring(key)
            w.field(.int32, 0); w.int32(value.typeCode)
            switch value {
            case .uint32(let v): if v != 0 { w.field(.uint32, 104); w.varint(UInt64(v)) }
            case .uint64(let v): if v != 0 { w.field(.uint64, 106); w.varint(v) }
            case .string(let s): if !s.isEmpty { w.field(.string, 119); w.string(s) }
            case .guid(let u):
                let p = ValueSet.guidParts(u)
                w.field(.list, 114); w.list(1, of: .structure)
                if p.0 != 0 { w.field(.uint32, 0); w.varint(UInt64(p.0)) }
                if p.1 != 0 { w.field(.uint16, 1); w.varint(UInt64(p.1)) }
                if p.2 != 0 { w.field(.uint16, 2); w.varint(UInt64(p.2)) }
                if p.3 != 0 { w.field(.uint64, 3); w.varint(p.3) }
                w.end()
            case .bytes(let b): if !b.isEmpty { w.field(.list, 200); w.list(b.count, of: .uint8); w.bytes.append(contentsOf: b) }
            case .uint32Array(let a): if !a.isEmpty { w.field(.list, 204); w.list(a.count, of: .uint32); a.forEach { w.varint(UInt64($0)) } }
            case .uint64Array(let a): if !a.isEmpty { w.field(.list, 206); w.list(a.count, of: .uint64); a.forEach { w.varint($0) } }
            case .stringArray(let a): if !a.isEmpty { w.field(.list, 219); w.list(a.count, of: .string); a.forEach { w.string($0) } }
            case .unknown: break
            }
            w.end()
        }
        w.end()
    }

    func encoded() -> [UInt8] { var w = BondWriter(); encode(into: &w); return w.bytes }

    static func decode(_ bytes: [UInt8], at offset: Int = 0) throws -> ValueSet {
        var r = BondReader(bytes, at: offset)
        let top = try r.structure()
        var set = ValueSet()
        guard case .map(let pairs)? = top[1] else { return set }
        for (k, v) in pairs {
            guard case .text(let key) = k, case .structure(let f) = v else { continue }
            let type = Int32(truncatingIfNeeded: Int64(bitPattern: f[0]?.number ?? 0))
            set.entries.append((key: key, value: property(type: type, fields: f)))
        }
        return set
    }

    private static func property(type: Int32, fields f: [UInt16: BondValue]) -> PropertyValue {
        func nums(_ id: UInt16) -> [UInt64] { if case .list(let l)? = f[id] { return l.compactMap(\.number) }; return [] }
        switch type {
        case 1, 3, 5: return .uint32(UInt32(truncatingIfNeeded: f[104]?.number ?? f[102]?.number ?? f[100]?.number ?? 0))
        case 2, 4: return .uint32(UInt32(truncatingIfNeeded: f[103]?.number ?? f[101]?.number ?? 0))
        case 6, 7: return .uint64(f[106]?.number ?? f[105]?.number ?? 0)
        case 12: if case .text(let s)? = f[111] { return .string(s) }; return .string("")
        case 39: if case .text(let s)? = f[119] { return .string(s) }; return .string("")
        case 15:
            if case .list(let l)? = f[114], case .structure(let g)? = l.first {
                return .guid(guid(UInt32(truncatingIfNeeded: g[0]?.number ?? 0), UInt16(truncatingIfNeeded: g[1]?.number ?? 0),
                                  UInt16(truncatingIfNeeded: g[2]?.number ?? 0), g[3]?.number ?? 0))
            }
            return .unknown(type)
        case 20:
            if case .bytes(let b)? = f[200] { return .bytes(b) }
            return .bytes(nums(200).map { UInt8(truncatingIfNeeded: $0) })
        case 24: return .uint32Array(nums(204).map { UInt32(truncatingIfNeeded: $0) })
        case 26: return .uint64Array(nums(206))
        case 31, 40:
            if case .list(let l)? = f[type == 40 ? 219 : 211] { return .stringArray(l.compactMap { if case .text(let s) = $0 { return s }; return nil }) }
            return .stringArray([])
        default: return .unknown(type)
        }
    }

    /// .NET's Guid layout split into Bond's UUID struct: Data1..3 are the
    /// first three groups; Data4 is the last eight bytes read little-endian.
    static func guidParts(_ u: UUID) -> (UInt32, UInt16, UInt16, UInt64) {
        let b = withUnsafeBytes(of: u.uuid) { Array($0) }
        let d1 = UInt32(b[0]) << 24 | UInt32(b[1]) << 16 | UInt32(b[2]) << 8 | UInt32(b[3])
        let d2 = UInt16(b[4]) << 8 | UInt16(b[5])
        let d3 = UInt16(b[6]) << 8 | UInt16(b[7])
        var d4: UInt64 = 0
        for i in 0..<8 { d4 |= UInt64(b[8 + i]) << (8 * UInt64(i)) }
        return (d1, d2, d3, d4)
    }

    static func guid(_ d1: UInt32, _ d2: UInt16, _ d3: UInt16, _ d4: UInt64) -> UUID {
        var b = [UInt8](repeating: 0, count: 16)
        b[0] = UInt8(d1 >> 24); b[1] = UInt8((d1 >> 16) & 0xff); b[2] = UInt8((d1 >> 8) & 0xff); b[3] = UInt8(d1 & 0xff)
        b[4] = UInt8(d2 >> 8); b[5] = UInt8(d2 & 0xff); b[6] = UInt8(d3 >> 8); b[7] = UInt8(d3 & 0xff)
        for i in 0..<8 { b[8 + i] = UInt8((d4 >> (8 * UInt64(i))) & 0xff) }
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}

// MARK: - CDP common header

enum CDPMessageType: UInt8 { case none = 0, discovery = 1, connect = 2, control = 3, session = 4, ack = 5, reliabilityResponse = 6, disconnect = 7 }

enum CDPConnectType: UInt8 {
    case connectRequest = 0, connectResponse, deviceAuthRequest, deviceAuthResponse, userDeviceAuthRequest, userDeviceAuthResponse
    case authDoneRequest, authDoneResponse, connectFailure, upgradeRequest, upgradeResponse, upgradeFinalization
    case upgradeFinalizationResponse, transportRequest, transportConfirmation, upgradeFailure, deviceInfoMessage, deviceInfoResponseMessage
}

enum CDP {
    static let signature: UInt16 = 0x3030
    static let version: UInt8 = 3
    static let tcpPort: UInt16 = 5040
    static let udpPort: UInt16 = 5050
    static let fragmentSize = 16384
    static let hmacSize = 32
    static let rfcommServiceUUID = "c7f94713-891e-496a-a0e7-983a0946126e"
    static let microsoftCompanyID: UInt16 = 0x0006
    static let handshakeAppID = "0D472C30-80B5-4722-A279-0F3B97F0DCF2"
    static let nearShareAppName = "NearSharePlatform"
    /// Flags
    static let flagShouldAck: UInt16 = 0x1, flagHasHMAC: UInt16 = 0x2, flagEncrypted: UInt16 = 0x4
    /// Session id bit set on messages sent by the host (the receiver).
    static let hostFlag: UInt64 = 0x8000_0000
}

struct CDPHeader {
    var length: UInt16 = 0
    var type: CDPMessageType
    var flags: UInt16 = 0
    var sequence: UInt32 = 0
    var requestID: UInt64 = 0
    var fragmentIndex: UInt16 = 0
    var fragmentCount: UInt16 = 1
    var sessionID: UInt64 = 0
    var channelID: UInt64 = 0
    var extra: [(type: UInt8, value: [UInt8])] = []

    static let fixedSize = 40
    var size: Int { CDPHeader.fixedSize + extra.reduce(0) { $0 + 2 + $1.value.count } + 2 }

    func encoded(totalLength: Int) -> [UInt8] {
        var w = WireWriter(capacity: size)
        w.u16(CDP.signature); w.u16(UInt16(clamping: totalLength)); w.u8(CDP.version); w.u8(type.rawValue)
        w.u16(flags); w.u32(sequence); w.u64(requestID); w.u16(fragmentIndex); w.u16(fragmentCount)
        w.u64(sessionID); w.u64(channelID)
        for e in extra { w.u8(e.type); w.u8(UInt8(e.value.count)); w.raw(e.value) }
        w.u8(0); w.u8(0)
        return w.bytes
    }

    /// Parses a header from the start of `bytes`; returns it and its size.
    static func parse(_ bytes: [UInt8]) throws -> (CDPHeader, Int) {
        var r = WireReader(bytes)
        guard try r.u16() == CDP.signature else { throw DropError.malformed("signature") }
        let length = try r.u16()
        guard try r.u8() == CDP.version else { throw DropError.malformed("protocol version") }
        guard let type = CDPMessageType(rawValue: try r.u8()) else { throw DropError.malformed("message type") }
        var h = CDPHeader(length: length, type: type)
        h.flags = try r.u16(); h.sequence = try r.u32(); h.requestID = try r.u64()
        h.fragmentIndex = try r.u16(); h.fragmentCount = try r.u16()
        h.sessionID = try r.u64(); h.channelID = try r.u64()
        while true {
            let t = try r.u8(), n = try r.u8()
            if t == 0 { guard n == 0 else { throw DropError.malformed("header end") }; break }
            h.extra.append((t, try r.take(Int(n))))
        }
        return (h, r.pos)
    }

    func extra(_ type: UInt8) -> [UInt8]? { extra.first { $0.type == type }?.value }
    /// ReplyToId (header 1) is little-endian; the others are big-endian.
    var replyTo: UInt64? {
        guard let v = extra(1), v.count == 8 else { return nil }
        return v.enumerated().reduce(0) { $0 | UInt64($1.element) << (8 * UInt64($1.offset)) }
    }
    mutating func setReplyTo(_ id: UInt64) {
        extra.removeAll { $0.type == 1 }
        var w = WireWriter(); w.u64le(id); extra.append((1, w.bytes))
    }
    static func bigEndianExtra(_ type: UInt8, _ value: UInt64, bytes count: Int) -> (type: UInt8, value: [UInt8]) {
        var w = WireWriter(); if count == 4 { w.u32(UInt32(truncatingIfNeeded: value)) } else { w.u64(value) }
        return (type, w.bytes)
    }
}

/// A CorrelationVector (v1): 16 base64 characters, a dot, a counter.
enum CorrelationVector {
    static func make() -> [UInt8] {
        var raw = [UInt8](repeating: 0, count: 12)
        _ = SecRandomCopyBytes(kSecRandomDefault, raw.count, &raw)
        let base = Data(raw).base64EncodedString().prefix(16)
        return Array((base + ".0").utf8)
    }
}

// MARK: - Session crypto

/// Keys for one CDP session. Every message after the connect handshake is
/// AES-128-CBC encrypted with a per-message IV and carries an HMAC-SHA256
/// over the header and ciphertext.
final class CDPCryptor: @unchecked Sendable {
    private let aesKey: [UInt8], ivKey: [UInt8], hmacKey: [UInt8]

    init(secret: [UInt8]) throws {
        guard secret.count == 64 else { throw DropError.security("key length") }
        aesKey = Array(secret[0..<16]); ivKey = Array(secret[16..<32]); hmacKey = Array(secret[32..<64])
    }

    /// SHA-512(prefix ‖ ECDH x-coordinate ‖ suffix), as .NET's DeriveKeyFromHash.
    static let secretPrefix: [UInt8] = [0xD6, 0x37, 0xF1, 0xAA, 0xE2, 0xF0, 0x41, 0x8C]
    static let secretSuffix: [UInt8] = [0xA8, 0xF8, 0x1A, 0x57, 0x4E, 0x22, 0x8A, 0xB7]
    static func deriveSecret(_ shared: SharedSecret) -> [UInt8] {
        var h = SHA512()
        h.update(data: secretPrefix)
        shared.withUnsafeBytes { h.update(bufferPointer: $0) }
        h.update(data: secretSuffix)
        return Array(h.finalize())
    }

    private func iv(_ h: CDPHeader) -> [UInt8] {
        var w = WireWriter(capacity: 16)
        w.u64(h.sessionID); w.u32(h.sequence); w.u16(h.fragmentIndex); w.u16(h.fragmentCount)
        return aes(ivKey, iv: [UInt8](repeating: 0, count: 16), input: w.bytes, encrypt: true)
    }

    private func aes(_ key: [UInt8], iv: [UInt8], input: [UInt8], encrypt: Bool) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: input.count)
        var moved = 0
        let status = CCCrypt(CCOperation(encrypt ? kCCEncrypt : kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), 0,
                             key, key.count, iv, input, input.count, &out, out.count, &moved)
        precondition(status == kCCSuccess && moved == input.count, "AES failed")
        return out
    }

    private func mac(_ parts: [[UInt8]]) -> [UInt8] {
        var ctx = CCHmacContext()
        CCHmacInit(&ctx, CCHmacAlgorithm(kCCHmacAlgSHA256), hmacKey, hmacKey.count)
        for p in parts { p.withUnsafeBufferPointer { CCHmacUpdate(&ctx, $0.baseAddress, $0.count) } }
        var out = [UInt8](repeating: 0, count: 32)
        CCHmacFinal(&ctx, &out)
        return out
    }

    /// Encrypts one fragment: [u32 length ‖ payload], PKCS#7-padded only when
    /// not already a multiple of the block size (Windows' rule).
    func seal(_ header: CDPHeader, payload: [UInt8]) -> [UInt8] {
        var plain = [UInt8](); plain.reserveCapacity(payload.count + 20)
        let n = UInt32(payload.count)
        plain += [UInt8(n >> 24), UInt8((n >> 16) & 0xff), UInt8((n >> 8) & 0xff), UInt8(n & 0xff)]
        plain += payload
        let rem = plain.count % 16
        if rem != 0 { plain += [UInt8](repeating: UInt8(16 - rem), count: 16 - rem) }
        var h = header
        h.flags |= CDP.flagEncrypted | CDP.flagHasHMAC
        let cipher = aes(aesKey, iv: iv(h), input: plain, encrypt: true)
        let head = h.encoded(totalLength: h.size + cipher.count)
        let tag = mac([head, cipher])
        var out = h.encoded(totalLength: h.size + cipher.count + CDP.hmacSize)
        out.reserveCapacity(out.count + cipher.count + 32)
        out += cipher; out += tag
        return out
    }

    /// Verifies and decrypts a received message body (everything after the header).
    func open(_ header: CDPHeader, headerBytes: [UInt8], body: ArraySlice<UInt8>) throws -> [UInt8] {
        guard header.flags & CDP.flagEncrypted != 0 else { return Array(body) }
        var cipher = Array(body)
        if header.flags & CDP.flagHasHMAC != 0 {
            guard cipher.count >= CDP.hmacSize else { throw DropError.truncated }
            let tag = Array(cipher.suffix(CDP.hmacSize))
            cipher.removeLast(CDP.hmacSize)
            var head = headerBytes
            let len = Int(header.length) - CDP.hmacSize
            head[2] = UInt8((len >> 8) & 0xff); head[3] = UInt8(len & 0xff)
            guard constantTimeEqual(mac([head, cipher]), tag) else { throw DropError.security("message authentication failed") }
        }
        guard cipher.count % 16 == 0, !cipher.isEmpty else { throw DropError.malformed("cipher length") }
        let plain = aes(aesKey, iv: iv(header), input: cipher, encrypt: false)
        var r = WireReader(plain)
        let n = Int(try r.u32())
        guard n <= plain.count - 4 else { throw DropError.malformed("payload length") }
        return Array(plain[4..<4 + n])
    }

    private func constantTimeEqual(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        guard a.count == b.count else { return false }
        var d: UInt8 = 0
        for i in 0..<a.count { d |= a[i] ^ b[i] }
        return d == 0
    }
}

// MARK: - Device identity

/// The self-signed certificate CDP authenticates with. A new one is made each
/// time Veylit starts, so the Mac can't be tracked across sessions; Windows'
/// "Everyone nearby" mode doesn't need a stable identity.
final class CDPIdentity: @unchecked Sendable {
    let signingKey = P256.Signing.PrivateKey()
    let certificate: [UInt8]
    let name: String

    init(name: String) {
        self.name = name
        certificate = CDPIdentity.makeCertificate(key: signingKey, commonName: "Ms-Cdp")
    }

    /// SHA-256 over (host nonce ‖ client nonce ‖ certificate), nonces
    /// little-endian, signed as a raw r‖s pair.
    func thumbprint(hostNonce: UInt64, clientNonce: UInt64) -> [UInt8] {
        let data = CDPIdentity.thumbprintData(certificate, hostNonce: hostNonce, clientNonce: clientNonce)
        return Array((try? signingKey.signature(for: data).rawRepresentation) ?? Data())
    }

    static func thumbprintData(_ cert: [UInt8], hostNonce: UInt64, clientNonce: UInt64) -> Data {
        var w = WireWriter(capacity: 16 + cert.count)
        w.u64le(hostNonce); w.u64le(clientNonce); w.raw(cert)
        return Data(w.bytes)
    }

    static func verify(certificate: [UInt8], signature: [UInt8], hostNonce: UInt64, clientNonce: UInt64) -> Bool {
        guard let key = publicKey(fromCertificate: certificate),
              let sig = (try? P256.Signing.ECDSASignature(rawRepresentation: signature)) ?? (try? P256.Signing.ECDSASignature(derRepresentation: signature))
        else { return false }
        return key.isValidSignature(sig, for: thumbprintData(certificate, hostNonce: hostNonce, clientNonce: clientNonce))
    }

    /// Finds the uncompressed P-256 point in a certificate's SubjectPublicKeyInfo.
    static func publicKey(fromCertificate der: [UInt8]) -> P256.Signing.PublicKey? {
        let ecOID: [UInt8] = [0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01]
        guard let o = find(ecOID, in: der, from: 0) else { return nil }
        let bitString: [UInt8] = [0x03, 0x42, 0x00, 0x04]
        guard let b = find(bitString, in: der, from: o), b + 4 + 64 <= der.count else { return nil }
        return try? P256.Signing.PublicKey(x963Representation: Data(der[(b + 3)..<(b + 4 + 64)]))
    }

    static func fingerprint(_ cert: [UInt8]) -> String {
        SHA256.hash(data: cert).prefix(8).map { String(format: "%02X", $0) }.joined(separator: ":")
    }

    private static func find(_ needle: [UInt8], in hay: [UInt8], from start: Int) -> Int? {
        guard needle.count <= hay.count else { return nil }
        var i = start
        while i + needle.count <= hay.count {
            if hay[i] == needle[0] && Array(hay[i..<i + needle.count]) == needle { return i }
            i += 1
        }
        return nil
    }

    // Minimal DER for an X.509 v3 ECDSA-SHA256 self-signed certificate.
    static func makeCertificate(key: P256.Signing.PrivateKey, commonName: String) -> [UInt8] {
        func tlv(_ tag: UInt8, _ body: [UInt8]) -> [UInt8] {
            var out = [tag]
            let n = body.count
            if n < 0x80 { out.append(UInt8(n)) }
            else if n <= 0xff { out += [0x81, UInt8(n)] }
            else { out += [0x82, UInt8(n >> 8), UInt8(n & 0xff)] }
            return out + body
        }
        func seq(_ parts: [UInt8]...) -> [UInt8] { tlv(0x30, parts.flatMap { $0 }) }
        let ecdsaSHA256 = seq(tlv(0x06, [0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02]))
        let name = seq(tlv(0x31, seq(tlv(0x06, [0x55, 0x04, 0x03]), tlv(0x0C, Array(commonName.utf8)))))
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX"); fmt.timeZone = TimeZone(identifier: "UTC"); fmt.dateFormat = "yyMMddHHmmss'Z'"
        let now = Date().addingTimeInterval(-3600)
        let validity = seq(tlv(0x17, Array(fmt.string(from: now).utf8)), tlv(0x17, Array(fmt.string(from: now.addingTimeInterval(5 * 365 * 86400)).utf8)))
        var serial = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, serial.count, &serial)
        serial[0] &= 0x7f; if serial[0] == 0 { serial[0] = 1 }
        let spki = seq(seq(tlv(0x06, [0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01]), tlv(0x06, [0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07])),
                       tlv(0x03, [0x00] + Array(key.publicKey.x963Representation)))
        let tbs = seq(tlv(0xA0, tlv(0x02, [0x02])), tlv(0x02, serial), ecdsaSHA256, name, validity, name, spki)
        let signature = (try? key.signature(for: Data(tbs)).derRepresentation) ?? Data()
        return seq(tbs, ecdsaSHA256, tlv(0x03, [0x00] + Array(signature)))
    }
}

/// One side of the ECDH exchange.
struct CDPKeyExchange {
    let key = P256.KeyAgreement.PrivateKey()
    let nonce: UInt64 = UInt64.random(in: 1...UInt64.max)
    var x: [UInt8] { Array(key.publicKey.x963Representation.dropFirst().prefix(32)) }
    var y: [UInt8] { Array(key.publicKey.x963Representation.suffix(32)) }

    func secret(remoteX: [UInt8], remoteY: [UInt8]) throws -> [UInt8] {
        guard remoteX.count == 32, remoteY.count == 32,
              let pub = try? P256.KeyAgreement.PublicKey(x963Representation: Data([0x04] + remoteX + remoteY))
        else { throw DropError.security("invalid public key") }
        return CDPCryptor.deriveSecret(try key.sharedSecretFromKeyAgreement(with: pub))
    }
}

/// Makes a file name safe for Windows and for Veylit's own downloads.
enum SafeName {
    static func file(_ raw: String) -> String {
        let base = (raw as NSString).lastPathComponent
        var out = ""
        for ch in base.unicodeScalars {
            switch ch {
            case "\u{0}"..."\u{1F}", "\"", "<", ">", "|", ":", "*", "?", "\\", "/": out.append("_")
            default: out.unicodeScalars.append(ch)
            }
        }
        out = out.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        if out.isEmpty || out == "." || out == ".." { out = "file" }
        let reserved = ["CON", "PRN", "AUX", "NUL", "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9",
                        "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9"]
        let stem = (out as NSString).deletingPathExtension.uppercased()
        if reserved.contains(stem) { out = "_" + out }
        if out.utf8.count > 240 {
            let ext = (out as NSString).pathExtension
            var stemPart = (out as NSString).deletingPathExtension
            while (stemPart + "." + ext).utf8.count > 240 { stemPart.removeLast() }
            out = ext.isEmpty ? stemPart : stemPart + "." + ext
        }
        return out
    }

    /// Distinct names for a batch: "a.txt", "a (2).txt", …
    static func unique(_ names: [String]) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for n in names {
            var candidate = file(n), i = 2
            let stem = (candidate as NSString).deletingPathExtension, ext = (candidate as NSString).pathExtension
            while seen.contains(candidate.lowercased()) {
                candidate = ext.isEmpty ? "\(stem) (\(i))" : "\(stem) (\(i)).\(ext)"; i += 1
            }
            seen.insert(candidate.lowercased()); out.append(candidate)
        }
        return out
    }
}
