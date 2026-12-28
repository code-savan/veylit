// Veylit Drop tests. Run with scripts/test.sh.
//
// Byte-level checks for the wire formats (with OpenSSL as an independent
// oracle for the crypto), then end-to-end transfers against a simulated
// Windows receiver that plays the host side of MS-CDP + NearShare over real
// TCP sockets on this Mac. The simulator follows the host behaviour of the
// open-source nearby-sharing receiver; it is not a substitute for a real
// Windows PC (see docs/VEYLIT-DROP.md for the manual test plan).

import Foundation
import Network
import CryptoKit
import Darwin

setvbuf(stdout, nil, _IONBF, 0)
var failures = 0
func check(_ ok: Bool, _ what: String) {
    if ok { print("  ok  \(what)") } else { failures += 1; print("FAIL  \(what)") }
}
func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02x", $0) }.joined() }
func bytes(hex: String) -> [UInt8] {
    var out: [UInt8] = []; var i = hex.startIndex
    while i < hex.endIndex { let j = hex.index(i, offsetBy: 2); out.append(UInt8(hex[i..<j], radix: 16)!); i = j }
    return out
}
@discardableResult
func sh(_ args: [String], input: Data? = nil) -> (Int32, Data) {
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/env"); p.arguments = args
    let out = Pipe(); p.standardOutput = out; p.standardError = out
    let inp = Pipe(); if input != nil { p.standardInput = inp }
    try? p.run()
    if let input { inp.fileHandleForWriting.write(input); try? inp.fileHandleForWriting.close() }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, data)
}
func rssMB() -> Double {
    var info = mach_task_basic_info(); var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
    _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) } }
    return Double(info.resident_size_max) / 1_048_576
}
/// Current memory footprint (what Activity Monitor shows), in MB.
func footprintMB() -> Double {
    var info = task_vm_info_data_t(); var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
    return Double(info.phys_footprint) / 1_048_576
}
func cpuSeconds() -> Double {
    var u = rusage(); getrusage(RUSAGE_SELF, &u)
    return Double(u.ru_utime.tv_sec) + Double(u.ru_utime.tv_usec) / 1e6 + Double(u.ru_stime.tv_sec) + Double(u.ru_stime.tv_usec) / 1e6
}

let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("veylit-drop-tests-\(getpid())")
try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)

// MARK: - Wire formats

func testWire() {
    print("Wire formats")
    var w = BondWriter()
    w.field(.uint32, 104); check(w.bytes == [0xC5, 0x68], "Bond field header, id 104")
    w = BondWriter(); w.field(.int32, 0); check(w.bytes == [0x10], "Bond field header, id 0")
    w = BondWriter(); w.field(.map, 1); check(w.bytes == [0x2D], "Bond field header, id 1")
    w = BondWriter(); w.field(.uint8, 300); check(w.bytes == [0xE3, 0x2C, 0x01], "Bond field header, id ≥ 256")
    w = BondWriter(); w.varint(300); check(w.bytes == [0xAC, 0x02], "varint 300")
    w = BondWriter(); w.int32(5); w.int32(-1); w.int32(39); check(w.bytes == [0x0A, 0x01, 0x4E], "zig-zag int32")
    w = BondWriter(); w.wstring("Aé"); check(w.bytes == [0x02, 0x41, 0x00, 0xE9, 0x00], "wstring is UTF-16LE with a char count")

    // A whole ValueSet, by hand from the Bond spec.
    let one = ValueSet([("ControlMessage", .uint32(6))]).encoded()
    let expected: [UInt8] = [0x2D, 0x12, 0x0A, 0x01, 0x0E] + Array("ControlMessage".utf16).flatMap { [UInt8($0 & 0xff), UInt8($0 >> 8)] }
        + [0x10, 0x0A, 0xC5, 0x68, 0x06, 0x00, 0x00]
    check(one == expected, "ValueSet bytes match the Bond layout")

    let u = UUID(uuidString: "00112233-4455-6677-8899-AABBCCDDEEFF")!
    let parts = ValueSet.guidParts(u)
    check(parts.0 == 0x00112233 && parts.1 == 0x4455 && parts.2 == 0x6677 && parts.3 == 0xFFEEDDCCBBAA9988, "GUID split matches .NET's layout")
    check(ValueSet.guid(parts.0, parts.1, parts.2, parts.3) == u, "GUID round trip")

    let set = ValueSet([("A", .uint32(7)), ("Zero", .uint32(0)), ("B", .uint64(1 << 40)), ("S", .string("héllo")), ("G", .guid(u)),
                        ("Ids", .uint32Array([0, 1, 2])), ("Sizes", .uint64Array([5, 1 << 33])), ("Names", .stringArray(["a.txt", "ü.png"])),
                        ("Blob", .bytes([1, 2, 3, 0, 255]))])
    check((try? ValueSet.decode(set.encoded())) == set, "ValueSet round trip (all kinds NearShare uses)")

    // FetchDataResponse decodes as a normal ValueSet.
    let blob: [UInt8] = (0..<1000).map { UInt8($0 & 0xff) }
    let resp = NearShareSender.dataResponse(contentID: 0, position: 0, count: blob.count) { buf in buf.copyBytes(from: blob) }
    let dec = try? ValueSet.decode(resp)
    check(dec?.uint("ControlMessage") == 4 && dec?.uint("ContentId") == 0 && dec?.uint("BlobPosition") == 0 && dec?["DataBlob"] == .bytes(blob), "FetchDataResponse layout")

    var h = CDPHeader(type: .session); h.sequence = 9; h.sessionID = 0x1234_0000_0042; h.channelID = 3
    h.extra = [(2, Array("abc".utf8))]; h.setReplyTo(0x0102)
    let enc = h.encoded(totalLength: h.size)
    check(CDPHeader(type: .discovery).size == 42, "CDP header is 42 bytes with no extras")
    check(Array(enc[0..<6]) == [0x30, 0x30, 0x00, UInt8(h.size), 0x03, 0x04], "CDP header starts 0x3030, length, version 3, type")
    if let (p, n) = try? CDPHeader.parse(enc) {
        check(n == enc.count && p.sequence == 9 && p.sessionID == h.sessionID && p.channelID == 3 && p.replyTo == 0x0102, "CDP header round trip, ReplyToId little-endian")
    } else { check(false, "CDP header parses") }
    // signature, length 43, version 3, type discovery, flags, seq, request id, fragment 0 of 1, session 0, channel 0, end of headers, PresenceRequest
    let presence = "3030" + "002b" + "03" + "01" + "0000" + "00000000" + String(repeating: "0", count: 16) + "0000" + "0001" + String(repeating: "0", count: 32) + "0000" + "00"
    check(hex(CDPLANDiscovery.presenceRequest) == presence, "presence request bytes")

    // Presence response from a PC.
    var pr = CDPHeader(type: .discovery)
    var body = WireWriter(); body.u8(1); body.i16(1); body.i16(15); body.string("DESKTOP-ÆØ"); body.i32(42); body.raw([UInt8](repeating: 7, count: 32))
    let pkt = pr.encoded(totalLength: pr.size + body.bytes.count) + body.bytes
    pr.length = 0
    let found = CDPLANDiscovery.parsePresence(pkt, from: "10.0.0.9")
    check(found?.name == "DESKTOP-ÆØ" && found?.type == 15 && found?.address == "10.0.0.9", "presence response parsing")
    check(CDPLANDiscovery.parsePresence(CDPLANDiscovery.presenceRequest, from: "x") == nil, "own presence requests are ignored")
    do {
        // Windows 11 lists WSL / Hyper-V adapters before Wi-Fi; the Mac's own subnet must win.
        let mac = [DropNetwork.Interface(name: "en0", address: "192.168.1.20", broadcast: "192.168.1.255")]
        let ranked = CDPClientSession.rankUpgradeHosts([("172.24.80.1", 5040), ("fe80::1%12", 5040), ("169.254.3.4", 5040),
                                                        ("10.0.0.7", 5040), ("192.168.1.42", 5040), ("192.168.1.42", 5040)], mac: mac)
        check(ranked.map(\.0) == ["192.168.1.42", "10.0.0.7", "172.24.80.1"], "upgrade hosts: same subnet first, virtual last, link-local and duplicates dropped")
    }
    check(CDPLANDiscovery.parsePresence([0x30, 0x30, 0, 4], from: "x") == nil, "garbage is ignored")

    var fa = FrameAssembler()
    let frames = fa.push(Array(enc[0..<10])) + fa.push(Array(enc[10...]) + enc)
    check(frames.count == 2 && frames[0] == enc, "frames reassemble across reads")

    check(SafeName.file("../../etc/passwd") == "passwd", "path traversal stripped from names")
    check(SafeName.file("a:b?<c>.txt") == "a_b__c_.txt", "Windows-illegal characters replaced")
    check(SafeName.file("CON.txt") == "_CON.txt" && SafeName.file("  ") == "file" && SafeName.file("..") == "file", "reserved and empty names")
    check(SafeName.unique(["a.txt", "A.txt", "a.txt", "b"]) == ["a.txt", "A (2).txt", "a (3).txt", "b"], "duplicate names get numbered")
    check(SafeName.file("日本語 ファイル.png") == "日本語 ファイル.png", "Unicode names kept")
}

