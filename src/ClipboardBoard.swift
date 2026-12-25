// The clipboard window: your copies on the left, the chosen one in full on the
// right, and what you can do with it along the bottom.
// Hover to look, click to copy. Or type to search, ↑ ↓ to choose, ↩ to paste.

import AppKit
import SwiftUI

struct ClipboardTray: View {
    static let size = CGSize(width: 780, height: 500)
    @FocusState private var searchFocused: Bool

    var body: some View {
        let model = ClipboardModel.shared
        let items = model.filtered
        let chosen = items.indices.contains(model.selection) ? items[model.selection] : nil
        VStack(spacing: 0) {
            searchRow
            FilterBar().padding(.horizontal, Space.l).padding(.bottom, Space.m).background(WindowDragArea())
            Rectangle().fill(Ink.hairline).frame(height: 1)
            if items.isEmpty { empty } else {
                HStack(spacing: 0) {
                    list(items).frame(width: 312)
                    Rectangle().fill(Ink.hairline).frame(width: 1)
                    if let chosen { ClipPreview(item: chosen).id(chosen.id).transition(.opacity) } else { Spacer() }
                }
                .frame(maxHeight: .infinity)
            }
            Rectangle().fill(Ink.hairline).frame(height: 1)
            footer(chosen)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(GlassSurface(radius: 24, tint: 0.7))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: .black.opacity(0.4), radius: 30, y: 16)
        .padding(.top, 20)
        .scaleEffect(model.visible ? 1 : 0.96)
        .opacity(model.visible ? 1 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
        .foregroundStyle(Ink.primary)
        .onChange(of: model.visible) { _, v in if v { searchFocused = true } }
        .onAppear { searchFocused = true }
    }

    private var searchRow: some View {
        let model = ClipboardModel.shared
        return HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .medium)).foregroundStyle(Ink.secondary)
            TextField("Search everything you copied", text: Binding(get: { model.query }, set: { model.query = $0; model.selection = 0 }))
                .textFieldStyle(.plain).font(.system(size: 18)).focused($searchFocused)
            if !model.query.isEmpty {
                Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundStyle(Ink.secondary) }
                    .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
            Menu {
                Button("Clear History (Keep Pinned)") { model.clear() }
                Button("Clear Everything") { model.clear(keepPinned: false) }
                Divider()
                Button("Clipboard Settings…") { ClipboardController.shared.hide(); AppDelegate.shared?.openSettings(pane: .clipboard) }
            } label: { Image(systemName: "ellipsis").font(.system(size: 13, weight: .bold)).frame(width: 28, height: 28) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("More")
        }
        .padding(.leading, Space.xl).padding(.trailing, Space.l).frame(height: 56).background(WindowDragArea())
    }

    // MARK: list

    /// Pinned first, then by day. The order matches `filtered`, so the arrow keys follow it.
    private static func group(_ item: ClipItem) -> String {
        if item.pinned { return "Pinned" }
        let c = Calendar.current
        if c.isDateInToday(item.date) { return "Today" }
        if c.isDateInYesterday(item.date) { return "Yesterday" }
        return item.date.formatted(.dateTime.weekday(.wide).day().month())
    }

    private func list(_ items: [ClipItem]) -> some View {
        let model = ClipboardModel.shared
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        let title = Self.group(item)
                        VStack(alignment: .leading, spacing: 2) {
                            if index == 0 || Self.group(items[index - 1]) != title {
                                Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.secondary)
                                    .padding(.leading, 10).padding(.top, index == 0 ? 2 : 12).padding(.bottom, 2)
                                    .accessibilityAddTraits(.isHeader)
                            }
                            ClipRow(item: item, index: index, selected: index == model.selection)
                                .onTapGesture(count: 2) { ClipboardController.shared.paste(item) }
                                .simultaneousGesture(TapGesture().onEnded { model.point(at: index); ClipboardController.shared.copyOnly(item) })
                                .contextMenu { ClipMenu(item: item) }
                                .onDrag { item.dragProvider }
                        }
                        .id(item.id)
                    }
                }
                .padding(Space.s)
            }
            .onChange(of: model.selection) { _, i in
                // What the pointer chose is already in view, and moving it would pull it away.
                if model.pointed == i { return }
                if items.indices.contains(i) { withAnimation(Motion.pick(Motion.smooth)) { proxy.scrollTo(items[i].id) } }
            }
        }
    }

    private var empty: some View {
        let model = ClipboardModel.shared, searching = !model.query.isEmpty, filtered = model.filter != .all
        return VStack(spacing: 8) {
            Image(systemName: searching ? "magnifyingglass" : "doc.on.clipboard").font(.system(size: 30, weight: .light)).foregroundStyle(Ink.secondary)
            Text(searching ? "Nothing matches “\(model.query)”" : filtered ? "No \(model.filter.title.lowercased()) here" : "Nothing copied yet").font(.system(size: 15, weight: .semibold))
            Text(!P.clipboard ? "Clipboard history is off. You can turn it on in Settings." : searching ? "Try fewer letters. Words inside pictures count too." : "Copy something with ⌘C and it will wait here.")
                .font(.system(size: 13)).foregroundStyle(Ink.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: actions

    private func footer(_ item: ClipItem?) -> some View {
        let model = ClipboardModel.shared, c = ClipboardController.shared
        return HStack(spacing: Space.xs) {
            if model.deleted != nil {
                Text("Deleted").font(.system(size: 12)).foregroundStyle(Ink.secondary).padding(.leading, Space.s)
                BoardAction(title: "Undo", keys: "⌘Z") { model.undoDelete() }
            } else if let toast = model.toast {
                Label(toast, systemImage: "checkmark.circle.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.focus).padding(.leading, Space.s)
            }
            Spacer()
            if let item {
                BoardAction(title: "Delete", keys: "⌘⌫") { model.delete(item) }
                BoardAction(title: item.pinned ? "Unpin" : "Pin", keys: "⌘P") { model.togglePin(item) }
                BoardAction(title: "Copy", keys: "⌘↩") { c.copyOnly(item) }
                if item.canCite { BoardAction(title: "With Source", keys: "⌥↩") { c.paste(item, as: .withSource) } }
                BoardAction(title: model.pasteInto.map { "Paste into \($0)" } ?? "Paste", keys: "↩", main: true) { c.paste(item) }
            }
        }
        .lineLimit(1)
        .padding(.horizontal, Space.m).frame(height: 48).background(WindowDragArea())
    }
}

/// A button that also teaches its key.
private struct BoardAction: View {
    var title: String
    var keys: String
    var main = false
    var action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Text(title).font(.system(size: 12.5, weight: main ? .semibold : .medium)).frame(maxWidth: 210).fixedSize(horizontal: true, vertical: false)
                Text(keys).font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(main ? Color.black.opacity(0.55) : Ink.secondary).fixedSize()
            }
            .foregroundStyle(main ? Color.black : Ink.primary)
            .padding(.horizontal, 11).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(main ? (hover ? 1 : 0.92) : (hover ? 0.12 : 0))))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hover = $0 }
        .accessibilityLabel(title)
    }
}

