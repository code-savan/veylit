// Clipboard history: a floating glass tray of everything you've copied.
//
// The shortcut shows your copies in the island (see ClipsCard.swift). Open Window opens this one: a tray rises from
// the bottom of the screen; ← → to choose, ↩ to paste into the app you were
// using, type to search, Esc to close. Passwords from password managers and
// anything marked concealed are never recorded, and nothing is recorded while
// privacy mode is on.

import AppKit
import WebKit
import SwiftUI
import Observation
import UniformTypeIdentifiers
import ImageIO
import Vision

struct ClipItem: Identifiable, Codable, Equatable {
    enum Kind: String, Codable, CaseIterable { case text, link, color, image, file }
    var id = UUID()
    var kind: Kind
    var text: String
    var filePaths: [String] = []
    var imageFile: String?
    var appBundleID: String?
    var date = Date()
    var pinned = false
    /// Words found inside an image, so search can find it. Read on this Mac.
    var words: String?
    /// The page or file it was copied from, when that could be found.
    var source: ClipSource?

    var title: String {
        switch kind {
        case .text: return "Text"
        case .link: return "Link"
        case .color: return "Colour"
        case .image: return "Image"
        case .file: return filePaths.count > 1 ? "\(filePaths.count) Files" : "File"
        }
    }
    var symbol: String {
        switch kind {
        case .text: return "text.alignleft"
        case .link: return "link"
        case .color: return "paintpalette.fill"
        case .image: return "photo.fill"
        case .file: return "doc.fill"
        }
    }
    var tint: Color {
        switch kind {
        case .text: return Color(red: 0.45, green: 0.66, blue: 1.0)
        case .link: return Color(red: 0.35, green: 0.86, blue: 0.82)
        case .color: return ClipItem.color(from: text) ?? .pink
        case .image: return Color(red: 1.0, green: 0.55, blue: 0.72)
        case .file: return Color(red: 1.0, green: 0.72, blue: 0.36)
        }
    }

    @MainActor var dragProvider: NSItemProvider {
        switch kind {
        case .file: return NSItemProvider(object: URL(fileURLWithPath: filePaths.first ?? "") as NSURL)
        case .image: return ClipboardModel.shared.image(for: self).map { NSItemProvider(object: $0) } ?? NSItemProvider()
        default: return NSItemProvider(object: text as NSString)
        }
    }

    static func color(from s: String) -> Color? {
        let hex = s.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard [3, 6].contains(hex.count), let v = UInt32(hex, radix: 16) else { return nil }
        if hex.count == 3 {
            let r = Double((v >> 8) & 0xF) / 15, g = Double((v >> 4) & 0xF) / 15, b = Double(v & 0xF) / 15
            return Color(red: r, green: g, blue: b)
        }
        return Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

enum ClipFilter: String, CaseIterable, Identifiable {
    case all, text, links, images, files, colors, pinned
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "All"
        case .text: return "Text"
        case .links: return "Links"
        case .images: return "Images"
        case .files: return "Files"
        case .colors: return "Colours"
        case .pinned: return "Pinned"
        }
    }
}

@MainActor @Observable
final class ClipboardModel {
    static let shared = ClipboardModel()

    var items: [ClipItem] = [] { didSet { version &+= 1 } }
    @ObservationIgnored private var version = 0
    @ObservationIgnored private var found: (version: Int, query: String, filter: ClipFilter, list: [ClipItem])?
    var query = ""
    var filter: ClipFilter = .all
    var selection = 0
    var visible = false
    /// The island is showing the list and has the keyboard.
    var inIsland = false
    var toast: String?
    /// The clip just copied, so its row can say so.
    var copied: UUID?
    /// The row the pointer chose last, if the pointer chose it.
    @ObservationIgnored private(set) var pointed: Int?
    @ObservationIgnored var pointerAt = CGPoint.zero

