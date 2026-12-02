// Veylit Drop — talking to Windows' built-in Nearby sharing.
//
//   discovery   UDP broadcast "presence request" on port 5050 (Wi-Fi/Ethernet)
//               or Microsoft's Bluetooth LE beacon (see DropBluetooth.swift)
//   connection  TCP 5040, or Bluetooth RFCOMM upgraded to TCP when possible
//   session     ECDH → encrypted CDP session → "NearSharePlatform" app channel
//   transfer    Windows shows its own Accept/Decline toast, then *pulls* each
//               file in blobs (FetchDataRequest); Veylit answers straight
//               from disk, so nothing is ever loaded whole into memory.

import Foundation
import Network
import Darwin
import CommonCrypto

// MARK: - Links (a byte pipe to the other device)

protocol DropLink: AnyObject {
    var isBluetooth: Bool { get }
    var remoteHost: String { get }
    func start(queue: DispatchQueue, onData: @escaping ([UInt8]) -> Void, onClose: @escaping (Error?) -> Void)
    func send(_ bytes: [UInt8], completion: @escaping (Error?) -> Void)
    func close()
}

final class TCPLink: DropLink, @unchecked Sendable {
    let connection: NWConnection
    let remoteHost: String
    var isBluetooth: Bool { false }
    private var closed = false

    private init(host: String, port: UInt16) {
        remoteHost = host
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 5
        let params = NWParameters(tls: nil, tcp: tcp)
        params.serviceClass = .responsiveData
        connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: params)
    }

    /// Opens a TCP connection, failing after `timeout` seconds.
    static func connect(host: String, port: UInt16, timeout: TimeInterval, queue: DispatchQueue) async throws -> TCPLink {
        let link = TCPLink(host: host, port: port)
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let once = OnceFlag()
            @Sendable func finish(_ r: Result<Void, Error>) {
                guard once.claim() else { return }
                link.connection.stateUpdateHandler = nil
                cont.resume(with: r)
            }
            link.connection.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(.success(()))
                case .failed(let e): finish(.failure(DropError.unreachable("Couldn't reach \(host) (\(e.localizedDescription)).")))
                case .waiting(let e):
                    if case .posix(let code) = e, code == .ECONNREFUSED { link.connection.cancel(); finish(.failure(DropError.unreachable("\(host) refused the connection. Is Nearby sharing turned on?"))) }
                case .cancelled: finish(.failure(DropError.cancelled))
                default: break
                }
            }
            link.connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) {
                if !once.claimed { link.connection.cancel(); finish(.failure(DropError.timedOut("\(host) didn't answer in time."))) }
            }
        }
        return link
    }

    func start(queue: DispatchQueue, onData: @escaping ([UInt8]) -> Void, onClose: @escaping (Error?) -> Void) {
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed(let e): self?.closed = true; onClose(e)
            case .cancelled: self?.closed = true; onClose(nil)
            default: break
            }
        }
        func pump() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 18) { [weak self] data, _, complete, error in
                if let data, !data.isEmpty { onData([UInt8](data)) }
                if let error { onClose(error); return }
                if complete { onClose(nil); return }
                if self?.closed == false { pump() }
            }
        }
        pump()
    }

    func send(_ bytes: [UInt8], completion: @escaping (Error?) -> Void) {
        connection.send(content: Data(bytes), completion: .contentProcessed { completion($0) })
    }

    /// Flushes anything still queued, sends FIN, then tears down.
    func close() {
        guard !closed else { return }
        closed = true
        let c = connection
        guard c.state == .ready else { c.cancel(); return }
        c.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in c.cancel() })
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { c.cancel() }
    }
}

/// A thread-safe "only once" latch.
final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    var claimed: Bool { lock.lock(); defer { lock.unlock() }; return done }
    func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
}

/// Splits a byte stream into CDP messages (the length is in the header).
struct FrameAssembler {
    private var buffer: [UInt8] = []
    private var start = 0
    mutating func push(_ bytes: [UInt8]) -> [[UInt8]] {
        buffer += bytes
        var frames: [[UInt8]] = []
        while buffer.count - start >= 4 {
            let len = Int(buffer[start + 2]) << 8 | Int(buffer[start + 3])
            guard len >= CDPHeader.fixedSize + 2 else { frames.append([]); buffer.removeAll(); start = 0; break } // corrupt stream
            guard buffer.count - start >= len else { break }
            frames.append(Array(buffer[start..<start + len]))
            start += len
        }
        if start > 0 && start == buffer.count { buffer.removeAll(keepingCapacity: true); start = 0 }
        else if start > 1 << 20 { buffer.removeFirst(start); start = 0 }
        return frames
    }
}

// MARK: - CDP client session

