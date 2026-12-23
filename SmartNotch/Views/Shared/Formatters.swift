import Foundation
import SwiftUI

enum StatFormat {
    /// "1.2 MB/s" — units are always shown.
    static func rate(_ bytesPerSec: Double) -> String {
        let units = ["B/s", "KB/s", "MB/s", "GB/s"]
        var v = max(0, bytesPerSec), i = 0
        while v >= 1000, i < units.count - 1 { v /= 1000; i += 1 }
        return i == 0 ? String(format: "%.0f %@", v, units[i]) : String(format: v < 10 ? "%.1f %@" : "%.0f %@", v, units[i])
    }

    static func bytes(_ b: UInt64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var v = Double(b), i = 0
        while v >= 1024, i < units.count - 1 { v /= 1024; i += 1 }
        return String(format: v < 10 && i > 0 ? "%.1f %@" : "%.0f %@", v, units[i])
    }

    /// "11.2 GB": one decimal below 100 GB, where `bytes` would round it away.
    static func gigabytes(_ b: UInt64) -> String {
        let gb = Double(b) / 1_073_741_824
        return gb >= 1 && gb < 100 ? String(format: "%.1f GB", gb) : bytes(b)
    }

    static func percent(_ v: Double) -> String { String(format: "%.0f%%", v) }

    /// "3d 4h" / "4h 12m" / "12m"
    static func uptime(_ s: TimeInterval) -> String {
        let m = Int(s / 60)
        if m >= 1440 { return "\(m/1440)d \((m%1440)/60)h" }
        return m >= 60 ? "\(m/60)h \(m%60)m" : "\(m)m"
    }
    static func watts(_ w: Double) -> String { String(format: "%.1f W", w) }
    static func temp(_ c: Double) -> String { String(format: "%.0f°C", c) }

    /// "5h 12m" / "42m"
    static func duration(minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }
}

/// Semantic colors, used only where a value is actionable. Everything else stays white.
enum StatTone {
    static let orange = Color(red: 1.0, green: 0.58, blue: 0.20)
    static let good = Color(red: 0.30, green: 0.85, blue: 0.45)
    static let warn = Color(red: 1.0, green: 0.80, blue: 0.20)
    static let bad = Color(red: 1.0, green: 0.33, blue: 0.30)

    static func load(_ percent: Double) -> Color { percent >= 90 ? bad : percent >= 70 ? warn : .white }
    static func memoryPressure(_ p: MemoryPressure) -> Color { p == .critical ? bad : p == .warning ? warn : good }
    static func diskUsed(_ fraction: Double) -> Color { fraction >= 0.95 ? bad : fraction >= 0.85 ? warn : .white }
    static func temperature(_ c: Double) -> Color { c >= 95 ? bad : c >= 80 ? warn : .white }
    static func battery(_ b: BatteryStats) -> Color {
        if b.isCharging { return good }
        return b.percent <= 10 ? bad : b.percent <= 20 ? warn : .white
    }
}

extension AlertUrgency {
    /// amber → orange → red as alerts get more urgent.
    var tint: Color {
        switch self {
        case .quiet: return .white.opacity(0.7)
        case .notice: return StatTone.warn
        case .elevated: return StatTone.orange
        case .critical: return StatTone.bad
        }
    }
}

enum DurationText {
    /// "0:24 left" style, for macOS's time-remaining estimate.
    static func hoursMinutes(_ minutes: Int) -> String { String(format: "%d:%02d", minutes / 60, minutes % 60) }
}

private extension String { var nonEmpty: String? { isEmpty ? nil : self } }

enum WeatherAlertStyle {
    static func symbol(_ event: String) -> String {
        let e = event.lowercased()
        if e == "severe thunderstorm watch" { return "cloud.bolt.rain" }   // outlined: nothing is happening yet
        if e.contains("tornado") { return "tornado" }
        if e.contains("thunderstorm") { return "cloud.bolt.rain.fill" }
        if e.contains("flood") { return "water.waves" }
        if e.contains("hurricane") || e.contains("tropical") { return "hurricane" }
        if e.contains("winter") || e.contains("snow") || e.contains("blizzard") || e.contains("ice") { return "snowflake" }
        if e.contains("heat") { return "thermometer.sun.fill" }
        if e.contains("wind") { return "wind" }
        if e.contains("fire") || e.contains("red flag") { return "flame.fill" }
        return "exclamationmark.triangle.fill"
    }

    static func detail(event: String, change: WeatherAlertChange, until: Date?) -> String? {
        let time = until.map { "until \(WeatherAlertStyle.time($0))" }
        switch change {
        case .new:
            let act: String? = switch event.lowercased() {
            case "tornado warning": "Take cover"
            case "severe thunderstorm warning": "Get inside"
            case "tornado watch", "severe thunderstorm watch": "Be ready"
            default: nil
            }
            return [act, time].compactMap { $0 }.joined(separator: ", ").nonEmpty
        case .extended: return time.map { "Extended \($0)" } ?? "Extended"
        case .cancelled: return "Cancelled"
        }
    }

    /// "4:15 PM", or "Thu 4:15 PM" when it isn't today.
    static func time(_ d: Date, now: Date = Date()) -> String {
        Calendar.current.isDate(d, inSameDayAs: now)
            ? d.formatted(.dateTime.hour().minute())
            : d.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }
}

extension WeatherAlertLevel {
    var tint: Color { urgency == .quiet ? .white.opacity(0.85) : urgency.tint }
}

enum WeatherText {
    /// "54°" (the unit is implied by the user's locale, like the menu bar weather).
    static func temperature(_ t: Double, _ unit: TemperatureUnit) -> String { "\(Int(t.rounded()))°" }
}
