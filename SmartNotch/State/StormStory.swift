import Foundation

/// Distances and directions on the globe. Pure.
enum Geo {
    static func kilometres(_ a: Coordinate, _ b: Coordinate) -> Double { kilometres(GeoPoint(a), GeoPoint(b)) }

    static func kilometres(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        let r = Double.pi / 180
        let dLat = (b.latitude - a.latitude) * r, dLon = (b.longitude - a.longitude) * r
        let h = pow(sin(dLat / 2), 2) + cos(a.latitude * r) * cos(b.latitude * r) * pow(sin(dLon / 2), 2)
        return 2 * 6371 * asin(min(1, sqrt(h)))
    }

    /// Degrees clockwise from north, from `a` toward `b`.
    static func bearing(from a: GeoPoint, to b: GeoPoint) -> Double {
        let r = Double.pi / 180, dLon = (b.longitude - a.longitude) * r
        let y = sin(dLon) * cos(b.latitude * r)
        let x = cos(a.latitude * r) * sin(b.latitude * r) - sin(a.latitude * r) * cos(b.latitude * r) * cos(dLon)
        return (atan2(y, x) / r + 360).truncatingRemainder(dividingBy: 360)
    }

    static func move(_ p: GeoPoint, heading: Double, kilometres d: Double) -> GeoPoint {
        let r = Double.pi / 180, a = d / 6371, h = heading * r, lat = p.latitude * r
        let lat2 = asin(sin(lat) * cos(a) + cos(lat) * sin(a) * cos(h))
        let lon2 = p.longitude * r + atan2(sin(h) * sin(a) * cos(lat), cos(a) - sin(lat) * sin(lat2))
        return GeoPoint(latitude: lat2 / r, longitude: lon2 / r)
    }

    static func compass(_ degrees: Double) -> String {
        let names = ["north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest"]
        return names[Int((degrees / 45).rounded()) % 8]
    }
}

/// What the notch says about a storm alert: what to do, then where the storm is. Pure.
struct StormStory: Equatable {
    enum Kind: Equatable { case tornadoWarning, stormWarning, tornadoWatch, stormWatch, other }

    var kind: Kind
    /// The small label in the band's place: "Tornado warning".
    var label: String
    var headline: String
    var advice: String
    /// "Rotation about 7 mi west, moving east at 37 mph".
    var whereabouts: String?
    /// How sure that is: "Seen on radar. Position estimated from the 6:26 PM report."
    var basis: String?

    var isWarning: Bool { kind == .tornadoWarning || kind == .stormWarning }
    var isWatch: Bool { kind == .tornadoWatch || kind == .stormWatch }

    static func kind(_ a: WeatherAlert) -> Kind {
        if a.isCancel { return .other }   // an all-clear must never read as a warning
        switch a.event.lowercased() {
        case "tornado warning": return .tornadoWarning
        case "severe thunderstorm warning": return .stormWarning
        case "tornado watch": return .tornadoWatch
        case "severe thunderstorm watch": return .stormWatch
        default: return .other
        }
    }