/// One encrypted CDP session with a Windows PC, from connect to close.
/// Everything runs on a private serial queue.
final class CDPClientSession: @unchecked Sendable {
    let q = DispatchQueue(label: "app.veylit.drop.session", qos: .userInitiated, autoreleaseFrequency: .workItem)
    let identity: CDPIdentity
    private(set) var link: DropLink
    private var assemblers: [ObjectIdentifier: FrameAssembler] = [:]

    private let localID = UInt32.random(in: 1...0x7fff_ffff)
    private var remoteID: UInt32 = 0
    private var sessionID: UInt64 { UInt64(remoteID) << 32 | UInt64(localID) }
    private var sequence: UInt32 = 0
    private var requestCounter: UInt64 = 0

    private let exchange = CDPKeyExchange()
    private var cryptor: CDPCryptor?
    private var hostNonce: UInt64 = 0
    private(set) var hostCertificate: [UInt8]?
    private var hostCapabilities: UInt64 = 0
    private(set) var remoteName: String?
    private(set) var upgradedToTCP = false

    private var connectWaiter: CheckedContinuation<Void, Error>?
    private var channelWaiters: [UInt64: CheckedContinuation<UInt64, Error>] = [:]
    private var channelHandlers: [UInt64: ([UInt8]) -> Void] = [:]
    private var pendingFragments: [UInt32: (count: Int, parts: [Int: [UInt8]])] = [:]
    private var upgrade: UpgradeAttempt?
    private(set) var closed = false
    var onClose: ((Error?) -> Void)?
    var onTransportChange: (() -> Void)?

    init(link: DropLink, identity: CDPIdentity) {
        self.link = link
        self.identity = identity
    }

    // MARK: connect

