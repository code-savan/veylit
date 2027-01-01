// Veylit Drop — the model behind the island: finds PCs and phones, picks the
// fastest way to reach each one, runs and reports transfers, keeps history.
//
// Transport order for Windows PCs (automatic):
//   1. Nearby sharing over the local network (Wi-Fi/Ethernet, TCP)  — fast
//   2. Nearby sharing over Bluetooth, moving to Wi-Fi when Windows can — slow
//      if it can't move
// Both end in Windows' own Accept/Decline prompt. Veylit only falls back from
// 1 to 2 if the PC couldn't be reached at all, never after the person on the
// PC has been asked. Bluetooth file transfer (OBEX) and the download link need
// a step on the PC, so they are only used when chosen.
//
// Android phones have one way in, Quick Share over the local network. A phone
// is in sight while its Quick Share screen is open, or once it has scanned the
// code Veylit shows (`invitePhone`), and then the send starts by itself.

import AppKit
import SwiftUI
import Observation
import CoreBluetooth
import Network
import IOBluetooth
import QuickLookThumbnailing

enum DropMethod: String, Codable, CaseIterable, Identifiable {
    case wifi, bluetooth, bluetoothPush, link, quickShare
    var id: String { rawValue }
    var title: String {
        switch self {
        case .wifi: return "Wi-Fi"
        case .bluetooth: return "Bluetooth"
        case .bluetoothPush: return "Bluetooth file transfer"
        case .link: return "Download link"
        case .quickShare: return "Quick Share"
        }
    }
    var short: String {
        switch self {
        case .wifi: return "Wi-Fi"
        case .bluetooth: return "Bluetooth"
        case .bluetoothPush: return "Bluetooth · slow"
        case .link: return "Link"
        case .quickShare: return "Wi-Fi"
        }
    }
    var symbol: String {
        switch self {
        case .wifi, .quickShare: return "wifi"
        case .bluetooth, .bluetoothPush: return "antenna.radiowaves.left.and.right"
        case .link: return "link"
        }
    }
    /// Goes over the local network, straight to the device.
    var fast: Bool { self == .wifi || self == .quickShare }
}

enum DropPreference: String, CaseIterable, Identifiable {
    case automatic, wifi, bluetooth
    var id: String { rawValue }
    var title: String {
        switch self {
        case .automatic: return "Automatic (fastest)"
        case .wifi: return "Wi-Fi and Ethernet only"
        case .bluetooth: return "Bluetooth only"
        }
    }
}

extension P {
    static var dropAutoDiscover: Bool { bool("dropAutoDiscover", true) }
    static var dropPreference: DropPreference { DropPreference(rawValue: defaults.string(forKey: "dropPreference") ?? "") ?? .automatic }
    static var dropBluetoothPush: Bool { bool("dropBluetoothPush", true) }
    static var dropLink: Bool { bool("dropLink", true) }
    /// The test copy shows how fast the PC asks for data, and can try sending ahead.
    static let testCopy = Bundle.main.bundleIdentifier?.hasSuffix(".test") == true
    /// Where Veylit keeps its own files. A test copy gets a folder of its own, so it never touches real notes or clipboard history.
    /// Test copies and test programs keep to a folder of their own.
    private static let realApp = Bundle.main.bundleIdentifier == "app.veylit.mac"
    nonisolated(unsafe) static var supportRoot: URL?   // set by tests
    static func support(_ name: String) -> URL {
        if let supportRoot { return supportRoot.appendingPathComponent(name, isDirectory: true) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("\(realApp ? "Veylit" : "Veylit Test")/\(name)", isDirectory: true)
    }
    static var dropSendAhead: Bool { testCopy && bool("dropSendAhead", false) }
    static var dropLinkMinutes: Double { double("dropLinkMinutes", 15) }
    static var dropNotify: Bool { bool("dropNotify", true) }
    static var dropKeepHistory: Bool { bool("dropKeepHistory", true) }
}

extension Ink {
    static let drop = Color(red: 0.30, green: 0.62, blue: 1.0)
}

// MARK: - Devices

struct DropDevice: Identifiable, Equatable {
    let id: String
    var name: String
    var cdpType: Int?
    var lanAddress: String?
    var lanPort: UInt16 = CDP.tcpPort
    var beaconAddress: String?
    var pairedAddress: String?
    /// Set for a device found through Quick Share, which has none of the above.
    var phone: Phone?
    var seenOnLAN = Date.distantPast
    var seenOnBluetooth = Date.distantPast

    struct Phone: Equatable { var endpoint: NWEndpoint, kind: QuickShareAdvert.Kind }

    static func key(_ name: String) -> String { "pc:" + name.lowercased().trimmingCharacters(in: .whitespaces) }

    init(id: String, name: String) { self.id = id; self.name = name }

    /// Phones pick a new ID each time they show themselves, so two with the
    /// same name stay apart.
    init(phone id: String, name: String, kind: QuickShareAdvert.Kind, endpoint: NWEndpoint) {
        self.init(id: "phone:" + id, name: name)
        phone = Phone(endpoint: endpoint, kind: kind)
    }

    var isPhone: Bool { phone != nil }
    /// What the device is remembered by.
    var memoryKey: String { isPhone ? "phone:" + name.lowercased() : id }

    var nearbyMethods: [DropMethod] {
        if isPhone { return [.quickShare] }
        var m: [DropMethod] = []
        if lanAddress != nil { m.append(.wifi) }
        if beaconAddress != nil { m.append(.bluetooth) }
        return m
    }
    var methods: [DropMethod] { nearbyMethods + (pairedAddress != nil ? [.bluetoothPush] : []) }

