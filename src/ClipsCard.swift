// The island's Clipboard tab: your latest copies, each with where it came from.
// Click one to copy it again, or Paste to put it in the app you're in. The full
// window, with search, is still ⌃⌥V.

import AppKit
import SwiftUI

extension P {
    static let clipsTabByDefault = true
    static var clipsTab: Bool { clipboard && bool("clipsTab", clipsTabByDefault) }
}

struct ClipsCard: View {
    static let row: CGFloat = 44
    private static let gap: CGFloat = 4, shown = 3, more: CGFloat = 18, foot: CGFloat = 26
    @MainActor private static var locked: Bool { Unlock.shared.locks(.clips) }
    @MainActor private static var listHeight: CGFloat {
        let n = ClipboardModel.shared.items.count
        return CGFloat(min(n, shown)) * (row + gap) - gap + (n > shown ? more : 0)
    }
    @MainActor static var height: CGFloat { locked || ClipboardModel.shared.items.isEmpty ? 130 : listHeight + Space.s + foot }
    /// Goes up after a yes from Touch ID, so the card is drawn again.
    @State private var asked = 0
    @State private var copied: UUID?

    var body: some View {
        let _ = asked
        let items = Array(ClipboardModel.shared.items.sorted { $0.date > $1.date }.prefix(40))
        Group {
            if Self.locked {
                EmptyCard(symbol: "lock.fill", title: "Clipboard is locked", detail: "Unlock it to see what you copied.", actionTitle: "Unlock") {
                    Unlock.shared.open(.clips) { asked += 1; IslandController.shared?.open(.clips) }
                }
            } else if items.isEmpty {
                EmptyCard(symbol: "doc.on.clipboard", title: "Nothing copied yet", detail: "Copy something with ⌘C and it will wait here.")
            } else {
                VStack(spacing: Space.s) {
                    ScrollViewReader { scroller in
                        ScrollView(.vertical, showsIndicators: false) {
                            LazyVStack(spacing: Self.gap) { ForEach(items) { item in ClipLine(item: item, copied: copied == item.id) { copy(item) }.id(item.id) } }
                        }
                        // A copy moves to the top, and "Copied" goes with it.
                        .onChange(of: copied) { _, id in if let id { withAnimation(Motion.pick(Motion.morph)) { scroller.scrollTo(id, anchor: .top) } } }
                    }
                    .frame(height: Self.listHeight)
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.88), .init(color: items.count > Self.shown ? .clear : .black, location: 1)],
                                         startPoint: .top, endPoint: .bottom))
                    HStack {
                        Text("Click to copy").font(.system(size: 11)).foregroundStyle(Ink.secondary)
                        Spacer(minLength: Space.s)
                        Button { IslandController.shared?.collapse(); ClipboardController.shared.show() } label: {
                            HStack(spacing: 6) { Text("Search All"); Text("⌃⌥V").fontWeight(.medium).foregroundStyle(Ink.secondary) }
                        }
                        .buttonStyle(ChipButtonStyle())
                    }
                    .frame(height: Self.foot)
                }
            }
        }
        .frame(height: Self.height)
    }

    private func copy(_ item: ClipItem) {
        withAnimation(Motion.pick(Motion.morph)) { _ = ClipboardModel.shared.copy(item); copied = item.id }
        haptic()
        AccessibilityNotification.Announcement("Copied").post()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { withAnimation(Motion.snappy) { if copied == item.id { copied = nil } } }
    }
}

private struct ClipLine: View {
    let item: ClipItem, copied: Bool
    let copy: () -> Void
    @State private var hover = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        let app = NSWorkspace.shared.frontmostApplication?.localizedName ?? "the app you're in"
        HStack(spacing: Space.s) {
            Button(action: copy) {
                HStack(spacing: 10) {
                    ClipThumb(item: item, size: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ClipRow.label(item)).font(.system(size: 13)).foregroundStyle(Ink.primary).lineLimit(1)
                        HStack(spacing: 4) {
                            if let icon = item.appBundleID.flatMap(AppIcons.icon) { Image(nsImage: icon).resizable().frame(width: 11, height: 11) }
                            Text(place).lineLimit(1).truncationMode(.middle)
                        }
                        .font(.system(size: 11)).foregroundStyle(Ink.secondary)
                    }
                    Spacer(minLength: 0)
                    if copied { Label("Copied", systemImage: "checkmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.focus).fixedSize() }
                    if item.pinned { Image(systemName: "pin.fill").font(.system(size: 11)).foregroundStyle(Ink.secondary) }
                }
                .frame(maxHeight: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(String(item.text.prefix(600)))
            .accessibilityLabel("\(item.title), \(item.text.prefix(200)), \(place)\(item.pinned ? ", pinned" : "")").accessibilityHint("Copies it")
            Button("Paste") { paste(NSEvent.modifierFlags.contains(.option) ? .withSource : .plain) }
                .buttonStyle(ChipButtonStyle())
                .help(item.canCite ? "Paste into \(app). Hold ⌥ to add the source." : "Paste into \(app)")
                .accessibilityLabel("Paste \(ClipRow.label(item)) into \(app)")
        }
        .padding(.horizontal, 8).frame(height: ClipsCard.row)
        .background(shape.fill(hover ? Ink.fillHover : Ink.fill))
        .onHover { hover = $0 }
        .contextMenu {
            Button("Copy", action: copy)
            Button("Paste") { paste(.plain) }
            if item.canCite {
                Button("Paste with Source") { paste(.withSource) }
                Button("Paste Reference") { paste(.reference) }
            }
            if item.canOpenSource { Button("Open Source") { IslandController.shared?.collapse(); item.openSource() } }
            Button(item.pinned ? "Unpin" : "Pin") { ClipboardModel.shared.togglePin(item) }
            Divider()
            Button("Delete") { ClipboardModel.shared.delete(item); ClipboardModel.shared.forgetDeleted() }
        }
    }

    /// "EdTech in Schools · example.org", or when it was copied if nobody knows where.
    private var place: String {
        guard let source = item.source else { return item.date.ago() }
        guard let more = source.detail else { return source.name }
        return source.name + " · " + more
    }

    private func paste(_ style: PasteStyle) { ClipboardController.shared.pasteFromIsland(item, as: style) }
}

/// The little picture beside a copy.
struct ClipThumb: View {
    let item: ClipItem
    var size: CGFloat = 32
    var radius: CGFloat = 8
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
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
