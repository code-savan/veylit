// The Undo tab: apps you quit and files you moved, renamed or trashed, newest
// first, each with a button that says what bringing it back does.

import AppKit
import SwiftUI

struct RecentCard: View {
    private static let row: CGFloat = 44, gap: CGFloat = 4, shown = 3, more: CGFloat = 22
    @MainActor static var height: CGFloat {
        let n = RecentsModel.shared.rows.count
        guard n > 0 else { return 130 }
        return CGFloat(min(n, shown)) * (row + gap) - gap + (n > shown ? more : 0)
    }

    var body: some View {
        let r = RecentsModel.shared, rows = r.rows
        if rows.isEmpty { empty } else {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: Self.gap) {
                    ForEach(rows.prefix(60)) { ActionRow(action: $0).frame(height: Self.row).transition(.opacity) }
                }
            }
            .frame(height: Self.height)
            .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.88), .init(color: rows.count > Self.shown ? .clear : .black, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .onDisappear { r.forgetFailure() }
        }
    }

    private var empty: some View {
        VStack(spacing: 5) {
            Image(systemName: "arrow.uturn.backward").font(.system(size: 20)).foregroundStyle(Ink.secondary)
            Text("Nothing to undo").font(.system(size: 13, weight: .semibold))
            Text("Apps you quit and files you move or trash in Finder wait here.").font(.system(size: 12)).foregroundStyle(Ink.secondary)
            Text("Kept for \(P.historyHours > 24 ? "\(Int(P.historyHours / 24)) days" : "24 hours"), only on this Mac").font(.system(size: 11)).foregroundStyle(Ink.secondary)
        }
        .frame(maxWidth: .infinity).frame(height: Self.height)
    }
}

private struct ActionRow: View {
    let action: RecentAction
    @State private var hover = false
    var body: some View {
        let r = RecentsModel.shared
        let problem = r.failure.flatMap { $0.action.id == action.id ? $0.reason : nil }
        let undoable = r.actions.contains { $0.id == action.id }
        HStack(spacing: 10) {
            RecentIcon(action: action).frame(width: 30, height: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(action.name).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                Text(problem ?? "\(action.detail) · \(action.ago())").font(.system(size: 11)).foregroundStyle(problem == nil ? Ink.secondary : Ink.alarm).lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: Space.s)
            if undoable {
                Button { r.undo([action]) } label: {
                    HStack(spacing: 6) {
                        Text(action.undoTitle)
                        if action.id == r.actions.first?.id { Text("⌃⌥Z").fontWeight(.medium).foregroundStyle(Ink.secondary) }
                    }
                }
                .buttonStyle(ChipButtonStyle()).accessibilityLabel("\(action.undoTitle) \(action.name)")
            }
        }
        .padding(.horizontal, Space.s).frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(hover ? Ink.fillHover : Ink.fill))
        .onHover { hover = $0 }
        .help(action.moves.count == 1 ? "Was \((action.moves[0].from as NSString).abbreviatingWithTildeInPath)" : action.name)
        .contextMenu {
            if undoable {
                Button(action.undoTitle) { r.undo([action]) }
                let all = r.upTo(action)
                if all.count > 1 { Button("Undo Everything Back to Here (\(all.count))") { r.undo(all) } }
                if action.kind != .quit, let to = action.moves.first?.to { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: to)]) } }
                Divider()
                Button("Forget This") { r.remove(action) }
            }
        }
    }
}

/// The app, or the kind of file.
struct RecentIcon: View {
    let action: RecentAction
    var body: some View {
        if action.kind == .quit, let i = action.bundleID.flatMap(AppIcons.icon) { Image(nsImage: i).resizable() }
        else { Image(nsImage: NSWorkspace.shared.icon(for: .init(filenameExtension: (action.name as NSString).pathExtension) ?? .data)).resizable() }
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
}