    /// What the device said it is. Only CDP self-reports a type; a paired
    /// Bluetooth computer could be anything.
    var kind: String {
        if let phone { return phone.kind.label }
        if let t = cdpType { return DropDeviceInfo.describe(type: t).label }
        return "Paired computer"
    }
    var symbol: String { phone?.kind.symbol ?? cdpType.map { DropDeviceInfo.describe(type: $0).symbol } ?? "desktopcomputer" }
    var fast: Bool { lanAddress != nil || isPhone }
}

struct RememberedDevice: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var cdpType: Int?
    var lastMethod: DropMethod
    var lastUsed: Date
    var fingerprint: String?
    /// Last network address the PC answered on; probed directly next time.
    var lastIP: String?
    /// Set for phones and tablets reached through Quick Share.
    var phoneKind: QuickShareAdvert.Kind?

    var isPhone: Bool { phoneKind != nil }
    var symbol: String { phoneKind?.symbol ?? cdpType.map { DropDeviceInfo.describe(type: $0).symbol } ?? "desktopcomputer" }
    var kind: String? { phoneKind?.label ?? cdpType.map { DropDeviceInfo.describe(type: $0).label } }
}

struct DropHistoryItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var date: Date
    var device: String
    var method: DropMethod
    var files: [String]
    var bytes: UInt64
    var seconds: Double
    var outcome: String
    var detail: String?
}

// MARK: - Transfers

@MainActor @Observable
final class DropTransfer: Identifiable {
    enum Phase: Equatable {
        case preparing, connecting, waiting, sending, done, declined, cancelled, failed(String)
        var finished: Bool { [.done, .declined, .cancelled].contains(self) || { if case .failed = self { return true }; return false }() }
    }

    let id = UUID()
    let device: DropDevice
    let urls: [URL]
    var names: [String]
    var method: DropMethod
    let forcedMethod: DropMethod?
    var phase: Phase = .preparing
    var totalBytes: UInt64 = 0
    var bytes: UInt64 = 0
    var speed: Double = 0
    var note: String?
    /// The same four digits show on the phone when it asks to accept.
    var pin: String?
    /// Set when a send fails for a reason the person can fix on the other device.
    var trouble: DropTrouble?
    /// The other device has been asked for a while without an answer.
    var waitingLong = false
    /// Sending, with over a minute to go: a link would likely be quicker.
    var slowGoing = false
    var thumbnail: NSImage?
    var started = Date()
    var sendingSince: Date?
    @ObservationIgnored var waitingSince: Date?
    var finishedAt: Date?
    @ObservationIgnored var task: Task<Void, Never>?
    @ObservationIgnored var cancelAction: (() -> Void)?
    @ObservationIgnored let counter = ProgressCounter()
    @ObservationIgnored var lastSample: (Date, UInt64)?

    init(device: DropDevice, urls: [URL], method: DropMethod, forced: DropMethod?) {
        self.device = device; self.urls = urls; self.method = method; self.forcedMethod = forced
        names = urls.map(\.lastPathComponent)
    }

    var progress: Double { totalBytes == 0 ? (phase == .done ? 1 : 0) : min(1, Double(bytes) / Double(totalBytes)) }
    var eta: Double? {
        guard phase == .sending, speed > 1, totalBytes > bytes else { return nil }
        return Double(totalBytes - bytes) / speed
    }
    var title: String { names.count == 1 ? names[0] : "\(names[0]) and \(names.count - 1) more" }
    var active: Bool { !phase.finished }
}

/// Bytes sent, written from the transfer queue and sampled on the main thread.
final class ProgressCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value: UInt64 = 0
    func set(_ v: UInt64) { lock.lock(); value = v; lock.unlock() }
    func get() -> UInt64 { lock.lock(); defer { lock.unlock() }; return value }
}

struct DropLinkState {
    var url: URL
    var qr: NSImage?
    var expires: Date
    var names: [String]
    var bytes: UInt64
    var downloads = 0
    var served: UInt64 = 0
}

/// A code on show for a phone to scan. Good for one send.
struct DropPhoneInvite {
    let invite: QuickShareInvite
    let qr: NSImage?
}

// MARK: - Model

@MainActor @Observable
final class DropModel {
    static let shared = DropModel()

    var staged: [URL] = [] { didSet { if staged != oldValue { stagedBytes = staged.reduce(0) { $0 + DropModel.size(of: $1) } } } }
    private(set) var stagedBytes: UInt64 = 0
    var devices: [DropDevice] = []
    var transfers: [DropTransfer] = []
    var link: DropLinkState?
    private(set) var phoneInvite: DropPhoneInvite?
    var discovering = false
    var bluetoothNote: String?
    /// macOS is keeping Veylit off the local network, so no phone can be found.
    private(set) var networkBlocked = false
    var history: [DropHistoryItem] = []
    var remembered: [RememberedDevice] = []
    var peek: (title: String, detail: String, symbol: String, tint: Color)?
    var lastError: String?
    /// The help on show in the Drop tab, if any.
    var guide: DropTrouble?
    /// The help is about a phone rather than a PC.
    var guideForPhone = false
    /// True once a search has run a few seconds.
    private(set) var searchingLong = false

    @ObservationIgnored var guidePinnedIsland = false
    @ObservationIgnored private let lan = CDPLANDiscovery()
    @ObservationIgnored private let beacons = CDPBeaconScanner()
    @ObservationIgnored private let phones = QuickShareDiscovery()
    @ObservationIgnored private let server = DropLinkServer()
    @ObservationIgnored private var phonesInSight: [QuickShareDiscovery.Found] = []
    @ObservationIgnored private var silentPhones = SilentPhones()
    @ObservationIgnored private var demand = 0
    @ObservationIgnored private var sweep: Timer?
    @ObservationIgnored private var ticker: Timer?
    @ObservationIgnored private var discoveryStarted = Date()
    @ObservationIgnored lazy var identity = CDPIdentity(name: DropModel.macName)
    @ObservationIgnored private var tempDirs: [UUID: URL] = [:]

    static var macName: String { Host.current().localizedName ?? "Mac" }

