import Foundation
import CoreLocation

/// Where the weather is for: the Mac's location (asks once) or a place typed in Settings.
enum WeatherLocationMode: String, Codable, CaseIterable, Identifiable {
    case automatic, place
    var id: String { rawValue }
    var title: String { self == .automatic ? "Use this Mac's location" : "A city or ZIP code" }
}

/// A typed place, geocoded once and remembered (rounded) so it isn't looked up on every launch.
struct SavedPlace: Codable, Equatable {
    var query: String
    var name: String
    var coordinate: Coordinate
}

enum LocationAccess: Equatable { case notDetermined, denied, granted }

@MainActor
protocol LocationProviding: AnyObject {
    var access: LocationAccess { get }
    /// The Mac's rounded location. Asks for permission the first time (the only prompt); returns
    /// nil if refused or unavailable.
    func currentLocation() async -> Coordinate?
    /// Looks up a city or ZIP code.
    func geocode(_ text: String) async -> SavedPlace?
}

/// CoreLocation, used only while weather is on and set to this Mac's location. One fix is kept
/// for an hour; there's no continuous tracking.
@MainActor
final class CoreLocationProvider: NSObject, LocationProviding, CLLocationManagerDelegate {
    private var manager: CLLocationManager?
    private var authWaiters: [CheckedContinuation<Void, Never>] = []
    private var fixWaiters: [CheckedContinuation<Coordinate?, Never>] = []
    private var lastFix: (Coordinate, Date)?
    static let maxFixAge: TimeInterval = 3600

    var access: LocationAccess {
        switch (manager?.authorizationStatus ?? CLLocationManager().authorizationStatus) {
        case .notDetermined: return .notDetermined
        case .denied, .restricted: return .denied
        default: return .granted
        }
    }

    private func ensureManager() -> CLLocationManager {
        if let manager { return manager }
        let m = CLLocationManager()
        m.desiredAccuracy = kCLLocationAccuracyKilometer
        m.delegate = self
        manager = m
        return m
    }

    func currentLocation() async -> Coordinate? {
        if let (c, at) = lastFix, Date().timeIntervalSince(at) < Self.maxFixAge { return c }
        let m = ensureManager()
        if m.authorizationStatus == .notDetermined {
            await withCheckedContinuation { cont in
                authWaiters.append(cont)
                if authWaiters.count == 1 { m.requestWhenInUseAuthorization() }
            }
        }
        guard access == .granted else { return nil }
        let fix: Coordinate? = await withCheckedContinuation { cont in
            fixWaiters.append(cont)
            if fixWaiters.count == 1 { m.requestLocation() }
        }
        if let fix { lastFix = (fix, Date()) }
        return fix ?? lastFix?.0
    }

    func geocode(_ text: String) async -> SavedPlace? {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, let marks = try? await CLGeocoder().geocodeAddressString(q),
              let mark = marks.first, let loc = mark.location else { return nil }
        let name = [mark.locality ?? mark.name, mark.administrativeArea].compactMap { $0 }.joined(separator: ", ")
        return SavedPlace(query: q, name: name.isEmpty ? q : name,
                          coordinate: Coordinate(latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude))
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            guard manager.authorizationStatus != .notDetermined else { return }
            let waiters = authWaiters; authWaiters = []
            waiters.forEach { $0.resume() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let c = locations.last.map { Coordinate(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude) }
        MainActor.assumeIsolated { finishFix(c) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated { finishFix(nil) }
    }

    private func finishFix(_ c: Coordinate?) {
        let waiters = fixWaiters; fixWaiters = []
        waiters.forEach { $0.resume(returning: c) }
    }
}

#if DEBUG
@MainActor
final class MockLocationProvider: LocationProviding {
    var access: LocationAccess = .granted
    var location: Coordinate? = Coordinate(latitude: 39.1, longitude: -94.58)
    private(set) var requests = 0
    func currentLocation() async -> Coordinate? { requests += 1; return access == .granted ? location : nil }
    func geocode(_ text: String) async -> SavedPlace? {
        text.isEmpty ? nil : SavedPlace(query: text, name: "Riverton", coordinate: Coordinate(latitude: 40.123, longitude: -95.456))
    }
}
#endif
