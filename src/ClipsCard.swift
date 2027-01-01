// The island's Clipboard tab: everything you copied, each with where it came from.
// Click one to paste it into the app you're in. Opened with its shortcut (⌥P unless you changed it), or after a
// click on the search, it has the keyboard too: type to search, ↑ ↓ to choose, ↩ to paste. Open Window has previews.

import AppKit
import SwiftUI

extension P { static var clipsTab: Bool { clipboard && bool("clipsTab", true) } }

struct ClipsCard: View {
    static let row: CGFloat = 44
    private static let search: CGFloat = 34, footer: CGFloat = 26
    private static func list(_ rows: CGFloat) -> CGFloat { row * rows + 4 * (rows - 1) }
    /// Room for a line that says why there's nothing to show.
    static let short: CGFloat = 100
    /// The search, four copies at a time, and the line below them.
    static let tall = search + Space.s + list(4) + Space.s + footer
    static var height: CGFloat { ClipboardModel.shared.items.isEmpty || locked ? short : tall }
    private static var locked: Bool { Unlock.Place.clips.on && !Unlock.fresh(Unlock.shared.lastYes) }
    /// The copies aren't on show, so keys mustn't reach them.
    static var hidden: Bool { locked || Activities.shared.privacy }
    /// Goes up after a yes from Touch ID, so the card is drawn again.
    @State private var asked = 0

    var body: some View {
        let _ = asked
        let model = ClipboardModel.shared, keys = model.inIsland
        let items = model.shown
        Group {
            if Self.locked {
                EmptyCard(symbol: "lock.fill", title: "Your clipboard is locked", detail: "Unlock it to see what you copied.", actionTitle: "Unlock") {
                    Unlock.shared.open(.clips) { asked += 1; IslandController.shared?.open(.clips) }
                }
            } else if model.items.isEmpty, !P.clipboard {
                EmptyCard(symbol: "doc.on.clipboard", title: "Clipboard history is off", detail: "Turn it on to keep what you copy.", actionTitle: "Settings") {
                    IslandController.shared?.collapse(); AppDelegate.shared?.openSettings(pane: .clipboard)
                }
            } else if model.items.isEmpty {
                EmptyCard(symbol: "doc.on.clipboard", title: "Nothing copied yet", detail: "Copy something with ⌘C and it will wait here.")
            } else {
                VStack(spacing: Space.s) {
                    Group { if keys { ClipSearch() } else { ClipSearchButton() } }.frame(height: Self.search)
                    if items.isEmpty {
                        Text("Nothing matches “\(model.query)”").font(.system(size: 13, weight: .medium)).foregroundStyle(Ink.secondary).lineLimit(1)
                            .frame(maxWidth: .infinity).frame(height: Self.list(4))
                    } else { list(items, keys: keys) }
                    HStack {
                        Text(keys ? "↑ ↓ to choose, ↩ to paste, esc to close." : P.clipSources ? "Click to paste. ⌥-click adds the source." : "Click to paste.").font(.system(size: 11)).foregroundStyle(Ink.secondary).lineLimit(1)
                        Spacer(minLength: Space.s)
                        Button { IslandController.shared?.collapse(); ClipboardController.shared.show() } label: {
                            Text("Open Window")
                        }
                        .buttonStyle(ChipButtonStyle())
                    }
                    .frame(height: Self.footer)
                }
            }
        }
        .frame(height: Self.height)
    }

    private func list(_ items: [ClipItem], keys: Bool) -> some View {
        let model = ClipboardModel.shared
        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 4) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        ClipLine(item: item, index: index, selected: keys && index == model.selection)
                    }
                }
            }
            .frame(height: Self.list(4))
            .onChange(of: model.selection) { _, i in
                // What the pointer chose is already in view, and moving it would pull it away.
                guard keys, model.pointed != i, items.indices.contains(i) else { return }
                withAnimation(Motion.pick(Motion.smooth)) { proxy.scrollTo(items[i].id) }
            }
        }
    }
}

