// The icon of the site that's playing, in place of Chrome's or Safari's.
//
// A browser gives a tab's address but not its icon, so the site is asked for it: its home page,
// without cookies, and never which page is open. Icons stay in memory, so no list of sites is
// left on the disk.

import AppKit

enum SiteIcon {
    private static let sharp = 48, blurry = 32
    /// YouTube only offers its small icon to apps it doesn't know.
    private static let agent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
    private static let privateNames: Set = ["local", "localhost", "internal", "lan", "home", "test", "arpa"]

    /// The home page of a public site, without the rest of the address.
    static func home(of address: String) -> URL? {
        guard isPublic(address), let host = URLComponents(string: address)?.host else { return nil }
        return URL(string: "https://\(host.lowercased())/")
    }

    private static func isPublic(_ address: String) -> Bool {
        guard let parts = URLComponents(string: address), parts.scheme == "https", parts.port == nil, parts.user == nil,
              let names = parts.host?.lowercased().split(separator: ".", omittingEmptySubsequences: false), names.count > 1, let last = names.last else { return false }
        return last.contains(where: \.isLetter) && !last.contains(":") && !privateNames.contains(String(last))
    }

    static func fetch(_ home: URL) async -> NSImage? {
        // Some sites turn away the page and still give the icon at its usual address.
        let page = await LinkLoader.fetch(home, agent: agent) ?? Data()
        for link in links(in: String(decoding: page, as: UTF8.self), home: home) {
            if let data = await LinkLoader.fetch(link, limit: 1_000_000, agent: agent), let image = image(data) { return image }
        }
        return nil
    }

    /// Where to look, best first.
    static func links(in html: String, home: URL) -> [URL] {
        var icons: [(url: URL, size: Int)] = [], touch: [URL] = []
        for tag in html.matches(of: #/<link\b[^>]*>/#.ignoresCase()) {
            var values: [String: String] = [:]
            for pair in tag.output.matches(of: #/([a-zA-Z]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))/#) {
                values[pair.1.lowercased()] = String(pair.2 ?? pair.3 ?? pair.4 ?? "")
            }
            let kinds = Set((values["rel"] ?? "").lowercased().split(separator: " "))
            guard let href = values["href"]?.replacingOccurrences(of: "&amp;", with: "&"), let url = URL(string: href, relativeTo: home)?.absoluteURL,
                  isPublic(url.absoluteString), url.pathExtension.lowercased() != "svg" else { continue }
            if kinds.contains("icon") {
                icons.append((url, (values["sizes"]?.prefix(while: \.isNumber)).flatMap { Int($0) } ?? 0))
            } else if !kinds.isDisjoint(with: ["apple-touch-icon", "apple-touch-icon-precomposed"]) { touch.append(url) }
        }
        let large = icons.filter { $0.size >= sharp }.sorted { $0.size < $1.size }
        let small = icons.filter { $0.size < sharp && ($0.size == 0 || $0.size >= blurry) }.sorted { $0.size > $1.size }
        return Array((large.map(\.url) + touch + small.map(\.url)).prefix(4)) + [home.appending(path: "favicon.ico")]
    }

    /// An .ico file holds several sizes, so the largest is taken.
    static func image(_ data: Data) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        func width(_ index: Int) -> Int { (CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any])?[kCGImagePropertyPixelWidth] as? Int ?? 0 }
        guard let best = (0..<CGImageSourceGetCount(source)).max(by: { width($0) < width($1) }), width(best) >= blurry,
              let image = CGImageSourceCreateThumbnailAtIndex(source, best, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true,
                                                                            kCGImageSourceThumbnailMaxPixelSize: 144] as CFDictionary) else { return nil }
        let size = NSSize(width: image.width, height: image.height)
        return NSImage(size: size, flipped: false) { frame in
            NSBezierPath(roundedRect: frame, xRadius: size.width * 0.18, yRadius: size.height * 0.18).addClip()
            NSImage(cgImage: image, size: size).draw(in: frame)
            return true
        }
    }
}

@MainActor @Observable
final class SiteIcons {
    static let shared = SiteIcons()

    private struct Page: Hashable { let app: String, title: String }
    private static let maxPages = 50

    private var sites: [Page: URL] = [:]
    private var icons: [URL: NSImage] = [:]
    @ObservationIgnored private var looking: Set<Page> = []
    @ObservationIgnored private var asked: Set<URL> = []

    /// A tab can take its title a moment after the sound starts.
    @ObservationIgnored var retry: Duration = .seconds(2)
    @ObservationIgnored var isAllowed: (_ browser: String) async -> Bool = PlayingTab.isAllowed
    @ObservationIgnored var site: (_ title: String, _ browser: String) async -> URL? = PlayingTab.site
    @ObservationIgnored var fetch: (_ home: URL) async -> NSImage? = SiteIcon.fetch

    func icon(_ app: String, title: String) -> NSImage? {
        guard !Activities.shared.privacy else { return nil }
        return sites[Page(app: app, title: title)].flatMap { icons[$0] }
    }

    func look(_ app: String, title: String) {
        let page = Page(app: app, title: title)
        guard PlayingTab.browsers.contains(app), !title.isEmpty, !Activities.shared.privacy, sites[page] == nil, looking.insert(page).inserted else { return }
        Task {
            defer { looking.remove(page) }
            guard await isAllowed(app) else { return }
            var found = await site(title, app)
            if found == nil {
                try? await Task.sleep(for: retry)
                found = await site(title, app)
            }
            guard let found else { return }
            if sites.count >= Self.maxPages { sites = [:] }
            sites[page] = found
            guard asked.insert(found).inserted, let icon = await fetch(found) else { return }
            icons[found] = icon
        }
    }
}
