// Veylit Drop — download link.
//
// A fallback for PCs that can't do Nearby sharing: Veylit serves the files
// over the local network and the PC downloads them in any browser. Nothing
// leaves the network. Each share gets a random 128-bit token in its URL,
// expires on its own, serves only the files that were shared (by index, never
// by path), and stops the server when it ends. It is plain HTTP, so the data
// isn't encrypted on the network; Nearby sharing is.

import Foundation
import Network
import AppKit
import CoreImage.CIFilterBuiltins

final class DropLinkServer: @unchecked Sendable {
    struct Share {
        let token: String
        let files: [DropSendFile]
        let url: URL
        let expires: Date
        let owner: String
    }
    enum Event { case started(URL), progress(UInt64), downloaded(Int), ended(String) }

    private let q = DispatchQueue(label: "app.veylit.drop.link", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private var listener: NWListener?
    private(set) var share: Share?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var expiry: DispatchWorkItem?
    private var served: UInt64 = 0
    var onEvent: ((Event) -> Void)?
    static let maxConnections = 16
    static let chunk = 1 << 22

    /// Starts serving `files` and returns the link. `host` overrides the
    /// address in the link (tests use 127.0.0.1).
    func start(files: [DropSendFile], lifetime: TimeInterval, owner: String, host: String? = nil) async throws -> URL {
        stop()
        guard let ip = host ?? DropNetwork.primaryIPv4() else {
            throw DropError.unreachable("Connect this Mac to Wi-Fi or Ethernet to share a link.")
        }
        var raw = [UInt8](repeating: 0, count: 16)
        guard SecRandomCopyBytes(kSecRandomDefault, raw.count, &raw) == errSecSuccess else { throw DropError.security("no randomness") }
        let token = Data(raw).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        if let host { params.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(host), port: .any) }
        let listener = try NWListener(using: params)
        let port: UInt16 = try await withCheckedThrowingContinuation { (c: CheckedContinuation<UInt16, Error>) in
            let once = OnceFlag()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: if once.claim() { c.resume(returning: listener.port?.rawValue ?? 0) }
                case .failed(let e): if once.claim() { c.resume(throwing: DropError.io("Couldn't start the link (\(e.localizedDescription)).")) }
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] conn in self?.accept(conn) }
            listener.start(queue: q)
        }
        let url = URL(string: "http://\(ip):\(port)/\(token)/")!
        q.sync {
            self.listener = listener
            self.served = 0
            self.share = Share(token: token, files: files, url: url, expires: Date().addingTimeInterval(lifetime), owner: owner)
            let work = DispatchWorkItem { [weak self] in self?.expire() }
            self.expiry = work
            q.asyncAfter(deadline: .now() + lifetime, execute: work)
        }
        onEvent?(.started(url))
        return url
    }

    func stop() { q.sync { end(nil) } }

    /// Expiry stops new downloads; ones already running are allowed to finish.
    private func expire() {
        listener?.cancel(); listener = nil
        expired = true
        if streaming.isEmpty { end("The link expired.") }
    }
    private var expired = false
    private var streaming = Set<ObjectIdentifier>()

    private func end(_ reason: String?) {
        guard listener != nil || share != nil else { return }
        expired = false
        streaming.removeAll()
        expiry?.cancel(); expiry = nil
        listener?.cancel(); listener = nil
        connections.values.forEach { $0.cancel() }
        connections.removeAll()
        share = nil
        if let reason { onEvent?(.ended(reason)) }
    }

    // MARK: HTTP

    private func accept(_ conn: NWConnection) {
        guard share != nil, connections.count < DropLinkServer.maxConnections else { conn.cancel(); return }
        let key = ObjectIdentifier(conn)
        connections[key] = conn
        conn.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.connections[key] = nil
            default: break
            }
        }
        conn.start(queue: q)
        readRequest(conn, buffer: [])
        q.asyncAfter(deadline: .now() + 15) { [weak self] in
            // Drop clients that never finish sending a request.
            if self?.pendingRequests.contains(key) == true { conn.cancel() }
        }
        pendingRequests.insert(key)
    }
    private var pendingRequests = Set<ObjectIdentifier>()

    private func readRequest(_ conn: NWConnection, buffer: [UInt8]) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, done, error in
            guard let self else { return }
            var buf = buffer
            if let data { buf += data }
            if let end = Self.headerEnd(buf) {
                self.pendingRequests.remove(ObjectIdentifier(conn))
                self.respond(conn, request: String(decoding: buf[0..<end], as: UTF8.self))
            } else if buf.count > 16384 || done || error != nil {
                self.pendingRequests.remove(ObjectIdentifier(conn))
                self.simple(conn, 400, "Bad Request")
            } else {
                self.readRequest(conn, buffer: buf)
            }
        }
    }

    static func headerEnd(_ b: [UInt8]) -> Int? {
        guard b.count >= 4 else { return nil }
        for i in 0...(b.count - 4) where b[i] == 13 && b[i + 1] == 10 && b[i + 2] == 13 && b[i + 3] == 10 { return i }
        return nil
    }

    struct Request { let method: String; let path: String; let range: (UInt64, UInt64?)?; let rangeHeader: Bool }

    static func parse(_ text: String) -> Request? {
        let lines = text.components(separatedBy: "\r\n")
        let parts = lines.first?.split(separator: " ", omittingEmptySubsequences: false) ?? []
        guard parts.count == 3, parts[2].hasPrefix("HTTP/1.") else { return nil }
        var range: (UInt64, UInt64?)?
        var hasRange = false
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if name == "range" {
                hasRange = true
                if value.hasPrefix("bytes="), !value.contains(",") {
                    let spec = value.dropFirst(6).split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
                    if spec.count == 2, let a = UInt64(spec[0]) { range = (a, spec[1].isEmpty ? nil : UInt64(spec[1])) }
                }
            }
        }
        return Request(method: String(parts[0]), path: String(parts[1]), range: range, rangeHeader: hasRange)
    }

    private func respond(_ conn: NWConnection, request text: String) {
        guard let req = Self.parse(text) else { simple(conn, 400, "Bad Request"); return }
        guard req.method == "GET" || req.method == "HEAD" else { simple(conn, 405, "Method Not Allowed", extra: "Allow: GET, HEAD\r\n"); return }
        guard let share, !expired, share.expires > Date() else { simple(conn, 410, "This link has expired."); return }
        // Path: /<token>/  or  /<token>/<index>/<name>
        let path = req.path.split(separator: "?", maxSplits: 1).first.map(String.init) ?? ""
        let comps = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard let first = comps.first, Self.constantTimeEqual(first, share.token) else { simple(conn, 404, "Not Found"); return }
        if comps.count == 1 {
            let html = Self.indexPage(share)
            send(conn, status: "200 OK", headers: ["Content-Type": "text/html; charset=utf-8", "Content-Length": "\(html.utf8.count)",
                 "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; img-src data:"], body: req.method == "HEAD" ? [] : Array(html.utf8))
            return
        }
        guard comps.count == 3, let index = Int(comps[1]), share.files.indices.contains(index) else { simple(conn, 404, "Not Found"); return }
        let file = share.files[index]
        var start: UInt64 = 0, end: UInt64 = file.size == 0 ? 0 : file.size - 1
        var status = "200 OK"
        var headers: [String: String] = [
            "Content-Type": "application/octet-stream",
            "Content-Disposition": Self.disposition(file.name),
            "Accept-Ranges": "bytes",
        ]
        if req.rangeHeader {
            guard let (a, b) = req.range, a < file.size else {
                simple(conn, 416, "Range Not Satisfiable", extra: "Content-Range: bytes */\(file.size)\r\n"); return
            }
            start = a; end = min(b ?? file.size - 1, file.size - 1)
            guard end >= start else { simple(conn, 416, "Range Not Satisfiable", extra: "Content-Range: bytes */\(file.size)\r\n"); return }
            status = "206 Partial Content"
            headers["Content-Range"] = "bytes \(start)-\(end)/\(file.size)"
        }
        let length = file.size == 0 ? 0 : end - start + 1
        headers["Content-Length"] = "\(length)"
        send(conn, status: status, headers: headers, body: [], close: false)
        guard req.method == "GET", length > 0 else { conn.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in conn.cancel() }); return }
        stream(conn, file: file, index: index, offset: start, remaining: length, fullFile: start == 0 && length == file.size)
    }

    /// Streams with two chunks in flight: one on the wire, one being read.
    private func stream(_ conn: NWConnection, file: DropSendFile, index: Int, offset: UInt64, remaining: UInt64, fullFile: Bool) {
        let key = ObjectIdentifier(conn)
        streaming.insert(key)
        func finished() {
            streaming.remove(key)
            if expired && streaming.isEmpty { end("The link expired.") }
        }
        var next = offset
        var left = remaining
        var inFlight = 0
        var failed = false
        func pump() {
            while inFlight < 4 && left > 0 && !failed {
                let n = Int(min(UInt64(DropLinkServer.chunk), left))
                var data = Data(count: n)
                do { try data.withUnsafeMutableBytes { try file.read(at: next, count: n, into: $0) } }
                catch { failed = true; conn.cancel(); finished(); return }
                next += UInt64(n); left -= UInt64(n); inFlight += 1
                let last = left == 0
                conn.send(content: data, contentContext: last ? .finalMessage : .defaultMessage, isComplete: true, completion: .contentProcessed { [weak self] err in
                    guard let self else { return }
                    inFlight -= 1
                    if err != nil { if !failed { failed = true; conn.cancel(); finished() }; return }
                    self.served += UInt64(n)
                    self.onEvent?(.progress(self.served))
                    if last {
                        if fullFile { self.onEvent?(.downloaded(index)) }
                        conn.cancel()
                        finished()
                    } else { pump() }
                })
            }
        }
        pump()
    }

    private func send(_ conn: NWConnection, status: String, headers: [String: String], body: [UInt8], close: Bool = true) {
        var head = "HTTP/1.1 \(status)\r\n"
        let common = ["Cache-Control": "no-store", "X-Content-Type-Options": "nosniff", "Referrer-Policy": "no-referrer",
                      "X-Frame-Options": "DENY", "Connection": "close", "Server": "Veylit"]
        for (k, v) in common.merging(headers, uniquingKeysWith: { _, b in b }).sorted(by: { $0.key < $1.key }) { head += "\(k): \(v)\r\n" }
        head += "\r\n"
        let data = Data(head.utf8) + Data(body)
        if close { conn.send(content: data, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in conn.cancel() }) }
        else { conn.send(content: data, completion: .contentProcessed { _ in }) }
    }

    private func simple(_ conn: NWConnection, _ code: Int, _ text: String, extra: String = "") {
        let reasons = [400: "Bad Request", 404: "Not Found", 405: "Method Not Allowed", 410: "Gone", 416: "Range Not Satisfiable"]
        var head = "HTTP/1.1 \(code) \(reasons[code] ?? "Error")\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: \(text.utf8.count)\r\nCache-Control: no-store\r\nConnection: close\r\n" + extra + "\r\n"
        head += text
        conn.send(content: Data(head.utf8), contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in conn.cancel() })
    }

    static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        var d: UInt8 = 0
        for i in 0..<x.count { d |= x[i] ^ y[i] }
        return d == 0
    }

    /// RFC 6266: an ASCII fallback plus the exact UTF-8 name.
    static func disposition(_ name: String) -> String {
        let ascii = String(name.unicodeScalars.map { $0.isASCII && $0 != "\"" && $0 != "\\" && $0.value >= 0x20 ? Character($0) : "_" })
        let encoded = name.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? ascii
        return "attachment; filename=\"\(ascii)\"; filename*=UTF-8''\(encoded)"
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "'", with: "&#39;")
    }

    static func indexPage(_ share: Share) -> String {
        let fmt = ByteCountFormatter()
        let rows = share.files.enumerated().map { i, f in
            let href = "/\(share.token)/\(i)/" + (f.name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))) ?? "file")
            return "<a class=f href=\"\(escape(href))\" download><span class=n>\(escape(f.name))</span><span class=s>\(fmt.string(fromByteCount: Int64(f.size)))</span><span class=d>Download</span></a>"
        }.joined()
        let total = fmt.string(fromByteCount: Int64(share.files.reduce(0) { $0 + $1.size }))
        let mins = max(1, Int(share.expires.timeIntervalSinceNow / 60))
        return """
        <!doctype html><html lang=en><head><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1">
        <title>Files from \(escape(share.owner))</title><style>
        :root{color-scheme:light dark;--bg:#f5f5f7;--card:#fff;--ink:#1d1d1f;--sub:#6e6e73;--line:rgba(0,0,0,.08);--accent:#0071e3}
        @media(prefers-color-scheme:dark){:root{--bg:#000;--card:#1c1c1e;--ink:#f5f5f7;--sub:#98989d;--line:rgba(255,255,255,.1);--accent:#2997ff}}
        *{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--ink);font:15px/1.4 -apple-system,"Segoe UI Variable","Segoe UI",system-ui,sans-serif;display:flex;justify-content:center;padding:48px 16px}
        main{width:100%;max-width:560px}h1{font-size:28px;letter-spacing:-.02em;margin:0 0 4px}p{color:var(--sub);margin:0 0 24px}
        .list{background:var(--card);border-radius:18px;overflow:hidden;box-shadow:0 1px 3px rgba(0,0,0,.06)}
        .f{display:flex;align-items:center;gap:12px;padding:14px 18px;color:inherit;text-decoration:none;border-top:1px solid var(--line)}.f:first-child{border-top:0}
        .f:hover{background:var(--line)}.n{flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;font-weight:500}.s{color:var(--sub);font-variant-numeric:tabular-nums}
        .d{color:#fff;background:var(--accent);border-radius:999px;padding:6px 14px;font-size:13px;font-weight:600}footer{color:var(--sub);font-size:12px;margin-top:18px;text-align:center}
        </style></head><body><main><h1>Files from \(escape(share.owner))</h1><p>\(share.files.count) file\(share.files.count == 1 ? "" : "s") · \(total)</p>
        <div class=list>\(rows)</div><footer>Shared with Veylit Drop over your local network · link expires in about \(mins) min</footer></main></body></html>
        """
    }

    /// A crisp QR code for the link.
    static func qrImage(for url: URL, size: CGFloat) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(url.absoluteString.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage else { return nil }
        let scale = max(1, floor(size * 2 / out.extent.width))
        let scaled = out.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let rep = NSCIImageRep(ciImage: scaled)
        let img = NSImage(size: NSSize(width: scaled.extent.width / 2, height: scaled.extent.height / 2))
        img.addRepresentation(rep)
        return img
    }
}
