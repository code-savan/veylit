// Opening what's playing: which tab is the right one, and what a click does while the browser is slow to answer.
import AppKit

var failed = 0
func check(_ what: String, _ ok: Bool) { print(ok ? "  ok    \(what)" : "  FAIL  \(what)"); if !ok { failed += 1 } }

MainActor.assumeIsolated {
    typealias Window = PlayingTab.Window
    func found(_ title: String, _ windows: [String]...) -> String? {
        PlayingTab.find(title, in: windows.enumerated().map { Window(id: String($0), titles: $1) }).map { "\($0.window).\($0.tab)" }
    }
    check("finds the video's tab among others", found("Intro", ["Mail"], ["News", "Intro - YouTube"]) == "1.1")
    check("a whole title wins over a longer word", found("Intro", ["Introduction to piano"], ["Intro - YouTube"]) == "1.0")
    check("a title that starts the same wins over one further in", found("Intro", ["The xx - Intro"], ["Introduction to piano"]) == "1.0")
    check("a title further in is still found", found("Intro", ["Mail", "The xx - Intro"]) == "0.1")
    check("the frontmost window wins between two of the same", found("Intro", ["Mail", "Intro - YouTube"], ["Intro - YouTube"]) == "0.1")
    check("capitals and extra spaces don't matter", found("My  Song", ["MY SONG | Radio"]) == "0.0")
    check("an unread count is skipped", found("Intro", ["Introduction"], ["(3) Intro - YouTube"]) == "1.0")
    check("a number that belongs to the title is kept", found("(500) Days", ["500 Days later"], ["(500) Days - YouTube"]) == "1.0")
    check("quotes are only text", found("Say \"hi\" \\ 'you'", ["Say \"hi\" \\ 'you' - YouTube"]) == "0.0")
    check("nothing close means no tab", found("Intro", ["Mail", "News"]) == nil)
    check("an empty title finds nothing", found("  ", ["Mail"]) == nil)
    check("no windows is fine", found("Intro") == nil)

    // The real script, run the real way, against a browser that isn't there.
    func shows(_ browser: String, _ title: String, tab: String) -> Bool? {
        let fake = """
            const names = ['Mail', 'Été \\u00e0 la mer - YouTube'], tabs = [0, 1]
            tabs[browserID == 'com.google.Chrome' ? 'title' : 'name'] = () => names
            const w = { id: () => 7, tabs, minimized: () => false, miniaturized: () => false }
            const windows = () => [w]; windows.byId = () => w
            return { running: () => true, windows }
            """
        let script = PlayingTab.script.replacingOccurrences(of: "Application(id)", with: "(browserID => { \(fake) })(id)")
        var answer: Bool?, done = false
        Task { answer = await PlayingTab.ask(["show", browser, "7", tab, title], as: Bool.self, script: script); done = true }
        let limit = Date().addingTimeInterval(10)
        while !done, Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return answer
    }
    for browser in PlayingTab.browsers.sorted() {
        check("a title with accents is still the same tab in \(browser)", shows(browser, "Été à la mer - YouTube", tab: "1") == true)
        check("a tab that changed since isn't shown in \(browser)", shows(browser, "Été à la mer - YouTube", tab: "0") == false)
    }

    let opener = PlayerOpener(), chrome = "com.google.Chrome", safari = "com.apple.Safari"
    var opened: [String] = [], asked: [String] = [], answer = true, delay = Duration.zero
    opener.isRunning = { _ in true }
    opener.bringForward = { opened.append($0) }
    opener.reveal = { title, _ in asked.append(title); try? await Task.sleep(for: delay); return answer }
    opener.patience = .milliseconds(200)
    func wait(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
    func clear() { opened = []; asked = [] }

    opener.open("com.spotify.client", title: "Intro"); opener.open("org.mozilla.firefox", title: "Intro"); opener.open(chrome, title: "")
    check("other apps and empty titles open at once, without a search", opened == ["com.spotify.client", "org.mozilla.firefox", chrome] && asked.isEmpty)
    clear(); opener.isRunning = { _ in false }; opener.open(chrome, title: "Intro")
    check("a browser that was closed just opens", opened == [chrome] && asked.isEmpty)
    opener.isRunning = { _ in true }

    clear(); opener.open(chrome, title: "Intro"); wait(0.1)
    check("the browser comes forward once the tab is found", opened == [chrome] && asked == ["Intro"])
    wait(0.3)
    check("and only once", opened == [chrome])
    clear(); answer = false; opener.open(safari, title: "Intro"); wait(0.1)
    check("no tab, or no permission, still opens the browser", opened == [safari])

    clear(); delay = .milliseconds(500); answer = true
    opener.open(chrome, title: "One"); wait(0.05); opener.open(chrome, title: "Two"); wait(0.05)
    check("a second click while waiting is ignored", asked == ["One"] && opened.isEmpty)
    wait(0.2)
    check("a slow answer opens the browser anyway", opened == [chrome])
    wait(0.5)
    check("a late answer brings the tab forward", opened == [chrome, chrome])

    clear(); opener.open(chrome, title: "One"); wait(0.3); opener.open(chrome, title: "Two"); wait(0.9)
    check("a click after the wait replaces the search", asked == ["One", "Two"] && opened == [chrome, chrome, chrome])
    clear(); opener.open(chrome, title: "One"); wait(0.05); opener.open("com.spotify.client", title: "Intro"); wait(0.7)
    check("another app drops the search", opened == ["com.spotify.client"])

    print(failed == 0 ? "All playing tab checks passed." : "\(failed) failed."); exit(failed == 0 ? 0 : 1)
}
