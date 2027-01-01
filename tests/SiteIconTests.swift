// The site's icon in place of the browser's: which sites are asked, which image is used, and when nothing is asked.
import AppKit

var failed = 0
func check(_ what: String, _ ok: Bool) { print(ok ? "  ok    \(what)" : "  FAIL  \(what)"); if !ok { failed += 1 } }

MainActor.assumeIsolated {
    let home = URL(string: "https://www.youtube.com/")!
    check("only the site is kept from an address", SiteIcon.home(of: "https://www.youtube.com/watch?v=secret&t=3#here") == home)
    for address in ["http://example.com/", "file:///Users/me/film.mp4", "chrome://newtab", "https://localhost/", "https://192.168.1.4/", "https://[::1]/",
                    "https://nas.local/film", "https://router/", "https://example.com:8443/", "https://me:pass@example.com/", ""] {
        check("nothing is asked of \(address.isEmpty ? "an empty address" : address)", SiteIcon.home(of: address) == nil)
    }

    func picks(_ html: String) -> [String] { SiteIcon.links(in: html, home: home).map(\.absoluteString) }
    let ico = "https://www.youtube.com/favicon.ico"
    check("a page without icons leaves the usual address", picks("<html></html>") == [ico])
    check("the smallest sharp icon comes first, then the touch icon, and blurry ones never", picks("""
        <link rel="icon" href="/16.png" sizes="16x16"><link rel="icon" href="/144.png" sizes="144x144"><link rel='apple-touch-icon' href='/touch.png'>
        <LINK sizes=48x48 href=/48.png rel="shortcut icon">
        """) == ["48", "144", "touch"].map { "https://www.youtube.com/\($0).png" } + [ico])
    check("masks, drawings, other links and unsafe addresses are skipped", picks("""
        <link rel="mask-icon" href="/mask.png"><link rel="icon" href="/a.svg"><link rel="stylesheet" href="/icon.css">
        <link rel="icon" href="http://example.com/a.png"><link rel="icon" href="https://10.0.0.1/a.png">
        """) == [ico])
    check("an icon kept elsewhere is fine", picks(#"<link rel="icon" href="https://cdn.example.com/a.png?x=1&amp;y=2">"#).first == "https://cdn.example.com/a.png?x=1&y=2")

    func png(_ size: Int) -> Data {
        NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!.representation(using: .png, properties: [:])!
    }
    check("a blurry image is refused", SiteIcon.image(png(16)) == nil && SiteIcon.image(Data("<html>".utf8)) == nil)
    check("a sharp one is used", SiteIcon.image(png(48))?.size.width == 48)

    // The real script, against a browser that isn't there.
    func address(_ browser: String, mode: String) -> String? {
        let fake = """
            const tabs = [{ url: () => 'https://www.youtube.com/watch?v=1' }]
            tabs[id == 'com.google.Chrome' ? 'title' : 'name'] = () => ['Intro - YouTube']
            const w = { id: () => 7, tabs, mode: () => '\(mode)' }, windows = () => [w]; windows.byId = () => w
            return { running: () => true, windows }
            """
        let script = PlayingTab.script.replacingOccurrences(of: "Application(id)", with: "(id => { \(fake) })(id)")
        var answer: String?, done = false
        Task { answer = await PlayingTab.ask(["address", browser, "7", "0", "Intro - YouTube"], as: String.self, script: script); done = true }
        let limit = Date().addingTimeInterval(10)
        while !done, Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return answer
    }
    for browser in PlayingTab.browsers.sorted() { check("\(browser) gives the tab's address", address(browser, mode: "normal") == "https://www.youtube.com/watch?v=1") }
    check("a private tab in Chrome keeps its own", address("com.google.Chrome", mode: "incognito") == "")

    let icons = SiteIcons(), chrome = "com.google.Chrome", picture = NSImage(size: NSSize(width: 48, height: 48))
    var allowed = false, tabs: [String: URL] = [:], searched: [String] = [], fetched: [URL] = []
    icons.retry = .milliseconds(100)
    icons.isAllowed = { _ in allowed }
    icons.site = { title, _ in searched.append(title); return tabs[title] }
    icons.fetch = { fetched.append($0); return picture }
    func wait(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    tabs["One"] = home
    icons.look(chrome, title: "One"); wait(0.05)
    check("without permission, no tab is read", searched.isEmpty && icons.icon(chrome, title: "One") == nil)
    allowed = true
    icons.look("com.spotify.client", title: "One"); icons.look(chrome, title: ""); wait(0.05)
    check("other apps and empty titles aren't looked up", searched.isEmpty)
    icons.look(chrome, title: "One"); icons.look(chrome, title: "One"); wait(0.05)
    check("the icon shows once it's found", icons.icon(chrome, title: "One") === picture && searched == ["One"])
    tabs["Two"] = home; icons.look(chrome, title: "Two"); wait(0.05)
    check("the same site is asked only once", icons.icon(chrome, title: "Two") === picture && fetched == [home])
    icons.look(chrome, title: "Three"); wait(0.03); tabs["Three"] = home; wait(0.2)
    check("a tab that takes its title late is found", icons.icon(chrome, title: "Three") === picture)

    searched = []; Activities.shared.privacy = true
    icons.look(chrome, title: "Four"); wait(0.05)
    check("Privacy hides the site and looks nothing up", icons.icon(chrome, title: "One") == nil && searched.isEmpty)
    Activities.shared.privacy = false

    let other = URL(string: "https://example.com/")!
    tabs["Five"] = other; icons.fetch = { fetched.append($0); return nil }; fetched = []
    icons.look(chrome, title: "Five"); wait(0.05); tabs["Six"] = other; icons.look(chrome, title: "Six"); wait(0.05)
    check("a site without an icon isn't asked again", icons.icon(chrome, title: "Six") == nil && fetched == [other])

    // Chrome sends its logo as the artwork, without the margin around its icon
    func logo(margin: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: 128, height: 128), flipped: false) { frame in
            NSColor.white.setFill(); frame.fill()
            let disc = frame.insetBy(dx: margin, dy: margin)
            NSColor.red.setFill(); NSBezierPath(ovalIn: disc).fill()
            NSColor.blue.setFill(); NSBezierPath(ovalIn: disc.insetBy(dx: disc.width * 0.28, dy: disc.width * 0.28)).fill()
            return true
        }
    }
    let cover = NSImage(size: NSSize(width: 128, height: 128), flipped: false) { NSColor.green.setFill(); $0.fill(); return true }
    check("a logo without its margin is still the app's icon", logo(margin: 0).looksLike(logo(margin: 20)))
    check("and so is the icon itself", logo(margin: 20).looksLike(logo(margin: 20)))
    check("a real cover isn't", !cover.looksLike(logo(margin: 20)))

    print(failed == 0 ? "All site icon checks passed." : "\(failed) failed."); exit(failed == 0 ? 0 : 1)
}
