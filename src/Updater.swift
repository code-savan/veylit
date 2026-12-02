// Veylit's built-in updater. No frameworks, no Apple account needed.
//
//  1. Once a day (and on demand) it asks GitHub for the latest release.
//  2. If it's newer, it downloads Veylit.dmg and Veylit.dmg.sig.
//  3. It checks the DMG against an Ed25519 signature made with the project's
//     private update key (scripts/sign_update.swift). Only builds signed with
//     that key are installed; anything else is refused.
//  4. It mounts the DMG, checks the app inside (bundle id, newer version,
//     intact code signature), then swaps it in when Veylit quits and relaunches.
//
// The update check sends nothing about you: it's a plain request to GitHub's
// public API.

import AppKit
import CryptoKit
import Observation

@MainActor @Observable
final class Updater {
    static let shared = Updater()

    /// Public half of the update signing key. The private half never leaves
    /// the maintainer's Mac (~/.veylit/update-signing-key).
    static let publicKey = "+lYPkOmN/f8/XrazY6+cKtyvmlowf8dD5/tR0WFh08M="
    static let repo = "code-savan/veylit"

    enum State: Equatable {
        case idle, checking, upToDate, available(String), downloading(Double), ready(String), failed(String)
    }

    var state: State = .idle
    var notes = ""
    var lastChecked: Date? = UserDefaults.standard.object(forKey: "updateLastChecked") as? Date
    @ObservationIgnored private var staged: URL?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var release: Release?

    struct Release { let version: String; let dmg: URL; let sig: URL; let notes: String; let page: URL? }

