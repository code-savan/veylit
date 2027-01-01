// Live previews for the clipboard window: videos play a few quiet seconds,
// websites show their top section, files show what's inside them.
//
// Looking at a link means visiting it, so this is careful: nothing loads until a
// clip has been selected for a moment, visits use a throwaway browser session with
// no cookies, and links that look private (sign-in, reset, invite, long codes) or
// local wait for a click, because opening one can use it up.

import AppKit
import SwiftUI
import Observation
import WebKit
import AVKit
import QuickLookThumbnailing

// MARK: - What a link is

enum LinkPreview: Equatable {
    case youtube(id: String, start: Int)
    case vimeo(id: String)
    case video(URL)
    case picture(URL)
    case site(URL)
    /// Not a web page we can show (mail links, other apps).
    case none

    static func of(_ text: String) -> LinkPreview {
        guard var parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host?.lowercased(), !host.isEmpty else { return .none }
        if !isLocal(host) { parts.scheme = "https" }
        guard let url = parts.url else { return .none }
        let site = ["www.", "m.", "music."].reduce(host) { $0.hasPrefix($1) ? String($0.dropFirst($1.count)) : $0 }
        let path = url.path.split(separator: "/").map(String.init)
        func query(_ name: String) -> String? { parts.queryItems?.first { $0.name == name }?.value }

        if ["youtube.com", "youtube-nocookie.com", "youtu.be"].contains(site) {
            var id: String?
            if site == "youtu.be" { id = path.first }
            else if path.first == "watch" { id = query("v") }
            else if path.count > 1, ["shorts", "embed", "live", "v"].contains(path[0]) { id = path[1] }
            // The id goes into a web page, so only the characters YouTube uses are let through.
            if let id, id.count == 11, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) {
                return .youtube(id: id, start: seconds(query("t") ?? query("start") ?? ""))
            }
        }
        if site == "vimeo.com", let id = path.first, path.count == 1, id.allSatisfy({ $0.isASCII && $0.isNumber }) { return .vimeo(id: id) }
        switch url.pathExtension.lowercased() {
        case "mp4", "mov", "m4v", "m3u8": return .video(url)
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "avif": return .picture(url)
        default: return .site(url)
        }
    }

    /// "90", "90s", "1m30s", "1h2m3s"
    static func seconds(_ t: String) -> Int {
        if let n = Int(t) { return max(0, min(n, 86_400)) }
        var total = 0, n = 0
        for c in t.lowercased() {
            if let d = c.wholeNumberValue, c.isASCII { n = min(n * 10 + d, 86_400) }
            else { total += n * (c == "h" ? 3600 : c == "m" ? 60 : c == "s" ? 1 : 0); n = 0 }
        }
        return min(total, 86_400)
    }

    static func isLocal(_ host: String) -> Bool {
        let h = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return !h.contains(".") || h.contains(":") || h.hasSuffix(".local") || h.hasSuffix(".internal") || h.hasSuffix(".lan") || h.hasSuffix(".home")
            || h.hasSuffix(".test") || h.hasSuffix(".localhost") || h.allSatisfy { $0.isNumber || $0 == "." }
    }

    /// Links that may sign you in, use something up, or carry a secret. These wait for a click.
    static func looksPrivate(_ text: String) -> Bool {
        guard let parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), let host = parts.host?.lowercased() else { return true }
        switch of(text) { case .youtube, .vimeo: return false; default: break }
        if isLocal(host) || parts.user != nil || parts.password != nil || parts.port != nil { return true }
        let rest = (host + "/" + parts.path + "?" + (parts.query ?? "") + "#" + (parts.fragment ?? "")).lowercased()
        let words = Set(rest.split { !$0.isLetter && !$0.isNumber }.map(String.init))
        let risky: Set = ["token", "auth", "oauth", "oauth2", "apikey", "sig", "signature", "secret", "password", "passwd", "reset", "verify", "verification", "confirm", "confirmation",
                          "activate", "invite", "invitation", "magic", "login", "signin", "logout", "signout", "pwd", "pass", "meet", "zoom", "sso", "session", "otp", "unsubscribe", "optout", "accept", "approve", "decline",
                          "rsvp", "delete", "remove", "cancel", "pay", "payment", "checkout", "credential", "credentials", "callback"]
        if !words.isDisjoint(with: risky) { return true }
        // Ordinary words too, so these only count as a whole step of the address or a named value.
        let names = Set(parts.path.lowercased().split(separator: "/").map(String.init) + (parts.queryItems ?? []).map { $0.name.lowercased() })
        if !names.isDisjoint(with: ["code", "access", "share", "join", "key", "k", "id_token", "ticket"]) { return true }
        // A long run of letters and digits is usually a one-of-a-kind code.
        let pieces = parts.path.split(separator: "/").map(String.init) + (parts.queryItems ?? []).compactMap(\.value) + [parts.fragment ?? ""]
        return pieces.contains { p in p.split { !$0.isLetter && !$0.isNumber }.contains { $0.count >= 20 && $0.contains(where: \.isNumber) } }
    }
}

