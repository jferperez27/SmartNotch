import SwiftUI

enum ExpandedTab: String, Codable, CaseIterable, Identifiable {
    case nowPlaying, stats, agents, messages, mail, shelf, calendar, timer, mirror
    var id: String { rawValue }

    var title: String {
        switch self {
        case .nowPlaying: return "Now Playing"
        case .stats: return "Stats"
        case .shelf: return "Shelf"
        case .calendar: return "Calendar"
        case .timer: return "Timer"
        case .mirror: return "Mirror"
        case .agents: return "Agents"
        case .messages: return "Messages"
        case .mail: return "Gmail"
        }
    }
    var symbol: String {
        switch self {
        case .nowPlaying: return "music.note"
        case .stats: return "chart.xyaxis.line"
        case .shelf: return "tray.full"
        case .calendar: return "calendar"
        case .timer: return "timer"
        case .mirror: return "camera"
        case .agents: return "sparkles"
        case .messages: return "message.fill"
        case .mail: return "envelope.fill"
        }
    }

    /// Conversations and mail need room for a list plus a reply box, so their notch opens taller.
    var wantsTallLayout: Bool { self == .messages || self == .mail }
}

/// Tab list and selection for the expanded view, shared by every display.
@MainActor
final class ExpandedModel: ObservableObject {
    @Published var tabs: [ExpandedTab] = [.nowPlaying, .stats]
    @Published var selected: ExpandedTab = .nowPlaying
    var currentTab: ExpandedTab { tabs.contains(selected) ? selected : (tabs.first ?? .nowPlaying) }
}
