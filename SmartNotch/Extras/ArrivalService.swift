import Foundation

/// Watches the user leave and come back, keeps a log of what SmartNotch announced meanwhile,
/// and decides (with `ArrivalLogic`) whether a morning card or Welcome back is due. Listens only
/// while one of the two is on; nothing polls.
@MainActor
final class ArrivalService {
    var settings = ArrivalLogic.Settings()
    private(set) var awaySince: Date?
    private(set) var log = AwayLog()
    private(set) var isRunning = false
    var isAway: Bool { awaySince != nil }
    /// A return worth a card: which, how long they were away, and what happened meanwhile.
    var onArrival: ((ArrivalCardKind, TimeInterval, AwayLog) -> Void)?
    var calendar: Calendar = .current

    private let presence: PresenceMonitoring
    private let defaults: UserDefaults
    static let lastMorningKey = "arrival.lastMorningDay"

    init(presence: PresenceMonitoring? = nil, defaults: UserDefaults = .standard) {
        self.presence = presence ?? SystemPresenceMonitor()
        self.defaults = defaults
    }

    var lastMorningDay: String? { defaults.string(forKey: Self.lastMorningKey) }

    func setEnabled(_ on: Bool) {
        guard on != isRunning else { return }
        isRunning = on
        if on {
            presence.start(away: { [weak self] d in self?.left(at: d) }, back: { [weak self] d in self?.returned(at: d) })
        } else {
            presence.stop()
            awaySince = nil
            log.clear()
        }
    }

    /// Something SmartNotch announced; kept only while the user is away.
    func record(_ e: AwayLog.Entry) { if isAway { log.record(e) } }

    func left(at d: Date) { if awaySince == nil { awaySince = d } }

    func returned(at d: Date) {
        guard let since = awaySince else { return }   // a second "back" for the same return
        awaySince = nil
        let kind = ArrivalLogic.decide(awaySince: since, now: d, lastMorningDay: lastMorningDay, settings: settings, calendar: calendar)
        if kind == .morning {
            defaults.set(ArrivalLogic.logicalDay(d, dayStartHour: settings.dayStartHour, calendar: calendar), forKey: Self.lastMorningKey)
        }
        let seen = log
        log.clear()
        if kind != .none { onArrival?(kind, d.timeIntervalSince(since), seen) }
    }
}