// MARK: - Loading

/// Pictures of links already looked at, kept in memory only, so going back to one is instant.
@MainActor @Observable
final class LinkShots {
    static let shared = LinkShots()
    struct Shot { var image: NSImage?; var title: String?; var by: String? }
    private(set) var all: [String: Shot] = [:]
    @ObservationIgnored private var order: [String] = []

    func put(_ key: String, _ change: (inout Shot) -> Void) {
        var s = all[key] ?? Shot(); change(&s); all[key] = s
        order.removeAll { $0 == key }; order.append(key)
        while order.count > 30 { all[order.removeFirst()] = nil }
    }
    /// Forgotten with the clip.
    func forget(_ key: String) { guard all[key] != nil else { return }; all[key] = nil; order.removeAll { $0 == key } }
}

@MainActor @Observable
final class LinkLoader: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    enum Stage { case waiting, loading, live, finished, failed }
    private(set) var stage = Stage.waiting
    private(set) var web: WKWebView?
    var muted = true { didSet { run("v.muted=\(muted);v.volume=0.8") } }
    @ObservationIgnored private var key = ""
    @ObservationIgnored private var isSite = false
    @ObservationIgnored private var limit = 0
    @ObservationIgnored private var nudges = 0
    @ObservationIgnored private var frame: WKFrameInfo?
    @ObservationIgnored private var timer: DispatchWorkItem?
    @ObservationIgnored private var lookup: Task<Void, Never>?

    static let page: CGFloat = 1200          // sites are laid out this wide, then shown small
    static let briefly = 20                  // seconds a video plays by itself

    func load(_ link: LinkPreview, key: String, width: CGFloat, whole: Bool = false) {
        stop(); self.key = key; stage = .loading; nudges = 0
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()
        c.applicationNameForUserAgent = "Version/18.0 Safari/605.1.15"
        c.preferences.javaScriptCanOpenWindowsAutomatically = false
        let html: String?
        switch link {
        case .youtube(let id, let start):
            html = Self.embed("https://www.youtube-nocookie.com/embed/\(id)?autoplay=1&mute=1&controls=0&playsinline=1&rel=0&disablekb=1&fs=0&iv_load_policy=3&start=\(start)")
            details("https://www.youtube.com/oembed?format=json&url=https://www.youtube.com/watch?v=\(id)")
        case .vimeo(let id):
            html = Self.embed("https://player.vimeo.com/video/\(id)?autoplay=1&muted=1&controls=0&dnt=1")
            details("https://vimeo.com/api/oembed.json?url=https://vimeo.com/\(id)")
        case .video(let url): html = Self.file(url)
        case .site, .picture, .none: html = nil
        }
        isSite = html == nil; limit = whole ? 0 : Self.briefly
        c.mediaTypesRequiringUserActionForPlayback = isSite ? .all : []
        if !isSite {
            c.userContentController.add(self, name: "veylit")
            c.userContentController.addUserScript(WKUserScript(source: Self.watcher, injectionTime: .atDocumentEnd, forMainFrameOnly: false))
        }
        let w = StillWebView(frame: CGRect(x: 0, y: 0, width: width, height: width * 9 / 16), configuration: c)
        w.navigationDelegate = self
        w.underPageBackgroundColor = .black
        web = w
        if let html { w.loadHTMLString(html, baseURL: URL(string: "https://www.tryveylit.com/")) }
        else if case .site(let url) = link { w.pageZoom = width / Self.page; w.load(URLRequest(url: url, timeoutInterval: 12)) }
        later(isSite ? 25 : 45) { [weak self] in if self?.stage == .loading { self?.fail() } }
    }

    func stop() {
        timer?.cancel(); lookup?.cancel()
        if let web { web.stopLoading(); web.navigationDelegate = nil; web.configuration.userContentController.removeAllScriptMessageHandlers(); web.loadHTMLString("", baseURL: nil) }
        web = nil; frame = nil; muted = true
    }

    private func fail() { stop(); stage = .failed }
    private func later(_ s: Double, _ run: @escaping () -> Void) {
        timer?.cancel(); let w = DispatchWorkItem(block: run); timer = w
        DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: w)
    }

    /// Title, maker and still picture, from the video site's public card.
    private func details(_ address: String) {
        let key = key
        guard let url = URL(string: address), LinkShots.shared.all[key]?.image == nil else { return }
        lookup = Task {
            guard let d = await Self.fetch(url), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return }
            LinkShots.shared.put(key) { $0.title = j["title"] as? String; $0.by = j["author_name"] as? String }
            guard let t = j["thumbnail_url"] as? String, let pic = URL(string: t), pic.scheme == "https", let p = await Self.fetch(pic), let image = NSImage.shrunk(p, to: 960) else { return }
            LinkShots.shared.put(key) { $0.image = image }
        }
    }

    static func fetch(_ url: URL, limit: Int = 12_000_000, agent: String? = nil) async -> Data? {
        let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 10; c.httpCookieStorage = nil
        if let agent { c.httpAdditionalHeaders = ["User-Agent": agent] }
        let session = URLSession(configuration: c); defer { session.finishTasksAndInvalidate() }
        guard let (d, r) = try? await session.data(from: url), (r as? HTTPURLResponse)?.statusCode == 200, d.count < limit else { return nil }
        return d
    }

    // MARK: from the page

    /// Tells us, from inside the player, when there is a video and what it's doing.
    private static let watcher = """
    (()=>{const say=m=>webkit.messageHandlers.veylit.postMessage(m);let seen;setInterval(()=>{const v=document.querySelector('video');if(!v||v===seen)return;seen=v;
    v.addEventListener('playing',()=>say('playing'));v.addEventListener('ended',()=>say('done'));for(const e of ['canplay','pause','loadstart'])v.addEventListener(e,()=>{if(!v.ended)say('ready')});say('ready');if(!v.paused&&v.currentTime>0)say('playing')},200)})()
    """

    private func run(_ js: String) {
        guard let web, let frame else { return }
        web.evaluateJavaScript("(()=>{const v=document.querySelector('video');if(v){\(js)}})()", in: frame, in: .page, completionHandler: nil)
    }

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.webView === web else { return }
        switch message.body as? String {
        // Low Power Mode stops videos from starting themselves. You chose this one, so start it.
        case "ready" where (stage == .loading || stage == .live) && nudges < 12: nudges += 1; frame = message.frameInfo; run("v.muted=\(muted);v.play().catch(()=>{})")
        case "playing" where stage == .loading:
            frame = message.frameInfo; timer?.cancel()
            withAnimation(Motion.smooth) { stage = .live }
            if limit > 0 { later(Double(limit)) { [weak self] in self?.finish() } }
        case "done" where stage == .live: finish()
        default: break
        }
    }
    private func finish() { stop(); withAnimation(Motion.smooth) { stage = .finished } }

    /// The top of a page is usually there long before every last script is, so this
    /// looks for real content instead of waiting for the whole page.
    func webView(_ w: WKWebView, didCommit navigation: WKNavigation!) { if isSite, w === web { look(w, tries: 0) } }

    private func look(_ w: WKWebView, tries: Int) {
        guard tries < 24 else { return fail() }
        later(0.5) { [weak self] in
            guard let self, self.web === w else { return }
            w.evaluateJavaScript("document.readyState!='loading'&&!!document.body&&(document.body.innerText.trim().length>40||document.images.length>1||document.readyState=='complete')") { ready, _ in
                guard self.web === w else { return }
                guard ready as? Bool == true else { return self.look(w, tries: tries + 1) }
                if let t = w.title, !t.isEmpty { LinkShots.shared.put(self.key) { $0.title = t } }
                self.later(0.5) { [weak self] in
                    guard let self, self.web === w else { return }
                    withAnimation(Motion.smooth) { self.stage = .live }
                    self.later(3) { [weak self] in
                        guard let self, self.web === w else { return }
                        let key = self.key
                        w.takeSnapshot(with: nil) { image, _ in if let image { LinkShots.shared.put(key) { $0.image = image; if let t = w.title, !t.isEmpty { $0.title = t } } } }
                    }
                }
            }
        }
    }
    func webView(_ w: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webView(_ w: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { fail() }
    private func failed(_ e: Error) { if stage == .loading, (e as NSError).code != NSURLErrorCancelled { fail() } }

    func webView(_ w: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let scheme = action.request.url?.scheme?.lowercased() ?? ""
        decisionHandler(["https", "about", "data", "blob"].contains(scheme) && !action.shouldPerformDownload ? .allow : .cancel)
    }
    func webView(_ w: WKWebView, decidePolicyFor response: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let bad = response.isForMainFrame && isSite && ((response.response as? HTTPURLResponse)?.statusCode ?? 200) >= 400
        guard response.canShowMIMEType, !bad else { decisionHandler(.cancel); if response.isForMainFrame { fail() }; return }
        decisionHandler(.allow)
    }

    // MARK: players

    private static func shell(_ body: String) -> String {
        "<!doctype html><meta name=referrer content=strict-origin-when-cross-origin><style>html,body{margin:0;height:100%;background:#000;overflow:hidden}iframe,video{position:absolute;inset:0;width:100%;height:100%;border:0;object-fit:contain}</style>" + body
    }
    private static func embed(_ address: String) -> String { shell("<iframe allow=\"autoplay; encrypted-media\" src=\"\(address.replacingOccurrences(of: "&", with: "&amp;"))\"></iframe>") }
    static func file(_ url: URL) -> String {
        let safe = url.absoluteString.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "<", with: "&lt;")
        return shell("<video src=\"\(safe)\" autoplay muted playsinline></video>")
    }
}

