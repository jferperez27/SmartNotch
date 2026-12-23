import Foundation

/// Every weather request goes through here: an ephemeral session (no cookies, no cache on disk)
/// and a generic User-Agent that says nothing about the user or the Mac.
enum WeatherHTTP {
    static let userAgent = "SmartNotch (macOS)"
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15
        c.httpAdditionalHeaders = ["User-Agent": userAgent]
        return URLSession(configuration: c)
    }()

    static func get(_ url: URL, accept: String = "application/json") async throws -> Data {
        var r = URLRequest(url: url)
        r.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        r.setValue(accept, forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: r)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }
}

// MARK: Forecast (Open-Meteo)

protocol WeatherForecastProvider: Sendable {
    func report(at place: Coordinate, unit: TemperatureUnit) async throws -> WeatherReport
}

/// Open-Meteo: free, no key. One request returns current conditions, today's high/low and
/// 15-minute precipitation (the past hour and the next two).
struct OpenMeteoForecastProvider: WeatherForecastProvider {
    static func url(for c: Coordinate, unit: TemperatureUnit) -> URL {
        var u = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        u.queryItems = [
            .init(name: "latitude", value: String(format: "%.2f", c.latitude)),
            .init(name: "longitude", value: String(format: "%.2f", c.longitude)),
            .init(name: "current", value: "temperature_2m,weather_code"),
            .init(name: "daily", value: "temperature_2m_max,temperature_2m_min"),
            .init(name: "minutely_15", value: "precipitation"),
            .init(name: "past_minutely_15", value: "4"),
            .init(name: "forecast_minutely_15", value: "8"),
            .init(name: "forecast_days", value: "1"),
            .init(name: "timezone", value: "auto"),
            .init(name: "timeformat", value: "unixtime"),
            .init(name: "temperature_unit", value: unit.apiValue),
        ]
        return u.url!
    }

    func report(at place: Coordinate, unit: TemperatureUnit) async throws -> WeatherReport {
        let data = try await WeatherHTTP.get(Self.url(for: place, unit: unit))
        return try OpenMeteoParser.parse(data, unit: unit, now: Date())
    }
}

enum OpenMeteoParser {
    private struct Response: Decodable {
        struct Current: Decodable { let temperature_2m: Double; let weather_code: Int }
        struct Daily: Decodable { let temperature_2m_max: [Double?]?; let temperature_2m_min: [Double?]? }
        struct Minutely: Decodable { let time: [Double]; let precipitation: [Double?] }
        let current: Current
        let daily: Daily?
        let minutely_15: Minutely?
    }

    static func parse(_ data: Data, unit: TemperatureUnit, now: Date) throws -> WeatherReport {
        let r = try JSONDecoder().decode(Response.self, from: data)
        let slots = r.minutely_15.map { m in
            zip(m.time, m.precipitation).map { PrecipSlot(start: Date(timeIntervalSince1970: $0), millimetres: $1 ?? 0) }
        } ?? []
        return WeatherReport(fetched: now, temperature: r.current.temperature_2m,
                             high: r.daily?.temperature_2m_max?.first ?? nil, low: r.daily?.temperature_2m_min?.first ?? nil,
                             weatherCode: r.current.weather_code, unit: unit, precipitation: slots)
    }
}

// MARK: Severe alerts

/// An official alerting service for some part of the world. Add a new region by adding a source
/// to `SevereWeatherSources.all`; the service uses the first that covers the location.
protocol SevereWeatherSource: Sendable {
    var name: String { get }
    func covers(_ place: Coordinate) -> Bool
    func activeAlerts(at place: Coordinate) async throws -> [WeatherAlert]
}

enum SevereWeatherSources {
    static let all: [SevereWeatherSource] = [NWSAlertSource()]
    static func source(for place: Coordinate, in sources: [SevereWeatherSource] = all) -> SevereWeatherSource? {
        sources.first { $0.covers(place) }
    }
}

/// US National Weather Service, `api.weather.gov`. Free, no key; asks only for a User-Agent.
struct NWSAlertSource: SevereWeatherSource {
    let name = "National Weather Service"

    /// The US, its states and territories (a generous box; the API answers with nothing elsewhere).
    func covers(_ c: Coordinate) -> Bool {
        let mainlandAlaskaHawaii = (18...72).contains(c.latitude) && (-180 ... -64).contains(c.longitude)
        let caribbean = (17...19).contains(c.latitude) && (-68 ... -64).contains(c.longitude)
        let pacific = (13...21).contains(c.latitude) && (144...147).contains(c.longitude)   // Guam, N. Marianas
        let samoa = (-15 ... -10).contains(c.latitude) && (-172 ... -168).contains(c.longitude)
        return mainlandAlaskaHawaii || caribbean || pacific || samoa
    }

    static func url(for c: Coordinate) -> URL {
        URL(string: "https://api.weather.gov/alerts/active?point=\(c.query)")!
    }

    /// Every tornado and severe thunderstorm warning in the country (for the watch map). Asks
    /// nothing about where the user is.
    static func stormWarnings() async throws -> [WeatherAlert] {
        let url = URL(string: "https://api.weather.gov/alerts/active?event=Tornado%20Warning,Severe%20Thunderstorm%20Warning")!
        return try NWSParser.parse(try await WeatherHTTP.get(url, accept: "application/geo+json"), source: "National Weather Service")
    }

    func activeAlerts(at place: Coordinate) async throws -> [WeatherAlert] {
        let data = try await WeatherHTTP.get(Self.url(for: place), accept: "application/geo+json")
        return try NWSParser.parse(data, source: name)
    }
}

