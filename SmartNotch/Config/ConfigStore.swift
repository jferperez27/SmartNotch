import Foundation
import Combine
import os

/// Owns the live `DisplayConfig`: loads it at launch, persists changes (debounced, atomic),
/// and publishes edits so the notch updates immediately.
@MainActor
final class ConfigStore: ObservableObject {
    private static let log = Logger(subsystem: "dev.smartnotch.SmartNotch", category: "config")

    @Published var config: DisplayConfig {
        didSet { if config != oldValue { scheduleSave() } }
    }
    /// Set when the file on disk was unusable and defaults were substituted.
    private(set) var loadWarning: String?
    let url: URL
    /// There were settings on disk at launch: someone has used SmartNotch here before.
    let hadFile: Bool
    private var saveTask: Task<Void, Never>?

    nonisolated static var defaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("SmartNotch", isDirectory: true).appendingPathComponent("config.json")
    }

    init(url: URL = ConfigStore.defaultURL) {
        self.url = url
        hadFile = FileManager.default.fileExists(atPath: url.path)
        let result = Self.load(from: url)
        config = result.config
        loadWarning = result.warning
        if let w = result.warning { Self.log.warning("\(w, privacy: .public)") }
    }

    /// Never throws: a missing file is a first run; an unusable one is backed up and replaced
    /// by defaults, with the reason returned as a warning.
    nonisolated static func load(from url: URL) -> (config: DisplayConfig, warning: String?) {
        guard let data = try? Data(contentsOf: url) else { return (DisplayConfig(), nil) }
        do {
            return (try ConfigMigrator.decode(data), nil)
        } catch {
            let backup = url.deletingLastPathComponent()
                .appendingPathComponent("config.invalid-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: url, to: backup)
            return (DisplayConfig(), "Ignoring \(url.lastPathComponent): \(error). Using defaults (original kept as \(backup.lastPathComponent)).")
        }
    }

    func save() {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try ConfigMigrator.encode(config).write(to: url, options: .atomic)
        } catch {
            Self.log.error("Could not save config: \(String(describing: error), privacy: .public)")
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    // MARK: Edits (every one keeps preset in sync)

    func apply(preset: DisplayConfig.Preset) { config = config.applying(preset: preset) }

    func edit(_ change: (inout DisplayConfig) -> Void) {
        var c = config
        change(&c)
        c.markCustomIfDiverged()
        config = c
    }

    func resetToDefaults() { config = DisplayConfig() }
}