/// A picture of a page, not a browser: clicks and scrolling pass it by, so typing stays in the search box.
private final class StillWebView: WKWebView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var acceptsFirstResponder: Bool { false }
}

private struct WebBox: NSViewRepresentable {
    let web: WKWebView
    func makeNSView(context: Context) -> NSView { let v = NSView(); put(in: v); return v }
    func updateNSView(_ v: NSView, context: Context) { if web.superview !== v { v.subviews.forEach { $0.removeFromSuperview() }; put(in: v) } }
    private func put(in v: NSView) { web.frame = v.bounds; web.autoresizingMask = [.width, .height]; v.addSubview(web) }
}

// MARK: - Link

struct LinkCard: View {
    let item: ClipItem
    @State private var loader = LinkLoader()
    @AppStorage("clipLinkPreviews") private var allowed = true
    @State private var asked = false
    @State private var failed = false
    private let width: CGFloat = 435, height: CGFloat = 245

    private var link: LinkPreview { LinkPreview.of(item.text) }
    private var isVideo: Bool { switch link { case .youtube, .vimeo, .video: return true; default: return false } }
    private var host: String { URL(string: item.text)?.host?.replacingOccurrences(of: "www.", with: "") ?? "Link" }

    var body: some View {
        let shot = LinkShots.shared.all[item.text], visible = ClipboardModel.shared.visible
        VStack(alignment: .leading, spacing: 10) {
            stage(shot)
                .frame(maxWidth: .infinity, maxHeight: height)
                .background(Color.black.opacity(0.35))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Ink.hairline, lineWidth: 1))
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(shot?.title ?? host).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(shot?.by.map { "\($0) · \(host)" } ?? item.text).font(.system(size: 12)).foregroundStyle(Ink.secondary).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                }
                Spacer(minLength: 0)
                Button(isVideo ? "Watch" : "Open") { if let u = URL(string: item.text) { ClipboardController.shared.hide(); NSWorkspace.shared.open(u) } }.buttonStyle(ChipButtonStyle()).fixedSize()
            }
        }
        .padding(Space.l)
        // Moving through the list quickly loads nothing. Resting on a clip does.
        .task(id: "\(visible)\(allowed)\(Activities.shared.privacy)") {
            guard visible, !Activities.shared.privacy else { loader.stop(); return }
            guard allowed, !LinkPreview.looksPrivate(item.text), isVideo || shot?.image == nil else { return }
            try? await Task.sleep(for: .milliseconds(200))
            if !Task.isCancelled { start() }
        }
        .onDisappear { loader.stop() }
    }

    private func start(whole: Bool = false) {
        guard !Activities.shared.privacy else { return }
        asked = true; failed = false
        if case .picture(let url) = link {
            Task { if let d = await LinkLoader.fetch(url, limit: 25_000_000), let i = NSImage.shrunk(d, to: 1200) { LinkShots.shared.put(item.text) { $0.image = i } } else { failed = true } }
        } else if link != .none { loader.load(link, key: item.text, width: width, whole: whole) }
    }

    @ViewBuilder private func stage(_ shot: LinkShots.Shot?) -> some View {
        ZStack {
            if let image = shot?.image {
                if case .picture = link { Image(nsImage: image).resizable().scaledToFit() }
                else { Color.clear.overlay(alignment: isVideo ? .center : .top) { Image(nsImage: image).resizable().scaledToFill() }.clipped() }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: isVideo ? "play.rectangle.fill" : "globe").font(.system(size: 28, weight: .medium)).foregroundStyle(item.tint)
                    if loader.stage == .failed || failed { Text("No preview for this one").font(.system(size: 12)).foregroundStyle(Ink.secondary) }
                    else if loader.stage == .loading || (asked && loader.stage == .waiting) { ProgressView().controlSize(.small) }
                    else if link != .none && (!allowed || LinkPreview.looksPrivate(item.text)) {
                        Button("Show Preview") { start() }.buttonStyle(ChipButtonStyle())
                        if allowed { Text("This link may be private, so Veylit hasn't opened it.").font(.system(size: 12)).foregroundStyle(Ink.secondary) }
                    }
                }
            }
            if let web = loader.web {
                WebBox(web: web).opacity(loader.stage == .live ? 1 : 0).accessibilityHidden(true)
            }
            if isVideo { controls }
        }
    }

    @ViewBuilder private var controls: some View {
        if loader.stage == .live {
            Button { loader.muted.toggle() } label: {
                Image(systemName: loader.muted ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 30, height: 30).background(Circle().fill(.black.opacity(0.6)))
            }
            .buttonStyle(.plain).help(loader.muted ? "Sound on" : "Sound off").accessibilityLabel(loader.muted ? "Sound on" : "Sound off")
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(10)
        } else if loader.stage == .finished {
            Button { start(whole: true) } label: {
                Image(systemName: "play.fill").font(.system(size: 20)).foregroundStyle(.white).frame(width: 54, height: 54).background(Circle().fill(.black.opacity(0.6)))
            }
            .buttonStyle(.plain).help("Keep watching").accessibilityLabel("Keep watching")
        }
    }
}