// MARK: - Crypto (OpenSSL as the oracle)

func testCrypto() {
    print("Crypto")
    let a = CDPKeyExchange(), b = CDPKeyExchange()
    let s1 = try? a.secret(remoteX: b.x, remoteY: b.y), s2 = try? b.secret(remoteX: a.x, remoteY: a.y)
    check(s1 != nil && s1 == s2 && s1?.count == 64, "ECDH: both sides derive the same 64-byte secret")
    check((try? a.secret(remoteX: [UInt8](repeating: 1, count: 32), remoteY: [UInt8](repeating: 2, count: 32))) == nil, "ECDH rejects a point not on the curve")

    let secret = (0..<64).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ 3) }
    let c = try! CDPCryptor(secret: secret)
    var h = CDPHeader(type: .session); h.sequence = 5; h.sessionID = 0xAABB_CCDD_0000_0011; h.channelID = 1
    for n in [0, 1, 11, 12, 27, 100, 16384] {
        let payload = (0..<n).map { UInt8(($0 * 31) & 0xff) }
        let sealed = c.seal(h, payload: payload)
        let (ph, hs) = try! CDPHeader.parse(sealed)
        check(Int(ph.length) == sealed.count, "sealed length field (\(n) B)")
        let opened = try? c.open(ph, headerBytes: Array(sealed[0..<hs]), body: sealed[hs...])
        check(opened == payload, "seal → open round trip (\(n) B)")
        if n == 12 { check((sealed.count - hs - 32) == 16, "16-byte plaintext gets no padding block") }
    }
    var sealed = c.seal(h, payload: [1, 2, 3])
    sealed[sealed.count - 40] ^= 1
    let (th, ths) = try! CDPHeader.parse(sealed)
    check((try? c.open(th, headerBytes: Array(sealed[0..<ths]), body: sealed[ths...])) == nil, "tampered ciphertext rejected by the HMAC")

    // Independent check with OpenSSL: IV, AES-CBC body and HMAC.
    let payload: [UInt8] = Array("Nearby sharing from a Mac".utf8)
    let out = c.seal(h, payload: payload)
    let (oh, ohs) = try! CDPHeader.parse(out)
    var ivIn = WireWriter(); ivIn.u64(oh.sessionID); ivIn.u32(oh.sequence); ivIn.u16(oh.fragmentIndex); ivIn.u16(oh.fragmentCount)
    let (_, ivData) = sh(["openssl", "enc", "-aes-128-ecb", "-nopad", "-K", hex(Array(secret[16..<32]))], input: Data(ivIn.bytes))
    var plain = WireWriter(); plain.u32(UInt32(payload.count)); plain.raw(payload)
    var pt = plain.bytes; let pad = 16 - pt.count % 16; if pad != 16 { pt += [UInt8](repeating: UInt8(pad), count: pad) }
    let (_, ct) = sh(["openssl", "enc", "-aes-128-cbc", "-nopad", "-K", hex(Array(secret[0..<16])), "-iv", hex([UInt8](ivData))], input: Data(pt))
    let cipher = Array(out[ohs..<(out.count - 32)])
    check([UInt8](ct) == cipher, "AES-128-CBC body matches OpenSSL")
    var head = Array(out[0..<ohs]); let l = out.count - 32; head[2] = UInt8(l >> 8); head[3] = UInt8(l & 0xff)
    let (_, mac) = sh(["openssl", "dgst", "-sha256", "-mac", "HMAC", "-macopt", "hexkey:\(hex(Array(secret[32..<64])))", "-binary"], input: Data(head + cipher))
    check([UInt8](mac) == Array(out.suffix(32)), "HMAC-SHA256 matches OpenSSL")

    // Certificate + thumbprint.
    let id = CDPIdentity(name: "Test Mac")
    let der = tmp.appendingPathComponent("cert.der"), pem = tmp.appendingPathComponent("cert.pem")
    try? Data(id.certificate).write(to: der)
    let (s, subj) = sh(["openssl", "x509", "-inform", "DER", "-in", der.path, "-noout", "-subject"])
    check(s == 0 && String(decoding: subj, as: UTF8.self).contains("Ms-Cdp"), "certificate parses in OpenSSL with CN=Ms-Cdp")
    sh(["openssl", "x509", "-inform", "DER", "-in", der.path, "-out", pem.path])
    let (vs, vout) = sh(["openssl", "verify", "-check_ss_sig", "-CAfile", pem.path, pem.path])
    check(vs == 0, "certificate self-signature verifies in OpenSSL (\(String(decoding: vout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)))")
    let sig = id.thumbprint(hostNonce: 11, clientNonce: 22)
    check(sig.count == 64, "thumbprint signature is raw r‖s (64 bytes)")
    check(CDPIdentity.verify(certificate: id.certificate, signature: sig, hostNonce: 11, clientNonce: 22), "thumbprint verifies")
    check(!CDPIdentity.verify(certificate: id.certificate, signature: sig, hostNonce: 22, clientNonce: 11), "thumbprint bound to both nonces")
    check(!CDPIdentity.verify(certificate: CDPIdentity(name: "x").certificate, signature: sig, hostNonce: 11, clientNonce: 22), "thumbprint bound to the certificate")
}

