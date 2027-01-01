// A small picture of what's in a file, for screenshots, photos, videos and PDFs. Other files show their icon.

import AppKit
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum FilePictures {
    private static let cache: NSCache<NSString, NSImage> = { let c = NSCache<NSString, NSImage>(); c.countLimit = 200; return c }()
    /// Big enough for every place that shows one, at twice the points.
    private static let size = CGSize(width: 96, height: 72)

    /// Whether a picture of this file says more than its icon. False once the file is gone.
    static func suits(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return [UTType.image, .movie, .pdf].contains { type.conforms(to: $0) } && FileManager.default.fileExists(atPath: url.path)
    }

    /// The same file saved again is a new picture.
    private static func key(_ url: URL) -> NSString {
        let saved = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
        return "\(url.path)|\(saved?.timeIntervalSince1970 ?? 0)" as NSString
    }

    static func ready(_ url: URL) -> NSImage? { cache.object(forKey: key(url)) }

    /// nil when macOS can't make one, so the icon stays.
    static func load(_ url: URL) async -> NSImage? {
        if let hit = ready(url) { return hit }
        guard suits(url) else { return nil }
        let key = key(url)
        let ask = QLThumbnailGenerator.Request(fileAt: url, size: size, scale: 2, representationTypes: .thumbnail)
        guard let made = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: ask) else { return nil }
        cache.setObject(made.nsImage, forKey: key)
        return made.nsImage
    }
}

/// The picture when there is one, and the file's icon until then.
struct FilePicture: View {
    let url: URL
    let size: CGSize
    /// Fills its frame, cutting off the edges. Otherwise the whole picture fits inside.
    var fills = false
    @State private var loaded: NSImage?

    var body: some View {
        Group {
            if let picture = loaded ?? FilePictures.ready(url) {
                Image(nsImage: picture).resizable().interpolation(.high).aspectRatio(contentMode: fills ? .fill : .fit)
                    .frame(maxWidth: size.width, maxHeight: size.height)
                    .clipShape(RoundedRectangle(cornerRadius: fills ? 0 : 5, style: .continuous))
            } else { FileIcon(url: url, size: min(size.width, size.height)) }
        }
        .frame(width: size.width, height: size.height)
        .task(id: url) { loaded = await FilePictures.load(url) }
    }
}