    private init() {
        load()
        lan.onFound = { found in Task { @MainActor in DropModel.shared.found(lan: found) } }
        beacons.onFound = { found in Task { @MainActor in DropModel.shared.found(beacon: found) } }
        phones.onChange = { found in Task { @MainActor in DropModel.shared.found(phones: found) } }
        phones.onBlocked = { blocked in Task { @MainActor in DropModel.shared.networkBlocked = blocked } }
        beacons.onState = { state in
            Task { @MainActor in
                let m = DropModel.shared
                switch state {
                case .poweredOff: m.bluetoothNote = "Bluetooth is off, so only devices on this network can be found."
                case .unauthorized: m.bluetoothNote = "Allow Bluetooth for Veylit to also find PCs that aren't on your network."
                case .unsupported: m.bluetoothNote = nil
                default: m.bluetoothNote = nil
                }
            }
        }
        server.onEvent = { e in Task { @MainActor in DropModel.shared.linkEvent(e) } }
    }

    var activeTransfer: DropTransfer? { transfers.first { $0.active } }
    /// Big enough that the link's speed is worth opening a browser for.
    var linkIsBest: Bool { P.dropLink && stagedBytes >= 100_000_000 }

    // MARK: staging

    func stage(_ urls: [URL]) {
        let fresh = urls.filter { u in u.isFileURL && FileManager.default.fileExists(atPath: u.path) && !staged.contains(u) }
        guard !fresh.isEmpty else { return }
        withAnimation(Motion.pick(Motion.morph)) {
            guide = nil // New files need the picker, not the help.
            staged.append(contentsOf: fresh.prefix(200 - staged.count))
        }
        guidePinnedIsland = false
        lastError = nil
        beginDiscovery()
        DispatchQueue.main.asyncAfter(deadline: .now() + 45) { [weak self] in self?.endDiscovery() }
    }

    func unstage(_ url: URL) { withAnimation(Motion.pick(Motion.morph)) { staged.removeAll { $0 == url } } }
    func clearStaged() { withAnimation(Motion.pick(Motion.morph)) { staged.removeAll() } }

    // MARK: discovery

    /// Discovery runs only while someone is looking (the Drop tab is open, or
    /// files are being dragged), to keep the radio quiet otherwise.
    func beginDiscovery() {
        guard P.drop else { return }
        demand += 1
        guard demand == 1 else { return }
        discovering = true
        searchStarted()
        lan.start()
        phones.start()
        beacons.start()
        refreshPaired()
        sweep?.invalidate()
        let t = Timer(timeInterval: 2, repeats: true) { _ in MainActor.assumeIsolated { DropModel.shared.expire() } }
        RunLoop.main.add(t, forMode: .common)
        sweep = t
    }

    func endDiscovery() {
        demand = max(0, demand - 1)
        guard demand == 0 else { return }
        lan.stop()
        phones.stop()
        beacons.stop()
        sweep?.invalidate(); sweep = nil
        discovering = false
        searchingLong = false
    }

