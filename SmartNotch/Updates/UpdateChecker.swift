import Foundation
import Combine
import AppKit

/// Semantic version (major.minor.patch) with comparison, so update logic is testable.
struct AppVersion: Comparable, CustomStringConvertible {
    let parts: [Int]
    init(_ string: String) {
        parts = string.split(whereSeparator: { $0 == "." || $0 == "-" || $0 == "+" })
            .prefix(3).map { Int($0.filter(\.isNumber)) ?? 0 }
    }
    var description: String { parts.map(String.init).joined(separator: ".") }
    static func < (a: AppVersion, b: AppVersion) -> Bool {
        for i in 0..<3 {
            let l = i < a.parts.count ? a.parts[i] : 0
            let r = i < b.parts.count ? b.parts[i] : 0
            if l != r { return l < r }
        }
        return false
    }
    static func == (a: AppVersion, b: AppVersion) -> Bool { !(a < b) && !(b < a) }
}

/// One appcast entry.
struct AppcastItem: Equatable {
    var version: String
    var url: URL
    var notes: String?
}

enum UpdateLogic {
    /// Parses a minimal JSON appcast: {"version":"1.2.0","url":"https://…","notes":"…"}.
    static func parse(_ data: Data) -> AppcastItem? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let version = obj["version"] as? String,
              let urlString = obj["url"] as? String, let url = URL(string: urlString),
              ["http", "https"].contains(url.scheme) else { return nil }
        return AppcastItem(version: version, url: url, notes: obj["notes"] as? String)
    }

    /// The item is an update only if its version is strictly newer than what's installed.
    static func isUpdate(_ item: AppcastItem, current: String) -> Bool {
        AppVersion(item.version) > AppVersion(current)
    }
}

/// Lightweight native update checker: fetches a JSON appcast from a configured URL, compares to
/// the running version, and surfaces any newer release. It does not auto-install (the build is
/// ad-hoc signed); it opens the download page. Does nothing until a feed URL is set.
@MainActor
final class UpdateChecker: ObservableObject {
    @Published private(set) var available: AppcastItem?
    @Published private(set) var lastChecked: Date?
    @Published private(set) var isChecking = false

    var feedURL: URL?
    private let currentVersion: String
    private let fetch: (URL) async -> Data?

    init(currentVersion: String = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.0.0",
         fetch: ((URL) async -> Data?)? = nil) {
        self.currentVersion = currentVersion
        self.fetch = fetch ?? { url in
            var req = URLRequest(url: url); req.timeoutInterval = 10
            return try? await URLSession.shared.data(for: req).0
        }
    }

    var hasUpdate: Bool { available != nil }

    func checkInBackground() { Task { await check() } }

    @discardableResult
    func check() async -> AppcastItem? {
        guard let feedURL, !isChecking else { return nil }
        isChecking = true
        defer { isChecking = false; lastChecked = Date() }
        guard let data = await fetch(feedURL), let item = UpdateLogic.parse(data),
              UpdateLogic.isUpdate(item, current: currentVersion) else {
            available = nil
            return nil
        }
        available = item
        return item
    }

    func openDownload() {
        if let url = available?.url { NSWorkspace.shared.open(url) }
    }
}