// MARK: - File

struct FileCard: View {
    let item: ClipItem
    @State private var picture: NSImage?
    @State private var player: AVPlayer?

    var body: some View {
        let path = item.filePaths.first ?? "/", there = FileManager.default.fileExists(atPath: path)
        VStack(spacing: 10) {
            Group {
                if let player {
                    ZStack {
                        if let picture { Image(nsImage: picture).resizable().scaledToFit() }
                        PlayerBox(player: player)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else if let picture { Image(nsImage: picture).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous)) }
                else { FileIcon(url: URL(fileURLWithPath: path), size: 96) }
            }
            .frame(maxWidth: .infinity, maxHeight: 200)
            Text(item.text).font(.system(size: 14, weight: .semibold)).lineLimit(2).multilineTextAlignment(.center)
            HStack(spacing: 10) {
                Text(((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath).font(.system(size: 12)).foregroundStyle(Ink.secondary).lineLimit(1).truncationMode(.middle)
                if there { Button("Show in Finder") { ClipboardController.shared.hide(); NSWorkspace.shared.activateFileViewerSelecting(item.filePaths.map { URL(fileURLWithPath: $0) }) }.buttonStyle(ChipButtonStyle()).fixedSize() }
                else { Text("Moved or deleted").font(.system(size: 12)).foregroundStyle(Ink.alarm).fixedSize() }
            }
        }
        .padding(Space.l)
        .task(id: ClipboardModel.shared.visible) {
            player?.pause(); player = nil
            guard ClipboardModel.shared.visible, there else { return }
            let url = URL(fileURLWithPath: path)
            let ask = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 435, height: 200), scale: 2, representationTypes: .thumbnail)
            if picture == nil, let t = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: ask) { picture = t.nsImage }
            guard ["mp4", "mov", "m4v"].contains(url.pathExtension.lowercased()) else { return }
            try? await Task.sleep(for: .milliseconds(350)); guard !Task.isCancelled else { return }
            let p = AVPlayer(url: url); p.isMuted = true; p.preventsDisplaySleepDuringVideoPlayback = false; player = p; p.play()
            try? await Task.sleep(for: .seconds(LinkLoader.briefly)); p.pause()
        }
        .onDisappear { player?.pause(); player = nil }
    }
}

