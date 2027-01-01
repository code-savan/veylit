// The floating note: ⌃⌥N, anywhere, over any app. It stays put while you work
// in other windows. Esc puts it away.

import AppKit
import SwiftUI
import UniformTypeIdentifiers

final class NotePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { NoteWindow.shared.hide() }
    /// There's no menu bar behind this window, so it handles the usual keys itself.
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        guard e.type == .keyDown, e.modifierFlags.intersection([.command, .control, .option]) == .command, let k = e.charactersIgnoringModifiers?.lowercased() else { return super.performKeyEquivalent(with: e) }
        let shift = e.modifierFlags.contains(.shift), text = NoteWindow.shared.text
        func send(_ s: Selector) -> Bool { NSApp.sendAction(s, to: nil, from: self) }
        switch k {
        case "c": return send(#selector(NSText.copy(_:)))
        case "x": return send(#selector(NSText.cut(_:)))
        case "v": return send(#selector(NSText.paste(_:)))
        case "a": return send(#selector(NSText.selectAll(_:)))
        case "z": if shift { firstResponder?.undoManager?.redo() } else { firstResponder?.undoManager?.undo() }; return true
        case "b": text.toggle(.bold); return true
        case "i": text.toggle(.italic); return true
        case "u": text.underline(nil); return true
        case "n": NotesModel.shared.new(); makeFirstResponder(text); return true
        case "\\": withAnimation(Motion.pick(Motion.smooth)) { NotesModel.shared.sidebar.toggle() }; return true
        case "w": NoteWindow.shared.hide(); return true
        default: return super.performKeyEquivalent(with: e)
        }
    }
}

@MainActor
final class NoteWindow {
    static let shared = NoteWindow()
    private var panel: NotePanel?
    private var hidden = Date()
    let text = NoteTextView.make()

    var isOpen: Bool { panel?.isVisible == true }
    var isKey: Bool { panel?.isVisible == true && panel?.isKeyWindow == true }

    /// Fading out. A press during that time brings the note straight back.
    private var leaving = false

    /// Puts the note away only when it's in front of you and being typed in. Anything else, such as a
    /// note left on another desktop or behind a full screen app, brings it to you.
    func toggle() { isKey && !leaving && panel?.inSight == true ? hide() : show() }

    private func focus() { panel?.orderFrontRegardless(); panel?.makeKey(); panel?.makeFirstResponder(text) }

    func show(resume: Bool = false) {
        guard P.notes else { return }
        Unlock.shared.open(.notes) { self.present(resume: resume) }
    }

    private func present(resume: Bool) {
        let m = NotesModel.shared
        if panel == nil { make() }
        guard let panel else { return }
        Tips.used("note")
        let back = leaving
        leaving = false
        if back { focus(); panel.animator().alphaValue = 1 }
        else if !panel.isVisible {
            let fresh = !resume && (P.defaults.string(forKey: "notesStart") ?? "new") == "new" && Date().timeIntervalSince(hidden) > 300
            if fresh, !NoteHTML.blank(m.current.lines) { m.new() } else { Task { await m.catchUp() } }
            if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(panel.frame.insetBy(dx: 60, dy: 60)) }) { place(panel) }
            panel.alphaValue = 0
            focus()
            NSAnimationContext.runAnimationGroup { $0.duration = Motion.reduceMotion ? 0 : 0.16; panel.animator().alphaValue = 1 }
        } else { focus() }
        if m.sidebar { Task { await m.refresh() } }
    }

    func hide() {
        guard let panel, panel.isVisible, !leaving else { return }
        leaving = true
        hidden = Date()
        NotesModel.shared.finish()
        NSAnimationContext.runAnimationGroup({ $0.duration = Motion.reduceMotion ? 0 : 0.12; panel.animator().alphaValue = 0 }) {
            MainActor.assumeIsolated { if self.leaving { self.leaving = false; panel.orderOut(nil); IslandController.shared?.passKeyboardOn() } }
        }
    }

    /// The clipboard window hands a clip over while the note is in use.
    func pasteClip() { focus(); text.paste(nil) }

    private func place(_ p: NSPanel) {
        let v = (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        p.setFrame(CGRect(x: v.maxX - 480, y: v.maxY - 440, width: 440, height: 400), display: false)
    }

    private func make() {
        let p = NotePanel(contentRect: CGRect(x: 0, y: 0, width: 440, height: 400), styleMask: [.titled, .fullSizeContentView, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        p.title = "Note"; p.titleVisibility = .hidden; p.titlebarAppearsTransparent = true
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { p.standardWindowButton(b)?.isHidden = true }
        p.level = .floating; p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        p.isMovableByWindowBackground = true
        p.appearance = NSAppearance(named: .darkAqua)
        p.isOpaque = false; p.backgroundColor = .clear
        p.minSize = CGSize(width: 340, height: 240)
        let host = NSHostingView(rootView: NoteWindowView()); host.sizingOptions = []
        p.contentView = host
        place(p)
        p.setFrameUsingName("VeylitNote"); p.setFrameAutosaveName("VeylitNote")
        let m = NotesModel.shared
        m.show = { [text] in text.load($0, viewOnly: $1) }
        m.take = { [text] in text.lines }
        text.load(m.current.lines, viewOnly: m.current.viewOnly)
        panel = p
    }

    func addPicture() {
        let o = NSOpenPanel(); o.allowedContentTypes = [.image]; o.allowsMultipleSelection = true; o.level = .modalPanel
        o.begin { r in MainActor.assumeIsolated { if r == .OK { NoteWindow.shared.text.insert(images: o.urls.compactMap { try? Data(contentsOf: $0) }) }; NoteWindow.shared.focus() } }
    }

    /// Debug helper: render the note to a PNG.
    func snapshot(to path: String) {
        guard let v = panel?.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}

// MARK: - Text

extension NSAttributedString.Key { static let noteHead = NSAttributedString.Key("veylitHead") }

/// A picture in a note, with the exact file it came from.
final class NotePicture: NSTextAttachment { var raw = Data() }

final class NoteTextView: NSTextView {
    /// The first line of a note started here is its title, like in Notes.
    private var titled = true
    private static let body = NSFont.systemFont(ofSize: 14.5)

    static func make() -> NoteTextView {
        let t = NoteTextView(usingTextLayoutManager: false)
        t.isRichText = true; t.allowsUndo = true; t.importsGraphics = false; t.drawsBackground = false
        t.textContainerInset = NSSize(width: 14, height: 6)
        t.isVerticallyResizable = true; t.isHorizontallyResizable = false; t.autoresizingMask = [.width]
        t.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        t.textContainer?.widthTracksTextView = true
        t.insertionPointColor = NSColor(Ink.focus)
        t.isAutomaticQuoteSubstitutionEnabled = false; t.isContinuousSpellCheckingEnabled = true; t.usesFontPanel = false
        t.registerForDraggedTypes([.fileURL, .png, .tiff, .string])
        t.setAccessibilityLabel("Note")
        t.typingAttributes = style(1)
        return t
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override func cancelOperation(_ sender: Any?) { NoteWindow.shared.hide() }
    override func complete(_ sender: Any?) { NoteWindow.shared.hide() }

    static func style(_ head: Int, bold: Bool = false, italic: Bool = false, underline: Bool = false) -> [NSAttributedString.Key: Any] {
        var f = head == 1 ? NSFont.systemFont(ofSize: 21, weight: .bold) : head == 2 ? .systemFont(ofSize: 17.5, weight: .bold) : head == 3 ? .systemFont(ofSize: 15.5, weight: .semibold) : body
        if bold && head == 0 { f = NSFontManager.shared.convert(f, toHaveTrait: .boldFontMask) }
        if italic { f = NSFontManager.shared.convert(f, toHaveTrait: .italicFontMask) }
        let p = NSMutableParagraphStyle(); p.lineSpacing = 3; p.paragraphSpacing = head > 0 ? 5 : 2
        var a: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: NSColor.white.withAlphaComponent(0.93), .paragraphStyle: p]
        if head > 0 { a[.noteHead] = head }
        if italic { a[.obliqueness] = f.fontDescriptor.symbolicTraits.contains(.italic) ? 0 : 0.16 }
        if underline { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        return a
    }

    static func picture(_ data: Data) -> NSAttributedString? {
        guard let img = NSImage(data: data), img.size.width > 0 else { return nil }
        let a = NotePicture(); a.raw = data
        let k = min(1, 380 / img.size.width, 460 / img.size.height)
        a.image = img; a.bounds = CGRect(x: 0, y: 0, width: img.size.width * k, height: img.size.height * k)
        let s = NSMutableAttributedString(attachment: a); s.addAttributes(style(0), range: NSRange(location: 0, length: s.length)); return s
    }

    static func attributed(_ lines: [NoteLine]) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for (n, l) in lines.enumerated() {
            for p in l.pieces {
                if let d = p.image { if let s = picture(d) { out.append(s) } }
                else { out.append(NSAttributedString(string: p.text, attributes: style(l.head, bold: p.bold, italic: p.italic, underline: p.underline))) }
            }
            if n < lines.count - 1 { out.append(NSAttributedString(string: "\n", attributes: style(l.head))) }
        }
        return out
    }

    static func lines(_ s: NSAttributedString) -> [NoteLine] {
        var out: [NoteLine] = []
        let str = s.string as NSString
        var at = 0
        while at <= str.length {
            let end = str.rangeOfCharacter(from: .newlines, range: NSRange(location: at, length: str.length - at))
            let r = NSRange(location: at, length: (end.location == NSNotFound ? str.length : end.location) - at)
            var line = NoteLine()
            if r.length > 0 {
                line.head = s.attribute(.noteHead, at: r.location, effectiveRange: nil) as? Int ?? 0
                s.enumerateAttributes(in: r) { a, sub, _ in
                    if a[.attachment] != nil { if let d = (a[.attachment] as? NotePicture)?.raw { line.pieces.append(NotePiece(image: d)) }; return }
                    let traits = (a[.font] as? NSFont)?.fontDescriptor.symbolicTraits ?? []
                    let p = NotePiece(text: str.substring(with: sub), bold: line.head == 0 && traits.contains(.bold), italic: traits.contains(.italic) || (a[.obliqueness] as? Double ?? 0) > 0, underline: (a[.underlineStyle] as? Int ?? 0) != 0)
                    if let l = line.pieces.last, l.image == nil, l.bold == p.bold, l.italic == p.italic, l.underline == p.underline { line.pieces[line.pieces.count - 1].text += p.text } else { line.pieces.append(p) }
                }
            }
            out.append(line)
            guard end.location != NSNotFound else { break }
            at = end.location + end.length
        }
        while out.count > 1, out.last?.pieces.isEmpty == true { out.removeLast() }
        return out
    }

    var lines: [NoteLine] { Self.lines(textStorage ?? NSTextStorage()) }

    func load(_ lines: [NoteLine], viewOnly: Bool) {
        titled = NoteHTML.blank(lines) || lines.first?.head == 1
        textStorage?.setAttributedString(Self.attributed(lines))
        undoManager?.removeAllActions()
        isEditable = !viewOnly; isSelectable = true
        setSelectedRange(NSRange(location: string.utf16.count, length: 0))
        typingAttributes = Self.style(string.isEmpty ? 1 : 0)
        scrollRangeToVisible(selectedRange())
        needsDisplay = true
    }

    // MARK: editing

    override func insertNewline(_ sender: Any?) {
        super.insertNewline(sender)
        restyle(at: selectedRange().location, head: 0)
        typingAttributes = Self.style(0)
    }

    private func restyle(at i: Int, head: Int) {
        guard let s = textStorage else { return }
        let r = (s.string as NSString).paragraphRange(for: NSRange(location: min(i, s.length), length: 0))
        guard r.length > 0 else { return }
        s.beginEditing()
        s.enumerateAttributes(in: r) { a, sub, _ in
            guard a[.attachment] == nil, (a[.noteHead] as? Int ?? 0) != head else { return }
            let t = (a[.font] as? NSFont)?.fontDescriptor.symbolicTraits ?? []
            s.setAttributes(Self.style(head, italic: t.contains(.italic), underline: a[.underlineStyle] != nil), range: sub)
        }
        s.endEditing()
    }

    override func didChangeText() {
        super.didChangeText()
        if titled {
            restyle(at: 0, head: 1)
            let caret = selectedRange().location
            if !(string as NSString).substring(to: min(caret, string.utf16.count)).contains(where: \.isNewline) { typingAttributes = Self.style(1) }
        }
        needsDisplay = true
        NotesModel.shared.typed()
    }

    func toggle(_ trait: NSFontDescriptor.SymbolicTraits) {
        guard isEditable, let s = textStorage else { return }
        let r = selectedRange()
        func has(_ a: [NSAttributedString.Key: Any]) -> (Bool, Bool) {
            let t = (a[.font] as? NSFont)?.fontDescriptor.symbolicTraits ?? []
            return (t.contains(.bold), t.contains(.italic) || (a[.obliqueness] as? Double ?? 0) > 0)
        }
        func flip(_ a: [NSAttributedString.Key: Any], on: Bool) -> [NSAttributedString.Key: Any] {
            let h = has(a)
            return Self.style(a[.noteHead] as? Int ?? 0, bold: trait == .bold ? on : h.0, italic: trait == .italic ? on : h.1, underline: (a[.underlineStyle] as? Int ?? 0) != 0)
        }
        let first = r.length > 0 ? s.attributes(at: r.location, effectiveRange: nil) : typingAttributes
        let on = !(trait == .bold ? has(first).0 : has(first).1)
        if r.length == 0 { typingAttributes = flip(typingAttributes, on: on); return }
        guard shouldChangeText(in: r, replacementString: nil) else { return }
        s.enumerateAttributes(in: r) { a, sub, _ in if a[.attachment] == nil { s.setAttributes(flip(a, on: on), range: sub) } }
        didChangeText()
    }

    // MARK: pasting and dropping

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.fileURL, .png, .tiff, .string] }
    /// A picture copied on its own goes out as a picture, so it can be pasted anywhere, here included.
    override func copy(_ sender: Any?) {
        let r = selectedRange()
        guard r.length == 1, let p = textStorage?.attribute(.attachment, at: r.location, effectiveRange: nil) as? NotePicture, let img = NSImage(data: p.raw) else { super.copy(sender); return }
        NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([img])
    }
    override func paste(_ sender: Any?) { _ = take(.general) }
    override func readSelection(from pb: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool { take(pb) }

    private func take(_ pb: NSPasteboard) -> Bool {
        guard isEditable else { return false }
        let files = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        if !files.isEmpty {
            let pics = files.filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }.compactMap { try? Data(contentsOf: $0) }
            if !pics.isEmpty { insert(images: pics); return true }
            insert(plain: files.map(\.path).joined(separator: "\n")); return true
        }
        if let s = pb.string(forType: .string), !s.isEmpty { insert(plain: s); return true }
        if let d = pb.data(forType: .png) ?? pb.data(forType: .tiff) { insert(images: [d]); return true }
        return false
    }

    private func put(_ s: NSAttributedString) {
        let r = selectedRange()
        guard let store = textStorage, shouldChangeText(in: r, replacementString: s.string) else { return }
        store.replaceCharacters(in: r, with: s)
        setSelectedRange(NSRange(location: r.location + s.length, length: 0))
        didChangeText()
        scrollRangeToVisible(selectedRange())
    }

    func insert(plain: String) {
        let parts = plain.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        let s = NSMutableAttributedString(string: String(parts[0]), attributes: typingAttributes)
        if parts.count > 1 { s.append(NSAttributedString(string: "\n" + parts[1], attributes: Self.style(0))) }
        put(s)
        if parts.count > 1 { typingAttributes = Self.style(0) }
    }

    func insert(images: [Data]) {
        guard isEditable else { return }
        let s = NSMutableAttributedString()
        let here = (string as NSString).paragraphRange(for: NSRange(location: selectedRange().location, length: 0))
        if selectedRange().location > here.location { s.append(NSAttributedString(string: "\n", attributes: Self.style(0))) }
        for d in images { if let d = Self.compact(d), let p = Self.picture(d) { s.append(p); s.append(NSAttributedString(string: "\n", attributes: Self.style(0))) } }
        guard s.length > 1 else { NSSound.beep(); return }
        put(s)
        typingAttributes = Self.style(0)
    }

    /// Keeps notes light: 2,000 points on the long side, PNG for screenshots, JPEG for photos.
    static func compact(_ data: Data) -> Data? {
        let o = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2000] as CFDictionary
        guard let src = CGImageSourceCreateWithData(data as CFData, nil), let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, o) else { return nil }
        let rep = NSBitmapImageRep(cgImage: cg)
        let png = rep.representation(using: .png, properties: [:])
        if let png, png.count < 1_500_000 || cg.alphaInfo == .premultipliedLast { return png }
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) ?? png
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty else { return }
        ("Title" as NSString).draw(at: NSPoint(x: textContainerInset.width + 5, y: textContainerInset.height), withAttributes: [.font: NSFont.systemFont(ofSize: 21, weight: .bold), .foregroundColor: NSColor.white.withAlphaComponent(0.4)])
    }
}