    /// Runs the CDP connect + authentication handshake.
    func connect(timeout: TimeInterval = 8) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            q.async {
                self.connectWaiter = cont
                self.attach(self.link)
                var h = CDPHeader(type: .connect)
                h.extra = [CDPHeader.bigEndianExtra(0x81, 0x7000_0003, bytes: 4),   // channel host settings
                           CDPHeader.bigEndianExtra(0x82, 0x1f, bytes: 8),          // peer capabilities: all
                           CDPHeader.bigEndianExtra(0x83, 7, bytes: 8)]             // transport upgrade supported
                var p = WireWriter()
                p.i16(1); p.u8(CDPConnectType.connectRequest.rawValue)    // proximal mode
                p.u8(0); p.u16(UInt16(CDP.hmacSize)); p.u64(self.exchange.nonce); p.u32(UInt32(CDP.fragmentSize))
                p.lengthPrefixed(self.exchange.x); p.lengthPrefixed(self.exchange.y)
                self.sendRaw(h, p.bytes)
                self.q.asyncAfter(deadline: .now() + timeout) {
                    self.failConnect(DropError.timedOut("The PC didn't respond. Check that Nearby sharing is on and set to Everyone nearby."))
                }
            }
        }
    }

    private func attach(_ link: DropLink) {
        assemblers[ObjectIdentifier(link)] = FrameAssembler()
        link.start(queue: q, onData: { [weak self, weak link] bytes in
            guard let self, let link else { return }
            self.receive(bytes, on: link)
        }, onClose: { [weak self, weak link] error in
            guard let self, let link else { return }
            if link === self.link { self.shutdown(error ?? DropError.io("The connection closed.")) }
        })
    }

    private func failConnect(_ e: Error) {
        guard let w = connectWaiter else { return }
        connectWaiter = nil
        w.resume(throwing: e)
        shutdown(e)
    }

    // MARK: send

    /// Sends one message; encrypted once keys exist. Session messages bigger
    /// than a fragment are split, each fragment sealed separately.
    private func sendRaw(_ header: CDPHeader, _ payload: [UInt8], via target: DropLink? = nil, completion: ((Error?) -> Void)? = nil) {
        let out = target ?? link
        var h = header
        h.sessionID = sessionID
        guard let cryptor else {
            out.send(h.encoded(totalLength: h.size + payload.count) + payload) { completion?($0) }
            return
        }
        let size = CDP.fragmentSize
        if payload.count <= size {
            out.send(cryptor.seal(h, payload: payload)) { completion?($0) }
            return
        }
        let count = (payload.count + size - 1) / size
        h.fragmentCount = UInt16(count)
        var wire: [UInt8] = []
        wire.reserveCapacity(payload.count + count * (h.size + 64))
        payload.withUnsafeBufferPointer { buf in
            for i in 0..<count {
                h.fragmentIndex = UInt16(i)
                let lo = i * size, hi = min(payload.count, lo + size)
                wire += cryptor.seal(h, payload: Array(buf[lo..<hi]))
            }
        }
        out.send(wire) { completion?($0) }
    }

    private func nextSequence() -> UInt32 { sequence &+= 1; return sequence }

    /// Replies reuse the header of the message being answered, as Windows does.
    private func reply(to received: CDPHeader, _ type: CDPConnectType, _ body: [UInt8], via target: DropLink? = nil) {
        var h = received
        h.flags = 0
        h.fragmentIndex = 0; h.fragmentCount = 1
        var p = WireWriter(capacity: body.count + 3)
        p.i16(1); p.u8(type.rawValue); p.raw(body)
        sendRaw(h, p.bytes, via: target)
    }

    private func sendConnect(_ type: CDPConnectType, _ body: [UInt8], via target: DropLink? = nil) {
        var p = WireWriter(capacity: body.count + 3)
        p.i16(1); p.u8(type.rawValue); p.raw(body)
        sendRaw(CDPHeader(type: .connect), p.bytes, via: target)
    }

    private func authPayload() -> [UInt8] {
        var w = WireWriter()
        w.lengthPrefixed(identity.certificate)
        w.lengthPrefixed(identity.thumbprint(hostNonce: hostNonce, clientNonce: exchange.nonce))
        return w.bytes
    }

    // MARK: receive

    private func receive(_ bytes: [UInt8], on source: DropLink) {
        guard !closed else { return }
        let key = ObjectIdentifier(source)
        var asm = assemblers[key] ?? FrameAssembler()
        let frames = asm.push(bytes)
        assemblers[key] = asm
        for frame in frames {
            do {
                guard !frame.isEmpty else { throw DropError.malformed("framing") }
                try handle(frame, from: source)
            } catch {
                if connectWaiter != nil { failConnect(error) } else { shutdown(error) }
                return
            }
            if closed { return }
        }
    }

    private func handle(_ frame: [UInt8], from source: DropLink) throws {
        let (header, headerSize) = try CDPHeader.parse(frame)
        guard Int(header.length) == frame.count else { throw DropError.malformed("length") }
        if header.sessionID & CDP.hostFlag != 0 {
            let local = UInt32(header.sessionID & 0x7fff_ffff)
            guard local == localID || local == 0 else { throw DropError.security("unexpected session") }
            let remote = UInt32(header.sessionID >> 32)
            if remoteID == 0 { remoteID = remote } else if remote != remoteID { throw DropError.security("session changed") }
        }
        let body: [UInt8]
        if header.flags & CDP.flagEncrypted != 0 {
            guard let cryptor else { throw DropError.security("encrypted message before keys") }
            body = try cryptor.open(header, headerBytes: Array(frame[0..<headerSize]), body: frame[headerSize...])
        } else {
            // After the key exchange, only encrypted messages are accepted.
            guard cryptor == nil || header.type == .connect && upgrade != nil else { throw DropError.security("unencrypted message") }
            body = Array(frame[headerSize...])
        }
        switch header.type {
        case .connect: try handleConnect(header, body, from: source)
        case .control: try handleControl(header, body)
        case .session: try handleSession(header, body)
        case .disconnect: shutdown(DropError.io("The PC closed the connection."))
        default: break // acks, reliability responses
        }
    }

    private func handleConnect(_ header: CDPHeader, _ body: [UInt8], from source: DropLink) throws {
        var r = WireReader(body)
        _ = try r.i16()
        guard let type = CDPConnectType(rawValue: try r.u8()) else { return }
        switch type {
        case .connectResponse:
            guard cryptor == nil else { throw DropError.security("repeated key exchange") }
            if let caps = header.extra(0x82), caps.count == 8 { hostCapabilities = caps.reduce(0) { $0 << 8 | UInt64($1) } }
            let result = try r.u8()
            guard result == 0 || result == 1 else {
                throw DropError.refused(result == 3 ? "The PC isn't accepting shares from this Mac. Set Nearby sharing to Everyone nearby." : "The PC refused the connection.")
            }
            _ = try r.u16()                      // hmac size
            hostNonce = try r.u64()
            _ = try r.u32()                      // fragment size
            let x = try r.lengthPrefixed(), y = try r.lengthPrefixed()
            cryptor = try CDPCryptor(secret: exchange.secret(remoteX: x, remoteY: y))
            reply(to: header, .deviceAuthRequest, authPayload())
        case .deviceAuthResponse, .userDeviceAuthResponse:
            let cert = try r.lengthPrefixed(), sig = try r.lengthPrefixed()
            guard CDPIdentity.verify(certificate: cert, signature: sig, hostNonce: hostNonce, clientNonce: exchange.nonce) else {
                throw DropError.security("the PC's signature didn't verify")
            }
            hostCertificate = cert
            if type == .deviceAuthResponse {
                reply(to: header, .userDeviceAuthRequest, authPayload())
            } else if link.isBluetooth && hostCapabilities & 0x2 != 0 && upgrade == nil {
                beginUpgrade(after: header)
            } else {
                reply(to: header, .authDoneRequest, [])
            }
        case .authDoneResponse:
            let result = try r.u8()
            guard result <= 1 else { throw DropError.refused("The PC didn't accept this Mac (code \(result)).") }
            sendDeviceInfo()
            if let w = connectWaiter { connectWaiter = nil; w.resume() }
        case .deviceInfoMessage:
            let json = try r.string()
            if let obj = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any], let name = obj["name"] as? String {
                remoteName = name
            }
            reply(to: header, .deviceInfoResponseMessage, [])
        case .upgradeResponse, .upgradeFinalizationResponse, .transportConfirmation, .upgradeFailure:
            try handleUpgrade(type, header, &r, from: source)
        case .connectFailure:
            throw DropError.refused("The PC ended the connection.")
        default: break
        }
    }

    private func sendDeviceInfo() {
        let name = identity.name
        let hint = DropDeviceInfo.deduplicationHint(name: name)
        var endpoints: [[String: Any]] = []
        if let ip = DropNetwork.primaryIPv4() { endpoints.append(["endpointType": 2, "host": ip, "service": "\(CDP.tcpPort)"]) }
        let info: [String: Any] = ["DeduplicationHint": hint, "connectionModes": 1, "deviceId": hint,
                                   "endpoints": endpoints, "name": name, "type": DropDeviceInfo.cdpDeviceType]
        let json = (try? JSONSerialization.data(withJSONObject: info)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        var w = WireWriter(); w.string(json)
        sendConnect(.deviceInfoMessage, w.bytes)
    }

    // MARK: Bluetooth → Wi-Fi upgrade

    private struct UpgradeAttempt {
        let id: [UInt8]
        let header: CDPHeader
        var newLink: DropLink?
    }

    /// Over Bluetooth, ask Windows for its TCP endpoints so the transfer can
    /// move to Wi-Fi/Ethernet. If that fails the session stays on Bluetooth.
    private func beginUpgrade(after header: CDPHeader) {
        var id = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, 16, &id)
        upgrade = UpgradeAttempt(id: id, header: header)
        var w = WireWriter()
        w.raw(id); w.u16(1); w.u16(2); w.u32(0)          // one endpoint kind: TCP
        sendConnect(.upgradeRequest, w.bytes)
        q.asyncAfter(deadline: .now() + 6) { [weak self] in self?.finishUpgrade(success: false) }
    }

    private func handleUpgrade(_ type: CDPConnectType, _ header: CDPHeader, _ r: inout WireReader, from source: DropLink) throws {
        guard upgrade != nil else { return }
        switch type {
        case .upgradeResponse:
            let n = Int(try r.u16())
            var hosts: [(String, UInt16)] = []
            for _ in 0..<n {
                let host = try r.string(), service = try r.string(), kind = try r.u16()
                if kind == 2, let port = UInt16(service), !host.isEmpty { hosts.append((host, port)) }
            }
            guard !hosts.isEmpty else { finishUpgrade(success: false); return }
            Task { [weak self] in
                guard let self else { return }
                let link = await Self.firstReachable(hosts, queue: self.q)
                self.q.async {
                    guard self.upgrade != nil, let link else { self.finishUpgrade(success: false); return }
                    self.upgrade?.newLink = link
                    self.attach(link)
                    var w = WireWriter(); w.u16(1); w.u16(2); w.u32(0)
                    self.sendConnect(.upgradeFinalization, w.bytes)
                }
            }
        case .upgradeFinalizationResponse:
            guard let attempt = upgrade, let newLink = attempt.newLink else { return }
            sendConnect(.transportRequest, attempt.id, via: newLink)
        case .transportConfirmation:
            guard let attempt = upgrade, let newLink = attempt.newLink, source === newLink else { return }
            guard try r.take(16) == attempt.id else { return }
            let old = link
            link = newLink
            upgradedToTCP = true
            assemblers[ObjectIdentifier(old)] = nil
            old.close()
            onTransportChange?()
            finishUpgrade(success: true)
        case .upgradeFailure:
            finishUpgrade(success: false)
        default: break
        }
    }

    private func finishUpgrade(success: Bool) {
        guard let attempt = upgrade else { return }
        upgrade = nil
        if !success, let l = attempt.newLink { assemblers[ObjectIdentifier(l)] = nil; l.close() }
        reply(to: attempt.header, .authDoneRequest, [])
    }

    private static func firstReachable(_ hosts: [(String, UInt16)], queue: DispatchQueue) async -> DropLink? {
        await withTaskGroup(of: DropLink?.self) { group in
            for (h, p) in hosts.prefix(6) {
                group.addTask { try? await TCPLink.connect(host: h, port: p, timeout: 2.5, queue: queue) }
            }
            var winner: DropLink?
            for await link in group {
                if winner == nil, let link { winner = link } else { link?.close() }
            }
            return winner
        }
    }

    // MARK: channels

    /// Opens an app channel ("StartChannelRequest") and returns its id.
    func startChannel(appID: String, name: String, handler: @escaping ([UInt8]) -> Void) async throws -> UInt64 {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<UInt64, Error>) in
            q.async {
                guard !self.closed else { cont.resume(throwing: DropError.io("The connection closed.")); return }
                self.requestCounter &+= 1
                let rid = self.requestCounter
                self.channelWaiters[rid] = cont
                var h = CDPHeader(type: .control)
                h.sequence = self.nextSequence()
                h.requestID = rid
                var p = WireWriter()
                p.u8(0)                                // StartChannelRequest
                p.string(appID); p.string(name); p.i16(0); p.string("")
                self.pendingHandlers[rid] = handler
                self.sendRaw(h, p.bytes)
                self.q.asyncAfter(deadline: .now() + 10) {
                    self.pendingHandlers[rid] = nil
                    if let w = self.channelWaiters.removeValue(forKey: rid) { w.resume(throwing: DropError.timedOut("The PC didn't open the sharing channel.")) }
                }
            }
        }
    }
    private var pendingHandlers: [UInt64: ([UInt8]) -> Void] = [:]

    private func handleControl(_ header: CDPHeader, _ body: [UInt8]) throws {
        var r = WireReader(body)
        guard try r.u8() == 1 else { return }       // StartChannelResponse
        let result = try r.u8()
        let channel = try r.u64()
        guard let rid = header.replyTo, let waiter = channelWaiters.removeValue(forKey: rid) else { return }
        let handler = pendingHandlers.removeValue(forKey: rid)
        guard result == 0 else {
            waiter.resume(throwing: DropError.refused(result == 1 ? "The PC refused the share." : "The PC couldn't start Nearby sharing (code \(result)).")); return
        }
        channelHandlers[channel] = handler
        waiter.resume(returning: channel)
    }

    private func handleSession(_ header: CDPHeader, _ body: [UInt8]) throws {
        var message = body
        if header.fragmentCount > 1 {
            var entry = pendingFragments[header.sequence] ?? (Int(header.fragmentCount), [:])
            guard Int(header.fragmentIndex) < entry.count, entry.parts.count < 4096 else { throw DropError.malformed("fragment") }
            entry.parts[Int(header.fragmentIndex)] = body
            guard entry.parts.count == entry.count else { pendingFragments[header.sequence] = entry; return }
            pendingFragments[header.sequence] = nil
            message = (0..<entry.count).flatMap { entry.parts[$0] ?? [] }
        }
        channelHandlers[header.channelID]?(message)
    }

    /// Sends an app message: [fragment count, index, message id] + Bond body.
    func sendApp(channel: UInt64, messageID: UInt32, body: [UInt8], completion: ((Error?) -> Void)? = nil) {
        q.async { self.sendAppNow(channel: channel, messageID: messageID, body: body, completion: completion) }
    }

    /// Same as sendApp, but must already be on the session queue.
    func sendAppNow(channel: UInt64, messageID: UInt32, body: [UInt8], completion: ((Error?) -> Void)? = nil) {
        guard !closed else { completion?(DropError.io("The connection closed.")); return }
        var h = CDPHeader(type: .session)
        h.channelID = channel
        h.sequence = nextSequence()
        h.extra = [(2, CorrelationVector.make())]
        var p = WireWriter(capacity: body.count + 12)
        p.u32(1); p.u32(0); p.u32(messageID); p.raw(body)
        sendRaw(h, p.bytes, completion: completion)
    }

    func close() { q.async { self.shutdown(nil) } }

    private func shutdown(_ error: Error?) {
        guard !closed else { return }
        closed = true
        if let w = connectWaiter { connectWaiter = nil; w.resume(throwing: error ?? DropError.cancelled) }
        for (_, w) in channelWaiters { w.resume(throwing: error ?? DropError.cancelled) }
        channelWaiters.removeAll()
        upgrade?.newLink?.close()
        link.close()
        onClose?(error)
        onClose = nil
        channelHandlers.removeAll()
    }
}