// MARK: - Simulated Windows receiver

/// Plays Windows' part: connect + auth as host, opens channels, answers the
/// NearShare handshake, then pulls the files blob by blob like Windows does.
final class SimulatedWindowsPC: @unchecked Sendable {
    enum Behaviour { case accept, decline, dropConnection(afterBytes: UInt64), ignore }
    let q = DispatchQueue(label: "sim.windows", autoreleaseFrequency: .workItem)
    let listener: NWListener
    let identity = CDPIdentity(name: "SIMULATED-PC")
    var behaviour: Behaviour = .accept
    var blobSize: UInt32 = 102_400
    var pipeline = 1
    /// What it does with pieces it hasn't asked for yet, and how long its requests take to arrive.
    enum Early { case refuse, keep, ignore }
    var early = Early.refuse
    var requestDelay = 0.0
    var ignored = 0
    let outDir: URL
    var port: UInt16 { listener.port?.rawValue ?? 0 }
    var receivedNames: [String] = []
    var senderName: String?
    var senderType: Int?
    var cancelReceived = false
    var protocolErrors: [String] = []
    var sawExtras: Set<UInt8> = []
    var connections: [SimConnection] = []

    init(outDir: URL) throws {
        self.outDir = outDir
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: params)
        listener.newConnectionHandler = { [weak self] conn in
            guard let self else { return }
            let c = SimConnection(pc: self, conn: conn)
            self.connections.append(c)
            c.start()
        }
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.start(queue: q)
        _ = ready.wait(timeout: .now() + 5)
    }
    func stop() { listener.cancel(); connections.forEach { $0.conn.cancel() } }
}

final class SimConnection: @unchecked Sendable {
    unowned let pc: SimulatedWindowsPC
    let conn: NWConnection
    var asm = FrameAssembler()
    let kx = CDPKeyExchange()
    var cryptor: CDPCryptor?
    let hostLocal = UInt32.random(in: 1...0x7fff_ffff)
    var clientLocal: UInt32 = 0
    var clientNonce: UInt64 = 0
    var nextChannel: UInt64 = 1
    var handshakeChannel: UInt64 = 0
    var opChannel: UInt64 = 0
    var operation: UUID?
    var seq: UInt32 = 100
    var files: [(name: String, size: UInt64)] = []
    var handles: [FileHandle] = []
    var cursor: (file: Int, pos: UInt64) = (0, 0)
    var outstanding = 0
    var asked: Set<UInt64> = [], kept: [UInt64: [UInt8]] = [:]
    var received: UInt64 = 0
    var total: UInt64 = 0
    var parts: [UInt32: [Int: [UInt8]]] = [:]

    init(pc: SimulatedWindowsPC, conn: NWConnection) { self.pc = pc; self.conn = conn }

