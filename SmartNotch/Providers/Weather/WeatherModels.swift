import Foundation

/// A place on Earth, always rounded to 2 decimals (about 1 km) before it leaves the Mac.
struct Coordinate: Codable, Equatable, Hashable {
    var latitude: Double
    var longitude: Double

    init(latitude: Double, longitude: Double) {
        self.latitude = Self.round2(latitude)
        self.longitude = Self.round2(longitude)
    }

    static func round2(_ v: Double) -> Double { (v * 100).rounded() / 100 }

    /// "41.82,-71.41": the form both weather APIs take.
    var query: String { String(format: "%.2f,%.2f", latitude, longitude) }
}

/// Current conditions plus what the morning card and the rain alert need.
struct WeatherReport: Equatable {
    var fetched: Date
    var temperature: Double
    /// Today's high and low, in the same unit.
    var high: Double?
    var low: Double?
    var weatherCode: Int
    var unit: TemperatureUnit
    /// 15-minute precipitation, past hour through the next couple of hours.
    var precipitation: [PrecipSlot]

    var condition: WeatherCondition { WeatherCondition(code: weatherCode) }
}

struct PrecipSlot: Equatable {
    /// Start of the 15-minute slot.
    var start: Date
    /// Millimetres in the slot.
    var millimetres: Double
}

enum TemperatureUnit: String, Codable, Equatable {
    case celsius, fahrenheit
    static var forLocale: TemperatureUnit { Locale.current.measurementSystem == .us ? .fahrenheit : .celsius }
    var apiValue: String { rawValue }
}

/// WMO weather interpretation codes, as Open-Meteo reports them.
struct WeatherCondition: Equatable {
    let code: Int

    var text: String {
        switch code {
        case 0: return "Clear"
        case 1: return "Mostly clear"
        case 2: return "Partly cloudy"
        case 3: return "Cloudy"
        case 45, 48: return "Fog"
        case 51, 53, 55, 56, 57: return "Drizzle"
        case 61, 63, 66, 80, 81: return "Rain"
        case 65, 67, 82: return "Heavy rain"
        case 71, 73, 77, 85: return "Snow"
        case 75, 86: return "Heavy snow"
        case 95: return "Thunderstorms"
        case 96, 99: return "Thunderstorms with hail"
        default: return "—"
        }
    }

    var symbol: String {
        switch code {
        case 0, 1: return "sun.max.fill"
        case 2: return "cloud.sun.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51, 53, 55, 56, 57: return "cloud.drizzle.fill"
        case 61, 63, 66, 80, 81: return "cloud.rain.fill"
        case 65, 67, 82: return "cloud.heavyrain.fill"
        case 71, 73, 75, 77, 85, 86: return "cloud.snow.fill"
        case 95, 96, 99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }
}

/// One official alert (a warning, watch or advisory) for the user's location.
struct WeatherAlert: Equatable, Identifiable, Codable {
    var id: String
    /// "Tornado Warning", "Flood Watch"…
    var event: String
    /// Extreme / Severe / Moderate / Minor / Unknown (CAP severity).
    var severity: String
    var headline: String?
    var description: String
    var instruction: String?
    var areas: String?
    var sent: Date?
    var expires: Date?
    /// When the hazard itself ends (may differ from when the message expires).
    var ends: Date?
    /// Alert, Update or Cancel.
    var messageType: String
    /// Ids of earlier messages this one updates or cancels.
    var references: [String]
    /// Who issued it, for the card ("National Weather Service").
    var source: String
    /// The warned area's outline (longitude/latitude corners); empty for county-wide alerts.
    var outline: [GeoPoint] = []
    /// What the Weather Service's tags say about the storm.
    var storm = StormDetails()

    /// When it stops being in effect, as best known.
    var until: Date? { ends ?? expires }
    var isCancel: Bool { messageType.caseInsensitiveCompare("Cancel") == .orderedSame }
}

/// An exact point on the map (public data: storm positions, warning outlines). The user's own
/// location is always a rounded `Coordinate`.
struct GeoPoint: Codable, Equatable, Hashable {
    var latitude: Double
    var longitude: Double
    init(latitude: Double, longitude: Double) { self.latitude = latitude; self.longitude = longitude }
    init(_ c: Coordinate) { self.init(latitude: c.latitude, longitude: c.longitude) }
}

/// The machine-readable part of a storm warning.
struct StormDetails: Codable, Equatable {
    /// Where the forecaster put the storm (several points for a line of storms), when, and how it moves.
    struct Motion: Codable, Equatable {
        var time: Date
        /// Degrees it is heading toward (the feed gives where it comes from).
        var heading: Double
        var kilometresPerHour: Double
        var points: [GeoPoint]
    }
    var motion: Motion?
    /// "60 mph", "Up to 50 mph".
    var gust: String?
    /// Largest expected hail, in inches.
    var hailInches: Double?
    /// RADAR INDICATED, OBSERVED or POSSIBLE.
    var tornado: String?
    /// CONSIDERABLE, DESTRUCTIVE or CATASTROPHIC.
    var damage: String?
}

/// How loudly an alert is announced.
enum WeatherAlertLevel: Int, Comparable, Codable, Equatable {
    /// Advisories, statements, lesser watches: no peek; listed in the expanded view (if turned on).
    case advisory
    /// Tornado and severe thunderstorm watches (and any watch rated Extreme): a calm notice in the
    /// wings. Conditions are favourable, nothing is happening yet: never red, never a siren.
    case watch
    /// Warnings (severe thunderstorm, flash flood…): amber, longer peek.
    case warning
    /// Tornado warnings and anything rated Extreme: red, stays until seen, optional sound.
    case extreme

    static func < (a: WeatherAlertLevel, b: WeatherAlertLevel) -> Bool { a.rawValue < b.rawValue }

    static func classify(event: String, severity: String) -> WeatherAlertLevel {
        let e = event.lowercased()
        // Before severity: the Weather Service rates tornado watches "Extreme", like warnings.
        if e.hasSuffix(" watch") {
            let storm = e == "tornado watch" || e == "severe thunderstorm watch"
            return storm || severity.caseInsensitiveCompare("Extreme") == .orderedSame ? .watch : .advisory
        }
        if e.contains("tornado warning") || severity.caseInsensitiveCompare("Extreme") == .orderedSame { return .extreme }
        if e.contains("warning") || e.contains("emergency") { return .warning }
        return .advisory
    }

    var urgency: AlertUrgency {
        switch self {
        case .advisory, .watch: return .quiet
        case .warning: return .notice
        case .extreme: return .critical
        }
    }
}

/// What changed about an alert, for the peek's second line.
enum WeatherAlertChange: String, Codable, Equatable {
    case new, extended, cancelled
}