    func point(at i: Int) { pointed = i; selection = i }
    /// Follows the pointer, but only when it really moved: rows sliding under a still
    /// pointer (arrow keys, opening the window) don't count.
    func hover(_ i: Int) {
        let p = NSEvent.mouseLocation
        guard visible || inIsland, copied == nil, hypot(p.x - pointerAt.x, p.y - pointerAt.y) > 2 else { return }
        pointerAt = p; point(at: i)
    }
    func keysTookOver() { pointed = nil; pointerAt = NSEvent.mouseLocation }
    /// Where Paste will go, for the button.
    var pasteInto: String?
    /// The last clip deleted from the board, until it closes, so ⌘Z can bring it back.
    private(set) var deleted: ClipItem?

    @ObservationIgnored private var changeCount = NSPasteboard.general.changeCount
    @ObservationIgnored private var ownChangeCount = -1
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var images: [UUID: NSImage] = [:]
    @ObservationIgnored private var thumbs: [UUID: NSImage] = [:]
    @ObservationIgnored private var saveWork: DispatchWorkItem?

    static let excludedApps: Set<String> = ["com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop", "com.apple.keychainaccess", "com.apple.Passwords", "com.lastpass.LastPass", "com.dashlane.dashlanephonefinal"]
    private static let concealed: Set<String> = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword"]

    nonisolated(unsafe) static var testFolder: URL?
    static var folder: URL {
        if let testFolder { return testFolder }
        let base = P.support("Clipboard")
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    /// Capitals and accents don't matter when searching. Comparing raw bytes is about ten times quicker than asking the text itself.
    private static func plain(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
    private static func has(_ text: String, _ wanted: String) -> Bool {
        var text = text, wanted = wanted
        return text.withUTF8 { a in wanted.withUTF8 { b in b.isEmpty || (!a.isEmpty && memmem(a.baseAddress!, a.count, b.baseAddress!, b.count) != nil) } }
    }

    /// What the window shows. Worked out once per change, not on every redraw or key press.
    var filtered: [ClipItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let list = items, kind = filter          // read first, so the window still notices changes
        if let c = found, c.version == version, c.query == q, c.filter == kind { return c.list }
        let wanted = Self.plain(q), hit: (String) -> Bool = { Self.has(Self.plain($0), wanted) }
        let hitsSource: (ClipItem) -> Bool = { item in
            guard let s = item.source else { return false }
            return hit(s.title ?? "") || hit(s.url ?? "") || hit(s.fileName ?? "")
        }
        let out = list.filter { item in
            switch kind {
            case .all: break
            case .text: guard item.kind == .text else { return false }
            case .links: guard item.kind == .link else { return false }
            case .images: guard item.kind == .image else { return false }
            case .files: guard item.kind == .file else { return false }
            case .colors: guard item.kind == .color else { return false }
            case .pinned: guard item.pinned else { return false }
            }
            return q.isEmpty || hit(item.text) || item.filePaths.contains(where: hit) || item.words.map(hit) == true || hitsSource(item)
        }
        .sorted { $0.pinned != $1.pinned ? $0.pinned : $0.date > $1.date }
        found = (version, q, kind, out)
        return out
    }

    /// The list on show. The island starts with the newest copy, pinned or not, so ↩ pastes what you just copied.
    var shown: [ClipItem] {
        if visible { return filtered }
        return inIsland && !query.trimmingCharacters(in: .whitespaces).isEmpty ? filtered : newest
    }
    var newest: [ClipItem] { items.sorted { $0.date > $1.date } }

    func start() {
        load()
        let t = Timer(timeInterval: 0.5, repeats: true) { _ in MainActor.assumeIsolated { ClipboardModel.shared.poll() } }
        t.tolerance = 0.2
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func poll() {
        let pb = NSPasteboard.general
        guard pb.changeCount != changeCount else { return }
        changeCount = pb.changeCount
        guard P.clipboard, pb.changeCount != ownChangeCount, !Activities.shared.privacy else { return }
        let types = Set((pb.types ?? []).map(\.rawValue))
        guard types.isDisjoint(with: Self.concealed) else { return }
        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if let app, Self.excludedApps.contains(app) { return }
        guard let item = capture(pb, app: app) else { return }
        let id = insert(item)
        guard P.clipSources, item.kind != .file, let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
        let address = ClipLook.address(on: pb)
        Task {
            let source = await Task.detached(priority: .userInitiated) { ClipLook.source(app: app, pid: pid, address: address) }.value
            if let source { setSource(source, for: id) }
        }
    }

    private func capture(_ pb: NSPasteboard, app: String?) -> ClipItem? {
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            return ClipItem(kind: .file, text: urls.map(\.lastPathComponent).joined(separator: ", "), filePaths: urls.map(\.path), appBundleID: app)
        }
        if let string = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !string.isEmpty {
            if let url = URL(string: string), let scheme = url.scheme, ["http", "https"].contains(scheme), url.host != nil, !string.contains(" ") {
                return ClipItem(kind: .link, text: string, appBundleID: app)
            }
            if string.count <= 9, ClipItem.color(from: string) != nil, string.hasPrefix("#") {
                return ClipItem(kind: .color, text: string.uppercased(), appBundleID: app)
            }
            return ClipItem(kind: .text, text: String(string.prefix(20_000)), appBundleID: app)
        }
        if let image = NSImage(pasteboard: pb), image.size.width > 1 {
            var item = ClipItem(kind: .image, text: "Image \(Int(image.size.width))×\(Int(image.size.height))", appBundleID: app)
            let name = item.id.uuidString + ".png"
            if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: Self.folder.appendingPathComponent(name))
                item.imageFile = name
            }
            // Kept in memory only if it couldn't be saved; full-size screenshots are big.
            if item.imageFile == nil { images[item.id] = image }
            return item
        }
        return nil
    }