    func start() {
        conn.start(queue: pc.q)
        pump()
    }
    func pump() {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 1 << 18) { data, _, done, err in
            if let data { for f in self.asm.push([UInt8](data)) { self.handle(f) } }
            if done || err != nil { return }
            self.pump()
        }
    }
    var sid: UInt64 { UInt64(hostLocal) << 32 | UInt64(clientLocal) | CDP.hostFlag }

    func send(_ type: CDPMessageType, _ payload: [UInt8], channel: UInt64 = 0, replyTo: UInt64? = nil, extras: [(UInt8, [UInt8])] = []) {
        var h = CDPHeader(type: type)
        h.sessionID = sid; h.channelID = channel
        h.sequence = type == .connect ? 0 : { seq += 1; return seq }()
        h.extra = extras.map { (type: $0.0, value: $0.1) }
        if let replyTo { h.setReplyTo(replyTo) }
        guard let cryptor else { conn.send(content: Data(h.encoded(totalLength: h.size + payload.count) + payload), completion: .idempotent); return }
        var wire: [UInt8] = []
        let n = max(1, (payload.count + CDP.fragmentSize - 1) / CDP.fragmentSize)
        h.fragmentCount = UInt16(n)
        for i in 0..<n {
            h.fragmentIndex = UInt16(i)
            let lo = i * CDP.fragmentSize, hi = min(payload.count, lo + CDP.fragmentSize)
            wire += cryptor.seal(h, payload: Array(payload[lo..<hi]))
        }
        conn.send(content: Data(wire), completion: .idempotent)
    }
    func connect(_ t: CDPConnectType, _ body: [UInt8]) { var w = WireWriter(); w.i16(1); w.u8(t.rawValue); w.raw(body); send(.connect, w.bytes) }
    func app(_ channel: UInt64, _ msgID: UInt32, _ set: ValueSet) { var w = WireWriter(); w.u32(1); w.u32(0); w.u32(msgID); w.raw(set.encoded()); send(.session, w.bytes, channel: channel, extras: [(2, CorrelationVector.make())]) }
    func error(_ s: String) { pc.protocolErrors.append(s) }

    func handle(_ frame: [UInt8]) {
        do {
            let (h, hs) = try CDPHeader.parse(frame)
            if clientLocal == 0 { clientLocal = UInt32(h.sessionID & 0xffff_ffff) }
            guard h.sessionID & CDP.hostFlag == 0 else { error("client set the host flag"); return }
            if h.type != .connect || cryptor != nil {
                guard UInt32(h.sessionID >> 32) == hostLocal || cryptor == nil else { error("client used the wrong session id"); return }
            }
            var body = Array(frame[hs...])
            if h.flags & CDP.flagEncrypted != 0 {
                guard let cryptor else { error("encrypted before keys"); return }
                body = try cryptor.open(h, headerBytes: Array(frame[0..<hs]), body: frame[hs...])
            } else if cryptor != nil { error("plaintext after key exchange (type \(h.type))"); return }
            h.extra.forEach { pc.sawExtras.insert($0.type) }
            switch h.type {
            case .connect: try onConnect(h, body)
            case .control: try onControl(h, body)
            case .session:
                guard h.extra(2) != nil else { error("session message without a correlation vector"); return }
                if h.fragmentCount > 1 {
                    parts[h.sequence, default: [:]][Int(h.fragmentIndex)] = body
                    guard parts[h.sequence]!.count == Int(h.fragmentCount) else { return }
                    body = (0..<Int(h.fragmentCount)).flatMap { parts[h.sequence]![$0]! }
                    parts[h.sequence] = nil
                }
                try onSession(h, body)
            default: break
            }
        } catch { self.error("\(error)") }
    }

    func onConnect(_ h: CDPHeader, _ body: [UInt8]) throws {
        var r = WireReader(body)
        guard try r.i16() == 1 else { error("connection mode not proximal"); return }
        let type = CDPConnectType(rawValue: try r.u8())!
        switch type {
        case .connectRequest:
            guard try r.u8() == 0, try r.u16() == 32 else { error("curve/hmac"); return }
            clientNonce = try r.u64()
            guard try r.u32() == 16384 else { error("fragment size"); return }
            let x = try r.lengthPrefixed(), y = try r.lengthPrefixed()
            var w = WireWriter(); w.u8(1); w.u16(32); w.u64(kx.nonce); w.u32(16384); w.lengthPrefixed(kx.x); w.lengthPrefixed(kx.y)
            var resp = WireWriter(); resp.i16(1); resp.u8(CDPConnectType.connectResponse.rawValue); resp.raw(w.bytes)
            send(.connect, resp.bytes, extras: [(0x82, [0, 0, 0, 0, 0, 0, 0, 0x1f])])
            cryptor = try CDPCryptor(secret: kx.secret(remoteX: x, remoteY: y))
        case .deviceAuthRequest, .userDeviceAuthRequest:
            let cert = try r.lengthPrefixed(), sig = try r.lengthPrefixed()
            guard CDPIdentity.verify(certificate: cert, signature: sig, hostNonce: kx.nonce, clientNonce: clientNonce) else { error("client thumbprint invalid"); return }
            var w = WireWriter(); w.lengthPrefixed(pc.identity.certificate); w.lengthPrefixed(pc.identity.thumbprint(hostNonce: kx.nonce, clientNonce: clientNonce))
            connect(type == .deviceAuthRequest ? .deviceAuthResponse : .userDeviceAuthResponse, w.bytes)
        case .authDoneRequest:
            connect(.authDoneResponse, [0])
            var w = WireWriter(); w.string("{\"name\":\"SIMULATED-PC\",\"type\":9}")
            connect(.deviceInfoMessage, w.bytes)
        case .deviceInfoMessage:
            let json = try r.string()
            let obj = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
            pc.senderName = obj?["name"] as? String; pc.senderType = obj?["type"] as? Int
            connect(.deviceInfoResponseMessage, [])
        default: break
        }
    }

    func onControl(_ h: CDPHeader, _ body: [UInt8]) throws {
        var r = WireReader(body)
        guard try r.u8() == 0 else { return }
        let appID = try r.string(), name = try r.string()
        guard name == CDP.nearShareAppName else { error("app name \(name)"); return }
        let ch = nextChannel; nextChannel += 1
        if appID == CDP.handshakeAppID { handshakeChannel = ch }
        else if let op = operation, appID == op.uuidString.uppercased() { opChannel = ch }
        else { error("unknown app id \(appID)"); return }
        var w = WireWriter(); w.u8(1); w.u8(0); w.u64(ch)
        send(.control, w.bytes, replyTo: h.requestID)
    }

    func onSession(_ h: CDPHeader, _ body: [UInt8]) throws {
        var r = WireReader(body)
        _ = try r.u32(); _ = try r.u32(); let msgID = try r.u32()
        let set = try ValueSet.decode(body, at: 12)
        if h.channelID == handshakeChannel {
            guard set.uint("ControlMessage") == 6, case .guid(let op)? = set["OperationId"] else { error("bad handshake"); return }
            operation = op
            app(handshakeChannel, 0, ValueSet([("SelectedPlatformVersion", .uint32(1)), ("VersionHandShakeResult", .uint32(1))]))
            return
        }
        guard h.channelID == opChannel else { error("message on unknown channel"); return }
        switch set.uint("ControlMessage") {
        case 1:
            guard msgID == 10, set.uint("DataKind") == 2, case .stringArray(let names)? = set["FileNames"],
                  case .uint64Array(let sizes)? = set["ContentSizes"], case .uint32Array(let ids)? = set["ContentIds"],
                  names.count == sizes.count, ids == (0..<UInt32(names.count)).map({ $0 }),
                  set.uint("BytesToSend") == sizes.reduce(0, +), set.uint("FileCount") == UInt64(names.count)
            else { error("bad StartTransfer"); return }
            files = Array(zip(names, sizes)).map { ($0, $1) }
            total = sizes.reduce(0, +)
            pc.receivedNames = names
            switch pc.behaviour {
            case .decline: app(opChannel, 10, ValueSet([("ControlMessage", .uint32(5))])); return
            case .ignore: return
            default: break
            }
            for f in files {
                let url = pc.outDir.appendingPathComponent(f.name)
                FileManager.default.createFile(atPath: url.path, contents: nil)
                handles.append(try FileHandle(forWritingTo: url))
            }
            for _ in 0..<pc.pipeline { requestNext() }
            if files.allSatisfy({ $0.size == 0 }) { complete() }
        case 4:
            guard case .bytes(let blob)? = set["DataBlob"], let id = set.uint("ContentId"), let pos = set.uint("BlobPosition"), Int(id) < handles.count else { error("bad FetchDataResponse"); return }
            if asked.remove(pos) == nil && files.count == 1 {
                switch pc.early {
                case .refuse: error("a piece nobody asked for")
                case .keep: kept[pos] = blob
                case .ignore: pc.ignored += 1
                }
                return
            }
            try handles[Int(id)].seek(toOffset: pos)
            handles[Int(id)].write(Data(blob))
            received += UInt64(blob.count)
            outstanding -= 1
            if case .dropConnection(let after) = pc.behaviour, received >= after { conn.cancel(); return }
            if received >= total { complete() } else { requestNext() }
        case 5:
            pc.cancelReceived = true
        default: error("unexpected control message")
        }
    }

    func requestNext() {
        while cursor.file < files.count && cursor.pos >= files[cursor.file].size { cursor = (cursor.file + 1, 0) }
        guard cursor.file < files.count else { return }
        let size = min(UInt64(pc.blobSize), files[cursor.file].size - cursor.pos)
        let file = cursor.file, pos = cursor.pos
        func ask() {
            asked.insert(pos)
            app(opChannel, 10, ValueSet([("ControlMessage", .uint32(3)), ("BlobPosition", .uint64(pos)), ("BlobSize", .uint32(UInt32(size))), ("ContentId", .uint32(UInt32(file)))]))
        }
        cursor.pos += size
        outstanding += 1
        guard pc.requestDelay > 0 else { ask(); return }
        if takeKept(file, pos) { return }
        pc.q.asyncAfter(deadline: .now() + pc.requestDelay) {
            // The piece may have arrived early during the delay.
            if !takeKept(file, pos) { ask() }
        }

        // It already has this piece: say so, take it and move on without waiting.
        func takeKept(_ file: Int, _ pos: UInt64) -> Bool {
            guard let blob = kept.removeValue(forKey: pos) else { return false }
            ask(); asked.remove(pos)
            try? handles[file].seek(toOffset: pos); handles[file].write(Data(blob))
            received += UInt64(blob.count); outstanding -= 1
            if received >= total { complete() } else { pc.q.async { self.requestNext() } }
            return true
        }
    }

    func complete() {
        handles.forEach { try? $0.close() }
        app(opChannel, 10, ValueSet([("ControlMessage", .uint32(2))]))
    }
}

