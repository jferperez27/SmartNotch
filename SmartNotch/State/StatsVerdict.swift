import AppKit

/// Rows of the Stats page's list, top to bottom.
enum StatsItem: String, CaseIterable, Identifiable {
    case overview, cpu, gpu, memory, power, network, storage, battery, heat
    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .memory: return "Memory"
        case .power: return "Power"
        case .network: return "Network"
        case .storage: return "Storage"
        case .battery: return "Battery"
        case .heat: return "Heat"
        }
    }
}

/// How the Mac is doing, in a sentence.
struct StatsVerdict: Equatable {
    enum Level: Int { case calm, warning, critical }
    var level: Level
    /// The metric it's about; the page charts it and tints its row.
    var item: StatsItem
    var title: String
    var detail: String
    /// The app to offer quitting.
    var quit: ProcessUsage? = nil
}

/// Pure rules behind the Overview. Each rule looks at one thing; the most urgent one is the verdict.
enum StatsVerdictLogic {
    static let busyCPU = 85.0
    static let fullDisk = 0.95

    static func verdict(_ s: StatsSnapshot, trends: StatsTrends = [:], canQuit: (ProcessUsage) -> Bool = { _ in false }) -> StatsVerdict {
        issues(s, trends: trends, canQuit: canQuit).first ?? calm(s)
    }

    /// Everything wrong right now, most urgent first.
    static func issues(_ s: StatsSnapshot, trends: StatsTrends = [:], canQuit: (ProcessUsage) -> Bool = { _ in false }) -> [StatsVerdict] {
        let found = [memory(s, canQuit), heat(s), battery(s), storage(s), cpu(s, trends)].compactMap { $0 }
        // Stable: rules of equal urgency keep the order above.
        return found.enumerated().sorted { ($1.element.level.rawValue, $0.offset) < ($0.element.level.rawValue, $1.offset) }.map(\.element)
    }

    private static func memory(_ s: StatsSnapshot, _ canQuit: (ProcessUsage) -> Bool) -> StatsVerdict? {
        guard let m = s.memory, m.pressure != .normal else { return nil }
        let swapping = m.swapUsed >= 1 << 30
        var text = swapping ? "Your Mac is swapping to disk." : "Your Mac is running out of free memory."
        var quit: ProcessUsage?
        if let top = m.topProcesses.first {
            text = "\(top.name) is holding \(MemoryHogLogic.text(top.memory))" + (swapping ? " and your Mac is swapping to disk." : ".")
            if canQuit(top) { quit = top; text += " Quitting it should help." }
        }
        let critical = m.pressure == .critical
        return StatsVerdict(level: critical ? .critical : .warning, item: .memory,
                            title: critical ? "Almost out of memory" : "Memory is tight", detail: text, quit: quit)
    }

    private static func heat(_ s: StatsSnapshot) -> StatsVerdict? {
        guard s.thermal >= .serious else { return nil }
        let app = s.cpu?.topProcesses.first.map { " \($0.name) is working the hardest." } ?? ""
        return StatsVerdict(level: s.thermal == .critical ? .critical : .warning, item: .heat, title: "Running hot",
                            detail: "macOS has slowed your Mac down so it can cool off." + app)
    }

    private static func battery(_ s: StatsSnapshot) -> StatsVerdict? {
        guard let b = s.battery, !b.isPluggedIn, !b.isCharging, b.percent <= 20 else { return nil }
        let left = b.minutesRemaining.map { "About \(StatFormat.duration(minutes: $0)) left." } ?? "\(StatFormat.percent(b.percent)) left."
        return StatsVerdict(level: b.percent <= 10 ? .critical : .warning, item: .battery, title: "Battery is low",
                            detail: left + (b.percent <= 10 ? " Plug in soon." : ""))
    }

    private static func storage(_ s: StatsSnapshot) -> StatsVerdict? {
        guard let v = s.disk?.volumes.first(where: { $0.path == "/" }), v.usedFraction >= fullDisk else { return nil }
        return StatsVerdict(level: .warning, item: .storage, title: "Storage is almost full",
                            detail: "Only \(StatFormat.bytes(v.free)) is free on \(v.name).")
    }

    /// A minute of heavy load, not a spike. Never offers to quit: a long build is busy on purpose.
    private static func cpu(_ s: StatsSnapshot, _ trends: StatsTrends) -> StatsVerdict? {
        guard let load = trends[.cpu]?.sustained(60, at: s.timestamp), load >= busyCPU else { return nil }
        let app = s.cpu?.topProcesses.first.map { " \($0.name) is using the most." } ?? ""
        return StatsVerdict(level: .warning, item: .cpu, title: "Working hard",
                            detail: "The processor has been busy for the last minute." + app)
    }

    private static func calm(_ s: StatsSnapshot) -> StatsVerdict {
        guard let c = s.cpu else {
            return StatsVerdict(level: .calm, item: .cpu, title: "Checking your Mac", detail: "First readings arrive in a moment.")
        }
        var parts = [c.topProcesses.first.flatMap { $0.cpu >= 25 ? "\($0.name) is doing most of the work." : nil } ?? "Nothing is working hard."]
        if let b = s.battery, let m = b.minutesRemaining, m > 0 {
            let time = s.timestamp.addingTimeInterval(Double(m) * 60).formatted(.dateTime.hour().minute())
            if b.isCharging { parts.append("The battery should be full around \(time).") }
            else if !b.isPluggedIn { parts.append("At this rate the battery lasts until \(time).") }
        }
        return StatsVerdict(level: .calm, item: .cpu, title: "Running comfortably", detail: parts.joined(separator: " "))
    }
}

/// Asks an app to quit the normal way, so it can still offer to save (never a force quit).
@MainActor
struct AppQuitter {
    var canQuit: (ProcessUsage) -> Bool
    var quit: (ProcessUsage) -> Void

    /// Only ordinary apps with a Dock icon: never Finder, a background agent, a daemon or SmartNotch.
    static let system = AppQuitter(canQuit: { running($0) != nil }, quit: { running($0)?.terminate() })
    static let mock = AppQuitter(canQuit: { $0.bundlePath != nil }, quit: { _ in })

    private static func running(_ p: ProcessUsage) -> NSRunningApplication? {
        guard let path = p.bundlePath else { return nil }
        return NSWorkspace.shared.runningApplications.first {
            $0.bundleURL?.path == path && $0.activationPolicy == .regular
                && $0.bundleIdentifier != "com.apple.finder" && $0 != .current
        }
    }
}
