import AppKit
import MapKit

/// The patch of map the radar shows, and where things fall on it. Web Mercator throughout: Apple's
/// map snapshot, NOAA's radar image and the drawn outlines all share it, so they line up.
struct RadarViewport: Equatable {
    static let size = CGSize(width: 740, height: 400)
    let rect: MKMapRect

    static func == (a: Self, b: Self) -> Bool { MKMapRectEqualToRect(a.rect, b.rect) }

    /// The smallest view holding every point with air around it, at least `minKilometres` wide.
    static func fitting(_ points: [GeoPoint], minKilometres: Double) -> RadarViewport? {
        guard let first = points.first else { return nil }
        var r = MKMapRect(origin: map(first), size: MKMapSize(width: 0, height: 0))
        for p in points.dropFirst() { r = r.union(MKMapRect(origin: map(p), size: MKMapSize(width: 0, height: 0))) }
        let midLat = MKMapPoint(x: r.midX, y: r.midY).coordinate.latitude
        let least = minKilometres * 1000 * MKMapPointsPerMeterAtLatitude(midLat)
        let aspect = Double(size.width / size.height)
        // The top and bottom edges are under the instructions and the time slider.
        let width = max(least, r.width * 1.5, r.height * 1.9 * aspect)
        return RadarViewport(rect: MKMapRect(x: r.midX - width / 2, y: r.midY - width / aspect / 2, width: width, height: width / aspect))
    }

    private static func map(_ p: GeoPoint) -> MKMapPoint {
        MKMapPoint(CLLocationCoordinate2D(latitude: p.latitude, longitude: p.longitude))
    }

    func point(_ p: GeoPoint) -> CGPoint {
        let m = Self.map(p)
        return CGPoint(x: (m.x - rect.minX) / rect.width * Self.size.width, y: (m.y - rect.minY) / rect.height * Self.size.height)
    }

    /// Edges in EPSG:3857 metres: "west,south,east,north".
    var bbox: String {
        let world = MKMapSize.world.width, span = 2 * Double.pi * 6_378_137
        func x(_ v: Double) -> Double { (v / world - 0.5) * span }
        func y(_ v: Double) -> Double { (0.5 - v / world) * span }
        return [x(rect.minX), y(rect.maxY), x(rect.maxX), y(rect.minY)].map { String(format: "%.0f", $0) }.joined(separator: ",")
    }
}

/// Which radar picture: one nearby radar (sharpest) or NOAA's national mosaic.
struct RadarLayer: Equatable {
    var workspace: String
    var name: String
    static let mosaic = RadarLayer(workspace: "conus", name: "conus_bref_qcd")
    static func station(_ id: String) -> RadarLayer { RadarLayer(workspace: id, name: "\(id)_sr_bref") }

    private var base: String { "https://opengeo.ncep.noaa.gov/geoserver/\(workspace)/ows?service=WMS&version=1.3.0" }
    var capabilitiesURL: URL { URL(string: base + "&request=GetCapabilities")! }

    func imageURL(_ viewport: RadarViewport, time: String) -> URL {
        URL(string: base + "&request=GetMap&layers=\(name)&styles=&crs=EPSG:3857&bbox=\(viewport.bbox)"
            + "&width=1110&height=600&format=image/png&transparent=true&time=\(time)")!
    }

    /// The scan times this layer offers, oldest first, as the server spells them.
    func times(inCapabilities xml: String) -> [String] {
        guard let layer = xml.range(of: "<Name>\(name)</Name>"),
              let dim = xml.range(of: "<Dimension name=\"time\"", range: layer.upperBound..<xml.endIndex),
              let open = xml.range(of: ">", range: dim.upperBound..<xml.endIndex),
              let end = xml.range(of: "</Dimension>", range: open.upperBound..<xml.endIndex) else { return [] }
        return xml[open.upperBound..<end.lowerBound].split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    static func date(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = s.contains(".") ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
        return f.date(from: s)
    }
}

struct RadarFrame: Identifiable {
    let time: Date
    let image: NSImage
    var id: Date { time }
}