// MARK: - End to end

func makeFile(_ name: String, size: Int, in dir: URL) -> URL {
    let url = dir.appendingPathComponent(name)
    FileManager.default.createFile(atPath: url.path, contents: nil)
    let h = try! FileHandle(forWritingTo: url)
    var chunk = [UInt8](repeating: 0, count: 1 << 20)
    var left = size, seed: UInt64 = UInt64(size) &* 2654435761
    while left > 0 {
        for i in stride(from: 0, to: chunk.count, by: 8) { seed = seed &* 6364136223846793005 &+ 1442695040888963407; withUnsafeBytes(of: seed) { for j in 0..<8 where i + j < chunk.count { chunk[i + j] = $0[j] } } }
        let n = min(left, chunk.count); h.write(Data(chunk[0..<n])); left -= n
    }
    try? h.close()
    return url
}
func sha(_ url: URL) -> String {
    let h = try! FileHandle(forReadingFrom: url); var hasher = SHA256()
    while true {
        let more: Bool = autoreleasepool { guard let d = try? h.read(upToCount: 4 << 20), !d.isEmpty else { return false }; hasher.update(data: d); return true }
        if !more { break }
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

struct RunResult { var error: Error?; var seconds: Double; var accepted = false; var progressEvents = 0; var lastProgress: UInt64 = 0 }

func send(_ urls: [URL], names: [String]? = nil, to pc: SimulatedWindowsPC, cancelAfter: Double? = nil, ahead: Int = 0) async -> RunResult {
    let identity = CDPIdentity(name: "Veylit Test Mac")
    let start = Date()
    var result = RunResult(seconds: 0)
    let lock = NSLock()
    do {
        let names = names ?? SafeName.unique(urls.map(\.lastPathComponent))
        let files = try zip(urls, names).map { try DropSendFile(url: $0, name: $1) }
        let link = try await TCPLink.connect(host: "127.0.0.1", port: pc.port, timeout: 3, queue: DispatchQueue(label: "t"))
        let sender = NearShareSender(link: link, identity: identity, files: files) { e in
            lock.lock(); defer { lock.unlock() }
            switch e { case .accepted: result.accepted = true; case .progress(let b): result.progressEvents += 1; result.lastProgress = b; default: break }
        }
        sender.sendAhead = ahead
        let task = Task { try await sender.run(acceptTimeout: 5) }
        if let cancelAfter { Task { try? await Task.sleep(nanoseconds: UInt64(cancelAfter * 1e9)); task.cancel() } }
        try await task.value
    } catch { result.error = error }
    result.seconds = Date().timeIntervalSince(start)
    return result
}

func testSendingAhead() async {
    print("Sending ahead, against the simulated Windows receiver")
    let src = tmp.appendingPathComponent("ahead-src"), dst = tmp.appendingPathComponent("ahead-dst")
    try? FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
    func fresh() -> SimulatedWindowsPC {
        try? FileManager.default.removeItem(at: dst)
        try? FileManager.default.createDirectory(at: dst, withIntermediateDirectories: true)
        return try! SimulatedWindowsPC(outDir: dst)
    }
    // Sending ahead: quicker when the PC keeps early pieces, safe when it throws them away.
    do {
        var plain = 0.0
        for (early, ahead) in [(SimulatedWindowsPC.Early.refuse, 0), (.keep, 6), (.ignore, 6)] {
            let pc = fresh(); pc.requestDelay = 0.02; pc.early = early
            let file = makeFile("ahead.bin", size: 6 << 20, in: src)
            let r = await send([file], to: pc, ahead: ahead)
            let ok = r.error == nil && sha(file) == sha(dst.appendingPathComponent("ahead.bin")) && pc.protocolErrors.isEmpty
            let what = String(format: "%.2f s", r.seconds) + (r.error.map { " — \($0)" } ?? "") + (pc.protocolErrors.first.map { " — \($0)" } ?? "")
            switch early {
            case .refuse: plain = r.seconds; check(ok, "one piece at a time over a slow link (\(what))")
            case .keep: check(ok && r.seconds < plain * 0.7, "sending ahead is quicker when the PC keeps early pieces (\(what))")
            case .ignore: check(ok && pc.ignored > 0 && r.seconds < plain + 2.5, "still arrives whole when the PC ignores early pieces (\(what))")
            }
            pc.stop()
        }
    }
}

func testEndToEnd() async {
    print("End to end, against the simulated Windows receiver")
    let src = tmp.appendingPathComponent("src"), dst = tmp.appendingPathComponent("dst")
    try? FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)

    func fresh() -> SimulatedWindowsPC {
        try? FileManager.default.removeItem(at: dst)
        try? FileManager.default.createDirectory(at: dst, withIntermediateDirectories: true)
        return try! SimulatedWindowsPC(outDir: dst)
    }

    let sizes: [(String, Int)] = [("photo 1MB.jpg", 1 << 20), ("report 10MB.pdf", 10 << 20), ("archive 100MB.zip", 100 << 20), ("video 1GB.mov", 1 << 30)]
    for (name, size) in sizes {
        let pc = fresh()
        let file = makeFile(name, size: size, in: src)
        let cpu0 = cpuSeconds()
        let r = await send([file], to: pc)
        let cpu = cpuSeconds() - cpu0
        let ok = r.error == nil && sha(file) == sha(dst.appendingPathComponent(name))
        let mbps = Double(size) / 1_048_576 / r.seconds
        check(ok && pc.protocolErrors.isEmpty, String(format: "%@: byte-identical, %.2f s, %.0f MB/s, CPU %.2f s, peak RSS %.0f MB", name, r.seconds, mbps, cpu, rssMB()) + (r.error.map { " — \($0)" } ?? "") + (pc.protocolErrors.first.map { " — \($0)" } ?? ""))
        pc.stop()
        try? FileManager.default.removeItem(at: file)
    }

    // Windows may pull several blobs at once; serve them all correctly.
    do {
        let pc = fresh(); pc.pipeline = 4; pc.blobSize = 262_144
        let file = makeFile("pipelined.bin", size: 50 << 20, in: src)
        let r = await send([file], to: pc)
        check(r.error == nil && sha(file) == sha(dst.appendingPathComponent("pipelined.bin")), String(format: "pipelined requests (4 × 256 KB): %.0f MB/s", 50 / r.seconds))
        pc.stop()
    }

    // Several files, Unicode and duplicate names.
    do {
        let pc = fresh()
        let sub = src.appendingPathComponent("other"); try? FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        let files = [makeFile("Résumé – 2026 ✓.pdf", size: 300_000, in: src), makeFile("日本語.txt", size: 12_345, in: src),
                     makeFile("notes.txt", size: 5_000, in: src), makeFile("notes.txt", size: 7_000, in: sub), makeFile("empty.txt", size: 0, in: src)]
        let r = await send(files, to: pc)
        let names = pc.receivedNames
        check(r.error == nil && names == ["Résumé – 2026 ✓.pdf", "日本語.txt", "notes.txt", "notes (2).txt", "empty.txt"], "five files with Unicode and duplicate names (\(names))")
        check(zip(files, names).allSatisfy { sha($0) == sha(dst.appendingPathComponent($1)) }, "every file byte-identical")
        check(pc.senderName == "Veylit Test Mac" && pc.senderType == 7, "the PC sees the Mac's name and device type")
        check(pc.sawExtras.isSuperset(of: [0x81, 0x82, 0x83, 0x02]), "connect headers and correlation vectors present")
        pc.stop()
    }

    // Declined on the PC.
    do {
        let pc = fresh(); pc.behaviour = .decline
        let r = await send([makeFile("declined.txt", size: 1000, in: src)], to: pc)
        check((r.error as? DropError) == .declined && !r.accepted, "decline on the PC is reported as Declined")
        pc.stop()
    }
    // Nobody answers the toast.
    do {
        let pc = fresh(); pc.behaviour = .ignore
        let r = await send([makeFile("ignored.txt", size: 1000, in: src)], to: pc)
        if case .timedOut? = r.error as? DropError { check(true, "unanswered request times out (\(String(format: "%.1f", r.seconds)) s)") } else { check(false, "unanswered request times out (\(String(describing: r.error)))") }
        pc.stop()
    }
    // Cancel on the Mac mid-transfer.
    do {
        let pc = fresh(); pc.blobSize = 16_384
        let r = await send([makeFile("cancel me.bin", size: 300 << 20, in: src)], to: pc, cancelAfter: 0.3)
        try? await Task.sleep(nanoseconds: 300_000_000)
        check((r.error as? DropError) == .cancelled && pc.cancelReceived && r.accepted, "cancel mid-transfer tells the PC (CancelTransfer received)")
        pc.stop()
    }
    // PC disappears mid-transfer.
    do {
        let pc = fresh(); pc.behaviour = .dropConnection(afterBytes: 5 << 20)
        let r = await send([makeFile("interrupted.bin", size: 40 << 20, in: src)], to: pc)
        check(r.error != nil && r.seconds < 10, "connection lost mid-transfer fails fast (\(r.error?.localizedDescription ?? "no error"))")
        pc.stop()
    }
    // Nothing listening.
    do {
        let start = Date()
        let r: Error? = await { do { _ = try await TCPLink.connect(host: "127.0.0.1", port: 9, timeout: 3, queue: .global()); return nil } catch { return error } }()
        check(r != nil && Date().timeIntervalSince(start) < 3.5, "closed port fails quickly (\(r?.localizedDescription ?? ""))")
    }
    // A malicious receiver can't read outside the offered files.
    do {
        let file = makeFile("small.txt", size: 100, in: src)
        let f = try! DropSendFile(url: file, name: "small.txt")
        var buf = [UInt8](repeating: 0, count: 200)
        let threw = buf.withUnsafeMutableBytes { b in (try? f.read(at: 50, count: 200, into: b)) == nil }
        check(threw, "reads past the end of a file fail")
    }
}

// MARK: - Isolated benchmark (simulated PC in its own process)

func runSimulatorChild(_ dir: String) -> Never {
    let pc = try! SimulatedWindowsPC(outDir: URL(fileURLWithPath: dir))
    print("PORT \(pc.port)")
    while true { sleep(60) }
}

func testIsolated() async {
    print("Sender only (simulated PC in a separate process)")
    let src = tmp.appendingPathComponent("iso-src"), dst = tmp.appendingPathComponent("iso-dst")
    for d in [src, dst] { try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
    let child = Process(); child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]); child.arguments = ["--simulate-pc", dst.path]
    let pipe = Pipe(); child.standardOutput = pipe
    try! child.run()
    defer { child.terminate() }
    var port: UInt16 = 0
    let line = String(decoding: pipe.fileHandleForReading.availableData, as: UTF8.self)
    if let r = line.range(of: "PORT ") { port = UInt16(line[r.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0 }
    guard port != 0 else { check(false, "simulator process started"); return }
    // The 5 GB run writes 10 GB of temp data, so it's opt-in: VEYLIT_DROP_BIG=1 scripts/test.sh
    let big = ProcessInfo.processInfo.environment["VEYLIT_DROP_BIG"] == "1"
    for (name, size) in [("isolated 1GB.mov", 1 << 30)] + (big ? [("isolated 5GB.bin", 5 << 30)] : []) {
        let file = makeFile(name, size: size, in: src)
        let base = footprintMB(); var peak = base
        let sampler = Task { while !Task.isCancelled { peak = max(peak, footprintMB()); try? await Task.sleep(nanoseconds: 20_000_000) } }
        let cpu0 = cpuSeconds(); let start = Date()
        var err: Error?
        do {
            let files = [try DropSendFile(url: file, name: name)]
            let link = try await TCPLink.connect(host: "127.0.0.1", port: port, timeout: 3, queue: DispatchQueue(label: "iso"))
            try await NearShareSender(link: link, identity: CDPIdentity(name: "Veylit Test Mac"), files: files) { _ in }.run(acceptTimeout: 5)
        } catch { err = error }
        let secs = Date().timeIntervalSince(start), cpu = cpuSeconds() - cpu0
        sampler.cancel()
        let ok = err == nil && sha(file) == sha(dst.appendingPathComponent(name))
        check(ok && peak - base < 64, String(format: "%@: byte-identical, %.0f MB/s, sender CPU %.0f%% of one core, sender memory +%.0f MB", name, Double(size) / 1_048_576 / secs, cpu / secs * 100, peak - base) + (err.map { " — \($0)" } ?? ""))
        try? FileManager.default.removeItem(at: file)
        try? FileManager.default.removeItem(at: dst.appendingPathComponent(name))
    }
}

// MARK: - Run

if let i = CommandLine.arguments.firstIndex(of: "--simulate-pc") { runSimulatorChild(CommandLine.arguments[i + 1]) }
let done = DispatchSemaphore(value: 0)
Task {
    // --only ahead (or wire, crypto, end, isolated, link, obex) runs one part by itself.
    let only = CommandLine.arguments.firstIndex(of: "--only").map { CommandLine.arguments[$0 + 1] }
    func on(_ part: String) -> Bool { only == nil || only == part }
    if on("wire") { testWire() }
    if on("crypto") { testCrypto() }
    if on("ahead") { await testSendingAhead() }
    if on("end") { await testEndToEnd() }
    if on("isolated") { await testIsolated() }
    if on("link") { await testLinkServer(); await testSwitchOff() }
    if on("obex") { testOBEX() }
    done.signal()
}
while done.wait(timeout: .now()) == .timedOut { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
try? FileManager.default.removeItem(at: tmp)
print(failures == 0 ? "\nAll Drop tests passed." : "\n\(failures) Drop test(s) FAILED.")
exit(failures == 0 ? 0 : 1)

// MARK: - Turning Drop off

@MainActor
func testSwitchOff() async {
    print("Turning Drop off")
    let file = tmp.appendingPathComponent("off.txt"); try? Data("x".utf8).write(to: file)
    let m = DropModel.shared
    func turn(_ on: Bool) { P.set(on, Module.drop.key); Module.drop.changed() }
    func settle(until done: () -> Bool) async { for _ in 0..<100 where !done() { try? await Task.sleep(for: .milliseconds(50)) } }
    turn(true)
    m.shareLink(urls: [file]); await settle { m.link != nil }
    check(m.link != nil, "a link is being served")
    turn(false)
    check(m.link == nil, "turning Drop off closes it")
    turn(true); m.shareLink(urls: [file]); turn(false); turn(true)
    try? await Task.sleep(for: .seconds(1))
    check(m.link == nil, "a link still being prepared never opens, even once Drop is back on")
    m.shareLink(urls: [file]); turn(false); turn(true)
    m.shareLink(urls: [file]); await settle { m.link != nil }
    try? await Task.sleep(for: .milliseconds(500))
    let served = m.link.flatMap { l in l.url.port.map { rawHTTP(UInt16($0), "GET \(l.url.path)/ HTTP/1.1\r\nHost: x\r\n\r\n") } }
    check(served?.hasPrefix("HTTP/1.1 200") == true, "and one shared right after is really served")
    m.stopLink(); P.set(nil, Module.drop.key)
}

// MARK: - Download link server

func rawHTTP(_ port: UInt16, _ request: String) -> String {
    let fd = socket(AF_INET, SOCK_STREAM, 0); defer { close(fd) }
    var a = sockaddr_in(); a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); a.sin_family = sa_family_t(AF_INET); a.sin_port = port.bigEndian
    inet_pton(AF_INET, "127.0.0.1", &a.sin_addr)
    var tv = timeval(tv_sec: 3, tv_usec: 0); setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    let ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 } }
    guard ok else { return "REFUSED" }
    _ = request.withCString { write(fd, $0, strlen($0)) }
    var out = [UInt8](); var buf = [UInt8](repeating: 0, count: 65536)
    while true { let n = read(fd, &buf, buf.count); if n <= 0 { break }; out += buf[0..<n] }
    return String(decoding: out, as: UTF8.self)
}

