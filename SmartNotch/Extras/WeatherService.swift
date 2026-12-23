import AppKit
import Combine

/// Weather for the notch: current conditions (for the morning card), severe-weather alerts and
/// "rain soon". Everything is off until the Weather feature is on.
///
/// Polling, because neither service can push: severe alerts every 3 minutes while severe alerts
/// are on (and only where an alert source covers the location), every minute during a watch and
/// every 30 seconds during a warning, plus once on waking; the 15-minute forecast every
/// 15 minutes while "rain soon" is on. With both off, nothing polls: the morning card fetches
/// conditions once when it's about to show (`refreshReportIfStale`). Location is resolved at most
/// once an hour; coordinates are rounded to 2 decimals before any request.
@MainActor
final class WeatherService: ObservableObject {
    struct Settings: Equatable {
        var enabled = false
        var mode: WeatherLocationMode = .automatic
        var place: SavedPlace?
        var severeAlerts = true
        var advisories = false
        var rainSoon = true
        var unit: TemperatureUnit = .forLocale
    }

    enum Status: Equatable { case off, locating, needsPlace, locationDenied, ready }

    @Published private(set) var report: WeatherReport?
    /// Alerts in effect now (warnings and storm watches always; advisories only when turned on).
    @Published private(set) var activeAlerts: [WeatherAlert] = []
    @Published private(set) var status: Status = .off
    @Published private(set) var coordinate: Coordinate?

    /// A new, extended or cancelled alert worth announcing (advisories only when turned on).
    var onAlert: ((WeatherAlert, WeatherAlertLevel, WeatherAlertChange) -> Void)?
    /// Rain is about to start after a dry stretch: when.
    var onRainSoon: ((Date) -> Void)?
    var now: () -> Date = Date.init

    /// The storm card's radar; idle unless that card is on screen.
    let radar = RadarService()
    let forecast: WeatherForecastProvider
    let sources: [SevereWeatherSource]
    let location: LocationProviding
    private let defaults: UserDefaults
    private static let seenKey = "weather.seenAlerts"

    private(set) var settings = Settings()
    private var tracker: SevereAlertTracker
    private var rain = RainSoonTracker()
    private var alertTask: Task<Void, Never>?
    private var forecastTask: Task<Void, Never>?
    private var wakeObserver: NSObjectProtocol?
    nonisolated static let alertInterval: TimeInterval = 180

    /// Seconds to the next alert check: sooner while something is in effect.
    nonisolated static func interval(for active: [WeatherAlert], now: Date) -> TimeInterval {
        let levels = active.filter { ($0.until ?? .distantFuture) > now }
            .map { WeatherAlertLevel.classify(event: $0.event, severity: $0.severity) }
        guard let worst = levels.max(), worst >= .watch else { return alertInterval }
        return worst == .watch ? 60 : 30
    }
    static let forecastInterval: TimeInterval = 15 * 60

    var alertSource: SevereWeatherSource? { coordinate.flatMap { SevereWeatherSources.source(for: $0, in: sources) } }
    var isPolling: (alerts: Bool, forecast: Bool) { (alertTask != nil, forecastTask != nil) }