// MARK: - Device info

enum DropDeviceInfo {
    /// MS-CDP has no Mac device type. Veylit identifies as an Apple tablet
    /// (iPad, 7), the closest type Windows already accepts for Nearby sharing.
    static let cdpDeviceType = 7

    /// base64(SHA-512(name ‖ manufacturer ‖ model ‖ platform)), sent as the
    /// bytes of that base64 text (which JSON then base64-encodes again).
    static func deduplicationHint(name: String) -> String {
        let inner = Data("\(name)AppleMac3".utf8).sha512.base64EncodedString()
        return Data(inner.utf8).base64EncodedString()
    }

    static func describe(type: Int) -> (label: String, symbol: String, windows: Bool) {
        switch type {
        case 15: return ("Windows laptop", "laptopcomputer", true)
        case 9, 3: return ("Windows PC", "desktopcomputer", true)
        case 16: return ("Windows tablet", "ipad.landscape", true)
        case 14: return ("Surface Hub", "tv", true)
        case 13: return ("Windows IoT", "cpu", true)
        case 1, 2: return ("Xbox", "gamecontroller", true)
        case 8: return ("Android", "candybarphone", false)
        case 12: return ("Linux", "desktopcomputer", false)
        case 6: return ("iPhone", "iphone", false)
        case 7: return ("iPad", "ipad", false)
        default: return ("Computer", "desktopcomputer", false)
        }
    }
}

