import SwiftUI

enum ExpandedTab: String, Codable, CaseIterable, Identifiable {
    case nowPlaying, stats, agents, shelf, calendar, timer, mirror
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
        }
    }
}

/// Tab list and selection for the expanded view, shared by every display.
@MainActor
final class ExpandedModel: ObservableObject {
    @Published var tabs: [ExpandedTab] = [.nowPlaying, .stats]
    @Published var selected: ExpandedTab = .nowPlaying
    var currentTab: ExpandedTab { tabs.contains(selected) ? selected : (tabs.first ?? .nowPlaying) }
}