private struct ClipMenu: View {
    let item: ClipItem
    var body: some View {
        let model = ClipboardModel.shared
        Button("Paste") { ClipboardController.shared.paste(item) }
        if item.canCite {
            Button("Paste with Source") { ClipboardController.shared.paste(item, as: .withSource) }
            Button("Paste Reference") { ClipboardController.shared.paste(item, as: .reference) }
        }
        Button("Copy") { ClipboardController.shared.copyOnly(item) }
        Button(item.pinned ? "Unpin" : "Pin") { model.togglePin(item) }
        if let words = item.words, !words.isEmpty { Button("Copy Text in Image") { model.copyWords(item) } }
        if item.canOpenSource { Button(item.source?.file != nil ? "Show Source in Finder" : "Open Source") { item.openSource() } }
        if item.kind == .link, let url = URL(string: item.text) { Button("Open Link") { NSWorkspace.shared.open(url) } }
        if item.kind == .file { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(item.filePaths.map { URL(fileURLWithPath: $0) }) } }
        Divider()
        Button("Delete") { model.delete(item) }
    }
}

private struct FilterBar: View {
    @Namespace private var ns
    var body: some View {
        let model = ClipboardModel.shared
        HStack(spacing: Space.xs) {
            ForEach(ClipFilter.allCases) { f in
                let on = model.filter == f
                Button { withAnimation(Motion.pick(Motion.snappy)) { model.filter = f; model.selection = 0 } } label: {
                    Text(f.title).font(.system(size: 12.5, weight: .medium)).fixedSize()
                        .foregroundStyle(on ? Color.black : Ink.secondary)
                        .padding(.horizontal, 11).frame(height: 26)
                        .background { if on { Capsule().fill(Color.white.opacity(0.92)).matchedGeometryEffect(id: "filter", in: ns) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            Spacer()
        }
    }
}

// MARK: - Row

struct ClipRow: View {
    let item: ClipItem
    let index: Int
    let selected: Bool
    @State private var hover = false
    @State private var rest: Task<Void, Never>?

    static func label(_ item: ClipItem) -> String {
        switch item.kind {
        case .link:
            guard let u = URL(string: item.text), let host = u.host else { return item.text }
            return host.replacingOccurrences(of: "www.", with: "") + (u.path == "/" ? "" : u.path)
        case .image: return item.words?.split(separator: "\n").first.map(String.init) ?? item.text
        default: return item.text.prefix(200).split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? item.text
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            thumbnail
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.label(item)).font(.system(size: 13.5)).lineLimit(1).truncationMode(item.kind == .file ? .middle : .tail)
                HStack(spacing: 4) {
                    if let icon = item.appBundleID.flatMap(AppIcons.icon) { Image(nsImage: icon).resizable().frame(width: 12, height: 12) }
                    Text(-item.date.timeIntervalSinceNow < 60 ? "Just now" : item.date.formatted(date: .omitted, time: .shortened))
                    if let source = item.source { Text("· " + source.name).lineLimit(1).truncationMode(.middle) }
                }
                .font(.system(size: 11)).foregroundStyle(Ink.secondary)
            }
            Spacer(minLength: 0)
            if item.pinned { Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(Ink.alarm).accessibilityLabel("Pinned") }
            if ClipboardModel.shared.copied == item.id {
                Label("Copied", systemImage: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.focus).transition(.scale(scale: 0.8).combined(with: .opacity))
            } else if index < 9 { Text("⌘\(index + 1)").font(.system(size: 11, weight: .medium, design: .rounded)).foregroundStyle(selected ? Ink.secondary : Ink.tertiary) }
        }
        .padding(.horizontal, 10).frame(height: 48)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(selected ? 0.15 : hover ? 0.06 : 0)))
        .contentShape(Rectangle())
        .onHover { inside in
            hover = inside
            rest?.cancel()
            // A short rest, so crossing the list on the way to the preview doesn't change it.
            if inside { rest = Task { try? await Task.sleep(for: .milliseconds(90)); if !Task.isCancelled { ClipboardModel.shared.hover(index) } } }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.title), \(item.text.prefix(200))\(item.pinned ? ", pinned" : "")")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint("Copies it")
        .accessibilityAction { ClipboardController.shared.copyOnly(item) }
    }

