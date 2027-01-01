// Veylit's built-in updater. No frameworks, no Apple account needed.
//
//  1. Once a day (and on demand) it asks GitHub for the latest release.
//  2. If it's newer, it downloads Veylit.dmg and Veylit.dmg.sig.
//  3. It checks the DMG against an Ed25519 signature made with the project's
//     private update key (scripts/sign_update.swift). Only builds signed with
//     that key are installed; anything else is refused.
//  4. It mounts the DMG, checks the app inside (bundle id, newer version,
//     intact code signature) and keeps it ready.
//  5. It swaps the new version in and reopens when you're away from the Mac, when
//     you click Restart to Update, or when Veylit quits, whichever comes first.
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
    nonisolated static let publicKey = "+lYPkOmN/f8/XrazY6+cKtyvmlowf8dD5/tR0WFh08M="
    static let repo = "code-savan/veylit"

    enum State: Equatable {
        case idle, checking, upToDate, available(String), downloading(Double), ready(String), failed(String)
    }

    var state: State = .idle
    var notes = ""
    var lastChecked: Date? = UserDefaults.standard.object(forKey: "updateLastChecked") as? Date
    @ObservationIgnored private var staged: URL?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var awayTimer: Timer?
    @ObservationIgnored private var release: Release?

    struct Release { let version: String; let dmg: URL; let sig: URL; let notes: String; let page: URL? }

    nonisolated static var currentVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }
    static var autoCheck: Bool { P.bool("updateAutoCheck", true) }
    static var autoInstall: Bool { P.bool("updateAutoDownload", true) }

    // MARK: schedule

    func start() {
        let t = Timer(timeInterval: 3600, repeats: true) { _ in MainActor.assumeIsolated { Updater.shared.checkIfDue() } }
        t.tolerance = 300
        RunLoop.main.add(t, forMode: .common)
        timer = t
        resume()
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

    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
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
                try await Updater.fetchFile(r.dmg, to: dmgURL) { p in Task { @MainActor in Updater.shared.progressed(p) } }
                guard await Updater.verified(dmgURL, sigData) else {
                    try? FileManager.default.removeItem(at: dmgURL)
                    throw UpdateError.message("The download didn't match Veylit's signature, so it wasn't installed.")
                }
                // Kept beside the download, so a restart can check it again and carry on.
                try sigData.write(to: dmgURL.appendingPathExtension("sig"))
                let app = try await Updater.extract(dmgURL, into: dir, expecting: r.version)
                ready(app, r.version)
                LiveCenter.shared.post(title: "Veylit \(r.version) is ready", detail: Updater.autoInstall ? "It installs by itself when you're away." : "Install it from Settings › General.", kind: "download", notify: false)
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }

    /// Progress arrives as separate tasks, and the last one can land after the update is
    /// ready (or has failed). It must never put the state back to "downloading".
    func progressed(_ p: Double) {
        guard case .downloading = state else { return }
        state = .downloading(p)
    }

    private func ready(_ app: URL, _ version: String) {
        staged = app
        state = .ready(version)
        guard awayTimer == nil else { return }
        let t = Timer(timeInterval: 60, repeats: true) { _ in MainActor.assumeIsolated { Updater.shared.installIfAway() } }
        t.tolerance = 15
        RunLoop.main.add(t, forMode: .common)
        awayTimer = t
    }

    /// Picks up an update that was downloaded before Veylit last closed, and checks it
    /// again from scratch. Anything old or incomplete is cleared.
    private func resume() {
        let dir = P.support("Updates")
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        let found = files.first { $0.pathExtension == "dmg" && Updater.isNewer(Updater.version(of: $0), than: Updater.currentVersion) }
        guard let dmg = found, let sig = try? Data(contentsOf: dmg.appendingPathExtension("sig")) else { Updater.clear(dir); return }
        let version = Updater.version(of: dmg)
        state = .checking
        Task {
            do {
                guard await Updater.verified(dmg, sig) else { throw UpdateError.message("The saved update is damaged.") }
                try? FileManager.default.removeItem(at: dir.appendingPathComponent("Veylit.app"))
                ready(try await Updater.extract(dmg, into: dir, expecting: version), version)
            } catch {
                Updater.clear(dir)
                state = .idle
            }
        }
    }

    nonisolated static func version(of dmg: URL) -> String {
        dmg.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "Veylit-", with: "")
    }

    nonisolated private static func verified(_ dmg: URL, _ sig: Data) async -> Bool { verify(file: dmg, signature: sig) }

    /// Empties the folder, letting go of a disk image left mounted by a crash.
    private static func clear(_ dir: URL) {
        let mount = dir.appendingPathComponent("mnt")
        if FileManager.default.fileExists(atPath: mount.appendingPathComponent("Veylit.app").path) {
            _ = try? run("/usr/bin/hdiutil", ["detach", mount.path, "-force"])
        }
        try? FileManager.default.removeItem(at: dir)
    }

    static func workDir() throws -> URL {
        let dir = P.support("Updates")
        clear(dir)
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
    nonisolated static func verify(file: URL, signature sigData: Data) -> Bool {
        guard let keyData = Data(base64Encoded: publicKey),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
              let sigText = String(data: sigData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let sig = Data(base64Encoded: sigText),
              let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return false }
        return key.isValidSignature(sig, for: data)
    }

    /// Mounts the DMG and copies out Veylit.app after checking it.
    nonisolated static func extract(_ dmg: URL, into dir: URL, expecting version: String) async throws -> URL {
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
    nonisolated static func run(_ tool: String, _ args: [String]) throws -> String {
        let p = Process(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
        let out = Pipe(); p.standardOutput = out; p.standardError = out
        try p.run(); p.waitUntilExit()
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        guard p.terminationStatus == 0 else { throw UpdateError.message("Update step failed (\((tool as NSString).lastPathComponent)).") }
        return text
    }

    // MARK: install

    @ObservationIgnored private var installing = false

    /// Swaps the new version in, then (optionally) quits and opens it.
    /// The swap happens first, in one step, while Veylit is still here to notice a problem:
    /// if it fails, the current version stays put and keeps running.
    func installAndRelaunch(relaunch: Bool = true) {
        guard let staged, !installing else { return }
        let dest = Bundle.main.bundleURL
        installing = true
        do { try Updater.swap(staged, into: dest) } catch {
            NSLog("Veylit updater: couldn't install: \(error)")
            installing = false
            awayTimer?.invalidate(); awayTimer = nil      // don't keep trying on its own
            state = .failed("Veylit can't replace itself here. Drag the new Veylit into Applications.")
            if relaunch, !quietly { NSWorkspace.shared.activateFileViewerSelecting([staged]) }
            return
        }
        self.staged = nil
        try? FileManager.default.removeItem(at: staged.deletingLastPathComponent())
        guard relaunch else { return }
        // Opens the new version once this one has gone, without taking focus.
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while /bin/kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.1; done; exec /usr/bin/open -g \"$1\"", "sh", dest.path]
        do { try p.run(); NSApp.terminate(nil) }
        catch { NSLog("Veylit updater: couldn't reopen: \(error)") }   // the new version is in place for next time
    }

    /// Puts `new` where `dest` is. Both exist at every moment, so a shutdown or a crash
    /// halfway can't leave the Mac without Veylit.
    nonisolated static func swap(_ new: URL, into dest: URL) throws {
        let fm = FileManager.default
        if renamex_np(new.path, dest.path, UInt32(RENAME_SWAP)) == 0 { try? fm.removeItem(at: new); return }
        // Another disk, or an app another user installed: copy it next to the old one first.
        let near = dest.deletingLastPathComponent().appendingPathComponent(".Veylit-\(UUID().uuidString).app")
        defer { try? fm.removeItem(at: near) }
        try fm.copyItem(at: new, to: near)
        if renamex_np(near.path, dest.path, UInt32(RENAME_SWAP)) == 0 { return }
        // A disk that can't swap in one step.
        let old = near.appendingPathExtension("old")
        try fm.moveItem(at: dest, to: old)
        do { try fm.moveItem(at: near, to: dest) } catch { try fm.moveItem(at: old, to: dest); throw error }
        try? fm.removeItem(at: old)
    }

    /// If an update is staged when Veylit quits, swap it in (no relaunch).
    func installOnQuitIfReady() {
        guard case .ready = state, Updater.autoInstall else { return }
        installAndRelaunch(relaunch: false)
    }

    // MARK: install while you're away

    @ObservationIgnored private var quietly = false

    func installIfAway() {
        guard case .ready = state, Updater.autoInstall, !installing else { return }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        guard Updater.isAway(idle: idle, locked: LockCards.isLocked, playing: MediaModel.shared.playing, busy: Updater.busy) else { return }
        quietly = true
        installAndRelaunch()
        quietly = false
    }

    /// Reopening takes a second or two. Nobody should ever see it happen: five minutes without
    /// touching the Mac, a locked screen, or half an hour if something is playing (a film, say).
    nonisolated static func isAway(idle: TimeInterval, locked: Bool, playing: Bool, busy: Bool) -> Bool {
        !busy && (locked || idle >= (playing ? 1800 : 300))
    }

    /// Anything reopening would interrupt or forget.
    private static var busy: Bool {
        let a = Activities.shared, d = DropModel.shared, l = LiveCenter.shared
        return a.running || a.completed || a.awake || a.privacy
            || d.activeTransfer != nil || d.link != nil || d.phoneInvite != nil || !d.staged.isEmpty
            || l.alarmRinging || !l.activities.isEmpty
            || IslandModel.shared.mode == .expanded
            || NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.titled) }
            || NoteWindow.shared.isOpen
    }
}

nonisolated(unsafe) private var progressKey: UInt8 = 0

enum UpdateError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let m) = self { return m }; return nil }
}
