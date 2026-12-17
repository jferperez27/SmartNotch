import SwiftUI
import QuickLookThumbnailing

/// Loads a QuickLook thumbnail for a file, falling back to its Finder icon. Thumbnails are
/// cached by path so re-rendering the shelf doesn't regenerate them.
@MainActor
final class ThumbnailLoader: ObservableObject {
    static let shared = ThumbnailLoader()
    private var cache: [String: NSImage] = [:]
    private var inFlight: Set<String> = []

    func thumbnail(for url: URL, size: CGFloat) -> NSImage? {
        if let hit = cache[url.path] { return hit }
        guard !inFlight.contains(url.path) else { return nil }
        inFlight.insert(url.path)
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let req = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: size, height: size),
                                               scale: scale, representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: req) { [weak self] rep, _ in
            guard let rep else { Task { @MainActor in self?.inFlight.remove(url.path) }; return }
            let image = rep.nsImage
            Task { @MainActor in
                self?.cache[url.path] = image
                self?.inFlight.remove(url.path)
                self?.objectWillChange.send()
            }
        }
        return nil
    }
}

/// A file thumbnail: QuickLook preview when available, Finder icon until it loads.
struct ShelfThumbnail: View {
    let url: URL
    var size: CGFloat = 44
    @ObservedObject private var loader = ThumbnailLoader.shared

    var body: some View {
        Group {
            if let thumb = loader.thumbnail(for: url, size: size) {
                Image(nsImage: thumb).resizable().aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
            }
        }
        .frame(width: size, height: size)
    }
}