private struct NoteEditor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSScrollView {
        let s = NSScrollView(); s.drawsBackground = false; s.hasVerticalScroller = true; s.autohidesScrollers = true; s.scrollerStyle = .overlay
        let t = NoteWindow.shared.text
        t.frame = NSRect(origin: .zero, size: s.contentSize); s.documentView = t
        return s
    }
    func updateNSView(_ v: NSScrollView, context: Context) {}
}

/// An empty stretch you can hold to move the window.
struct WindowDragArea: NSViewRepresentable {
    final class Handle: NSView {
        override func mouseDown(with e: NSEvent) { window?.performDrag(with: e) }
        override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    }
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ v: Handle, context: Context) {}
}

// MARK: - Window

struct NoteWindowView: View {
    var body: some View {
        let m = NotesModel.shared
        HStack(spacing: 0) {
            if m.sidebar {
                NoteSidebar().frame(width: 190).transition(.move(edge: .leading).combined(with: .opacity))
                Rectangle().fill(Ink.hairline).frame(width: 1)
            }
            VStack(spacing: 0) {
                toolbar
                NoteEditor()
                bottom
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(GlassSurface(radius: 16, tint: 0.72))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark).foregroundStyle(Ink.primary)
    }

    private var toolbar: some View {
        let m = NotesModel.shared, t = NoteWindow.shared.text
        return HStack(spacing: 2) {
            tool("sidebar.left", "Your notes (⌘\\)") { withAnimation(Motion.pick(Motion.smooth)) { m.sidebar.toggle() } }
            Spacer()
            if !m.current.viewOnly {
                tool("bold", "Bold (⌘B)") { t.toggle(.bold) }
                tool("italic", "Italic (⌘I)") { t.toggle(.italic) }
                tool("photo", "Add a picture") { NoteWindow.shared.addPicture() }
            }
            tool("square.and.pencil", "New note (⌘N)") { m.new() }
            Menu {
                Toggle("Show First Line in the Notch", isOn: Binding(get: { Activities.shared.taskPinned }, set: { on in withAnimation(Motion.pick(Motion.smooth)) { Activities.shared.taskPinned = on } }))
                if m.current.notesID != nil { Button("Open in Notes") { m.showInNotes() } }
                Button("Notes Settings…") { AppDelegate.shared?.openSettings(pane: .notes) }
            } label: { Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold)).frame(width: 28, height: 28) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("More")
            tool("xmark", "Close (esc)") { NoteWindow.shared.hide() }
        }
        .padding(.horizontal, 10).frame(height: 44)
        .background(WindowDragArea())
    }

