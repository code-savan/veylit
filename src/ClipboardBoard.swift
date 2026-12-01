// The clipboard board: a portrait glass panel — with a little clip on top,
// like a real clipboard — listing everything you've copied, newest first.
// ↑ ↓ to choose, ↩ to paste, type to search.

import AppKit
import SwiftUI

struct ClipboardTray: View {
    @FocusState private var searchFocused: Bool
    var body: some View {
        let model = ClipboardModel.shared
        ZStack(alignment: .top) {
            VStack(spacing: Space.m) {
                header
                searchField
                FilterBar()
                if model.filtered.isEmpty { empty } else { list }
                footer
            }
            .padding(.horizontal, Space.l).padding(.top, 30).padding(.bottom, Space.m)
            .frame(width: 400, height: 560)
            .background(GlassSurface(radius: 28, tint: 0.62))
            .shadow(color: .black.opacity(0.4), radius: 30, y: 16)
            BoardClip().offset(y: -12)
        }
        .padding(.top, 14)
        .scaleEffect(model.visible ? 1 : 0.95, anchor: .top)
        .offset(y: model.visible ? 0 : -10)
        .opacity(model.visible ? 1 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
        .foregroundStyle(Ink.primary)
        .onChange(of: model.visible) { _, v in if v { searchFocused = true } }
        .onAppear { searchFocused = true }
    }

    private var header: some View {
        let model = ClipboardModel.shared
        return HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            Text("Clipboard").font(.system(size: 18, weight: .bold)).tracking(-0.3)
            Text("\(model.items.count)").font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(Ink.tertiary)
            Spacer()
            if let toast = model.toast {
                Label(toast, systemImage: "checkmark.circle.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.focus)
                    .transition(.scale.combined(with: .opacity))
            }
            Menu {
                Button("Clear History (Keep Pinned)") { model.clear() }
                Button("Clear Everything") { model.clear(keepPinned: false) }
                Divider()
                Button("Clipboard Settings…") { ClipboardController.shared.hide(); AppDelegate.shared?.openSettings() }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 12, weight: .bold)).frame(width: 28, height: 28)
                    .background(Circle().fill(Color.white.opacity(0.08)))
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
    }

    private var searchField: some View {
        let model = ClipboardModel.shared
        return HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.tertiary)
            TextField("Search", text: Binding(get: { model.query }, set: { model.query = $0; model.selection = 0 }))
                .textFieldStyle(.plain).font(.system(size: 13)).focused($searchFocused)
            if !model.query.isEmpty {
                Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Ink.tertiary) }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12).frame(height: 34)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.white.opacity(searchFocused ? 0.16 : 0.05), lineWidth: 1))
    }

    private var list: some View {
        let model = ClipboardModel.shared
        let items = model.filtered
        return ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 3) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        ClipRow(item: item, index: index, selected: index == model.selection)
                            .id(item.id)
                            .onTapGesture(count: 2) { ClipboardController.shared.paste(item) }
                            .onTapGesture { withAnimation(Motion.snappy) { model.selection = index } }
                            .contextMenu {
                                Button("Paste") { ClipboardController.shared.paste(item) }
                                Button("Copy") { ClipboardController.shared.copyOnly(item) }
                                Button(item.pinned ? "Unpin" : "Pin") { model.togglePin(item) }
                                if item.kind == .link, let url = URL(string: item.text) { Button("Open Link") { NSWorkspace.shared.open(url) } }
                                if item.kind == .file { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(item.filePaths.map { URL(fileURLWithPath: $0) }) } }
                                Divider()
                                Button("Delete") { model.delete(item) }
                            }
                            .onDrag { dragProvider(item) }
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(maxHeight: .infinity)
            .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.94), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
            .onChange(of: model.selection) { _, i in
                if items.indices.contains(i) { withAnimation(Motion.smooth) { proxy.scrollTo(items[i].id, anchor: .center) } }
            }
        }
    }

    private var empty: some View {
        let searching = !ClipboardModel.shared.query.isEmpty
        return VStack(spacing: 10) {
            Image(systemName: searching ? "magnifyingglass" : "doc.on.clipboard").font(.system(size: 32, weight: .light)).foregroundStyle(Ink.tertiary)
            Text(searching ? "No matches" : "Nothing here yet").font(.system(size: 14, weight: .semibold))
            Text(searching ? "Try a different word." : "Copy something with ⌘C and it'll be waiting here.")
                .font(.system(size: 12)).foregroundStyle(Ink.tertiary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: Space.m) {
            KeyHint(keys: "↩", label: "Paste")
            KeyHint(keys: "⌘↩", label: "Copy")
            KeyHint(keys: "⌘P", label: "Pin")
            KeyHint(keys: "⌫", label: "Delete")
            Spacer()
            KeyHint(keys: "esc", label: "Close")
        }
        .padding(.top, 2)
    }

    private func dragProvider(_ item: ClipItem) -> NSItemProvider {
        switch item.kind {
        case .file: return NSItemProvider(object: URL(fileURLWithPath: item.filePaths.first ?? "") as NSURL)
        case .image: return ClipboardModel.shared.image(for: item).map { NSItemProvider(object: $0) } ?? NSItemProvider()
        default: return NSItemProvider(object: item.text as NSString)
        }
    }
}