    private func searchStarted() {
        let start = Date()
        discoveryStarted = start
        searchingLong = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self, self.discovering, self.discoveryStarted == start else { return }
            withAnimation(Motion.pick(Motion.morph)) { self.searchingLong = true }
        }
    }

    var canAskForBluetooth: Bool { CBManager.authorization == .notDetermined }
    func requestBluetooth() { beacons.start(prompt: true); bluetoothNote = nil }

    func rescan() {
        lan.stop(); phones.stop(); beacons.stop()
        searchStarted()
        lan.start(); phones.start(); beacons.start(); refreshPaired()
    }

    private func found(lan f: CDPLANDiscovery.Found) {
        upsert(name: f.name) { d in
            d.lanAddress = f.address; d.cdpType = f.type; d.seenOnLAN = Date()
        }
        if let i = remembered.firstIndex(where: { $0.id == DropDevice.key(f.name) }), remembered[i].lastIP != f.address {
            remembered[i].lastIP = f.address
            lan.setKnownAddresses(remembered.compactMap(\.lastIP))
        }
    }

    private func found(beacon f: CDPBeaconScanner.Found) {
        // Beacons carry at most ~17 bytes of the name; match a LAN entry by prefix.
        if let i = devices.firstIndex(where: { !$0.isPhone && ($0.beaconAddress == f.address || ($0.name.hasPrefix(f.name) && f.name.count >= 6)) }) {
            devices[i].beaconAddress = f.address
            devices[i].seenOnBluetooth = Date()
            if devices[i].cdpType == nil { devices[i].cdpType = f.type }
            return
        }
        upsert(name: f.name) { d in d.beaconAddress = f.address; d.cdpType = d.cdpType ?? f.type; d.seenOnBluetooth = Date() }
    }

    /// Everything offering Quick Share right now. Phones say when they leave,
    /// so there is nothing to expire.
    private func found(phones found: [QuickShareDiscovery.Found]) {
        phonesInSight = found
        let invite = phoneInvite?.invite
        let found = silentPhones.filter(found) { invite?.match($0) != nil }
        var fresh: [DropDevice] = [], scanned: [DropDevice] = []
        for f in found {
            let match = invite?.match(f.advert)
            var name = f.advert.name
            if case .hidden(let secret) = match { name = secret }
            // Hidden phones stay out of sight unless they scanned this Mac's code.
            // PCs and Macs running a Quick Share app aren't phones.
            guard let name, match != nil || [.phone, .tablet, .foldable, .unknown].contains(f.advert.kind) else { continue }
            let d = DropDevice(phone: f.id, name: name, kind: f.advert.kind, endpoint: f.endpoint)
            fresh.append(d)
            if match != nil { scanned.append(d) }
        }
        let next = devices.filter { d in !d.isPhone || (!fresh.contains { $0.id == d.id } && transfers.contains { $0.active && $0.device.id == d.id }) } + fresh
        if next.count != devices.count || fresh.contains(where: { !devices.contains($0) }) {
            withAnimation(Motion.pick(Motion.morph)) { devices = next; sortDevices() }
        }
        // Two answers to one code means one of them is copying the other. The
        // person picks, and the phone they're holding asks before it takes anything.
        if scanned.count > 1 { closeInvite() } else if let phone = scanned.first { send(to: phone, method: .quickShare, invite: invite) }
    }

    private func upsert(name: String, _ change: (inout DropDevice) -> Void) {
        let key = DropDevice.key(name)
        if let i = devices.firstIndex(where: { $0.id == key }) {
            change(&devices[i])
        } else {
            var d = DropDevice(id: key, name: name)
            change(&d)
            withAnimation(Motion.pick(Motion.morph)) { devices.append(d); sortDevices() }
        }
    }

    private func refreshPaired() {
        guard P.dropBluetoothPush else { devices = devices.compactMap { var d = $0; d.pairedAddress = nil; return d.nearbyMethods.isEmpty ? nil : d }; return }
        for p in DropBluetoothDevices.pairedComputers() {
            if let i = devices.firstIndex(where: { !$0.isPhone && ($0.pairedAddress == p.address || $0.beaconAddress == p.address || $0.name.caseInsensitiveCompare(p.name) == .orderedSame) }) {
                devices[i].pairedAddress = p.address
            } else {
                upsert(name: p.name) { $0.pairedAddress = p.address }
            }
        }
    }

    /// Forget network/Bluetooth sightings that have gone quiet.
    private func expire() {
        let now = Date()
        var changed = false
        for i in devices.indices {
            if devices[i].lanAddress != nil && now.timeIntervalSince(devices[i].seenOnLAN) > 12 { devices[i].lanAddress = nil; changed = true }
            if devices[i].beaconAddress != nil && now.timeIntervalSince(devices[i].seenOnBluetooth) > 30 { devices[i].beaconAddress = nil; changed = true }
        }
        if changed {
            withAnimation(Motion.pick(Motion.morph)) { devices.removeAll { d in d.methods.isEmpty && !transfers.contains(where: { t in t.active && t.device.id == d.id }) } }
        }
    }

    private func sortDevices() {
        let recent = Dictionary(uniqueKeysWithValues: remembered.map { ($0.id, $0.lastUsed) })
        devices.sort { a, b in
            let known = (recent[a.memoryKey] != nil, recent[b.memoryKey] != nil)
            if known.0 != known.1 { return known.0 }
            if a.fast != b.fast { return a.fast }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    /// Developer hook: a receiver at an explicit address (the simulated PC).
    func addDebugDevice(name: String, host: String, port: UInt16, type: Int) {
        upsert(name: name) { d in d.lanAddress = host; d.lanPort = port; d.cdpType = type; d.seenOnLAN = Date.distantFuture }
    }

    /// The same for a phone: a Quick Share receiver at an explicit address.
    func addDebugPhone(name: String, host: String, port: UInt16) {
        let d = DropDevice(phone: "TEST", name: name, kind: .phone, endpoint: .hostPort(host: .init(host), port: .init(rawValue: port)!))
        withAnimation(Motion.pick(Motion.morph)) { devices.removeAll { $0.id == d.id }; devices.append(d); sortDevices() }
    }

    func isRemembered(_ d: DropDevice) -> Bool { remembered.contains { $0.id == d.memoryKey } }

    // MARK: whose devices are listed

    /// Someone else's PC, kept out of the list so nothing goes there by accident. What it's remembered by, and its name.
    private(set) var hidden = P.defaults.dictionary(forKey: "dropHidden") as? [String: String] ?? [:] { didSet { P.set(hidden, "dropHidden") } }
    var knownOnly = P.bool("dropKnownOnly", false) { didSet { P.set(knownOnly, "dropKnownOnly") } }
    /// The devices to offer.
    var offered: [DropDevice] { devices.filter { hidden[$0.memoryKey] == nil && (!knownOnly || isRemembered($0)) } }
    func hide(_ d: DropDevice) { withAnimation(Motion.pick(Motion.morph)) { hidden[d.memoryKey] = d.name } }
    func unhide(_ key: String) { withAnimation(Motion.pick(Motion.morph)) { hidden[key] = nil } }

    /// Remembered devices that aren't around right now.
    var absentRemembered: [RememberedDevice] { remembered.filter { r in hidden[r.id] == nil && !devices.contains { $0.memoryKey == r.id } }.sorted { $0.lastUsed > $1.lastUsed } }

    // MARK: sending

    /// The order to try for a device, honouring the person's preference.
    func plan(for d: DropDevice, forced: DropMethod?) -> [DropMethod] {
        if let forced { return d.methods.contains(forced) ? [forced] : [] }
        if d.isPhone { return P.dropPreference == .bluetooth ? [] : [.quickShare] }
        switch P.dropPreference {
        case .automatic: return d.nearbyMethods.isEmpty ? (d.pairedAddress != nil ? [.bluetoothPush] : []) : d.nearbyMethods
        case .wifi: return d.lanAddress != nil ? [.wifi] : []
        case .bluetooth: return d.beaconAddress != nil ? [.bluetooth] : (d.pairedAddress != nil ? [.bluetoothPush] : [])
        }
    }

    func send(to device: DropDevice, method forced: DropMethod? = nil, urls given: [URL]? = nil, invite: QuickShareInvite? = nil) {
        Tips.used("drop")
        closeInvite()
        let urls = given ?? staged
        guard !urls.isEmpty else { return }
        let plan = plan(for: device, forced: forced)
        guard let first = plan.first else {
            lastError = P.dropPreference == .automatic ? "\(device.name) can't be reached right now." : "\(device.name) can't be reached the way you chose in Settings."
            return
        }
        let t = DropTransfer(device: device, urls: urls, method: first, forced: forced)
        withAnimation(Motion.pick(Motion.morph)) {
            transfers.insert(t, at: 0)
            if given == nil { staged.removeAll() }
            while transfers.count > 6, let i = transfers.lastIndex(where: { !$0.active }) { transfers.remove(at: i) }
        }
        haptic(.levelChange)
        loadThumbnail(t)
        t.task = Task { await run(t, plan: plan, invite: invite) }
        startTicker()
    }

    func cancel(_ t: DropTransfer) {
        t.cancelAction?()
        t.task?.cancel()
        if t.phase == .preparing || t.phase == .connecting { setPhase(t, .cancelled) }
    }

    func retry(_ t: DropTransfer) {
        dismiss(t)
        if t.device.isPhone && !devices.contains(where: { $0.id == t.device.id }) {
            // It has hidden again, under a new ID next time. Another scan finds it.
            stage(t.urls); invitePhone(); return
        }
        let current = devices.first { $0.id == t.device.id } ?? t.device
        send(to: current, method: t.forcedMethod, urls: t.urls)
    }

    func dismiss(_ t: DropTransfer) { withAnimation(Motion.pick(Motion.morph)) { transfers.removeAll { $0 === t } } }

    // MARK: phones

    /// Shows a code for a phone to scan. Scanning makes the phone visible to
    /// this Mac, and the staged files go over as soon as it appears.
    func invitePhone() {
        guard P.drop, !staged.isEmpty, phoneInvite == nil else { return }
        let invite = QuickShareInvite()
        lastError = nil
        beginDiscovery()
        let island = IslandModel.shared
        invitePinnedIsland = !island.pinned
        withAnimation(Motion.pick(Motion.morph)) {
            phoneInvite = DropPhoneInvite(invite: invite, qr: DropLinkServer.qrImage(for: invite.url, size: 100))
            guide = nil
            island.pinned = true // The next move is on the phone.
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 300) { [weak self] in
            if self?.phoneInvite?.invite.url == invite.url { self?.closeInvite() }
        }
    }

    func closeInvite() {
        guard phoneInvite != nil else { return }
        withAnimation(Motion.pick(Motion.morph)) {
            phoneInvite = nil
            if invitePinnedIsland { IslandModel.shared.pinned = false }
        }
        invitePinnedIsland = false
        endDiscovery()
    }
    @ObservationIgnored private var invitePinnedIsland = false

    private func runQuickShare(_ t: DropTransfer, files: [DropSendFile], invite: QuickShareInvite?) async throws {
        guard let phone = (devices.first { $0.id == t.device.id } ?? t.device).phone else { throw DropError.unreachable("\(t.device.name) isn't on this network.") }
        let link: TCPLink
        do {
            link = try await TCPLink.connect(to: phone.endpoint, name: t.device.name, timeout: 8, queue: DispatchQueue(label: "app.veylit.drop.tcp"),
                                             refused: "The phone refused the connection.")
        } catch {
            if (error as? DropError) != .cancelled { silentPhones.add(String(t.device.id.dropFirst("phone:".count))) }
            throw error
        }
        let counter = t.counter
        let sender = QuickShareSender(link: link, name: DropModel.macName, files: files, invite: invite) { event in
            switch event {
            case .progress(let b): counter.set(b)
            case .pin(let pin): Task { @MainActor in t.pin = pin }
            case .waitingForAcceptance: Task { @MainActor in DropModel.shared.setPhase(t, .waiting) }
            case .accepted: Task { @MainActor in DropModel.shared.setPhase(t, .sending) }
            default: break
            }
        }
        try await sender.run()
        remember(t.device, method: .quickShare, fingerprint: nil, peerName: nil)
    }

    private func run(_ t: DropTransfer, plan: [DropMethod], invite: QuickShareInvite?) async {
        let id = t.id
        do {
            let prepared = try await prepare(t)
            await MainActor.run { t.names = prepared.map(\.name); t.totalBytes = prepared.reduce(0) { $0 + $1.size } }
            var lastError: Error = DropError.unreachable("\(t.device.name) couldn't be reached.")
            for (i, method) in plan.enumerated() {
                try Task.checkCancellation()
                t.method = method
                setPhase(t, .connecting)
                do {
                    switch method {
                    case .wifi, .bluetooth: try await runNearby(t, files: prepared, method: method)
                    case .bluetoothPush: try await runPush(t, files: prepared)
                    case .quickShare: try await runQuickShare(t, files: prepared, invite: invite)
                    case .link: break
                    }
                    finish(t, .done)
                    cleanup(id)
                    return
                } catch {
                    lastError = error
                    // Only fall back if the PC was never asked.
                    let reachedPC = t.phase == .waiting || t.phase == .sending
                    if reachedPC || error is CancellationError || (error as? DropError) == .cancelled || i == plan.count - 1 { throw error }
                    t.note = "\(method.title) didn't connect, trying \(plan[i + 1].title)…"
                }
            }
            throw lastError
        } catch is CancellationError {
            finish(t, .cancelled)
        } catch let e as DropError {
            switch e {
            case .cancelled: finish(t, .cancelled)
            case .declined: t.trouble = t.method == .bluetoothPush ? .push : .declined; finish(t, .declined)
            default:
                t.trouble = .from(e, method: t.method, during: t.phase)
                finish(t, .failed(e.localizedDescription))
            }
        } catch {
            t.trouble = .from(error, method: t.method, during: t.phase)
            finish(t, .failed(error.localizedDescription))
        }
        cleanup(id)
    }

    private func runNearby(_ t: DropTransfer, files: [DropSendFile], method: DropMethod) async throws {
        let device = t.device
        let current = devices.first { $0.id == device.id } ?? device
        let link: DropLink
        if method == .wifi {
            guard let host = current.lanAddress ?? device.lanAddress else { throw DropError.unreachable("\(device.name) isn't on this network.") }
            link = try await TCPLink.connect(host: host, port: current.lanPort, timeout: 4, queue: DispatchQueue(label: "app.veylit.drop.tcp"))
        } else {
            guard let addr = current.beaconAddress ?? device.beaconAddress else { throw DropError.unreachable("\(device.name) isn't in Bluetooth range.") }
            let raw = withUnsafeBytes(of: UUID(uuidString: CDP.rfcommServiceUUID)!.uuid) { Data($0) }
            let uuid = IOBluetoothSDPUUID(data: raw)
            link = try await RFCOMMLink.open(address: addr, service: uuid, timeout: 15)
        }
        let counter = t.counter
        let sender = NearShareSender(link: link, identity: identity, files: files) { event in
            switch event {
            case .progress(let b): counter.set(b)
            case .waitingForAcceptance: Task { @MainActor in DropModel.shared.setPhase(t, .waiting) }
            case .accepted: Task { @MainActor in DropModel.shared.setPhase(t, .sending) }
            case .transportChanged: Task { @MainActor in t.method = .wifi; t.note = "Moved to Wi-Fi for speed" }
            default: break
            }
        }
        if method == .bluetooth { t.note = "Slow over Bluetooth. For Wi-Fi speed, join the Mac's Wi-Fi and set it to Private on the PC" }
        if P.dropSendAhead { sender.sendAhead = 6 }
        defer { if P.testCopy, let pace = sender.pace { t.note = pace } }
        try await sender.run()
        let fp = sender.peerCertificate.map(CDPIdentity.fingerprint)
        remember(device, method: t.method, fingerprint: fp, peerName: sender.peerName, ip: sender.peerNetworkHost)
    }

    private func runPush(_ t: DropTransfer, files: [DropSendFile]) async throws {
        guard let addr = (devices.first { $0.id == t.device.id } ?? t.device).pairedAddress else { throw DropError.unreachable("\(t.device.name) isn't paired with this Mac.") }
        let link = try await RFCOMMLink.open(address: addr, service: IOBluetoothSDPUUID(uuid16: 0x1105), timeout: 15)
        let client = OBEXPushClient(link: link)
        t.cancelAction = { client.cancel() }
        t.note = "On the PC, open Bluetooth › Send or receive files › Receive files"
        try await client.connect()
        setPhase(t, .waiting)
        var base: UInt64 = 0
        for f in files {
            try Task.checkCancellation()
            let counter = t.counter
            let start = base
            try await client.put(f) { sent in
                counter.set(start + sent)
                if sent > 0 { Task { @MainActor in if t.phase == .waiting { DropModel.shared.setPhase(t, .sending) } } }
            }
            base += f.size
        }
        await client.disconnect()
        remember(t.device, method: .bluetoothPush, fingerprint: nil, peerName: nil)
    }

    /// Opens every file for reading. Android rebuilds folders by itself; for
    /// everyone else they become a temporary .zip, since Nearby sharing only
    /// carries files.
    private func prepare(_ t: DropTransfer) async throws -> [DropSendFile] {
        let urls = t.urls
        let tid = t.id
        let phone = t.device.isPhone
        let result: ([DropFolder.Entry], URL?) = try await Task.detached(priority: .userInitiated) {
            var out: [DropFolder.Entry] = []
            var temp: URL?
            for u in urls {
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir) else { throw DropError.io("\(u.lastPathComponent) was moved or deleted.") }
                if isDir.boolValue {
                    if phone, let entries = DropFolder.entries(of: u) { out += entries; continue }
                    if temp == nil {
                        temp = FileManager.default.temporaryDirectory.appendingPathComponent("Veylit Drop \(tid.uuidString)")
                        try FileManager.default.createDirectory(at: temp!, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    }
                    let zip = temp!.appendingPathComponent(u.lastPathComponent + ".zip")
                    let p = Process()
                    p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                    p.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", u.path, zip.path]
                    try p.run(); p.waitUntilExit()
                    guard p.terminationStatus == 0 else { throw DropError.io("Couldn't package the folder \(u.lastPathComponent).") }
                    out.append(.init(url: zip))
                } else {
                    // Android turns the whole send away over one empty file.
                    if phone, DropModel.size(of: u) == 0 { throw DropError.io("\(u.lastPathComponent) is empty, and Android doesn't take empty files.") }
                    out.append(.init(url: u))
                }
            }
            return (out, temp)
        }.value
        if let temp = result.1 { tempDirs[t.id] = temp }
        // Files inside folders already have names of their own.
        var loose = SafeName.unique(result.0.filter { $0.folder == nil }.map(\.url.lastPathComponent)).makeIterator()
        return try result.0.map { try DropSendFile(url: $0.url, name: $0.folder == nil ? loose.next()! : SafeName.file($0.url.lastPathComponent), folder: $0.folder) }
    }

    private func cleanup(_ id: UUID) {
        if let dir = tempDirs.removeValue(forKey: id) { try? FileManager.default.removeItem(at: dir) }
    }

    fileprivate func setPhase(_ t: DropTransfer, _ p: DropTransfer.Phase) {
        guard !t.phase.finished, t.phase != p else { return }
        withAnimation(Motion.pick(Motion.morph)) { t.phase = p }
        if p == .waiting { t.waitingSince = Date() }
        if p == .sending { t.sendingSince = Date(); t.lastSample = (Date(), t.counter.get()) }
        if p == .waiting && IslandModel.shared.mode != .expanded {
            notify("Waiting for \(t.device.name)", t.device.isPhone ? "Accept on the phone" + (t.pin.map { " · PIN \($0)" } ?? "") : "Accept on the PC to start", symbol: "hourglass", tint: Ink.drop)
        }
    }

    private func finish(_ t: DropTransfer, _ p: DropTransfer.Phase) {
        guard !t.phase.finished else { return }
        t.bytes = t.counter.get()
        if p == .done { t.bytes = t.totalBytes }
        t.finishedAt = Date()
        // A phone often leaves mid-send; its tile stayed only for this.
        if t.device.isPhone { DispatchQueue.main.async { self.found(phones: self.phonesInSight) } }
        withAnimation(Motion.pick(Motion.morph)) { t.phase = p }
        let secs = t.sendingSince.map { Date().timeIntervalSince($0) } ?? 0
        let outcome: String
        switch p {
        case .done:
            outcome = "Sent"
            haptic(.levelChange)
            notify("Sent to \(t.device.name)", "\(t.names.count == 1 ? t.names[0] : "\(t.names.count) files") · \(DropFormat.bytes(t.totalBytes))", symbol: "checkmark.circle.fill", tint: Ink.focus)
        case .declined:
            outcome = "Declined"
            notify("\(t.device.name) declined", t.title, symbol: "xmark.circle.fill", tint: Ink.alarm)
        case .cancelled: outcome = "Cancelled"
        case .failed(let m):
            outcome = "Failed"
            notify("Couldn't send to \(t.device.name)", m, symbol: "exclamationmark.triangle.fill", tint: Ink.alarm)
        default: outcome = ""
        }
        if P.dropKeepHistory {
            var detail: String?
            if case .failed(let m) = p { detail = m }
            history.insert(DropHistoryItem(date: Date(), device: t.device.name, method: t.method, files: t.names, bytes: t.bytes, seconds: secs, outcome: outcome, detail: detail ?? t.note), at: 0)
            if history.count > 100 { history.removeLast(history.count - 100) }
            save()
        }
        // Finished rows tidy themselves away.
        if p == .done || p == .cancelled {
            DispatchQueue.main.asyncAfter(deadline: .now() + (p == .done ? 8 : 3)) { [weak self] in
                guard let self, self.transfers.contains(where: { $0 === t }), !(IslandModel.shared.mode == .expanded && IslandModel.shared.tab == .drop && self.transfers.count == 1) else { return }
                self.dismiss(t)
            }
        }
    }

    private func notify(_ title: String, _ detail: String, symbol: String, tint: Color) {
        guard P.dropNotify else { return }
        peek = (title, detail, symbol, tint)
        IslandModel.shared.showPeek(.drop, seconds: 3.6)
    }

    private func remember(_ d: DropDevice, method: DropMethod, fingerprint: String?, peerName: String?, ip: String? = nil) {
        Task { @MainActor in
            var note: String?
            if let i = self.remembered.firstIndex(where: { $0.id == d.memoryKey }) {
                if let old = self.remembered[i].fingerprint, let fingerprint, old != fingerprint { note = "This PC presented a different identity than last time." }
                self.remembered[i].lastUsed = Date(); self.remembered[i].lastMethod = method
                if let fingerprint { self.remembered[i].fingerprint = fingerprint }
                if let kind = d.phone?.kind { self.remembered[i].phoneKind = kind }
                if let t = d.cdpType { self.remembered[i].cdpType = t }
                if let ip = ip ?? d.lanAddress { self.remembered[i].lastIP = ip }
            } else {
                self.remembered.insert(RememberedDevice(id: d.memoryKey, name: d.name, cdpType: d.cdpType, lastMethod: method, lastUsed: Date(), fingerprint: fingerprint, lastIP: ip ?? d.lanAddress, phoneKind: d.phone?.kind), at: 0)
            }
            self.lan.setKnownAddresses(self.remembered.compactMap(\.lastIP))
            if let note, let i = self.history.firstIndex(where: { $0.device == d.name }) { self.history[i].detail = note }
            self.save()
        }
    }

    func forget(_ id: String) { remembered.removeAll { $0.id == id }; save() }
    func forgetAll() { remembered.removeAll(); save() }
    func clearHistory() { history.removeAll(); save() }

    // MARK: progress sampling (~12 Hz while something is moving)

    private func startTicker() {
        guard ticker == nil else { return }
        let t = Timer(timeInterval: 1.0 / 12, repeats: true) { _ in MainActor.assumeIsolated { DropModel.shared.tick() } }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    private func tick() {
        var anyActive = false
        let now = Date()
        for t in transfers where t.active {
            anyActive = true
            let b = t.counter.get()
            if b != t.bytes { t.bytes = b }
            if t.phase == .waiting, !t.waitingLong, let since = t.waitingSince, now.timeIntervalSince(since) > 10 {
                withAnimation(Motion.pick(Motion.morph)) { t.waitingLong = true }
            }
            if t.phase == .sending {
                if let (d, last) = t.lastSample {
                    let dt = now.timeIntervalSince(d)
                    if dt >= 0.4 {
                        let inst = Double(b &- last) / dt
                        t.speed = t.speed == 0 ? inst : t.speed * 0.65 + inst * 0.35
                        t.lastSample = (now, b)
                        if !t.slowGoing, t.method.fast, P.dropLink, let since = t.sendingSince, now.timeIntervalSince(since) > 4, (t.eta ?? 0) > 60 {
                            withAnimation(Motion.pick(Motion.morph)) { t.slowGoing = true }
                        }
                    }
                } else { t.lastSample = (now, b) }
            }
        }
        if !anyActive && link == nil { ticker?.invalidate(); ticker = nil }
    }

    private func loadThumbnail(_ t: DropTransfer) {
        guard let url = t.urls.first else { return }
        let req = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 68, height: 68), scale: 2, representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: req) { rep, _ in
            guard let img = rep?.nsImage else { return }
            Task { @MainActor in t.thumbnail = img }
        }
    }

    /// Veylit Drop was turned off: nothing may stay reachable with no tab to stop it from.
    func switchOff() {
        transfers.filter(\.active).forEach(cancel)
        linkTask?.cancel()
        stopLink(); closeInvite(); clearStaged()
    }

    // MARK: download link

    func shareLink(urls given: [URL]? = nil) {
        guard P.dropLink else { return }
        let urls = given ?? staged
        guard !urls.isEmpty else { return }
        let previous = linkTask
        linkTask = Task {
            // They share one server: a cancelled link would stop this one.
            await previous?.value
            let tmp = DropTransfer(device: DropDevice(id: "link", name: "Link"), urls: urls, method: .link, forced: .link)
            do {
                let files = try await prepare(tmp)
                let minutes = P.dropLinkMinutes
                guard !Task.isCancelled else { cleanup(tmp.id); return }
                let url = try await server.start(files: files, lifetime: minutes * 60, owner: DropModel.macName)
                guard !Task.isCancelled else { server.stop(); cleanup(tmp.id); return }
                withAnimation(Motion.pick(Motion.morph)) {
                    link = DropLinkState(url: url, qr: DropLinkServer.qrImage(for: url, size: 92), expires: Date().addingTimeInterval(minutes * 60),
                                         names: files.map(\.name), bytes: files.reduce(0) { $0 + $1.size })
                    if given == nil { staged.removeAll() }
                }
                linkTemp = tmp.id
                startTicker()
            } catch {
                if Task.isCancelled { cleanup(tmp.id) } else { lastError = error.localizedDescription }
            }
        }
    }
    @ObservationIgnored private var linkTask: Task<Void, Never>?
    @ObservationIgnored private var linkTemp: UUID?

    /// Stops a slow send and offers the same files as a link instead.
    func switchToLink(_ t: DropTransfer) {
        let urls = t.urls
        cancel(t); dismiss(t)
        shareLink(urls: urls)
    }

    func stopLink() {
        server.stop()
        endLink(reason: nil)
    }

    private func endLink(reason: String?) {
        guard let l = link else { return }
        if P.dropKeepHistory {
            history.insert(DropHistoryItem(date: Date(), device: "Download link", method: .link, files: l.names, bytes: l.served, seconds: 0,
                                           outcome: l.downloads > 0 ? "Downloaded \(l.downloads)×" : "Not downloaded", detail: reason), at: 0)
            save()
        }
        withAnimation(Motion.pick(Motion.morph)) { link = nil }
        if let id = linkTemp { cleanup(id); linkTemp = nil }
    }

    private func linkEvent(_ e: DropLinkServer.Event) {
        switch e {
        case .progress(let served): link?.served = served
        case .downloaded:
            link?.downloads += 1
            notify("Downloaded", link.map { $0.names.count == 1 ? $0.names[0] : "\($0.names.count) files" } ?? "", symbol: "arrow.down.circle.fill", tint: Ink.focus)
        case .ended(let reason): endLink(reason: reason)
        case .started: break
        }
    }

    // MARK: persistence

    private static var storeURL: URL {
        let dir = P.support("Drop")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return dir.appendingPathComponent("drop.json")
    }

    private struct Store: Codable { var history: [DropHistoryItem]; var remembered: [RememberedDevice] }

    private func load() {
        guard let data = try? Data(contentsOf: DropModel.storeURL), let s = try? JSONDecoder().decode(Store.self, from: data) else { return }
        history = s.history; remembered = s.remembered
        lan.setKnownAddresses(remembered.compactMap(\.lastIP))
    }

    private func save() {
        let s = Store(history: P.dropKeepHistory ? history : [], remembered: remembered)
        guard let data = try? JSONEncoder().encode(s) else { return }
        try? data.write(to: DropModel.storeURL, options: [.atomic])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: DropModel.storeURL.path)
    }

    nonisolated static func size(of url: URL) -> UInt64 {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .totalFileAllocatedSizeKey, .fileSizeKey]
        guard let v = try? url.resourceValues(forKeys: keys) else { return 0 }
        if v.isDirectory == true {
            var sum: UInt64 = 0
            let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey], options: [], errorHandler: nil)
            while let f = e?.nextObject() as? URL { sum += UInt64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
            return sum
        }
        return UInt64(v.fileSize ?? 0)
    }
}