    private func tool(_ symbol: String, _ name: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Image(systemName: symbol).font(.system(size: 13, weight: .medium)) }
            .buttonStyle(IconButtonStyle(size: 28)).help(name).accessibilityLabel(name)
    }

    @ViewBuilder private var bottom: some View {
        let m = NotesModel.shared
        VStack(alignment: .leading, spacing: 8) {
            if !m.connected && !m.asked {
                Text("Save your notes to the Notes app? You'll have them on your iPhone too, if Notes uses iCloud.").fixedSize(horizontal: false, vertical: true)
                HStack { Button("Connect Notes") { m.connect() }.buttonStyle(ChipButtonStyle(prominent: true)).fixedSize(); Button("Not Now") { m.asked = true }.buttonStyle(ChipButtonStyle()) }
            } else if m.state == .refused {
                Text("Veylit isn't allowed to use Notes yet. This note is safe on this Mac.").fixedSize(horizontal: false, vertical: true)
                HStack { Button("Open System Settings") { m.openPermission() }.buttonStyle(ChipButtonStyle(prominent: true)); Button("Try Again") { m.retry() }.buttonStyle(ChipButtonStyle()) }
            } else if m.state == .changed {
                Text("This note was also changed in Notes.").fixedSize(horizontal: false, vertical: true)
                HStack { Button("Use That One") { Task { await m.useTheirs() } }.buttonStyle(ChipButtonStyle(prominent: true)); Button("Save Mine as a New Note") { m.keepMine() }.buttonStyle(ChipButtonStyle()) }
            } else if m.current.viewOnly {
                HStack {
                    Text("Edit this one in Notes, so nothing in it is lost.").fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Open in Notes") { m.showInNotes() }.buttonStyle(ChipButtonStyle(prominent: true))
                }
            } else {
                HStack(spacing: 5) {
                    if m.state == .failed { Text("Couldn't reach Notes. Safe on this Mac."); Button("Try Again") { m.retry() }.buttonStyle(ChipButtonStyle()) }
                    else { Text(status) }
                    Spacer()
                }
                .frame(minHeight: 18)
            }
        }
        .font(.system(size: 12)).foregroundStyle(Ink.secondary)
        .padding(.horizontal, 18).padding(.vertical, 10)
        .background(WindowDragArea())
    }

    private var status: String {
        let m = NotesModel.shared
        if m.state == .saving { return "Saving to Notes…" }
        if m.current.html.isEmpty { return "Paste or drop a picture anywhere" }
        return m.connected && m.current.notesID != nil && !m.current.dirty ? "Saved in Notes" : "Saved on this Mac"
    }
}

