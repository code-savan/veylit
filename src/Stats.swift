// Anonymous usage count, so we know how many Macs run Veylit.
//
// What is sent, at most once a day (plus once on first launch and once after
// an update), to TelemetryDeck (telemetrydeck.com):
//   - a random install ID made on this Mac, hashed (SHA-256) before it leaves,
//     and hashed again with a salt by TelemetryDeck before it's stored
//   - the event name (firstLaunch, updated, active)
//   - Veylit's version, the macOS version, the chip (Apple silicon or Intel)
//     and whether it was installed with Homebrew
// Nothing else: no name, no email, no files, no apps, no music, no IP stored.
//
// Turn it off in Settings › Privacy & Lock Screen, or:
//   defaults write app.veylit.mac shareAnonymousStats -bool NO

import CryptoKit
import Foundation

@MainActor
final class Stats {
    static let shared = Stats()

    /// TelemetryDeck app ID for the Mac app. Empty means nothing is ever sent.
    nonisolated static let appID = "CAD4ECDC-A759-4BEB-BD7E-6C8570401EF0"
    nonisolated static let endpoint = URL(string: "https://nom.telemetrydeck.com/v2/namespace/com.codesavan/")!

    static var enabled: Bool { !appID.isEmpty && P.bool("shareAnonymousStats", true) }
    /// Marks this Mac's signals as test data (for the maintainer's own Macs).
    static var testMode: Bool { P.bool("statsTestMode", false) }

    private let session = UUID().uuidString
    private var timer: Timer?
    private var sending = false

    func start() {
        let t = Timer(timeInterval: 3600, repeats: true) { _ in MainActor.assumeIsolated { Stats.shared.tick() } }
        t.tolerance = 300
        RunLoop.main.add(t, forMode: .common)
        timer = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { self.tick() }
    }

    /// Sends whatever is due. Each event is marked done only once it's accepted,
    /// so an offline Mac catches up later instead of being missed.
    func tick() {
        guard Stats.enabled, !sending else { return }
        let d = P.defaults
        var due: [(String, [String: String])] = []

        if !d.bool(forKey: "statsFirstSent") {
            // Someone who ran 2.2 or earlier already has update-check history.
            if d.object(forKey: "updateLastChecked") != nil {
                due.append(("Veylit.updated", ["fromVersion": "2.2.0 or earlier"]))
            } else {
                due.append(("Veylit.firstLaunch", [:]))
            }
        } else if let last = d.string(forKey: "statsLastVersion"), last != Updater.currentVersion {
            due.append(("Veylit.updated", ["fromVersion": last]))
        }
        if let last = d.object(forKey: "statsLastActive") as? Date, Date().timeIntervalSince(last) < 20 * 3600 {
            // already counted today
        } else {
            due.append(("Veylit.active", [:]))
        }
        guard !due.isEmpty else { return }

        let body = due.map { Stats.signal(type: $0.0, extra: $0.1, installID: installID, session: session, test: Stats.testMode) }
        sending = true
        Task {
            let ok = await Stats.post(body)
            sending = false
            guard ok else { return }
            d.set(true, forKey: "statsFirstSent")
            d.set(Updater.currentVersion, forKey: "statsLastVersion")
            if due.contains(where: { $0.0 == "Veylit.active" }) { d.set(Date(), forKey: "statsLastActive") }
        }
    }

    private var installID: String {
        if let id = P.defaults.string(forKey: "statsInstallID") { return id }
        let id = UUID().uuidString
        P.set(id, "statsInstallID")
        return id
    }

    // MARK: wire format (TelemetryDeck ingest v2)

    nonisolated static func signal(type: String, extra: [String: String], installID: String, session: String, test: Bool) -> [String: Any] {
        var payload: [String: String] = [
            "appVersion": appVersion,
            "systemVersion": systemVersion,
            "architecture": architecture,
            "installedWith": installedWithHomebrew ? "homebrew" : "download",
        ]
        payload.merge(extra) { $1 }
        return [
            "appID": appID,
            "clientUser": hash(installID),
            "sessionID": session,
            "type": type,
            "isTestMode": test,
            "payload": payload,
        ]
    }

    nonisolated static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    nonisolated static func hash(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static var systemVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion)"
    }

    nonisolated static var architecture: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "x86_64"
        #endif
    }

    nonisolated static var installedWithHomebrew: Bool {
        ["/opt/homebrew/Caskroom/veylit", "/usr/local/Caskroom/veylit"].contains { FileManager.default.fileExists(atPath: $0) }
    }

    nonisolated static func post(_ signals: [[String: Any]]) async -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: signals) else { return false }
        var req = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.httpBody = data
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        guard let (_, resp) = try? await URLSession(configuration: config).data(for: req) else { return false }
        return (resp as? HTTPURLResponse)?.statusCode == 200
    }
}
