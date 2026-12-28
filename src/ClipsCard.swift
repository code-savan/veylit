// Copies, the island's clipboard tab: your latest copies, each with where it came from.
// Click one to paste it into the app you're in. The full window, with search, is still ⌃⌥V.

import AppKit
import SwiftUI

extension P { static var clipsTab: Bool { clipboard && bool("clipsTab", false) } }

struct ClipsCard: View {
    static let row: CGFloat = 44
    /// Three copies at a time, and the line below them.
    static let height: CGFloat = row * 3 + 8 + Space.s + 26
    /// Goes up after a yes from Touch ID, so the card is drawn again.
    @State private var asked = 0

    var body: some View {
        let _ = asked
        let items = Array(ClipboardModel.shared.items.sorted { $0.date > $1.date }.prefix(40))
        let locked = Unlock.Place.clips.on && !Unlock.fresh(Unlock.shared.lastYes)
        Group {
            if locked {
                EmptyCard(symbol: "lock.fill", title: "Your clipboard is locked", detail: "Unlock it to see what you copied.", actionTitle: "Unlock") {
                    Unlock.shared.open(.clips) { asked += 1; IslandController.shared?.open(.clips) }
                }
            } else if items.isEmpty {
                EmptyCard(symbol: "doc.on.clipboard", title: "Nothing copied yet", detail: "Copy something with ⌘C and it will wait here.")
            } else {
                VStack(spacing: Space.s) {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: 4) { ForEach(items) { ClipLine(item: $0) } }
                    }
                    .frame(height: Self.row * 3 + 8)
                    HStack {
                        Text(P.clipSources ? "Click to paste. ⌥-click adds the source." : "Click to paste.").font(.system(size: 11)).foregroundStyle(Ink.secondary).lineLimit(1)
                        Spacer(minLength: Space.s)
                        Button { IslandController.shared?.collapse(); ClipboardController.shared.show() } label: {
                            HStack(spacing: 6) { Text("Search All"); Text(Keys.text(4)).fontWeight(.medium).foregroundStyle(Ink.secondary) }
                        }
                        .buttonStyle(ChipButtonStyle())
                    }
                    .frame(height: 26)
                }
            }
        }
        .frame(height: Self.height)
    }
}

private struct ClipLine: View {
    let item: ClipItem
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
        .background(shape.fill(hover ? Ink.fillHover : Ink.fill))
        .onHover { hover = $0 }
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
