import Foundation

struct ShelfItem: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    /// Path relative to the shelf directory: `<uuid>/<name>`.
    var relativePath: String
    var added: Date
}

/// Files held temporarily. Dropped files are copied (a clone on APFS) into the app's support
/// folder so the shelf keeps working if the original moves; the index persists across launches.
@MainActor
final class ShelfStore: ObservableObject {
    @Published private(set) var items: [ShelfItem] = []
    let directory: URL
    private var indexURL: URL { directory.appendingPathComponent("index.json") }

    nonisolated static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SmartNotch/Shelf", isDirectory: true)
    }

    init(directory: URL = ShelfStore.defaultDirectory) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        load()
    }

    func url(for item: ShelfItem) -> URL { directory.appendingPathComponent(item.relativePath) }
    var urls: [URL] { items.map(url(for:)) }

    @discardableResult
    func add(_ sources: [URL]) -> [ShelfItem] {
        var added: [ShelfItem] = []
        for src in sources {
            let id = UUID()
            let folder = directory.appendingPathComponent(id.uuidString, isDirectory: true)
            let dest = folder.appendingPathComponent(src.lastPathComponent)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: src, to: dest)
                added.append(ShelfItem(id: id, name: src.lastPathComponent, relativePath: "\(id.uuidString)/\(src.lastPathComponent)", added: Date()))
            } catch {
                try? FileManager.default.removeItem(at: folder)
            }
        }
        items.append(contentsOf: added)
        save()
        return added
    }

    func remove(_ item: ShelfItem) {
        try? FileManager.default.removeItem(at: url(for: item).deletingLastPathComponent())
        items.removeAll { $0.id == item.id }
        save()
    }

    func clear() {
        items.forEach { try? FileManager.default.removeItem(at: url(for: $0).deletingLastPathComponent()) }
        items = []
        save()
    }

    private func save() {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        try? e.encode(items).write(to: indexURL, options: .atomic)
    }

    /// Drops index entries whose file has disappeared (e.g. the user cleared the folder).
    private func load() {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: indexURL), let saved = try? d.decode([ShelfItem].self, from: data) else { return }
        items = saved.filter { FileManager.default.fileExists(atPath: url(for: $0).path) }
        if items.count != saved.count { save() }
    }
}