    @discardableResult
    private func insert(_ item: ClipItem) -> UUID {
        var id = item.id
        if let i = items.firstIndex(where: { $0.kind == item.kind && $0.text == item.text && $0.filePaths == item.filePaths && item.kind != .image }) {
            var existing = items.remove(at: i)
            existing.date = Date(); existing.appBundleID = item.appBundleID ?? existing.appBundleID
            existing.source = nil   // it may be from somewhere else this time
            id = existing.id
            items.insert(existing, at: 0)
        } else {
            items.insert(item, at: 0)
            readWords(in: item)
        }
        trim()
        scheduleSave()
        return id
    }

    private func setSource(_ source: ClipSource, for id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].source = source
        scheduleSave()
    }

    private func trim() {
        // Keep pinned clips forever; keep the 300 newest others, and at most 60 images.
        var kept: [ClipItem] = []
        var others = 0, imageCount = 0
        for item in items {
            if item.pinned { kept.append(item); continue }
            if item.kind == .image { imageCount += 1; if imageCount > 60 { removeFiles(item); continue } }
            others += 1
            if others > 300 { removeFiles(item); continue }
            kept.append(item)
        }
        items = kept
    }

    private func removeFiles(_ item: ClipItem) {
        if let f = item.imageFile { try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(f)) }
        images[item.id] = nil; thumbs[item.id] = nil
        LinkShots.shared.forget(item.text)
    }

    /// Forgets clips past the time limit. Pinned ones stay.
    func prune() {
        let cutoff = P.historyCutoff
        let old = items.filter { !$0.pinned && $0.date < cutoff }
        guard !old.isEmpty else { return }
        old.forEach(removeFiles)
        items.removeAll { !$0.pinned && $0.date < cutoff }
        selection = 0
        scheduleSave()
    }

    /// The full-size image, read from disk each time.
    func image(for item: ClipItem) -> NSImage? {
        images[item.id] ?? item.imageFile.flatMap { NSImage(contentsOf: Self.folder.appendingPathComponent($0)) }
    }

    /// A small version for lists.
    func thumb(for item: ClipItem) -> NSImage? {
        if let t = thumbs[item.id] { return t }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 320] as CFDictionary
        guard let f = item.imageFile, let src = CGImageSourceCreateWithURL(Self.folder.appendingPathComponent(f) as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options) else { return images[item.id] }
        let t = NSImage(cgImage: cg, size: .zero)
        thumbs[item.id] = t
        return t
    }

    private func readWords(in item: ClipItem) {
        guard let f = item.imageFile, P.bool("clipWords", true) else { return }
        let url = Self.folder.appendingPathComponent(f), id = item.id
        Task.detached(priority: .utility) {
            let words = Self.words(in: url)
            guard !words.isEmpty else { return }
            await MainActor.run { ClipboardModel.shared.setWords(words, for: id) }
        }
    }

    nonisolated static func words(in url: URL) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        try? VNImageRequestHandler(url: url).perform([request])
        return String((request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n").prefix(5000))
    }

    private func setWords(_ words: String, for id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].words = words
        scheduleSave()
    }

    func copyWords(_ item: ClipItem) {
        guard let words = item.words else { return }
        let pb = NSPasteboard.general
        pb.clearContents(); pb.setString(words, forType: .string)
        ownChangeCount = pb.changeCount; changeCount = pb.changeCount
        haptic()
    }

    // MARK: actions

    func togglePin(_ item: ClipItem) {
        guard let i = items.firstIndex(of: item) else { return }
        withAnimation(Motion.pick(Motion.morph)) { items[i].pinned.toggle() }
        scheduleSave()
    }

    func delete(_ item: ClipItem) {
        forgetDeleted()
        withAnimation(Motion.pick(Motion.morph)) { items.removeAll { $0.id == item.id }; deleted = item }
        selection = min(selection, max(0, shown.count - 1))
        scheduleSave()
    }

    func undoDelete() {
        guard let item = deleted else { return }
        withAnimation(Motion.pick(Motion.morph)) { items.insert(item, at: items.firstIndex { $0.date < item.date } ?? items.count); deleted = nil }
        selection = shown.firstIndex { $0.id == item.id } ?? 0
        scheduleSave()
    }

    /// The picture behind a deleted clip goes once it can't be brought back.
    func forgetDeleted() {
        if let item = deleted { removeFiles(item) }
        deleted = nil
    }

    func clear(keepPinned: Bool = true) {
        for item in items where !(keepPinned && item.pinned) { removeFiles(item) }
        withAnimation(Motion.pick(Motion.morph)) { items.removeAll { !(keepPinned && $0.pinned) } }
        selection = 0
        scheduleSave()
    }

    /// Puts the clip back on the pasteboard. Returns true if it was written.
    @discardableResult
    func copy(_ item: ClipItem, as style: PasteStyle = .plain) -> Bool {
        let pb = NSPasteboard.general
        pb.clearContents()
        if let written = item.written(style) {
            pb.setString(written, forType: .string)
            ownChangeCount = pb.changeCount; changeCount = pb.changeCount
            return true
        }
        switch item.kind {
        case .file:
            pb.writeObjects(item.filePaths.map { URL(fileURLWithPath: $0) as NSURL })
        case .image:
            if let img = image(for: item) { pb.writeObjects([img]) }
        default:
            pb.setString(item.text, forType: .string)
        }
        ownChangeCount = pb.changeCount
        changeCount = pb.changeCount
        if let i = items.firstIndex(of: item) { items[i].date = Date(); scheduleSave() }
        return true
    }

    // MARK: persistence

    private func scheduleSave() {
        saveWork?.cancel()
        let snapshot = items
        let work = DispatchWorkItem {
            let url = ClipboardModel.folder.appendingPathComponent("history.json")
            if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: url, options: .atomic) }
        }
        saveWork = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    func load() {
        let url = Self.folder.appendingPathComponent("history.json")
        guard let data = try? Data(contentsOf: url), let list = try? JSONDecoder().decode([ClipItem].self, from: data) else { return }
        items = list
        // Copies used to be kept with no time limit. Anyone who has older ones gets
        // the longer choice, so an update doesn't wipe a whole week without asking.
        if P.defaults.object(forKey: "historyHours") == nil { P.set(items.contains { !$0.pinned && $0.date < P.historyCutoff } ? 168.0 : 24.0, "historyHours") }
        prune()
    }
}

