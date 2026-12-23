import Foundation
import Combine
import CryptoKit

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

/// A published release, as described by the signed feed.
struct UpdateItem: Codable, Equatable {
    var version: String
    /// The zipped app, with its exact size and SHA-256 (lowercase hex).
    var url: URL
    var size: Int
    var sha256: String
    /// Oldest macOS it runs on, e.g. "14.0".
    var minimumSystem: String
    /// What's new, one item per line.
    var notes: String
}

/// Where official releases look for updates. The release script writes both values into the
/// app's Info.plist, so copies built from source have neither and never replace themselves.
struct UpdateSource {
    var feed: URL
    var key: Curve25519.Signing.PublicKey

    init(feed: URL, key: Curve25519.Signing.PublicKey) {
        self.feed = feed
        self.key = key
    }

    init?(info: [String: Any]?) {
        guard let feed = (info?["SNUpdateFeed"] as? String).flatMap(URL.init(string:)), UpdateLogic.isAllowed(feed),
              let raw = (info?["SNUpdateKey"] as? String).flatMap({ Data(base64Encoded: $0) }),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else { return nil }
        self.init(feed: feed, key: key)
    }
}

enum UpdateError: LocalizedError, Equatable {
    case unreachable, badFeed, badDownload, wrongApp, moveToApplications, notWritable, failed(String)

    var errorDescription: String? {
        switch self {
        case .unreachable: return "Couldn’t reach GitHub. Check your connection and try again."
        case .badFeed: return "The update information isn’t signed by SmartNotch’s developer, so it was ignored."
        case .badDownload: return "The download doesn’t match the signed release, so it wasn’t installed."
        case .wrongApp: return "The download isn’t a valid copy of SmartNotch, so it wasn’t installed."
        case .moveToApplications: return "Move SmartNotch to your Applications folder and open it from there, then update."
        case .notWritable: return "SmartNotch can’t replace itself in this folder. Download the new version from GitHub instead."
        case .failed(let why): return "The update couldn’t be installed: \(why)"
        }
    }
}

enum UpdateLogic {
    /// The feed on the wire: base64 JSON of an `UpdateItem`, and an Ed25519 signature of those bytes.
    private struct Envelope: Decodable { var payload: Data; var signature: Data }

    /// The release a feed describes; throws unless `key` signed it.
    static func open(_ data: Data, key: Curve25519.Signing.PublicKey) throws -> UpdateItem {
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data),
              key.isValidSignature(envelope.signature, for: envelope.payload),
              let item = try? JSONDecoder().decode(UpdateItem.self, from: envelope.payload),
              isAllowed(item.url) else { throw UpdateError.badFeed }
        return item
    }

    /// Secure addresses only. (This Mac itself is allowed so an update can be tried before release.)
    static func isAllowed(_ url: URL) -> Bool {
        url.scheme == "https" || (url.scheme == "http" && url.host == "127.0.0.1")
    }

    /// An update is strictly newer than what's installed, and runs on this macOS.
    static func isUpdate(_ item: UpdateItem, current: String, system: String) -> Bool {
        AppVersion(item.version) > AppVersion(current) && AppVersion(system) >= AppVersion(item.minimumSystem)
    }

    static func matches(_ item: UpdateItem, download: Data) -> Bool {
        download.count == item.size
            && SHA256.hash(data: download).map { String(format: "%02x", $0) }.joined() == item.sha256
    }
}

/// Checks the signed feed, and on request downloads, verifies and installs the new version.
/// Idle unless this is an official release (see `UpdateSource`).
@MainActor
final class UpdateChecker: ObservableObject {
    enum Phase: Equatable {
        case idle, checking, upToDate, available, downloading(Double), installing, failed(UpdateError)
        var isBusy: Bool {
            switch self {
            case .checking, .downloading, .installing: return true
            default: return false
            }
        }
    }

    @Published private(set) var phase = Phase.idle
    @Published private(set) var available: UpdateItem?

    /// Called when a background check finds a version the user hasn't been told about.
    var onNewVersion: (() -> Void)?

    let currentVersion: String
    private let source: UpdateSource?
    private let fetch: (URL) async -> Data?
    private let defaults: UserDefaults
    private var timer: Timer?
    private static let announcedKey = "announcedUpdate"
    static let downloadPage = URL(string: "https://github.com/jferperez27/SmartNotch/releases/latest")!

    init(currentVersion: String = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.0.0",
         source: UpdateSource? = UpdateSource(info: Bundle.main.infoDictionary),
         defaults: UserDefaults = .standard,
         fetch: ((URL) async -> Data?)? = nil) {
        self.currentVersion = currentVersion
        self.source = source
        self.defaults = defaults
        self.fetch = fetch ?? { url in
            let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return data
        }
    }

    /// Whether this copy can update itself.
    var isSupported: Bool { source != nil }

    /// Checks now and then once a day, whenever `enabled` says so.
    func startAutomaticChecks(enabled: @escaping () -> Bool) {
        guard isSupported, timer == nil else { return }
        let run = { [weak self] in
            guard enabled() else { return }
            Task { await self?.checkQuietly() }
        }
        run()
        let timer = Timer(timeInterval: 24 * 3600, repeats: true) { _ in MainActor.assumeIsolated { run() } }
        timer.tolerance = 3600
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// A background check: says nothing about failures, and announces each version only once.
    func checkQuietly() async {
        await check()
        if case .failed = phase { phase = available == nil ? .idle : .available }
        guard phase == .available, let version = available?.version,
              defaults.string(forKey: Self.announcedKey) != version else { return }
        defaults.set(version, forKey: Self.announcedKey)
        onNewVersion?()
    }

    func check() async {
        guard let source, !phase.isBusy else { return }
        phase = .checking
        guard let data = await fetch(source.feed) else { phase = .failed(.unreachable); return }
        do {
            let item = try UpdateLogic.open(data, key: source.key)
            let v = ProcessInfo.processInfo.operatingSystemVersion
            let isNew = UpdateLogic.isUpdate(item, current: currentVersion,
                                             system: "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)")
            available = isNew ? item : nil
            phase = isNew ? .available : .upToDate
        } catch {
            available = nil
            phase = .failed(.badFeed)
        }
    }

    /// Downloads, verifies and swaps in the new version, then calls `relaunch` to quit into it.
    func install(relaunch: () -> Void) async {
        guard let item = available, !phase.isBusy else { return }
        do {
            let app = Bundle.main.bundleURL
            try UpdateInstaller.checkLocation(app)
            phase = .downloading(0)
            let data = try await UpdateInstaller.download(item) { [weak self] in self?.phase = .downloading($0) }
            guard UpdateLogic.matches(item, download: data) else { throw UpdateError.badDownload }
            phase = .installing
            let id = Bundle.main.bundleIdentifier ?? ""
            let leftovers = try await Task.detached {
                try UpdateInstaller.replace(app, with: data, version: item.version, bundleID: id)
            }.value
            try UpdateInstaller.reopenAfterQuit(app, removing: leftovers)
            relaunch()
        } catch {
            phase = .failed(error as? UpdateError ?? .failed(error.localizedDescription))
        }
    }
}