private struct PlayerBox: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView { let v = AVPlayerView(); v.controlsStyle = .none; v.videoGravity = .resizeAspect; v.player = player; return v }
    func updateNSView(_ v: AVPlayerView, context: Context) { if v.player !== player { v.player = player } }
}

// MARK: - Text and colour

enum TextLook {
    /// Code reads better in a fixed-width face. Needs a few clear signs, so ordinary writing never flips.
    static func isCode(_ s: String) -> Bool {
        let lines = s.prefix(4000).split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard !lines.isEmpty else { return false }
        if let f = lines.first?.first, "{[".contains(f), (try? JSONSerialization.jsonObject(with: Data(s.utf8))) != nil { return true }
        let starts = ["func ", "let ", "const ", "var ", "import ", "def ", "class ", "return ", "if (", "for (", "#include", "public ", "private ", "<div", "</", "SELECT ", "npm ", "git ", "sudo ", "cd ", "brew ", "$ ", "//", "export "]
        let hits = lines.filter { l in starts.contains { l.hasPrefix($0) } || l.hasSuffix("{") || l.hasSuffix("};") || l.hasSuffix(");") || l == "}" || l.hasSuffix(";") }.count
        return hits >= 2 ? Double(hits) / Double(lines.count) >= 0.3 : lines.count == 1 && hits == 1 && lines[0].contains { "(){}=;<>/-".contains($0) }
    }
}

