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

    static func percent(_ v: Double) -> String { String(format: "%.0f%%", v) }

    /// "3d 4h" / "4h 12m" / "12m"
    static func uptime(_ s: TimeInterval) -> String {
        let m = Int(s / 60)
        if m >= 1440 { return "\(m/1440)d \((m%1440)/60)h" }
        return m >= 60 ? "\(m/60)h \(m%60)m" : "\(m)m"
    }
    static func temp(_ c: Double) -> String { String(format: "%.0f°C", c) }

    /// "5h 12m" / "42m"
    static func duration(minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }
}

/// Semantic colors, used only where a value is actionable. Everything else stays white.
enum StatTone {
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