enum NWSParser {
    private struct Response: Decodable {
        struct Feature: Decodable { let properties: Properties; let geometry: Geometry? }
        struct Geometry: Decodable {
            /// The outer ring of a Polygon, or of a MultiPolygon's largest part.
            let ring: [[Double]]
            private enum Keys: String, CodingKey { case type, coordinates }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: Keys.self)
                switch try? c.decode(String.self, forKey: .type) {
                case "Polygon": ring = (try? c.decode([[[Double]]].self, forKey: .coordinates))?.first ?? []
                case "MultiPolygon":
                    ring = (try? c.decode([[[[Double]]]].self, forKey: .coordinates))?.compactMap(\.first).max { $0.count < $1.count } ?? []
                default: ring = []
                }
            }
        }
        /// Every tag is a list of strings; anything odd is ignored rather than losing the alert.
        struct Tags: Decodable {
            let values: [String: [String]]
            init(from decoder: Decoder) throws {
                let c = try decoder.singleValueContainer()
                values = (try? c.decode([String: [String]].self)) ?? [:]
            }
            func first(_ key: String) -> String? { values[key]?.first }
        }
        struct Reference: Decodable { let identifier: String? }
        struct Properties: Decodable {
            let id: String?
            let event: String?
            let severity: String?
            let headline: String?
            let description: String?
            let instruction: String?
            let areaDesc: String?
            let sent: String?
            let expires: String?
            let ends: String?
            let messageType: String?
            let status: String?
            let references: [Reference]?
            let parameters: Tags?
        }
        let features: [Feature]
    }

    private static func details(_ t: Response.Tags?) -> StormDetails {
        guard let t else { return StormDetails() }
        return StormDetails(motion: t.first("eventMotionDescription").flatMap(motion),
                            gust: t.first("maxWindGust").map { $0.lowercased() }
                                .flatMap { $0.contains(where: \.isNumber) && !$0.hasPrefix("0") ? $0 : nil },
                            hailInches: t.first("maxHailSize").flatMap { Double($0.filter { $0.isNumber || $0 == "." }) }.flatMap { $0 > 0 ? $0 : nil },
                            tornado: t.first("tornadoDetection"),
                            damage: t.first("tornadoDamageThreat") ?? t.first("thunderstormDamageThreat"))
    }

    /// "2026-12-23T00:26:00-00:00...storm...249DEG...32KT...34.96,-97.57 34.6,-97.7"
    static func motion(_ s: String) -> StormDetails.Motion? {
        let parts = s.components(separatedBy: "...")
        guard parts.count >= 5, let time = date(parts[0]),
              let from = Double(parts[2].replacingOccurrences(of: "DEG", with: "")),
              let knots = Double(parts[3].replacingOccurrences(of: "KT", with: "")) else { return nil }
        let points = parts[4].split(separator: " ").compactMap { pair -> GeoPoint? in
            let v = pair.split(separator: ",").compactMap { Double($0) }
            return v.count == 2 ? GeoPoint(latitude: v[0], longitude: v[1]) : nil
        }
        guard !points.isEmpty else { return nil }
        return .init(time: time, heading: (from + 180).truncatingRemainder(dividingBy: 360), kilometresPerHour: knots * 1.852, points: points)
    }

    static func date(_ s: String?) -> Date? {
        guard let s else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    /// Real alerts only: test and exercise messages are dropped.
    static func parse(_ data: Data, source: String) throws -> [WeatherAlert] {
        let r = try JSONDecoder().decode(Response.self, from: data)
        return r.features.compactMap { f in
            let p = f.properties
            guard let id = p.id, let event = p.event, (p.status ?? "Actual") == "Actual" else { return nil }
            return WeatherAlert(id: id, event: event, severity: p.severity ?? "Unknown", headline: p.headline,
                                description: (p.description ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                                instruction: p.instruction?.trimmingCharacters(in: .whitespacesAndNewlines),
                                areas: p.areaDesc, sent: date(p.sent), expires: date(p.expires), ends: date(p.ends),
                                messageType: p.messageType ?? "Alert",
                                references: (p.references ?? []).compactMap(\.identifier), source: source,
                                outline: (f.geometry?.ring ?? []).filter { $0.count >= 2 }.map { GeoPoint(latitude: $0[1], longitude: $0[0]) },
                                storm: details(p.parameters))
        }
    }
}

// MARK: Test providers (fictional data)

#if DEBUG
final class MockForecastProvider: WeatherForecastProvider, @unchecked Sendable {
    var result: WeatherReport?
    private(set) var calls = 0
    private let lock = NSLock()

    init(result: WeatherReport? = nil) { self.result = result }

    func report(at place: Coordinate, unit: TemperatureUnit) async throws -> WeatherReport {
        if let r = lock.withLock({ calls += 1; return result }) { return r }
        return WeatherReport(fetched: Date(), temperature: unit == .fahrenheit ? 54 : 12, high: unit == .fahrenheit ? 61 : 16,
                             low: nil, weatherCode: 2, unit: unit, precipitation: [])
    }
}
#endif

#if DEBUG
final class MockSevereWeatherSource: SevereWeatherSource, @unchecked Sendable {
    let name = "Mock Weather Office"
    var alerts: [WeatherAlert] = []
    private(set) var calls = 0
    private let lock = NSLock()
    func covers(_ place: Coordinate) -> Bool { true }
    func activeAlerts(at place: Coordinate) async throws -> [WeatherAlert] {
        lock.withLock { calls += 1; return alerts }
    }
}
#endif
