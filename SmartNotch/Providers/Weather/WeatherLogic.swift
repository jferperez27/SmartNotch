import Foundation

/// Decides which fetched alerts deserve a peek. Pure; its memory (`seen`) is persisted by the
/// service so a relaunch doesn't announce the same alert again.
///
/// - Each alert id is announced at most once.
/// - A message that updates an earlier one (its `references`) is announced only when it cancels
///   it or extends it (ends later than what was announced); other updates are recorded silently.
/// - Test and exercise messages never reach here (the parser keeps only "Actual" ones).
/// - `seen` forgets alerts a day after they end, so it stays small.
struct SevereAlertTracker: Equatable {
    /// id → when the alert stops mattering (its end, or a day after it was seen without one).
    private(set) var seen: [String: Date]
    /// What was announced, by id, to tell an extension from a minor correction.
    private(set) var announcedUntil: [String: Date] = [:]

    init(seen: [String: Date] = [:]) { self.seen = seen }

    mutating func process(_ alerts: [WeatherAlert], now: Date) -> [(WeatherAlert, WeatherAlertChange)] {
        var out: [(WeatherAlert, WeatherAlertChange)] = []
        for a in alerts.sorted(by: { ($0.sent ?? .distantPast) < ($1.sent ?? .distantPast) }) where seen[a.id] == nil {
            let forget = (a.until ?? now).addingTimeInterval(86_400)
            seen[a.id] = max(forget, now.addingTimeInterval(86_400))
            let known = a.references.filter { seen[$0] != nil }
            if known.isEmpty {
                if a.isCancel { continue }   // cancelling something we never showed
                if let until = a.until, until < now { continue }   // already over
                out.append((a, .new))
            } else if a.isCancel {
                out.append((a, .cancelled))
            } else {
                let previous = known.compactMap { announcedUntil[$0] }.max()
                if let previous, let until = a.until, until > previous.addingTimeInterval(60) {
                    out.append((a, .extended))
                }
            }
            if let until = a.until { announcedUntil[a.id] = until }
        }
        seen = seen.filter { $0.value > now }
        announcedUntil = announcedUntil.filter { seen[$0.key] != nil }
        return out
    }
}

/// "Rain starting in ~15 min": announces the start of a rain spell after a dry stretch, at most
/// once per spell. Pure.
struct RainSoonTracker: Equatable {
    /// Rain at or above this (mm per 15 min) counts as rain; lighter is noise.
    static let threshold = 0.1
    /// Rain starting within this window is "soon".
    static let lookahead: TimeInterval = 30 * 60
    /// It must have been dry for this long before now.
    static let dryBefore: TimeInterval = 45 * 60
    /// A spell is over once the forecast shows this long dry ahead.
    static let spellGap: TimeInterval = 60 * 60

    /// Start of the spell already announced (nil = none pending).
    private(set) var announcedSpell: Date?

    /// Returns when the rain will start, if this is the moment to say so.
    mutating func evaluate(_ slots: [PrecipSlot], now: Date) -> Date? {
        let wet = slots.filter { $0.millimetres >= Self.threshold }
        let current = slots.last { $0.start <= now && now < $0.start.addingTimeInterval(15 * 60) }
        if let current, current.millimetres >= Self.threshold { return nil }   // raining now: mid-spell

        let upcoming = wet.filter { $0.start > now }.map(\.start).min()
        guard let start = upcoming, start <= now.addingTimeInterval(Self.lookahead) else {
            // Nothing soon. If nothing for a good while either, the spell (if any) is over.
            if upcoming == nil || upcoming! > now.addingTimeInterval(Self.spellGap) { announcedSpell = nil }
            return nil
        }
        guard announcedSpell == nil else { return nil }
        // A dry stretch before: no rain in the slots covering the last `dryBefore`.
        let recentWet = wet.contains { $0.start < now && $0.start.addingTimeInterval(15 * 60) > now.addingTimeInterval(-Self.dryBefore) }
        guard !recentWet else { return nil }
        announcedSpell = start
        return start
    }

    /// "~15 min", rounded to 5 minutes, never below 5.
    static func minutesText(until start: Date, now: Date) -> Int {
        let m = start.timeIntervalSince(now) / 60
        return max(5, Int((m / 5).rounded()) * 5)
    }
}