    private var thumbnail: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return Group {
            switch item.kind {
            case .image:
                if let img = ClipboardModel.shared.thumb(for: item) { Image(nsImage: img).resizable().scaledToFill() }
                else { Image(systemName: "photo").foregroundStyle(item.tint) }
            case .color: item.tint
            case .file: Image(nsImage: NSWorkspace.shared.icon(forFile: item.filePaths.first ?? "/")).resizable()
            case .link: Image(systemName: "link").font(.system(size: 13, weight: .medium)).foregroundStyle(item.tint)
            case .text: Image(systemName: "text.alignleft").font(.system(size: 13, weight: .medium)).foregroundStyle(item.tint)
            }
        }
        .frame(width: 32, height: 32)
        .background(shape.fill(item.kind == .text || item.kind == .link ? item.tint.opacity(0.14) : .clear))
        .clipShape(shape)
    }
}

// MARK: - Preview

/// Where it came from. Click to go back there.
private struct SourceButton: View {
    let item: ClipItem
    let source: ClipSource
    @State private var hover = false
    var body: some View {
        Button { item.openSource() } label: {
            HStack(spacing: 5) {
                Text(source.name).truncationMode(.middle).underline(hover && item.canOpenSource)
                if let more = source.detail { Text(more).foregroundStyle(Ink.secondary).fixedSize() }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!item.canOpenSource)
        .onHover { hover = $0 }
        .help((source.url ?? source.file ?? source.name) + (item.canOpenSource ? "\n⌘O opens it" : ""))
        .accessibilityLabel("Copied from \(source.name)")
    }
}

private struct ClipPreview: View {
    let item: ClipItem
    private let isCode: Bool
    init(item: ClipItem) { self.item = item; isCode = item.kind == .text && TextLook.isCode(item.text) }
    var body: some View {
        VStack(spacing: 0) {
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            Rectangle().fill(Ink.hairline).frame(height: 1).padding(.horizontal, Space.l)
            HStack(spacing: 6) {
                if let id = item.appBundleID, let icon = AppIcons.icon(id) { Image(nsImage: icon).resizable().frame(width: 16, height: 16) }
                if let source = item.source { SourceButton(item: item, source: source) }
                else if let id = item.appBundleID {
                    Text(NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.deletingPathExtension().lastPathComponent ?? "")
                }
                Spacer(minLength: Space.s)
                Text(detail).foregroundStyle(Ink.secondary).fixedSize()
            }
            .font(.system(size: 12)).lineLimit(1)
            .padding(.horizontal, Space.l).frame(height: 38).background(WindowDragArea())
        }
    }

    private var detail: String {
        let when = item.date.formatted(.relative(presentation: .named))
        switch item.kind {
        case .text:
            let words = item.text.split { $0.isWhitespace || $0.isNewline }.count
            return "\(words) \(words == 1 ? "word" : "words") · \(when)"
        case .image: return item.text.replacingOccurrences(of: "Image ", with: "") + " · \(when)"
        default: return when
        }
    }

    @ViewBuilder private var content: some View {
        switch item.kind {
        case .text:
            ScrollView {
                Text(item.text).font(isCode ? .system(size: 12.5, design: .monospaced) : .system(size: 14)).lineSpacing(3).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading).padding(Space.l)
            }
        case .image:
            if let img = ClipboardModel.shared.image(for: item) {
                Image(nsImage: img).resizable().scaledToFit()
                    .frame(maxWidth: img.size.width, maxHeight: img.size.height)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous)).padding(Space.l)
                    .accessibilityLabel(item.words ?? "Copied picture")
            } else { Image(systemName: "photo").font(.system(size: 40, weight: .light)).foregroundStyle(Ink.secondary) }
        case .color: ColourCard(item: item)
        case .link: LinkCard(item: item)
        case .file: FileCard(item: item)
        }
    }
}