private struct NoteSidebar: View {
    var body: some View {
        let m = NotesModel.shared
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Ink.secondary)
                TextField("Search titles", text: Binding(get: { m.search }, set: { m.search = $0 })).textFieldStyle(.plain).font(.system(size: 12.5))
            }
            .padding(.horizontal, 9).frame(height: 28).background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Ink.fill))
            .padding(8)
            if Activities.shared.privacy {
                message("Hidden while Privacy is on")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        row(m.current.title, date: m.current.edited, selected: true) {}
                        ForEach(m.local) { d in
                            row(d.title, date: d.edited, selected: false) { m.open(local: d.id) }
                                .contextMenu { Button("Delete", role: .destructive) { m.delete(local: d.id) } }
                        }
                        ForEach(m.found.filter { $0.id != m.current.notesID }) { r in
                            row(r.name.isEmpty ? "New note" : r.name, date: Date(timeIntervalSince1970: r.date), selected: false) { Task { await m.open(r) } }
                        }
                    }
                    .padding(.horizontal, 6)
                }
                if m.loading && m.rows.isEmpty { HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Asking Notes…") }.font(.system(size: 11.5)).foregroundStyle(Ink.secondary).padding(10) }
                else if !m.connected && m.asked { Button("Connect Notes") { m.connect() }.buttonStyle(ChipButtonStyle()).padding(10) }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.white.opacity(0.03))
    }

    private func message(_ s: String) -> some View { Text(s).font(.system(size: 12)).foregroundStyle(Ink.secondary).multilineTextAlignment(.center).padding().frame(maxHeight: .infinity) }

    private func row(_ title: String, date: Date, selected: Bool, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text(Calendar.current.isDateInToday(date) ? date.formatted(date: .omitted, time: .shortened) : date.formatted(.dateTime.day().month())).font(.system(size: 11)).foregroundStyle(Ink.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 9).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(selected ? 0.14 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
