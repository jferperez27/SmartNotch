import SwiftUI

/// Everything that can be assigned to a wing or peek slot.
enum WidgetKind: String, Codable, CaseIterable, Identifiable {
    case nowPlayingArt, visualizer, nowPlayingTitle
    case cpu, gpu, memory, network, battery, temps
    case clock, nextEvent, timer, market, rotating, agents
    case none

    var id: String { rawValue }

    var title: String {
        switch self {
        case .nowPlayingArt: return "Album Art"
        case .visualizer: return "Visualizer"
        case .nowPlayingTitle: return "Track Title"
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .memory: return "Memory"
        case .network: return "Network"
        case .battery: return "Battery"
        case .temps: return "Temperature"
        case .clock: return "Clock"
        case .nextEvent: return "Next Event"
        case .timer: return "Timer"
        case .market: return "Market"
        case .rotating: return "Rotating Info"
        case .agents: return "Agents"
        case .none: return "None"
        }
    }

    var symbol: String {
        switch self {
        case .nowPlayingArt: return "photo"
        case .visualizer: return "waveform"
        case .nowPlayingTitle: return "music.note"
        case .cpu: return "cpu"
        case .gpu: return "display"
        case .memory: return "memorychip"
        case .network: return "arrow.up.arrow.down"
        case .battery: return "battery.75percent"
        case .temps: return "thermometer.medium"
        case .clock: return "clock"
        case .nextEvent: return "calendar"
        case .timer: return "timer"
        case .market: return "chart.line.uptrend.xyaxis"
        case .rotating: return "arrow.triangle.2.circlepath"
        case .agents: return "sparkles"
        case .none: return "nosign"
        }
    }

    /// The stats metric this widget needs polled, if any.
    var metric: MetricKind? {
        switch self {
        case .cpu: return .cpu
        case .gpu: return .gpu
        case .memory: return .memory
        case .network: return .network
        case .battery: return .battery
        case .temps: return .sensors
        default: return nil
        }
    }

    var usesMedia: Bool { self == .nowPlayingArt || self == .visualizer || self == .nowPlayingTitle }

    /// Width the wing needs to hold this widget.
    var wingWidth: CGFloat {
        switch self {
        case .none: return 0
        case .nowPlayingArt, .visualizer: return 46
        case .nowPlayingTitle: return 120
        case .cpu, .gpu, .memory: return 78
        case .network: return 84
        case .battery, .temps: return 66
        case .clock: return 62
        case .nextEvent: return 120
        case .timer: return 76
        case .market: return 112
        case .rotating: return 130
        case .agents: return 100
        }
    }
}