func testLinkServer() async {
    print("Download link")
    let dir = tmp.appendingPathComponent("link"); try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let a = makeFile("Présentation <final>.key", size: 2_000_000, in: dir), b = makeFile("big 1GB.bin", size: 1 << 30, in: dir)
    let files = [try! DropSendFile(url: a, name: "Présentation <final>.key"), try! DropSendFile(url: b, name: "big 1GB.bin")]
    let server = DropLinkServer()
    var downloads = Set<Int>()
    let lock = NSLock()
    server.onEvent = { if case .downloaded(let i) = $0 { lock.lock(); downloads.insert(i); lock.unlock() } }
    guard let url = try? await server.start(files: files, lifetime: 30, owner: "Eric's Mac", host: "127.0.0.1"), let port = url.port.map(UInt16.init) else { check(false, "link server starts"); return }
    let token = url.pathComponents[1]
    check(token.count == 22 && url.absoluteString.hasPrefix("http://127.0.0.1:"), "link has a 128-bit token (\(url.absoluteString.count) chars)")

    let index = rawHTTP(port, "GET /\(token)/ HTTP/1.1\r\nHost: x\r\n\r\n")
    check(index.hasPrefix("HTTP/1.1 200") && index.contains("Pr&#195;") == false && index.contains("Présentation &lt;final&gt;.key") && index.contains("Content-Security-Policy"), "index page lists files, HTML-escaped, with a CSP")
    check(rawHTTP(port, "GET /AAAAAAAAAAAAAAAAAAAAAA/ HTTP/1.1\r\n\r\n").hasPrefix("HTTP/1.1 404"), "wrong token → 404")
    check(rawHTTP(port, "GET /\(token)/../../../etc/passwd HTTP/1.1\r\n\r\n").hasPrefix("HTTP/1.1 404"), "path traversal → 404")
    check(rawHTTP(port, "GET /\(token)/7/x HTTP/1.1\r\n\r\n").hasPrefix("HTTP/1.1 404"), "unknown file index → 404")
    check(rawHTTP(port, "POST /\(token)/0/x HTTP/1.1\r\nContent-Length: 0\r\n\r\n").hasPrefix("HTTP/1.1 405"), "POST → 405")
    let ranged = rawHTTP(port, "GET /\(token)/0/x HTTP/1.1\r\nRange: bytes=10-19\r\n\r\n")
    check(ranged.hasPrefix("HTTP/1.1 206") && ranged.contains("Content-Range: bytes 10-19/2000000") && ranged.contains("Content-Length: 10"), "Range request → 206 with 10 bytes")
    check(rawHTTP(port, "GET /\(token)/0/x HTTP/1.1\r\nRange: bytes=9999999-\r\n\r\n").hasPrefix("HTTP/1.1 416"), "range past the end → 416")
    let head = rawHTTP(port, "HEAD /\(token)/0/x HTTP/1.1\r\n\r\n")
    check(head.contains("filename*=UTF-8''Pr%C3%A9sentation%20%3Cfinal%3E.key") && head.contains("Content-Length: 2000000"), "Content-Disposition keeps the exact UTF-8 name")

    for (i, f) in [a, b].enumerated() {
        let dst = dir.appendingPathComponent("dl-\(i)")
        let start = Date()
        let ok: Bool = await withCheckedContinuation { c in
            URLSession.shared.downloadTask(with: url.appendingPathComponent("\(i)/x")) { loc, resp, _ in
                guard let loc, (resp as? HTTPURLResponse)?.statusCode == 200 else { c.resume(returning: false); return }
                try? FileManager.default.moveItem(at: loc, to: dst); c.resume(returning: true)
            }.resume()
        }
        let secs = Date().timeIntervalSince(start)
        let size = (try? FileManager.default.attributesOfItem(atPath: f.path)[.size] as? Int) ?? 0
        check(ok && sha(f) == sha(dst), String(format: "browser-style download %d byte-identical (%.0f MB/s)", i, Double(size) / 1_048_576 / secs))
    }
    try? await Task.sleep(nanoseconds: 200_000_000)
    check(downloads == [0, 1], "completed downloads are reported")
    server.stop()
    // The port takes a moment to close. Until then a visitor must get nothing at all.
    let straightAway = rawHTTP(port, "GET /\(token)/ HTTP/1.1\r\n\r\n")
    check(straightAway == "REFUSED" || straightAway.isEmpty, "stopping the link serves nothing more")
    try? await Task.sleep(nanoseconds: 300_000_000)
    check(rawHTTP(port, "GET /\(token)/ HTTP/1.1\r\n\r\n") == "REFUSED", "stopping the link closes the server")

    // Expiry.
    let s2 = DropLinkServer()
    var ended = ""
    s2.onEvent = { if case .ended(let why) = $0 { ended = why } }
    if let u2 = try? await s2.start(files: [files[0]], lifetime: 1, owner: "Mac", host: "127.0.0.1") {
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        let r = rawHTTP(UInt16(u2.port!), "GET \(u2.path) HTTP/1.1\r\n\r\n")
        check(!ended.isEmpty && !r.hasPrefix("HTTP/1.1 200"), "link expires and the server stops on its own")
    }
}