/// Looks like the search, and becomes it when clicked. Until then the keyboard stays with the app you're in.
private struct ClipSearchButton: View {
    var body: some View {
        Button { ClipboardController.shared.toggleInIsland() } label: {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .semibold))
                Text("Search what you copied").font(.system(size: 13))
                Spacer(minLength: 0)
                Text(Keys.text(Keys.clipboard)).font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(Ink.secondary)
            .padding(.horizontal, 12).frame(maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Ink.well))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Has the keyboard from the moment the island opens, so you can just type.
private struct ClipSearch: View {
    @FocusState private var focused: Bool
    var body: some View {
        let model = ClipboardModel.shared
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.secondary)
            TextField("Search what you copied", text: Binding(get: { model.query }, set: { model.query = $0; model.selection = 0 }))
                .textFieldStyle(.plain).font(.system(size: 13)).focused($focused)
            if !model.query.isEmpty {
                Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(Ink.secondary) }
                    .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12).frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Ink.well))
        .onAppear { focused = true }
    }
}

private struct ClipLine: View {
    let item: ClipItem
    let index: Int
    let selected: Bool
    @State private var hover = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        HStack(spacing: 6) {
            Button { press() } label: {
                HStack(spacing: 10) {
                    ClipThumb(item: item, size: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ClipRow.label(item)).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Ink.primary).lineLimit(1)
                        HStack(spacing: 4) {
                            if let icon = item.appBundleID.flatMap(AppIcons.icon) { Image(nsImage: icon).resizable().frame(width: 11, height: 11) }
                            Text(place).lineLimit(1).truncationMode(.middle)
                        }
                        .font(.system(size: 11)).foregroundStyle(Ink.secondary)
                    }
                    Spacer(minLength: 0)
                    if item.pinned { Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(Ink.alarm) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(item.title), \(item.text.prefix(200)), \(place)").accessibilityHint("Pastes it")
            if hover, item.canCite {
                Button { paste(.withSource) } label: { Image(systemName: "quote.opening").font(.system(size: 11, weight: .semibold)) }
                    .buttonStyle(IconButtonStyle(size: 26)).help("Paste with its source").accessibilityLabel("Paste with its source")
            }
            if hover, item.canOpenSource {
                Button { IslandController.shared?.collapse(); item.openSource() } label: { Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .semibold)) }
                    .buttonStyle(IconButtonStyle(size: 26)).help("Go back to where it came from").accessibilityLabel("Open its source")
            }
        }
        .padding(.horizontal, 8).frame(height: ClipsCard.row)
        .background(shape.fill(selected ? Ink.fillPressed : hover ? Ink.fillHover : Ink.fill))
        .onHover { hover = $0; if $0 { ClipboardModel.shared.hover(index) } }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(String(item.text.prefix(600)))
        .contextMenu {
            Button("Paste") { paste(.plain) }
            if item.canCite {
                Button("Paste with Source") { paste(.withSource) }
                Button("Paste Reference") { paste(.reference) }
            }
            Button(item.pinned ? "Unpin" : "Pin") { ClipboardModel.shared.togglePin(item) }
            Divider()
            Button("Delete") { ClipboardModel.shared.delete(item); ClipboardModel.shared.forgetDeleted() }
        }
    }

    /// "EdTech in Schools · example.org", or when it was copied if nobody knows where.
    private var place: String {
        guard let source = item.source else { return item.date.formatted(.relative(presentation: .named)) }
        guard let more = source.detail else { return source.name }
        return source.name + " · " + more
    }

    private func press() {
        let keys = NSEvent.modifierFlags
        guard keys.contains(.option) else { return paste(.plain) }
        paste(keys.contains(.shift) ? .reference : .withSource)
    }
    private func paste(_ style: PasteStyle) { ClipboardController.shared.pasteFromIsland(item, as: style) }
}

/// The little picture beside a copy.
struct ClipThumb: View {
    let item: ClipItem
    var size: CGFloat = 32
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let plain = item.kind == .text || item.kind == .link
        picture
            .frame(width: size, height: size)
            .background(shape.fill(plain ? item.tint.opacity(0.14) : Color.clear))
            .clipShape(shape)
    }
    @ViewBuilder private var picture: some View {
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
}