// MARK: - Panel

final class ClipboardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { ClipboardController.shared.hide() }
}

@MainActor
final class ClipboardController {
    static let shared = ClipboardController()
    fileprivate var panel: ClipboardPanel?
    private var keyMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var islandObserver: NSObjectProtocol?
    private var previousApp: NSRunningApplication?
    fileprivate var shownAt = Date.distantPast
    /// The floating note was being typed in, so clips go there.
    private var intoNote = false
    private var clickMonitor: Any?
    /// Where it was put, and where it was dragged to since Veylit started.
    private var placed = CGPoint.zero, dropped: CGPoint?
    /// Room for the board and its shadow.
    private let size = CGSize(width: ClipboardTray.size.width + 80, height: ClipboardTray.size.height + 90)

    /// Puts it away only when it can be seen. One left behind on another desktop counts as closed, so
    /// a press always does something.
    func toggle() {
        guard ClipboardModel.shared.visible else { return show() }
        guard panel?.inSight == true || Date().timeIntervalSince(shownAt) < 0.4 else { putAway(); return show() }
        hide()
    }

    // MARK: in the island

    /// What the shortcut does: your copies, right in the island. Press it again to close.
    func toggleInIsland() {
        let model = ClipboardModel.shared
        if model.inIsland { return hide() }
        if model.visible {
            if panel?.inSight == true { return hide() }
            putAway()
        }
        // Settled before Touch ID asks, because asking takes the focus.
        let app = NSWorkspace.shared.frontmostApplication, note = NoteWindow.shared.isKey
        Unlock.shared.open(.clips) { self.presentInIsland(from: app, note: note) }
    }