    init(_ a: WeatherAlert, you: Coordinate?, now: Date, metric: Bool = false) {
        kind = Self.kind(a)
        let words = a.event.prefix(1) + a.event.dropFirst().lowercased()
        // Demo alerts must never pass for real ones.
        label = (a.source.hasPrefix("Mock") ? "Test: " : "") + words
        switch kind {
        case .tornadoWarning:
            if a.storm.damage?.uppercased() == "CATASTROPHIC" { label = label.replacingOccurrences(of: "warning", with: "emergency") }
            headline = "Take cover now"
            advice = "Lowest floor, interior room, away from windows."
        case .stormWarning:
            headline = "Get inside"
            let threats = [a.storm.gust.map { "\($0) gusts" }, a.storm.hailInches.map { "\(Self.inches($0)) in hail" }].compactMap { $0 }
            let list = threats.joined(separator: ", ")
            advice = "Stay away from windows." + (list.isEmpty ? "" : " \(list.prefix(1).uppercased() + list.dropFirst()).")
            if a.storm.tornado != nil { advice += " A tornado is possible." }
        case .tornadoWatch:
            headline = "Know where you’d shelter"
            advice = "Tornadoes are possible. If a warning is issued for you, go there right away."
        case .stormWatch:
            headline = "Storms could turn severe"
            advice = "Damaging wind and large hail are possible. Bring in what can blow away, and charge up."
        case .other where a.isCancel:
            headline = "\(words) cancelled"
            advice = "It is no longer in effect for your area. Other alerts may still be."
        case .other:
            headline = String(words)
            advice = Self.firstSentences(a.instruction ?? a.description)
        }
        if let m = a.storm.motion, let you, isWarning, let p = Self.position(m, near: you, at: now) {
            let km = Geo.kilometres(GeoPoint(you), p)
            let far = metric ? km : km / 1.609344, unit = metric ? "km" : "mi"
            let speed = Int((metric ? m.kilometresPerHour : m.kilometresPerHour / 1.609344).rounded())
            let what = kind == .tornadoWarning ? (a.storm.tornado?.uppercased() == "OBSERVED" ? "Tornado" : "Rotation") : "Storm"
            let place = far < 2 ? "very close to you" : "about \(Int(far.rounded())) \(unit) \(Geo.compass(Geo.bearing(from: GeoPoint(you), to: p)))"
            whereabouts = "\(what) \(place)" + (speed > 0 ? ", moving \(Geo.compass(m.heading)) at \(speed) \(metric ? "km/h" : "mph")" : "")
            let seen: String
            switch a.storm.tornado?.uppercased() {
            case "OBSERVED" where kind == .tornadoWarning: seen = "Tornado confirmed. "
            case "RADAR INDICATED" where kind == .tornadoWarning: seen = "Rotation seen on radar. "
            default: seen = ""
            }
            basis = seen + "Position estimated from the \(WeatherAlertStyle.time(m.time, now: now)) report."
        }
    }

    /// The reported position is only carried forward this long; after that it stays put.
    static let longestProjection: TimeInterval = 15 * 60

    /// Where the storm (for a line, its nearest part) should be at `time`, on its stated course.
    static func position(_ m: StormDetails.Motion, near you: Coordinate?, at time: Date) -> GeoPoint? {
        let hours = min(longestProjection, max(0, time.timeIntervalSince(m.time))) / 3600
        let moved = m.points.map { Geo.move($0, heading: m.heading, kilometres: m.kilometresPerHour * hours) }
        guard let you else { return moved.first }
        return moved.min { Geo.kilometres($0, GeoPoint(you)) < Geo.kilometres($1, GeoPoint(you)) }
    }

    /// 1.0 → "1", 1.75 → "1.75".
    static func inches(_ v: Double) -> String { String(format: v == v.rounded() ? "%.0f" : v * 10 == (v * 10).rounded() ? "%.1f" : "%.2f", v) }

    /// The start of the official text, joined into one line and cut at a sentence.
    static func firstSentences(_ text: String, limit: Int = 170) -> String {
        let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var out = ""
        for s in flat.components(separatedBy: ". ") where !s.isEmpty {
            let next = out.isEmpty ? s : out + ". " + s
            if next.count > limit { break }
            out = next
        }
        if out.isEmpty { return flat.count > limit ? flat.prefix(limit - 1) + "…" : flat }
        return out.hasSuffix(".") ? out : out + "."
    }

    /// "39 min", "2 h 5 min", "Ended".
    static func remaining(until: Date, now: Date) -> String {
        let m = Int((until.timeIntervalSince(now) / 60).rounded(.up))
        if m <= 0 { return "Ended" }
        return m < 100 ? "\(m) min" : "\(m / 60) h" + (m % 60 == 0 ? "" : " \(m % 60) min")
    }

    /// The card's alerts as they stand now: each replaced by the latest message about it, plus
    /// anything issued since, without what has ended; worst first.
    static func current(_ shown: [WeatherAlert], active: [WeatherAlert], now: Date) -> [WeatherAlert] {
        var out: [WeatherAlert] = []
        for a in shown {
            let latest = active.first { $0.id == a.id || $0.references.contains(a.id) } ?? a
            if !out.contains(where: { $0.id == latest.id }) { out.append(latest) }
        }
        for a in active where !out.contains(where: { $0.id == a.id }) { out.append(a) }
        var live = out.filter { ($0.until ?? .distantFuture) > now }
        // An all-clear only leads while nothing else is in effect.
        if live.contains(where: { !$0.isCancel }) { live.removeAll(where: \.isCancel) }
        return WeatherService.worstFirst(live.isEmpty ? Array(out.prefix(1)) : live)
    }
}