extension Data {
    var sha512: Data {
        var out = [UInt8](repeating: 0, count: 64)
        withUnsafeBytes { _ = CC_SHA512($0.baseAddress, CC_LONG(count), &out) }
        return Data(out)
    }
}

// MARK: - Local network helpers

enum DropNetwork {
    struct Interface { let name: String; let address: String; let broadcast: String? }

    static func interfaces() -> [Interface] {
        var result: [Interface] = []
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return [] }
        defer { freeifaddrs(ifap) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let ifa = cursor?.pointee {
            defer { cursor = ifa.ifa_next }
            let flags = Int32(ifa.ifa_flags)
            guard let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                  flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { continue }
            let name = String(cString: ifa.ifa_name)
            guard !name.hasPrefix("utun"), !name.hasPrefix("awdl"), !name.hasPrefix("llw"), !name.hasPrefix("bridge") else { continue }
            let ip = string(addr)
            var bcast: String?
            if flags & IFF_BROADCAST != 0, let b = ifa.ifa_dstaddr { bcast = string(b) }
            if let ip { result.append(Interface(name: name, address: ip, broadcast: bcast)) }
        }
        return result.sorted { rank($0.name) < rank($1.name) }
    }

    private static func rank(_ name: String) -> Int { name == "en0" ? 0 : name.hasPrefix("en") ? 1 : 2 }

