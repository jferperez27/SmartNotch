import Foundation

enum ConfigError: Error, Equatable, CustomStringConvertible {
    case notAnObject
    case newerThanSupported(Int)
    case invalid(String)

    var description: String {
        switch self {
        case .notAnObject: return "config root is not a JSON object"
        case .newerThanSupported(let v): return "config version \(v) is newer than this app supports (\(DisplayConfig.currentVersion))"
        case .invalid(let m): return "config could not be decoded: \(m)"
        }
    }
}

/// Upgrades older on-disk shapes one version at a time, then decodes.
enum ConfigMigrator {
    typealias Step = ([String: Any]) -> [String: Any]

    /// `steps[n]` upgrades version n → n+1.
    static let steps: [Int: Step] = [
        // v0 had flat keys and no version. v1 groups them into slots/rules.
        0: { old in
            var new = old
            var slots = (new["slots"] as? [String: Any]) ?? [:]
            if let l = new.removeValue(forKey: "leftWidget") { slots["leftWing"] = l }
            if let r = new.removeValue(forKey: "rightWidget") { slots["rightWing"] = r }
            if let t = new.removeValue(forKey: "tabs") { slots["expandedTabs"] = t }
            if !slots.isEmpty { new["slots"] = slots }
            var rules = (new["rules"] as? [String: Any]) ?? [:]
            if let w = new.removeValue(forKey: "showWingsOnlyWhilePlaying") { rules["wingsOnlyWhilePlaying"] = w }
            if !rules.isEmpty { new["rules"] = rules }
            // A hand-edited v0 file is a custom arrangement.
            if new["preset"] == nil { new["preset"] = "custom" }
            new["version"] = 1
            return new
        },
        // v2 adds the Agents tab: insert it after Stats in a saved tab list (older files predate it).
        1: { old in
            var new = old
            if var slots = new["slots"] as? [String: Any], var tabs = slots["expandedTabs"] as? [String], !tabs.contains("agents") {
                if let i = tabs.firstIndex(of: "stats") { tabs.insert("agents", at: i + 1) } else { tabs.append("agents") }
                slots["expandedTabs"] = tabs
                new["slots"] = slots
            }
            new["version"] = 2
            return new
        },
        // v3 adds Messages and Gmail: insert them after Agents in a saved tab list (hidden until switched on).
        2: { old in
            var new = old
            if var slots = new["slots"] as? [String: Any], var tabs = slots["expandedTabs"] as? [String] {
                let missing = ["messages", "mail"].filter { !tabs.contains($0) }
                let at = tabs.firstIndex(of: "agents").map { $0 + 1 } ?? tabs.count
                tabs.insert(contentsOf: missing, at: at)
                slots["expandedTabs"] = tabs
                new["slots"] = slots
            }
            new["version"] = 3
            return new
        },
        // v4 replaces the tab list with a workspace of pages: each old tab becomes a page holding
        // that panel at full width, in the same order, so the notch looks exactly as before.
        3: { old in
            var new = old
            var slots = (new["slots"] as? [String: Any]) ?? [:]
            if let tabs = slots.removeValue(forKey: "expandedTabs") as? [String] {
                let pages = Workspace.legacyPages(tabs)
                if let data = try? JSONEncoder().encode(Workspace(pages: pages)),
                   let obj = try? JSONSerialization.jsonObject(with: data) {
                    new["workspace"] = obj
                }
                new["slots"] = slots
            }
            new["version"] = 4
            return new
        },
    ]

    static func decode(_ data: Data) throws -> DisplayConfig {
        guard var obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ConfigError.notAnObject }
        var version = (obj["version"] as? Int) ?? 0
        if version > DisplayConfig.currentVersion { throw ConfigError.newerThanSupported(version) }
        while version < DisplayConfig.currentVersion {
            guard let step = steps[version] else { throw ConfigError.invalid("no migration from version \(version)") }
            obj = step(obj)
            version += 1
        }
        do {
            let migrated = try JSONSerialization.data(withJSONObject: obj)
            return try JSONDecoder().decode(DisplayConfig.self, from: migrated)
        } catch {
            throw ConfigError.invalid(String(describing: error))
        }
    }

    static func encode(_ config: DisplayConfig) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try e.encode(config)
    }
}
