// Asks where a copy came from.
//
//  1. Browsers built on Chromium put the page's address on the clipboard themselves. Safari puts it in its web archive.
//  2. For the rest, the app in front is asked through Accessibility for its window's title and document.
//     Without Accessibility only the first works.

import AppKit

extension P { static var clipSources: Bool { bool("clipSources", true) } }

enum ClipLook {
    /// The page's address, if the browser left it on the clipboard.
    static func address(on pb: NSPasteboard) -> String? {
        if let s = pb.string(forType: NSPasteboard.PasteboardType("org.chromium.source-url")) { return s }
        guard let data = pb.data(forType: NSPasteboard.PasteboardType("com.apple.webarchive")),
              let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let main = list["WebMainResource"] as? [String: Any] else { return nil }
        return main["WebResourceURL"] as? String
    }

    /// Never on the main thread: a busy app can take a moment to answer.
    static func source(app: String?, pid: pid_t, address: String?) -> ClipSource? {
        guard AXIsProcessTrusted() else { return ClipSource.from(app: app, title: nil, address: address) }
        let running = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(running, 0.5)
        guard let window = element(running, kAXFocusedWindowAttribute) ?? element(running, kAXMainWindowAttribute) else {
            return ClipSource.from(app: app, title: nil, address: address)
        }
        var found = address ?? text(window, kAXDocumentAttribute)
        if found == nil, ClipSource.isBrowser(app) { found = page(in: window) }
        return ClipSource.from(app: app, title: text(window, kAXTitleAttribute), address: found)
    }

    /// Looks for the web page inside a browser window, nearest first, and gives up before it takes long.
    private static func page(in window: AXUIElement) -> String? {
        var queue = [window], looked = 0
        while !queue.isEmpty, looked < 400 {
            let e = queue.removeFirst()
            looked += 1
            if text(e, kAXRoleAttribute) == "AXWebArea", let u = value(e, "AXURL") {
                if let url = u as? URL { return url.absoluteString }
                if let s = u as? String { return s }
            }
            if let kids = value(e, kAXChildrenAttribute) as? [AXUIElement] { queue.append(contentsOf: kids) }
        }
        return nil
    }

    private static func value(_ e: AXUIElement, _ name: String) -> AnyObject? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }
    private static func text(_ e: AXUIElement, _ name: String) -> String? { value(e, name) as? String }
    private static func element(_ e: AXUIElement, _ name: String) -> AXUIElement? {
        guard let v = value(e, name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }
}

enum PasteStyle { case plain, withSource, reference }

extension ClipItem {
    /// Only words can carry their source along. A picture or file is pasted as it is.
    var canCite: Bool { source != nil && (kind == .text || kind == .link) }

    func written(_ style: PasteStyle) -> String? {
        guard canCite, let source else { return nil }
        switch style {
        case .plain: return nil
        case .withSource: return source.quoted(text)
        case .reference: return source.reference(copied: date)
        }
    }

    @MainActor func openSource() {
        if let file = source?.file {
            guard FileManager.default.fileExists(atPath: file) else { NSSound.beep(); return }
            ClipboardController.shared.hide()
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file)])
        } else if let url = source?.url.flatMap({ URL(string: $0) }) {
            ClipboardController.shared.hide()
            NSWorkspace.shared.open(url)
        }
    }
    var canOpenSource: Bool { source?.file != nil || source?.url != nil }
}