/// A folder as the files inside it, each knowing where it sat.
enum DropFolder {
    struct Entry { let url: URL; var folder: String? }

    /// Nil when a phone couldn't rebuild the folder exactly: empty files and
    /// folders, links, app bundles, or more files than one send should list.
    /// Those travel as a .zip instead, so nothing goes missing quietly.
    static func entries(of root: URL, limit: Int = 500) -> [Entry]? {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isPackageKey, .fileSizeKey]
        func walk(_ dir: URL, _ path: String) -> [Entry]? {
            guard (try? dir.resourceValues(forKeys: [.isPackageKey]))?.isPackage != true,
                  let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys) else { return nil }
            var out: [Entry] = []
            for u in items.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) where u.lastPathComponent != ".DS_Store" {
                guard let v = try? u.resourceValues(forKeys: Set(keys)) else { return nil }
                if v.isDirectory == true {
                    guard let inner = walk(u, path + "/" + SafeName.file(u.lastPathComponent)) else { return nil }
                    out += inner
                } else {
                    guard v.isRegularFile == true, (v.fileSize ?? 0) > 0 else { return nil }
                    out.append(Entry(url: u, folder: path))
                }
                if out.count > limit { return nil }
            }
            return out.isEmpty ? nil : out
        }
        return walk(root, SafeName.file(root.lastPathComponent))
    }
}