// MARK: - OBEX Object Push

final class MockOBEXServer: @unchecked Sendable {
    let listener: NWListener
    let q = DispatchQueue(label: "obex.mock")
    var decline = false
    var name = ""; var declaredLength: UInt32 = 0; var body = [UInt8](); var finished = false; var maxSeen = 0
    var port: UInt16 { listener.port?.rawValue ?? 0 }
    init() throws {
        let p = NWParameters.tcp; p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: p)
        listener.newConnectionHandler = { [unowned self] c in c.start(queue: self.q); self.pump(c, []) }
        let s = DispatchSemaphore(value: 0); listener.stateUpdateHandler = { if case .ready = $0 { s.signal() } }
        listener.start(queue: q); _ = s.wait(timeout: .now() + 3)
    }
    func pump(_ c: NWConnection, _ buf: [UInt8]) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { d, _, done, _ in
            var b = buf + (d.map { [UInt8]($0) } ?? [])
            while b.count >= 3, b.count >= Int(b[1]) << 8 | Int(b[2]) {
                let n = Int(b[1]) << 8 | Int(b[2]); let pkt = Array(b[0..<n]); b.removeFirst(n)
                self.maxSeen = max(self.maxSeen, n)
                c.send(content: Data(self.handle(pkt)), completion: .idempotent)
            }
            if !done { self.pump(c, b) }
        }
    }
    func handle(_ p: [UInt8]) -> [UInt8] {
        switch p[0] {
        case 0x80: return [0xA0, 0, 7, 0x10, 0, 0x20, 0x00]          // max packet 8192
        case 0x81: return [0xA0, 0, 3]
        case 0x02, 0x82:
            if decline { return [0xC3, 0, 3] }
            var i = 3
            while i < p.count {
                let hi = p[i]
                if hi & 0xC0 == 0xC0 { if hi == 0xC3 { declaredLength = UInt32(p[i+1]) << 24 | UInt32(p[i+2]) << 16 | UInt32(p[i+3]) << 8 | UInt32(p[i+4]) }; i += 5; continue }
                let n = Int(p[i+1]) << 8 | Int(p[i+2]); let v = Array(p[(i+3)..<(i+n)])
                if hi == 0x01 { var u: [UInt16] = []; for k in stride(from: 0, to: v.count - 2, by: 2) { u.append(UInt16(v[k]) << 8 | UInt16(v[k+1])) }; name = String(decoding: u, as: UTF16.self) }
                if hi == 0x48 || hi == 0x49 { body += v }
                i += n
            }
            if p[0] == 0x82 { finished = true; return [0xA0, 0, 3] }
            return [0x90, 0, 3]
        default: return [0xD0, 0, 3]
        }
    }
}