    private static func string(_ sa: UnsafeMutablePointer<sockaddr>) -> String? {
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
        return String(cString: host)
    }

    static func primaryIPv4() -> String? { interfaces().first?.address }
}

// MARK: - LAN discovery (UDP 5050)

/// Finds PCs with Nearby sharing on the same network by broadcasting CDP
/// presence requests. Windows answers with its name and device type.
final class CDPLANDiscovery: @unchecked Sendable {
    struct Found { let name: String; let type: Int; let address: String }

    private let q = DispatchQueue(label: "app.veylit.drop.discovery")
    private var fd: Int32 = -1
    private var source: DispatchSourceRead?
    private var timer: DispatchSourceTimer?
    private var startedAt = Date()
    var onFound: ((Found) -> Void)?
    private(set) var error: String?

    func start() {
        q.async { [self] in
            guard fd < 0 else { return }
            fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            guard fd >= 0 else { error = "Couldn't open a network socket."; return }
            var on: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &on, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &on, socklen_t(MemoryLayout<Int32>.size))
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
            // Windows answers to port 5050; fall back to any port if it's taken.
            if !bind(port: CDP.udpPort) { _ = bind(port: 0) }
            let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: q)
            src.setEventHandler { [weak self] in self?.read() }
            src.resume()
            source = src
            startedAt = Date()
            let t = DispatchSource.makeTimerSource(queue: q)
            t.schedule(deadline: .now(), repeating: .milliseconds(500))
            t.setEventHandler { [weak self] in self?.tick() }
            t.resume()
            timer = t
        }
    }

    func stop() {
        q.async { [self] in
            timer?.cancel(); timer = nil
            source?.cancel(); source = nil
            if fd >= 0 { close(fd); fd = -1 }
        }
    }

    private func bind(port: UInt16) -> Bool {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: INADDR_ANY)
        return withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 } }
    }

    static let presenceRequest: [UInt8] = {
        var h = CDPHeader(type: .discovery)
        h.sessionID = 0
        return h.encoded(totalLength: h.size + 1) + [0]
    }()

    private func tick() {
        // Every 0.5 s for the first 5 s, then every 2 s.
        if Date().timeIntervalSince(startedAt) > 5, Int(Date().timeIntervalSince1970 * 2) % 4 != 0 { return }
        var targets = Set(DropNetwork.interfaces().compactMap(\.broadcast))
        targets.insert("255.255.255.255")
        for t in targets { send(to: t) }
    }

    private func send(to host: String) {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = CDP.udpPort.bigEndian
        guard inet_pton(AF_INET, host, &addr.sin_addr) == 1 else { return }
        let packet = CDPLANDiscovery.presenceRequest
        _ = packet.withUnsafeBytes { buf in
            withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                sendto(fd, buf.baseAddress, buf.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            } }
        }
    }

    private func read() {
        var buf = [UInt8](repeating: 0, count: 2048)
        while true {
            var from = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &from) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &buf, buf.count, 0, $0, &len) }
            }
            guard n > 0 else { return }
            var ipBuf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            inet_ntop(AF_INET, &from.sin_addr, &ipBuf, socklen_t(ipBuf.count))
            let ip = String(cString: ipBuf)
            if let found = CDPLANDiscovery.parsePresence(Array(buf[0..<n]), from: ip) { onFound?(found) }
        }
    }

    static func parsePresence(_ packet: [UInt8], from ip: String) -> Found? {
        guard let (h, size) = try? CDPHeader.parse(packet), h.type == .discovery else { return nil }
        var r = WireReader(packet, at: size)
        guard (try? r.u8()) == 1 else { return nil }            // presence response
        guard let _ = try? r.i16(), let type = try? r.i16(), let name = try? r.string() else { return nil }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        guard !clean.isEmpty else { return nil }
        return Found(name: String(clean.prefix(64)), type: Int(type), address: ip)
    }
}

