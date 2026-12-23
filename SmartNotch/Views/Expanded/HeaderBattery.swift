import SwiftUI

/// Battery level for the expanded header, next to the clock. Listens to the shared power-source
/// notification only while it is on screen (no polling); hidden on Macs without a battery.
@MainActor
final class HeaderBatteryModel: ObservableObject {
    @Published private(set) var stats: BatteryStats?
    private let power: PowerSourceProviding
    private var token: Int?

    init(power: PowerSourceProviding? = nil) { self.power = power ?? SystemPowerSource.shared }

    func start() {
        guard token == nil else { return }
        stats = power.current()
        token = power.addObserver { [weak self] in
            guard let self else { return }
            self.stats = self.power.current()
        }
    }

    func stop() {
        if let token { power.removeObserver(token) }
        token = nil
    }
}

struct HeaderBattery: View {
    @StateObject private var model = HeaderBatteryModel()

    var body: some View {
        // A container that is always there (an empty Group never "appears", so it would never start).
        HStack(spacing: 0) {
            if let b = model.stats {
                let pct = Int(b.percent.rounded())
                HStack(spacing: 3) {
                    Image(systemName: Self.symbol(percent: pct, charging: b.isCharging || b.isPluggedIn && pct >= 99))
                        .font(.system(size: 11, weight: .medium))
                    Text("\(pct)%").font(.notchDigits(10.5, .semibold)).fixedSize()
                }
                .foregroundStyle(Self.tint(percent: pct, charging: b.isCharging))
                .help(b.isCharging ? "Charging" : b.isPluggedIn ? "Plugged in" :
                        b.minutesRemaining.map { "\(DurationText.hoursMinutes($0)) remaining" } ?? "On battery")
            }
        }
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }

    static func symbol(percent: Int, charging: Bool) -> String {
        if charging { return "battery.100percent.bolt" }
        switch percent {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    static func tint(percent: Int, charging: Bool) -> Color {
        if charging { return StatTone.good }
        if percent <= 10 { return StatTone.bad }
        if percent <= 20 { return StatTone.warn }
        return .white.opacity(0.55)
    }
}
