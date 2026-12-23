import Foundation

/// Something an alert wants to show in full when the notch expands, in place of the workspace
/// page: the meeting that's about to start, a weather warning, the morning card. Set by
/// `AppContext` when the alert fires and cleared once the notch closes again (or the user
/// dismisses it), so the workspace is never replaced for longer than the alert lasts.
enum NotchCard: Equatable {
    case meeting(CalendarEvent)
    /// Weather alerts in effect, worst first: full text and expiry.
    case weather([WeatherAlert])
    /// The morning card or Welcome back.
    case arrival(MorningBrief)
    /// The introduction's last lesson: features to switch on.
    case introAdd

    var title: String {
        switch self {
        case .meeting: return "Starting soon"
        case .weather(let alerts): return alerts.count == 1 ? "Weather alert" : "Weather alerts"
        case .arrival(let b): return b.kind == .morning ? "Today" : "Welcome back"
        case .introAdd: return "Add to your notch"
        }
    }

    var symbol: String {
        switch self {
        case .meeting: return "calendar"
        case .weather: return "exclamationmark.triangle.fill"
        case .arrival(let b): return b.kind == .morning ? "sun.horizon.fill" : "hand.wave.fill"
        case .introAdd: return "plus"
        }
    }
}

/// A colored glow around the notch's outline that asks for attention (severe weather). Pulses
/// at first, then holds steady (no animation) until the user has looked.
struct AlertGlow: Equatable {
    var urgency: AlertUrgency
    var pulsing: Bool
}

/// How a severe-weather alert takes over the notch. Pure, so each level is a test.
enum WeatherTakeover {
    struct Plan: Equatable {
        /// Open the notch onto the alert's card for this long (`.infinity`: until the user has
        /// hovered and moved away).
        var expandFor: TimeInterval
        var glow: AlertGlow
        /// After this, the glow stops pulsing and holds steady.
        var pulseFor: TimeInterval
    }

    static func plan(level: WeatherAlertLevel, change: WeatherAlertChange, enabled: Bool) -> Plan? {
        guard enabled, change != .cancelled else { return nil }
        switch level {
        case .extreme: return Plan(expandFor: .infinity, glow: AlertGlow(urgency: .critical, pulsing: true), pulseFor: 60)
        case .warning: return Plan(expandFor: 12, glow: AlertGlow(urgency: .notice, pulsing: true), pulseFor: 12)
        case .advisory, .watch: return nil
        }
    }

    /// Two alerts at once keep the stronger glow.
    static func merge(_ current: AlertGlow?, _ new: AlertGlow) -> AlertGlow {
        guard let current, current.urgency > new.urgency else { return new }
        return AlertGlow(urgency: current.urgency, pulsing: current.pulsing || new.pulsing)
    }
}