struct ColourCard: View {
    let item: ClipItem
    /// Above zero is towards white, below it towards black.
    private static let steps: [CGFloat] = [0.6, 0.3, 0, -0.25, -0.5]

    // Worked out step by step: as one expression some Swift versions give up on it.
    private var base: NSColor { NSColor(item.tint).usingColorSpace(.sRGB) ?? NSColor.gray }
    private static func byte(_ part: CGFloat) -> Int { Int((part * 255).rounded()) }
    private static func shade(_ c: NSColor, _ step: CGFloat) -> Color {
        let end: NSColor = step > 0 ? NSColor.white : NSColor.black
        return Color(nsColor: c.blended(withFraction: abs(step), of: end) ?? c)
    }

    var body: some View {
        let c: NSColor = base
        let r: Int = Self.byte(c.redComponent)
        let g: Int = Self.byte(c.greenComponent)
        let b: Int = Self.byte(c.blueComponent)
        let light: Double = 0.299 * Double(r) + 0.587 * Double(g) + 0.114 * Double(b)
        let ink: Color = light > 150 ? Color.black : Color.white
        VStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(item.tint).frame(height: 120)
                .overlay(alignment: .bottomLeading) {
                    Text(item.text).font(.system(size: 18, weight: .semibold, design: .monospaced)).textSelection(.enabled).padding(14)
                        .foregroundStyle(ink)
                }
            // Lighter to darker, ready to eyeball.
            HStack(spacing: 6) {
                ForEach(Self.steps, id: \.self) { step in
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Self.shade(c, step)).frame(height: 34)
                }
            }
            .accessibilityHidden(true)
            Text("RGB \(r), \(g), \(b)").font(.system(size: 13, design: .monospaced)).foregroundStyle(Ink.secondary).textSelection(.enabled)
        }
        .padding(Space.l)
    }
}