func testOBEX() {
    print("Bluetooth Object Push (OBEX)")
    check(OBEXPushClient.connectPacket(maxPacket: 0xFFFE) == [0x80, 0x00, 0x07, 0x10, 0x00, 0xFF, 0xFE], "Connect packet")
    check(OBEXPushClient.nameHeader("é.txt") == [0x01, 0x00, 0x0F, 0x00, 0xE9, 0x00, 0x2E, 0x00, 0x74, 0x00, 0x78, 0x00, 0x74, 0x00, 0x00], "Name header is UTF-16BE, NUL-terminated")
    check(OBEXPushClient.lengthHeader(0x01020304) == [0xC3, 1, 2, 3, 4], "Length header")
    check(OBEXPushClient.describe(0xC3) == .declined, "Forbidden → Declined")

    let sem = DispatchSemaphore(value: 0)
    Task {
        let dir = tmp.appendingPathComponent("obex"); try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = makeFile("Bluetooth – файл.txt", size: 100_000, in: dir)
        let mock = try! MockOBEXServer()
        do {
            let link = try await TCPLink.connect(host: "127.0.0.1", port: mock.port, timeout: 3, queue: DispatchQueue(label: "o"))
            let client = OBEXPushClient(link: link)
            try await client.connect()
            var last: UInt64 = 0
            try await client.put(try DropSendFile(url: f, name: "Bluetooth – файл.txt")) { last = $0 }
            await client.disconnect()
            let data = try Data(contentsOf: f)
            check(mock.finished && mock.name == "Bluetooth – файл.txt" && mock.declaredLength == 100_000 && Data(mock.body) == data && last == 100_000, "file pushed byte-identical with name and length")
            check(mock.maxSeen <= 8192, "packets respect the receiver's maximum size (\(mock.maxSeen) ≤ 8192)")
        } catch { check(false, "OBEX push: \(error)") }
        let m2 = try! MockOBEXServer(); m2.decline = true
        do {
            let link = try await TCPLink.connect(host: "127.0.0.1", port: m2.port, timeout: 3, queue: DispatchQueue(label: "o2"))
            let client = OBEXPushClient(link: link)
            try await client.connect()
            try await client.put(try DropSendFile(url: f, name: "x.txt")) { _ in }
            check(false, "declined push throws")
        } catch { check((error as? DropError) == .declined, "declined push reports Declined") }
        sem.signal()
    }
    sem.wait()
}
