// The Undo tab: apps you quit and files you moved, renamed or trashed, newest
// first. Click one to bring it back.

import AppKit
import SwiftUI

struct RecentCard: View {
    static let height: CGFloat = 146

    var body: some View {
        let r = RecentsModel.shared
        VStack(spacing: Space.s) {
            if r.actions.isEmpty { empty } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: Space.s) {
                        ForEach(r.actions.prefix(60)) { ActionTile(action: $0).transition(.scale(scale: 0.7).combined(with: .opacity)) }
                    }
                    .padding(.vertical, 3)
                }
                .frame(height: 108)
            }
            HStack {
                Text(r.actions.isEmpty ? "Kept for \(P.historyHours > 24 ? "\(Int(P.historyHours / 24)) days" : "24 hours"), only on this Mac" : "Click anything to bring it back")
                    .font(.system(size: 11)).foregroundStyle(Ink.secondary)
                Spacer(minLength: 0)
                Button { r.undoLast() } label: { HStack(spacing: 6) { Text("Undo Last"); Text("⌃⌥Z").fontWeight(.medium).foregroundStyle(Ink.secondary) } }.buttonStyle(ChipButtonStyle()).disabled(r.actions.isEmpty)
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 5) {
            Image(systemName: "arrow.uturn.backward").font(.system(size: 20)).foregroundStyle(Ink.secondary)
            Text("Nothing to undo").font(.system(size: 13, weight: .semibold))
            Text("Apps you quit and files you move or trash in Finder wait here.").font(.system(size: 12)).foregroundStyle(Ink.secondary)
        }
        .frame(maxWidth: .infinity).frame(height: 108)
    }
}

private struct RecentTile<Content: View>: View {
    var hint: String
    var spoken: String
    var action: () -> Void
    @ViewBuilder var content: Content
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            content
                .frame(width: 112, height: 100)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(hover ? Ink.fillHover : Ink.fill))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(alignment: .bottom) {
                    if hover {
                        Text(hint).font(.system(size: 11, weight: .semibold)).foregroundStyle(.black)
                            .frame(maxWidth: .infinity).frame(height: 22).background(Capsule().fill(.white.opacity(0.94))).padding(5)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(hover ? 0.18 : 0.06), lineWidth: 0.5))
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
        .onHover { h in withAnimation(Motion.pick(Motion.snappy)) { hover = h } }
        .accessibilityLabel(spoken).accessibilityHint(hint)
    }
}

private struct TileFoot: View {
    var icon: NSImage?
    var text: String
    var date: Date
    static func ago(_ d: Date) -> String {
        let s = Date().timeIntervalSince(d)
        return s < 60 ? "Now" : s < 3600 ? "\(Int(s / 60))m" : s < 86_400 ? "\(Int(s / 3600))h" : "\(Int(s / 86_400))d"
    }
    var body: some View {
        HStack(spacing: 4) {
            if let icon { Image(nsImage: icon).resizable().frame(width: 12, height: 12) }
            Text(text).lineLimit(1)
            Spacer(minLength: 0)
            Text(Self.ago(date)).lineLimit(1).fixedSize()
        }
        .font(.system(size: 10, weight: .medium)).foregroundStyle(Ink.secondary)
        .padding(.horizontal, 8).frame(height: 22)
    }
}

private struct ActionTile: View {
    let action: RecentAction
    var body: some View {
        let r = RecentsModel.shared
        RecentTile(hint: action.undoTitle, spoken: "\(action.what) \(action.name)", action: { r.undo([action]) }) {
            VStack(spacing: 0) {
                VStack(spacing: 5) {
                    icon.frame(width: 38, height: 38)
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: symbol).font(.system(size: 8, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 16, height: 16).background(Circle().fill(Color(white: 0.28))).offset(x: 4, y: 3)
                        }
                    Text(action.name).font(.system(size: 11, weight: .medium)).lineLimit(2).multilineTextAlignment(.center)
                }
                .padding(.horizontal, 8).frame(maxWidth: .infinity, maxHeight: .infinity)
                TileFoot(icon: nil, text: action.what, date: action.date)
            }
        }
        .help(action.moves.count == 1 ? "Was \((action.moves[0].from as NSString).abbreviatingWithTildeInPath)" : action.name)
        .contextMenu {
            Button(action.undoTitle) { r.undo([action]) }
            let all = r.upTo(action)
            if all.count > 1 { Button("Undo Everything Back to Here (\(all.count))") { r.undo(all) } }
            if action.kind != .quit, let to = action.moves.first?.to { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: to)]) } }
            Divider()
            Button("Forget This") { r.remove(action) }
        }
    }

    @ViewBuilder private var icon: some View {
        if action.kind == .quit, let i = action.bundleID.flatMap(AppIcons.icon) { Image(nsImage: i).resizable() }
        else { Image(nsImage: NSWorkspace.shared.icon(for: .init(filenameExtension: (action.name as NSString).pathExtension) ?? .data)).resizable() }
    }
    private var symbol: String {
        switch action.kind {
        case .quit: return "xmark"
        case .move: return "arrow.right"
        case .rename: return "pencil"
        case .trash: return "trash.fill"
        }
    }
}

/// App icons by bundle ID, looked up once.
@MainActor
enum AppIcons {
    private static var cache: [String: NSImage] = [:]
    static func icon(_ id: String) -> NSImage? {
        if let i = cache[id] { return i }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let i = NSWorkspace.shared.icon(forFile: url.path); cache[id] = i; return i
    }
    private static var names: [String: String] = [:]
    /// The app's name as Finder shows it, or nil if it's no longer on this Mac.
    static func name(_ id: String) -> String? {
        if let n = names[id] { return n }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let shown = FileManager.default.displayName(atPath: url.path)
        let n = shown.hasSuffix(".app") ? String(shown.dropLast(4)) : shown
        names[id] = n; return n
    }
}