    static var currentVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }
    static var autoCheck: Bool { P.bool("updateAutoCheck", true) }
    static var autoInstall: Bool { P.bool("updateAutoDownload", true) }

    // MARK: schedule

    func start() {
        let t = Timer(timeInterval: 3600, repeats: true) { _ in MainActor.assumeIsolated { Updater.shared.checkIfDue() } }
        t.tolerance = 300
        RunLoop.main.add(t, forMode: .common)
        timer = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { self.checkIfDue() }
    }

    private func checkIfDue() {
        guard Updater.autoCheck else { return }
        if let last = lastChecked, Date().timeIntervalSince(last) < 20 * 3600 { return }
        check(userInitiated: false)
    }

    // MARK: check

    func check(userInitiated: Bool) {
        if case .checking = state { return }
        if case .downloading = state { return }
        if case .ready = state { return }
        state = .checking
        Task {
            do {
                let r = try await Updater.latestRelease()
                lastChecked = Date()
                UserDefaults.standard.set(lastChecked, forKey: "updateLastChecked")
                guard let r, Updater.isNewer(r.version, than: Updater.currentVersion) else {
                    state = userInitiated ? .upToDate : .idle
                    return
                }
                release = r
                notes = r.notes
                state = .available(r.version)
                if Updater.autoInstall || userInitiated { download() }
            } catch {
                state = userInitiated ? .failed(error.localizedDescription) : .idle
            }
        }
    }

    /// The feed: GitHub's latest release, or a test feed for development.
    static func latestRelease() async throws -> Release? {
        let feed = UserDefaults.standard.string(forKey: "updateFeedURL").flatMap(URL.init(string:))
            ?? URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!
        var req = URLRequest(url: feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Veylit/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        if (resp as? HTTPURLResponse)?.statusCode == 404 { return nil }
        guard (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw UpdateError.message("GitHub didn't answer. Try again later.") }
        guard json["draft"] as? Bool != true, json["prerelease"] as? Bool != true,
              let tag = json["tag_name"] as? String, let assets = json["assets"] as? [[String: Any]] else { return nil }
        func asset(_ name: String) -> URL? {
            assets.first { $0["name"] as? String == name }.flatMap { ($0["browser_download_url"] as? String).flatMap(URL.init(string:)) }
        }
        guard let dmg = asset("Veylit.dmg"), let sig = asset("Veylit.dmg.sig") else { return nil }
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        return Release(version: version, dmg: dmg, sig: sig, notes: json["body"] as? String ?? "",
                       page: (json["html_url"] as? String).flatMap(URL.init(string:)))
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    // MARK: download and verify

    func download() {
        guard let r = release else { return }
        state = .downloading(0)
        Task {
            do {
                let dir = try Updater.workDir()
                let sigData = try await Updater.fetch(r.sig, maxBytes: 4096)
                let dmgURL = dir.appendingPathComponent("Veylit-\(r.version).dmg")
                try await Updater.fetchFile(r.dmg, to: dmgURL) { p in Task { @MainActor in Updater.shared.state = .downloading(p) } }
                guard Updater.verify(file: dmgURL, signature: sigData) else {
                    try? FileManager.default.removeItem(at: dmgURL)
                    throw UpdateError.message("The download didn't match Veylit's signature, so it wasn't installed.")
                }
                let app = try await Updater.extract(dmgURL, into: dir, expecting: r.version)
                staged = app
                state = .ready(r.version)
                LiveCenter.shared.post(title: "Veylit \(r.version) is ready", detail: "It installs the next time Veylit restarts.", kind: "download", notify: false)
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }

    static func workDir() throws -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Veylit/Updates", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return dir
    }

    static func fetch(_ url: URL, maxBytes: Int) async throws -> Data {
        let (data, resp) = try await URLSession.shared.data(from: url)
        guard (resp as? HTTPURLResponse)?.statusCode == 200, data.count <= maxBytes else { throw UpdateError.message("Couldn't download the update.") }
        return data
    }

    /// Downloads to disk with the system's download task (progress via KVO).
    static func fetchFile(_ url: URL, to dest: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let (tmp, resp): (URL, URLResponse) = try await withCheckedThrowingContinuation { c in
            let task = URLSession.shared.downloadTask(with: url) { tmp, resp, error in
                if let error { c.resume(throwing: error); return }
                guard let tmp, let resp else { c.resume(throwing: UpdateError.message("Couldn't download the update.")); return }
                // The temporary file is deleted when this handler returns, so move it now.
                let keep = dest.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
                do { try FileManager.default.moveItem(at: tmp, to: keep); c.resume(returning: (keep, resp)) }
                catch { c.resume(throwing: error) }
            }
            let observation = task.progress.observe(\.fractionCompleted) { p, _ in progress(p.fractionCompleted) }
            objc_setAssociatedObject(task, &progressKey, observation, .OBJC_ASSOCIATION_RETAIN)
            task.resume()
        }
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { try? FileManager.default.removeItem(at: tmp); throw UpdateError.message("Couldn't download the update.") }
        let size = (try? FileManager.default.attributesOfItem(atPath: tmp.path)[.size] as? Int) ?? 0
        guard size > 0, size < 500_000_000 else { try? FileManager.default.removeItem(at: tmp); throw UpdateError.message("The update is unexpectedly large.") }
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tmp, to: dest)
        progress(1)
    }

    /// Ed25519 over the whole DMG. The .sig file holds the base64 signature.
    static func verify(file: URL, signature sigData: Data) -> Bool {
        guard let keyData = Data(base64Encoded: publicKey),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
              let sigText = String(data: sigData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let sig = Data(base64Encoded: sigText),
              let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return false }
        return key.isValidSignature(sig, for: data)
    }

    /// Mounts the DMG and copies out Veylit.app after checking it.
    static func extract(_ dmg: URL, into dir: URL, expecting version: String) async throws -> URL {
        let mount = dir.appendingPathComponent("mnt")
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        try run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path])
        defer { _ = try? run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) }
        let source = mount.appendingPathComponent("Veylit.app")
        guard let info = NSDictionary(contentsOf: source.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
              let v = info["CFBundleShortVersionString"] as? String, v == version, isNewer(v, than: currentVersion)
        else { throw UpdateError.message("The update wasn't a newer Veylit.") }
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", source.path])
        let staged = dir.appendingPathComponent("Veylit.app")
        try run("/usr/bin/ditto", [source.path, staged.path])
        return staged
    }

    @discardableResult
    static func run(_ tool: String, _ args: [String]) throws -> String {
        let p = Process(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
        let out = Pipe(); p.standardOutput = out; p.standardError = out
        try p.run(); p.waitUntilExit()
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        guard p.terminationStatus == 0 else { throw UpdateError.message("Update step failed (\((tool as NSString).lastPathComponent)).") }
        return text
    }

    // MARK: install

    @ObservationIgnored private var installing = false

    /// Swaps the staged app in after Veylit quits, then (optionally) opens it.
    func installAndRelaunch(relaunch: Bool = true) {
        guard let staged, !installing else { return }
        let dest = Bundle.main.bundleURL
        guard FileManager.default.isWritableFile(atPath: dest.deletingLastPathComponent().path) else {
            // Can't write next to the app (e.g. installed by another user): open the DMG instead.
            NSWorkspace.shared.activateFileViewerSelecting([staged])
            state = .failed("Veylit can't replace itself here. Drag the new Veylit into Applications.")
            return
        }
        let script = """
        #!/bin/sh
        # Wait for Veylit to quit, swap in the new version, keep the old one if anything fails.
        while /bin/kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done
        DEST="$1"; NEW="$2"
        /bin/rm -rf "$DEST.old"
        if /bin/mv "$DEST" "$DEST.old" && /usr/bin/ditto "$NEW" "$DEST"; then
          /bin/rm -rf "$DEST.old" "$NEW"
        else
          /bin/rm -rf "$DEST"; /bin/mv "$DEST.old" "$DEST"
        fi
        [ "$3" = "relaunch" ] && /usr/bin/open "$DEST"
        exit 0
        """
        let scriptURL = staged.deletingLastPathComponent().appendingPathComponent("install.sh")
        do {
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = [scriptURL.path, dest.path, staged.path, relaunch ? "relaunch" : "quit"]
            try p.run()
            installing = true
            if relaunch { NSApp.terminate(nil) }
        } catch {
            NSLog("Veylit updater: couldn't start installer: \(error)")
            state = .failed("Couldn't start the installer.")
        }
    }

    /// If an update is staged when Veylit quits, swap it in (no relaunch).
    func installOnQuitIfReady() {
        if let path = UserDefaults.standard.string(forKey: "updateDebugLog") {
            try? "quit state=\(state) staged=\(staged?.path ?? "none") auto=\(Updater.autoInstall) installing=\(installing)\n".write(toFile: path, atomically: true, encoding: .utf8)
        }
        guard case .ready = state, staged != nil, Updater.autoInstall, !installing else { return }
        installAndRelaunch(relaunch: false)
    }
}

nonisolated(unsafe) private var progressKey: UInt8 = 0

enum UpdateError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let m) = self { return m }; return nil }
}