    init(forecast: WeatherForecastProvider = OpenMeteoForecastProvider(), sources: [SevereWeatherSource] = SevereWeatherSources.all,
         location: LocationProviding? = nil, defaults: UserDefaults = .standard) {
        self.forecast = forecast
        self.sources = sources
        self.location = location ?? CoreLocationProvider()
        self.defaults = defaults
        let stored = (defaults.dictionary(forKey: Self.seenKey) as? [String: Double]) ?? [:]
        tracker = SevereAlertTracker(seen: stored.mapValues { Date(timeIntervalSince1970: $0) })
        // A warning may have been issued while the Mac slept: don't wait out the interval.
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self, self.alertTask != nil { self.startAlertLoop() } }
        }
    }

    deinit { if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) } }

    func configure(_ new: Settings) {
        let old = settings
        settings = new
        guard new.enabled else {
            stopAll()
            report = nil; activeAlerts = []; coordinate = nil; status = .off
            return
        }
        let placeChanged = old.mode != new.mode || old.place != new.place || old.unit != new.unit || !old.enabled
        if placeChanged { coordinate = nil; report = nil; activeAlerts = [] }
        if !new.advisories { activeAlerts.removeAll { WeatherAlertLevel.classify(event: $0.event, severity: $0.severity) == .advisory } }

        let wantAlerts = new.severeAlerts, wantForecast = new.rainSoon
        if !wantAlerts { alertTask?.cancel(); alertTask = nil; activeAlerts = [] }
        if !wantForecast { forecastTask?.cancel(); forecastTask = nil }
        if wantAlerts, alertTask == nil || placeChanged { startAlertLoop() }
        if wantForecast, forecastTask == nil || placeChanged { startForecastLoop() }
        if !wantAlerts && !wantForecast && placeChanged { Task { await resolveCoordinate() } }
    }

    private func stopAll() {
        alertTask?.cancel(); alertTask = nil
        forecastTask?.cancel(); forecastTask = nil
    }

    // MARK: Location

    @discardableResult
    func resolveCoordinate() async -> Coordinate? {
        guard settings.enabled else { return nil }
        switch settings.mode {
        case .place:
            guard let p = settings.place else { status = .needsPlace; return nil }
            coordinate = p.coordinate
        case .automatic:
            if coordinate == nil { status = .locating }
            if let c = await location.currentLocation() { coordinate = c }
            else if location.access == .denied { status = .locationDenied; return nil }
        }
        if coordinate != nil { status = .ready }
        return coordinate
    }

    // MARK: Loops

    private func startAlertLoop() {
        alertTask?.cancel()
        alertTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.pollAlerts()
                guard let self else { return }
                self.dropEnded()
                let wait = Self.interval(for: self.activeAlerts, now: self.now())
                try? await Task.sleep(nanoseconds: UInt64(wait * 1e9))
            }
        }
    }

    private func startForecastLoop() {
        forecastTask?.cancel()
        forecastTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshReport()
                try? await Task.sleep(nanoseconds: UInt64(Self.forecastInterval * 1e9))
            }
        }
    }

    /// One alert check. Public so tests (and the dev menu) can drive it without waiting.
    func pollAlerts() async {
        guard settings.enabled, settings.severeAlerts, let c = await resolveCoordinate(),
              let source = SevereWeatherSources.source(for: c, in: sources),
              let fetched = try? await source.activeAlerts(at: c), !Task.isCancelled,
              settings.enabled, settings.severeAlerts else { return }
        let t = now()
        for (alert, change) in tracker.process(fetched, now: t) {
            let level = WeatherAlertLevel.classify(event: alert.event, severity: alert.severity)
            if level == .advisory && !settings.advisories { continue }
            onAlert?(alert, level, change)
        }
        defaults.set(tracker.seen.mapValues(\.timeIntervalSince1970), forKey: Self.seenKey)
        let listed = fetched
        activeAlerts = Self.inEffect(listed, now: t, advisories: settings.advisories)
    }

    /// A failed check keeps the last list, but never an alert that has run out.
    private func dropEnded() {
        let t = now()
        if activeAlerts.contains(where: { ($0.until ?? .distantFuture) <= t }) {
            activeAlerts.removeAll { ($0.until ?? .distantFuture) <= t }
        }
    }

    /// Alerts to list: not cancelled, not over, the newest message per chain, worst first.
    nonisolated static func inEffect(_ alerts: [WeatherAlert], now: Date, advisories: Bool) -> [WeatherAlert] {
        let superseded = Set(alerts.flatMap(\.references))
        return worstFirst(alerts.filter { a in
            !a.isCancel && !superseded.contains(a.id) && (a.until ?? .distantFuture) > now
                && (advisories || WeatherAlertLevel.classify(event: a.event, severity: a.severity) > .advisory)
        })
    }

    /// By level, then tornado before other alerts of the same level, then newest.
    nonisolated static func worstFirst(_ alerts: [WeatherAlert]) -> [WeatherAlert] {
        alerts.sorted {
            let l0 = WeatherAlertLevel.classify(event: $0.event, severity: $0.severity), l1 = WeatherAlertLevel.classify(event: $1.event, severity: $1.severity)
            if l0 != l1 { return l0 > l1 }
            let t0 = $0.event.hasPrefix("Tornado"), t1 = $1.event.hasPrefix("Tornado")
            return t0 != t1 ? t0 : ($0.sent ?? .distantPast) > ($1.sent ?? .distantPast)
        }
    }

    func refreshReport() async {
        guard settings.enabled, let c = await resolveCoordinate(),
              let r = try? await forecast.report(at: c, unit: settings.unit), settings.enabled else { return }
        report = r
        if settings.rainSoon, let start = rain.evaluate(r.precipitation, now: now()) { onRainSoon?(start) }
    }

    /// For the morning card: fetch only if what we have is older than `maxAge`.
    func refreshReportIfStale(maxAge: TimeInterval = 30 * 60) async {
        if let r = report, now().timeIntervalSince(r.fetched) < maxAge { return }
        await refreshReport()
    }
}