    private func presentInIsland(from app: NSRunningApplication?, note: Bool) {
        let model = ClipboardModel.shared
        guard !model.inIsland, let island = IslandController.shared, island.canOpen else { return }
        Tips.used("clipboard")
        previousApp = app
        intoNote = note
        shownAt = Date()
        model.query = ""; model.filter = .all; model.selection = 0; model.toast = nil; model.copied = nil; model.keysTookOver()
        withAnimation(Motion.pick(Motion.grow)) { model.inIsland = true }
        island.openWithKeyboard(.clips)
        installKeys()
        guard islandObserver == nil else { return }
        islandObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: island.panel, queue: .main) { _ in
            MainActor.assumeIsolated {
                guard ClipboardModel.shared.inIsland else { return }
                // Focus can flicker while it opens. Later, it means you went somewhere else.
                let c = ClipboardController.shared
                if Date().timeIntervalSince(c.shownAt) < 0.6 { IslandController.shared?.panel.makeKey() } else { c.hide() }
            }
        }
    }

    /// The island closed, or moved on to another tab.
    func leftIsland() {
        let model = ClipboardModel.shared
        guard model.inIsland else { return }
        model.inIsland = false
        model.query = ""; model.selection = 0
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        model.forgetDeleted()
    }

    // MARK: the window

    /// Closes at once, without the animation, so it can open again where you are.
    private func putAway() {
        hide()
        ClipboardModel.shared.visible = false
        panel?.orderOut(nil)
    }

    /// Debug helper: render the tray to a PNG.
    func snapshot(to path: String) {
        guard let view = panel?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        // Web pages draw outside the app, so they are photographed separately and laid on top.
        // A player that is still loading is there but see-through, so it is left out.
        guard let web = Self.web(in: view),
              !sequence(first: web as NSView, next: \.superview).contains(where: { $0.alphaValue < 0.5 || ($0.layer?.opacity ?? 1) < 0.5 }) else { return save(rep, path) }
        var r = web.convert(web.bounds, to: view)
        if view.isFlipped { r.origin.y = view.bounds.height - r.maxY }
        web.takeSnapshot(with: nil) { image, _ in
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            image?.draw(in: r)
            NSGraphicsContext.restoreGraphicsState()
            self.save(rep, path)
        }
    }
    private func save(_ rep: NSBitmapImageRep, _ path: String) { try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path)) }
    private static func web(in v: NSView) -> WKWebView? {
        if let w = v as? WKWebView { return w }
        for s in v.subviews { if let w = web(in: s) { return w } }
        return nil
    }

    func show() {
        guard !ClipboardModel.shared.visible else { return }
        // Where to paste is settled before Touch ID asks, because asking takes the focus.
        let app = NSWorkspace.shared.frontmostApplication, note = NoteWindow.shared.isKey
        Unlock.shared.open(.clips) { self.present(from: app, note: note) }
    }

    private func present(from app: NSRunningApplication?, note: Bool) {
        let model = ClipboardModel.shared
        guard !model.visible else { return }
        if model.inIsland { hide() }
        Tips.used("clipboard")
        previousApp = app
        intoNote = note
        model.pasteInto = intoNote ? "Note" : previousApp?.localizedName
        shownAt = Date()
        if panel == nil { makePanel() }
        guard let panel else { return }
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        // Where you last dragged it on this screen, or centred, a little above the middle.
        let y = min(visible.maxY - size.height, visible.midY - size.height / 2 + visible.height * 0.06)
        var at = CGPoint(x: (visible.midX - size.width / 2).rounded(), y: max(visible.minY, y).rounded())
        if let d = dropped, screen.frame.contains(CGPoint(x: d.x + size.width / 2, y: d.y + size.height / 2)) { at = d }
        placed = at
        panel.setFrame(CGRect(origin: at, size: size), display: false)
        model.query = ""; model.filter = .all; model.selection = 0; model.toast = nil; model.copied = nil; model.keysTookOver()
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        panel.makeKey()
        withAnimation(Motion.pick(Motion.grow)) { model.visible = true }
        installKeys()
        // A click in any other app puts it away.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { _ in MainActor.assumeIsolated { ClipboardController.shared.hide() } }
    }

    /// Puts the copies away, wherever they are showing.
    func hide() {
        let model = ClipboardModel.shared
        if model.inIsland { IslandController.shared?.collapse(); return }
        guard model.visible else { return }
        withAnimation(Motion.pick(Motion.shrink)) { model.visible = false }
        if let o = panel?.frame.origin, o != placed { dropped = o }
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor); self.clickMonitor = nil }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { [weak self] in
            guard let self, !ClipboardModel.shared.visible else { return }
            self.panel?.orderOut(nil)
            IslandController.shared?.passKeyboardOn()
            ClipboardModel.shared.forgetDeleted()
        }
    }

    private func makePanel() {
        let p = ClipboardPanel(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .modalPanel
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: ClipboardTray())
        host.sizingOptions = []
        p.contentView = host
        panel = p
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: p, queue: .main) { _ in
            MainActor.assumeIsolated {
                // Clicking elsewhere closes the tray — unless Quick Look or a menu took focus.
                // Focus can flicker while the board appears; only a real click elsewhere counts.
                let c = ClipboardController.shared
                guard Date().timeIntervalSince(c.shownAt) > 0.6 else { c.panel?.makeKey(); return }
                if NSApp.keyWindow == nil || !(NSApp.keyWindow is ClipboardPanel) { c.hide() }
            }
        }
    }

    private func installKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // While the island has the list, keys pressed in Veylit's other windows are theirs.
            if MainActor.assumeIsolated({ ClipboardModel.shared.inIsland && event.window !== IslandController.shared?.panel }) { return event }
            let handled = MainActor.assumeIsolated { ClipboardController.shared.handle(keyCode: Int(event.keyCode), command: event.modifierFlags.contains(.command), shift: event.modifierFlags.contains(.shift), option: event.modifierFlags.contains(.option), characters: event.charactersIgnoringModifiers) }
            return handled ? nil : event
        }
    }

    func handle(keyCode: Int, command cmd: Bool, shift: Bool, option: Bool, characters: String?) -> Bool {
        let model = ClipboardModel.shared
        guard model.visible || model.inIsland else { return false }
        if model.inIsland, ClipsCard.hidden { if keyCode == 53 { hide() }; return true }
        let list = model.shown
        switch keyCode {
        case 53: // esc
            if !model.query.isEmpty { model.query = ""; return true }
            hide(); return true
        case 126: // ↑
            model.keysTookOver()
            withAnimation(Motion.snappy) { model.selection = max(0, model.selection - 1) }; return true
        case 125: // ↓
            model.keysTookOver()
            withAnimation(Motion.snappy) { model.selection = min(max(0, list.count - 1), model.selection + 1) }; return true
        case 36, 76: // return
            guard list.indices.contains(model.selection) else { return true }
            if option { paste(list[model.selection], as: shift ? .reference : .withSource); return true }
            cmd ? copyOnly(list[model.selection]) : paste(list[model.selection]); return true
        case 48 where model.inIsland: return true   // no filters there
        case 48: // tab cycles the filter
            let all = ClipFilter.allCases
            let i = all.firstIndex(of: model.filter) ?? 0
            withAnimation(Motion.snappy) { model.filter = all[(i + (shift ? all.count - 1 : 1)) % all.count]; model.selection = 0 }
            return true
        case 49 where model.query.isEmpty: // space looks closer
            guard list.indices.contains(model.selection) else { return true }
            let item = list[model.selection]
            let url = item.kind == .file ? item.filePaths.first.map { URL(fileURLWithPath: $0) } : item.imageFile.map { ClipboardModel.folder.appendingPathComponent($0) }
            if let url { hide(); Activities.shared.preview(url) }
            return true
        case 51: // delete
            // Needs ⌘, so a stray Delete while searching never loses a clip.
            guard cmd, list.indices.contains(model.selection) else { return false }
            model.delete(list[model.selection]); return true
        default:
            if cmd, let ch = characters {
                if ch == "z", model.deleted != nil { model.undoDelete(); return true }
                if ch == "p", list.indices.contains(model.selection) { model.togglePin(list[model.selection]); return true }
                if ch == "o", list.indices.contains(model.selection), list[model.selection].canOpenSource { list[model.selection].openSource(); return true }
                if let n = Int(ch), (1...9).contains(n), list.indices.contains(n - 1) { paste(list[n - 1]); return true }
            }
            return false
        }
    }

    func copyOnly(_ item: ClipItem) {
        ClipboardModel.shared.copy(item)
        haptic()
        withAnimation(Motion.snappy) { ClipboardModel.shared.toast = "Copied"; ClipboardModel.shared.copied = item.id }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { ClipboardController.shared.hide() }
    }

    /// Copies the clip, hands focus back to the app you came from and presses ⌘V
    /// for you (needs Accessibility permission; otherwise it just copies).
    func paste(_ item: ClipItem, as style: PasteStyle = .plain) {
        if ClipboardModel.shared.inIsland { return pasteFromIsland(item, as: style) }
        ClipboardModel.shared.copy(item, as: style)
        haptic()
        let target = previousApp
        hide()
        if intoNote { NoteWindow.shared.pasteClip(); return }
        guard AXIsProcessTrusted() else {
            LiveCenter.shared.post(title: "Copied", detail: "Press ⌘V to paste. Allow Accessibility in Settings to paste automatically.", kind: "clipboard", notify: false)
            return
        }
        target?.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { MainActor.assumeIsolated { Self.pressPaste() } }
    }

    /// The same from the island's Clipboard tab. The island never takes the front, so the app you're in is the one to paste into,
    /// unless Veylit itself is in front. Then it's the one you came from.
    func pasteFromIsland(_ item: ClipItem, as style: PasteStyle) {
        let front = NSWorkspace.shared.frontmostApplication, target = front == .current ? previousApp : front
        let note = ClipboardModel.shared.inIsland ? intoNote : NoteWindow.shared.isKey
        ClipboardModel.shared.copy(item, as: style)
        haptic()
        IslandController.shared?.collapse()
        if note { NoteWindow.shared.pasteClip(); return }
        guard AXIsProcessTrusted() else {
            LiveCenter.shared.post(title: "Copied", detail: "Press ⌘V to paste. Allow Accessibility in Settings to paste automatically.", kind: "clipboard", notify: false)
            return
        }
        target?.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { MainActor.assumeIsolated { Self.pressPaste() } }
    }

    private static func pressPaste() {
        let src = CGEventSource(stateID: .combinedSessionState)
        let down = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: true)
        let up = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: false)
        down?.flags = .maskCommand; up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap); up?.post(tap: .cghidEventTap)
    }
}