// MARK: - NearShare sender

/// A file queued for sending, opened for positional reads.
final class DropSendFile: @unchecked Sendable {
    let url: URL
    let name: String
    let size: UInt64
    private let fd: Int32

    init(url: URL, name: String) throws {
        self.url = url
        self.name = name
        fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { throw DropError.io("Couldn't open \(url.lastPathComponent).") }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG else { Darwin.close(fd); throw DropError.io("\(url.lastPathComponent) isn't a regular file.") }
        size = UInt64(st.st_size)
        _ = fcntl(fd, F_RDAHEAD, 1)
    }
    deinit { Darwin.close(fd) }

    /// Reads exactly `count` bytes at `offset` into `into`.
    func read(at offset: UInt64, count: Int, into buffer: UnsafeMutableRawBufferPointer) throws {
        var done = 0
        while done < count {
            let n = pread(fd, buffer.baseAddress! + done, count - done, off_t(offset) + off_t(done))
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { throw DropError.io("\(name) changed or became unreadable while sending.") }
            done += n
        }
    }
}

/// Sends files to one PC through Windows' Nearby sharing receiver.
final class NearShareSender: @unchecked Sendable {
    enum Event { case connecting, waitingForAcceptance, accepted, progress(UInt64), transportChanged(Bool), finished }

    private let session: CDPClientSession
    private let files: [DropSendFile]
    private var channel: UInt64 = 0
    private var sent: UInt64 = 0
    private var started = false
    private var finished = false
    private var finish: CheckedContinuation<Void, Error>?
    private var handshake: CheckedContinuation<Void, Error>?
    private let onEvent: (Event) -> Void
    private let maxBlob = 16 << 20

    init(link: DropLink, identity: CDPIdentity, files: [DropSendFile], onEvent: @escaping (Event) -> Void) {
        session = CDPClientSession(link: link, identity: identity)
        self.files = files
        self.onEvent = onEvent
        session.onTransportChange = { [weak self] in self?.onEvent(.transportChanged(true)) }
    }

    var peerCertificate: [UInt8]? { session.hostCertificate }
    var peerName: String? { session.remoteName }
    var movedToWiFi: Bool { session.upgradedToTCP }

    func run(acceptTimeout: TimeInterval = 120) async throws {
        defer { session.close() }
        try await withTaskCancellationHandler {
            try await runSteps(acceptTimeout: acceptTimeout)
        } onCancel: {
            self.cancel()
        }
    }

    private func runSteps(acceptTimeout: TimeInterval) async throws {
        try Task.checkCancellation()
        onEvent(.connecting)
        try await session.connect()
        session.onClose = { [weak self] err in self?.fail(err ?? DropError.io("The connection closed.")) }

        // 1. Version handshake on the NearSharePlatform app.
        let operation = UUID()
        let hs = try await session.startChannel(appID: CDP.handshakeAppID, name: CDP.nearShareAppName) { [weak self] bytes in
            self?.onHandshake(bytes)
        }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            session.q.async {
                self.handshake = c
                let set = ValueSet([("ControlMessage", .uint32(6)), ("MaxPlatformVersion", .uint32(1)),
                                    ("MinPlatformVersion", .uint32(1)), ("OperationId", .guid(operation))])
                self.session.sendAppNow(channel: hs, messageID: 0, body: set.encoded())
                self.session.q.asyncAfter(deadline: .now() + 10) {
                    if let h = self.handshake { self.handshake = nil; h.resume(throwing: DropError.timedOut("The PC didn't answer the sharing handshake.")) }
                }
            }
        }

