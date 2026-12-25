// Where a copy came from: the page's title and address, or the file and page number.
// Nothing here touches the system, so all of it can be tested. ClipLook.swift does the asking.

import Foundation

struct ClipSource: Codable, Equatable {
    var title: String?
    var url: String?
    var file: String?
    var page: Int?

    var isEmpty: Bool { title == nil && url == nil && file == nil }
    var fileName: String? { file.map { ($0 as NSString).lastPathComponent } }
    var host: String? {
        guard let url, let h = URLComponents(string: url)?.host else { return nil }
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }
    /// The best short name for it.
    var name: String { fileName ?? title ?? host ?? "Unknown" }
    /// What goes beside the name, when it says something new.
    var detail: String? {
        if let page { return "p. \(page)" }
        return host == name ? nil : host
    }

    // MARK: tidying what apps report

    private static let browsers: [String: [String]] = [
        "com.apple.Safari": [], "com.google.Chrome": ["Google Chrome"], "com.microsoft.edgemac": ["Microsoft Edge", "Microsoft\u{200B} Edge"],
        "com.brave.Browser": ["Brave"], "org.mozilla.firefox": ["Mozilla Firefox", "Firefox"], "company.thebrowser.Browser": ["Arc"],
        "com.vivaldi.Vivaldi": ["Vivaldi"], "com.operasoftware.Opera": ["Opera"], "ai.perplexity.comet": ["Comet"], "org.chromium.Chromium": ["Chromium"],
    ]
    static func isBrowser(_ app: String?) -> Bool { app.map { browsers[$0] != nil } ?? false }

    /// nil when there's nothing worth keeping, or the window is a private one.
    static func from(app: String?, title: String?, address: String?) -> ClipSource? {
        if isPrivate(title) { return nil }
        let s = ClipSource(title: tidy(title, app: app), url: web(address), file: path(address), page: page(title))
        return s.isEmpty ? nil : s
    }

    /// "Page - Google Chrome - Work" becomes "Page".
    static func tidy(_ raw: String?, app: String?) -> String? {
        guard var t = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        for name in app.flatMap({ browsers[$0] }) ?? [] {
            for dash in [" - ", " — ", " – "] {
                if let cut = t.range(of: dash + name, options: .backwards) { t = String(t[..<cut.lowerBound]) }
            }
        }
        return t.isEmpty ? nil : t
    }

    static func isPrivate(_ title: String?) -> Bool {
        guard let title else { return false }
        return ["(Incognito)", "InPrivate", "Private Browsing", "(Private)"].contains { title.contains($0) }
    }

    /// Drops tracking codes and any user name or password. nil for anything that isn't a web page.
    static func web(_ raw: String?) -> String? {
        guard let raw, var c = URLComponents(string: raw), let scheme = c.scheme?.lowercased(),
              ["http", "https"].contains(scheme), c.host?.isEmpty == false else { return nil }
        c.user = nil; c.password = nil
        if let items = c.queryItems {
            let tracking: Set<String> = ["fbclid", "gclid", "igshid", "mc_cid", "mc_eid", "msclkid", "yclid"]
            let kept = items.filter { !tracking.contains($0.name.lowercased()) && !$0.name.lowercased().hasPrefix("utm_") }
            if kept.count != items.count { c.queryItems = kept.isEmpty ? nil : kept }
        }
        return c.string
    }

    static func path(_ raw: String?) -> String? {
        guard let raw, let u = URL(string: raw), u.isFileURL, !u.path.isEmpty, u.path != "/" else { return nil }
        return u.path
    }

    /// Preview and others put "Page 3 of 10" in the window's title.
    static func page(_ title: String?) -> Int? {
        guard let title, let r = title.range(of: #"\bpage\s+\d+\s+of\s+\d+"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        return title[r].split(whereSeparator: { !$0.isNumber }).first.flatMap { Int($0) }
    }

    // MARK: writing it out

    /// The words in quotes, with where they came from underneath.
    func quoted(_ text: String) -> String {
        var parts = [name]
        if let page { parts.append("p. \(page)") }
        if let url, url != name { parts.append(url) }
        return "“" + text.trimmingCharacters(in: .whitespacesAndNewlines) + "”\n— " + parts.joined(separator: ", ")
    }

    /// A starting point for a reference. There's no author or year, because the clipboard doesn't know them.
    func reference(copied date: Date, zone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB"); f.timeZone = zone; f.dateFormat = "d MMMM yyyy"
        let day = f.string(from: date)
        guard let url else { return name + (page.map { ", p. \($0)" } ?? "") + " (copied \(day))." }
        var parts = [name]
        if let host, host != name { parts.append(host) }
        return parts.joined(separator: ". ") + ". \(url) (accessed \(day))."
    }
}
