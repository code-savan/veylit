// Opens what's playing where it plays: the app, and in Chrome or Safari the very tab.
//
// macOS names the app and the song but not the page, so the tab is found by its title.
// Titles are read on a click, and for the site's icon (SiteIcon.swift) once macOS has allowed it.

import AppKit

enum PlayingTab {
    struct Window: Decodable { let id: String, titles: [String] }
    struct Place: Equatable { let window: String, tab: Int, title: String }
    private enum Match: Int { case whole, start, inside }

    static let browsers: Set = ["com.google.Chrome", "com.apple.Safari"]

    /// The closest title, then the frontmost window. Windows come front to back.
    static func find(_ title: String, in windows: [Window]) -> Place? {
        var best: (match: Match, place: Place)?
        for window in windows {
            for (index, name) in window.titles.enumerated() {
                guard let match = match(title, name), match.rawValue < best?.match.rawValue ?? .max else { continue }
                best = (match, Place(window: window.id, tab: index, title: name))
            }
        }
        return best?.place
    }

    private static func match(_ title: String, _ tab: String) -> Match? {
        let wanted = tidy(title), name = tidy(tab)
        guard !wanted.isEmpty else { return nil }
        // Sites put unread counts first, as in "(3) Song - YouTube".
        let uncounted = name.replacing(#/^\(\d+\) /#, with: "")
        if [name, uncounted].contains(where: { isWhole(wanted, $0) }) { return .whole }
        if name.hasPrefix(wanted) || uncounted.hasPrefix(wanted) { return .start }
        return name.contains(wanted) ? .inside : nil
    }

    private static func isWhole(_ wanted: String, _ name: String) -> Bool {
        guard name.hasPrefix(wanted) else { return false }
        let rest = name.dropFirst(wanted.count)
        return rest.isEmpty || ["- ", "– ", "— ", "| ", "• ", "· "].contains { rest.hasPrefix(" " + $0) }
    }

    private static func tidy(_ s: String) -> String { s.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    // MARK: talking to the browser

    /// Brings the tab to the front of its browser. False if it isn't there, or macOS said no.
    static func reveal(_ title: String, in browser: String) async -> Bool {
        guard let windows = await ask(["list", browser], as: [Window].self), let place = find(title, in: windows), !Task.isCancelled else { return false }
        guard await ask(["show", browser, place.window, String(place.tab), place.title], as: Bool.self) == true else { return false }
        await SiteIcons.shared.look(browser, title: title)
        return true
    }

    /// The home page of the site a tab is on.
    static func site(_ title: String, in browser: String) async -> URL? {
        guard let windows = await ask(["list", browser], as: [Window].self), let place = find(title, in: windows),
              let address = await ask(["address", browser, place.window, String(place.tab), place.title], as: String.self) else { return nil }
        return SiteIcon.home(of: address)
    }

    /// Whether a tab with this title is still there. False without permission.
    static func isOpen(_ title: String, in browser: String) async -> Bool {
        guard browsers.contains(browser), await isAllowed(browser), let windows = await ask(["list", browser], as: [Window].self) else { return false }
        return find(title, in: windows) != nil
    }

    /// Whether macOS already lets Veylit control the browser. Never asks.
    static func isAllowed(_ browser: String) async -> Bool {
        await Task.detached {
            let target = NSAppleEventDescriptor(bundleIdentifier: browser)
            return AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, false) == noErr
        }.value
    }

    /// How long a permission question may stay unanswered.
    private static let limit: TimeInterval = 60

    /// Runs outside Veylit, so an unanswered permission question never freezes the app.
    static func ask<T: Decodable & Sendable>(_ args: [String], as: T.Type, script: String = script) async -> T? {
        let p = Process()
        return await withTaskCancellationHandler {
            await Task.detached(priority: .userInitiated) {
                let out = Pipe()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                p.arguments = ["-l", "JavaScript", "-e", script] + args
                p.standardOutput = out; p.standardError = FileHandle.nullDevice
                guard (try? p.run()) != nil else { return nil }
                DispatchQueue.global().asyncAfter(deadline: .now() + limit) { if p.isRunning { p.terminate() } }
                let data = out.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                return p.terminationStatus == 0 ? try? JSONDecoder().decode(T.self, from: data) : nil
            }.value
        } onCancel: { if p.isRunning { p.terminate() } }
    }

    static let script = """
    function run([verb, id, ...a]) {
      const browser = Application(id), chrome = id == 'com.google.Chrome'
      if (!browser.running()) return verb == 'list' ? '[]' : 'false'
      const titles = w => (chrome ? w.tabs.title() : w.tabs.name()).map(t => t || '')
      if (verb == 'list') {
        return JSON.stringify(browser.windows().flatMap(w => { try { return [{ id: String(w.id()), titles: titles(w) }] } catch (e) { return [] } }))
      }
      const w = browser.windows.byId(chrome ? a[0] : Number(a[0])), tab = Number(a[1])
      // Accents reach a script split from their letters.
      if (titles(w)[tab].normalize() != a[2].normalize()) return 'false'
      if (verb == 'address') return JSON.stringify(chrome && w.mode() == 'incognito' ? '' : w.tabs[tab].url() || '')
      const docked = chrome ? 'minimized' : 'miniaturized'
      if (w[docked]()) w[docked] = false
      if (chrome) w.activeTabIndex = tab + 1
      else w.currentTab = w.tabs[tab]
      w.index = 1
      return 'true'
    }
    """
}

@MainActor
final class PlayerOpener {
    static let shared = PlayerOpener()

    /// After this the browser opens anyway.
    var patience: Duration = .seconds(3)
    var isRunning: (String) -> Bool = { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }
    var reveal: (_ title: String, _ browser: String) async -> Bool = PlayingTab.reveal
    var bringForward: (String) -> Void = { app in
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) else { return }
        IslandController.shared?.collapse()
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// The browser a click is still waiting for.
    private var waiting: String?
    private var search: Task<Void, Never>?
    private var timer: Task<Void, Never>?

    func open(_ app: String, title: String) {
        guard waiting != app else { return }
        search?.cancel(); timer?.cancel(); waiting = nil
        guard PlayingTab.browsers.contains(app), !title.isEmpty, isRunning(app) else { return bringForward(app) }
        waiting = app
        timer = Task {
            try? await Task.sleep(for: patience)
            guard !Task.isCancelled else { return }
            waiting = nil
            bringForward(app)
        }
        search = Task {
            let found = await reveal(title, app)
            guard !Task.isCancelled else { return }
            timer?.cancel()
            if found || waiting == app { bringForward(app) }
            waiting = nil
        }
    }
}