enum DropFormat {
    static func bytes(_ b: UInt64) -> String { ByteCountFormatter.string(fromByteCount: Int64(b), countStyle: .file) }
    static func speed(_ bps: Double) -> String { ByteCountFormatter.string(fromByteCount: Int64(bps), countStyle: .file) + "/s" }
    static func duration(_ s: Double) -> String {
        if s < 1 { return "under a second" }
        if s < 60 { return "\(Int(s.rounded())) s" }
        let m = Int(s) / 60
        return m < 60 ? "\(m) min \(Int(s) % 60) s" : "\(m / 60) h \(m % 60) min"
    }
    static func eta(_ s: Double) -> String {
        if s < 60 { return "\(max(1, Int(s.rounded()))) s left" }
        if s < 3600 { return "\(Int(s / 60) + 1) min left" }
        return "\(Int(s / 3600)) h \(Int(s.truncatingRemainder(dividingBy: 3600) / 60)) min left"
    }
}

// MARK: - Finder › Services › "Send with Veylit Drop"

final class DropServices: NSObject {
    @objc func dropFiles(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = (pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        guard !urls.isEmpty else { error.pointee = "No files to send." as NSString; return }
        guard P.drop else { error.pointee = "Veylit Drop is turned off in Veylit Settings." as NSString; return }
        Task { @MainActor in
            DropModel.shared.stage(urls)
            IslandController.shared?.open(.drop, pinned: true)
        }
    }
}