/// The little clip at the top of the board.
private struct BoardClip: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.62), Color(white: 0.32), Color(white: 0.22)], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(LinearGradient(colors: [Color.white.opacity(0.7), Color.white.opacity(0.1)], startPoint: .top, endPoint: .bottom), lineWidth: 0.8))
                .frame(width: 112, height: 26)
            Capsule().fill(Color.black.opacity(0.55)).frame(width: 46, height: 6)
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5).offset(y: 0.5))
        }
        .shadow(color: .black.opacity(0.45), radius: 4, y: 2)
        .accessibilityHidden(true)
    }
}

private struct FilterBar: View {
    @Namespace private var ns
    var body: some View {
        let model = ClipboardModel.shared
        HStack(spacing: 2) {
            ForEach(ClipFilter.allCases) { f in
                Button { withAnimation(Motion.snappy) { model.filter = f; model.selection = 0 } } label: {
                    Text(f.title).font(.system(size: 11.5, weight: .semibold)).fixedSize()
                        .foregroundStyle(model.filter == f ? Color.black : Ink.secondary)
                        .padding(.horizontal, 6).frame(maxWidth: .infinity).frame(height: 24)
                        .background { if model.filter == f { Capsule().fill(Color.white.opacity(0.92)).matchedGeometryEffect(id: "filter", in: ns) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(PressScaleStyle())
            }
        }
        .padding(2)
        .background(Capsule().fill(Color.white.opacity(0.06)))
    }
}

private struct KeyHint: View {
    var keys: String
    var label: String
    var body: some View {
        HStack(spacing: 4) {
            Text(keys).font(.system(size: 10, weight: .semibold, design: .rounded))
                .padding(.horizontal, 5).frame(minWidth: 17, minHeight: 16)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.white.opacity(0.1)))
            Text(label).font(.system(size: 10.5))
        }
        .foregroundStyle(Ink.tertiary)
    }
}

struct ClipRow: View {
    let item: ClipItem
    let index: Int
    let selected: Bool
    @State private var hover = false
    @State private var appeared = false

    var body: some View {
        HStack(alignment: selected && item.kind == .text ? .top : .center, spacing: Space.m) {
            thumbnail
            VStack(alignment: .leading, spacing: 3) {
                primary
                HStack(spacing: 5) {
                    AppBadge(bundleID: item.appBundleID)
                    Text(item.title).foregroundStyle(item.kind == .color ? Ink.tertiary : item.tint.opacity(0.9))
                    Text("·").foregroundStyle(Ink.quaternary)
                    Text(item.date, format: .relative(presentation: .numeric, unitsStyle: .narrow)).lineLimit(1)
                }
                .font(.system(size: 10.5, weight: .medium)).foregroundStyle(Ink.tertiary)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 4) {
                if item.pinned { Image(systemName: "pin.fill").font(.system(size: 9.5, weight: .bold)).foregroundStyle(Ink.alarm) }
                if index < 9 {
                    Text("⌘\(index + 1)").font(.system(size: 10, weight: .semibold, design: .rounded)).foregroundStyle(selected ? Ink.secondary : Ink.quaternary)
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(selected ? 0.13 : (hover ? 0.06 : 0)))
        )
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(selected ? 0.1 : 0), lineWidth: 0.5))
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onHover { hover = $0 }
        .animation(Motion.snappy, value: selected)
        .animation(.easeOut(duration: 0.12), value: hover)
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared ? 0 : 8)
        .onAppear {
            withAnimation(Motion.pick(.spring(response: 0.38, dampingFraction: 0.85).delay(Double(min(index, 10)) * 0.02))) { appeared = true }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.title): \(item.text)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var thumbnail: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Group {
            switch item.kind {
            case .image:
                if let img = ClipboardModel.shared.image(for: item) { Image(nsImage: img).resizable().scaledToFill() }
                else { Image(systemName: "photo").foregroundStyle(item.tint) }
            case .color:
                shape.fill(item.tint)
            case .file:
                Image(nsImage: NSWorkspace.shared.icon(forFile: item.filePaths.first ?? "/")).resizable().padding(2)
            case .link:
                Image(systemName: "globe").font(.system(size: 15, weight: .medium)).foregroundStyle(item.tint)
            case .text:
                Image(systemName: "text.alignleft").font(.system(size: 13, weight: .semibold)).foregroundStyle(item.tint)
            }
        }
        .frame(width: 38, height: 38)
        .background(shape.fill(item.kind == .color || item.kind == .file ? Color.clear : item.tint.opacity(0.14)))
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5))
    }

    @ViewBuilder private var primary: some View {
        switch item.kind {
        case .text:
            Text(item.text).font(.system(size: 13)).lineLimit(selected ? 5 : 1).lineSpacing(1.5)
                .fixedSize(horizontal: false, vertical: true)
        case .link:
            HStack(spacing: 4) {
                Text(URL(string: item.text)?.host?.replacingOccurrences(of: "www.", with: "") ?? item.text).font(.system(size: 13, weight: .semibold))
                Text(URL(string: item.text)?.path ?? "").font(.system(size: 12)).foregroundStyle(Ink.tertiary)
            }
            .lineLimit(1)
        case .color:
            Text(item.text).font(.system(size: 13, weight: .semibold, design: .monospaced))
        case .image:
            Text(item.text).font(.system(size: 13, weight: .medium)).lineLimit(1)
        case .file:
            Text(item.text).font(.system(size: 13, weight: .medium)).lineLimit(selected ? 3 : 1)
        }
    }
}

private struct AppBadge: View {
    let bundleID: String?
    var body: some View {
        if let bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 13, height: 13)
        }
    }
}