        // 2. Open the transfer channel and offer the files.
        channel = try await session.startChannel(appID: operation.uuidString.uppercased(), name: CDP.nearShareAppName) { [weak self] bytes in
            self?.onTransfer(bytes)
        }
        onEvent(.waitingForAcceptance)
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                session.q.async {
                    guard !self.finished else { c.resume(throwing: DropError.cancelled); return }
                    self.finish = c
                    let total = self.files.reduce(UInt64(0)) { $0 + $1.size }
                    let set = ValueSet([("ControlMessage", .uint32(1)), ("DataKind", .uint32(2)), ("BytesToSend", .uint64(total)),
                                        ("FileCount", .uint32(UInt32(self.files.count))),
                                        ("ContentIds", .uint32Array((0..<UInt32(self.files.count)).map { $0 })),
                                        ("ContentSizes", .uint64Array(self.files.map(\.size))),
                                        ("FileNames", .stringArray(self.files.map(\.name)))])
                    self.session.sendAppNow(channel: self.channel, messageID: 10, body: set.encoded())
                    self.session.q.asyncAfter(deadline: .now() + acceptTimeout) {
                        if !self.started { self.fail(DropError.timedOut("Nobody accepted on the PC.")) }
                    }
                }
        }
    }

    /// Stops the transfer and tells Windows.
    func cancel() {
        session.q.async {
            guard !self.finished else { return }
            if self.channel != 0 {
                self.session.sendAppNow(channel: self.channel, messageID: 11, body: ValueSet([("ControlMessage", .uint32(5))]).encoded())
            }
            self.fail(DropError.cancelled)
        }
    }

    private func fail(_ e: Error) {
        session.q.async {
            guard !self.finished else { return }
            self.finished = true
            if let h = self.handshake { self.handshake = nil; h.resume(throwing: e) }
            if let f = self.finish { self.finish = nil; f.resume(throwing: e) }
            self.session.close()
        }
    }

    private func onHandshake(_ bytes: [UInt8]) {
        guard bytes.count >= 12, let set = try? ValueSet.decode(bytes, at: 12), let h = handshake else { return }
        handshake = nil
        if set.uint("VersionHandShakeResult") == 1 { h.resume() }
        else { h.resume(throwing: DropError.refused("This PC's version of Nearby sharing isn't supported.")) }
    }

    private func onTransfer(_ bytes: [UInt8]) {
        guard !finished else { return }
        do {
            guard bytes.count >= 12 else { throw DropError.truncated }
            var r = WireReader(bytes)
            _ = try r.u32(); _ = try r.u32()
            let messageID = try r.u32()
            let set = try ValueSet.decode(bytes, at: 12)
            switch set.uint("ControlMessage") {
            case 3: try serve(set, messageID: messageID)
            case 2:
                finished = true
                onEvent(.finished)
                finish?.resume(); finish = nil
            case 5:
                fail(started ? DropError.refused("The PC stopped the transfer.") : DropError.declined)
            default: break
            }
        } catch {
            fail(error)
        }
    }

    /// Answers one FetchDataRequest straight from disk.
    private func serve(_ set: ValueSet, messageID: UInt32) throws {
        guard let id = set.uint("ContentId"), let pos = set.uint("BlobPosition"), let size = set.uint("BlobSize") else { throw DropError.malformed("data request") }
        guard id < UInt64(files.count) else { throw DropError.security("request for an unknown file") }
        let file = files[Int(id)]
        guard size <= UInt64(maxBlob), pos <= file.size, size <= file.size - pos else { throw DropError.security("request outside the file") }
        if !started { started = true; onEvent(.accepted) }
        let count = Int(size)
        let body = try NearShareSender.dataResponse(contentID: UInt32(id), position: pos, count: count) { buffer in
            try file.read(at: pos, count: count, into: buffer)
        }
        session.sendAppNow(channel: channel, messageID: messageID, body: body) { [weak self] err in
            if let err { self?.fail(err) }
        }
        sent += size
        onEvent(.progress(sent))
    }

    /// FetchDataResponse, written field-by-field as Windows expects it:
    /// ControlMessage=4, ContentId, BlobPosition, DataBlob.
    static func dataResponse(contentID: UInt32, position: UInt64, count: Int, fill: (UnsafeMutableRawBufferPointer) throws -> Void) rethrows -> [UInt8] {
        var w = BondWriter(capacity: count + 160)
        w.field(.map, 1)
        w.map(4, key: .wstring, value: .structure)
        w.wstring("ControlMessage"); w.field(.int32, 0); w.int32(5); w.field(.uint32, 104); w.varint(4); w.end()
        w.wstring("ContentId"); w.field(.int32, 0); w.int32(5); w.field(.uint32, 104); w.varint(UInt64(contentID)); w.end()
        w.wstring("BlobPosition"); w.field(.int32, 0); w.int32(7); w.field(.uint64, 106); w.varint(position); w.end()
        w.wstring("DataBlob"); w.field(.int32, 0); w.int32(20); w.field(.list, 200); w.list(count, of: .uint8)
        let at = w.bytes.count
        w.bytes.append(contentsOf: repeatElement(0, count: count))
        try w.bytes.withUnsafeMutableBytes { raw in
            try fill(UnsafeMutableRawBufferPointer(rebasing: raw[at..<at + count]))
        }
        w.end()
        w.end()
        return w.bytes
    }
}
