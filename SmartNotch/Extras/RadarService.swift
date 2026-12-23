import AppKit
import Combine
import MapKit

/// Radar pictures for the weather card. Nothing loads until a weather card is on screen, and
/// everything stops and is let go when it leaves.
///
/// Radar comes from NOAA (free, no key), the map underneath from Apple Maps. Both see the area
/// being drawn, which is around the user's rounded location.
@MainActor
final class RadarService: ObservableObject {
    struct Request: Equatable {
        var viewport: RadarViewport
        /// The radar to use; nil = the national mosaic.
        var station: String?
        /// How many scans to load, newest last.
        var frames: Int
        /// Also fetch the country's storm warnings (the watch map).
        var warnings: Bool
    }

    @Published private(set) var frames: [RadarFrame] = []
    @Published private(set) var basemap: NSImage?
    @Published private(set) var warnings: [WeatherAlert] = []
    /// The last attempt found no radar at all.
    @Published private(set) var failed = false

    static let refresh: TimeInterval = 60
    /// Older than this, a radar is considered down and the mosaic is used.
    static let stale: TimeInterval = 15 * 60

    private var viewport: RadarViewport?
    private var layer: RadarLayer?
    private var viewers = 0

    /// Loads, then keeps up to date until the calling task is cancelled (the card left the screen).
    func run(_ request: Request) async {
        viewers += 1
        defer {
            viewers -= 1
            letGoSoon()
        }
        if viewport != request.viewport {
            viewport = request.viewport
            frames = []; basemap = nil
        }
        async let map: Void = loadMap(request.viewport)
        while !Task.isCancelled {
            await loadFrames(request)
            if request.warnings, let w = try? await NWSAlertSource.stormWarnings(), !Task.isCancelled { warnings = w.filter { !$0.isCancel } }
            try? await Task.sleep(nanoseconds: UInt64(Self.refresh * 1e9))
        }
        _ = await map
    }

    /// Switching between the small and large radar restarts the task: only let the pictures go once
    /// nobody has asked for them for a moment.
    private func letGoSoon() {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self, self.viewers == 0 else { return }
            self.frames = []; self.basemap = nil; self.warnings = []
            self.viewport = nil; self.layer = nil; self.failed = false
        }
    }

    private func loadMap(_ v: RadarViewport) async {
        guard basemap == nil else { return }
        let o = MKMapSnapshotter.Options()
        o.mapRect = v.rect
        o.size = RadarViewport.size
        o.appearance = NSAppearance(named: .darkAqua)
        let c = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        c.pointOfInterestFilter = .excludingAll
        o.preferredConfiguration = c
        let snapshot = try? await MKMapSnapshotter(options: o).start()
        if viewport == v, let image = snapshot?.image { basemap = image }
    }

    private func loadFrames(_ r: Request) async {
        for candidate in [r.station.map(RadarLayer.station), .mosaic].compactMap({ $0 }) {
            guard let data = try? await WeatherHTTP.get(candidate.capabilitiesURL, accept: "*/*") else { continue }
            let times = candidate.times(inCapabilities: String(decoding: data, as: UTF8.self))
            guard let newest = times.last.flatMap(RadarLayer.date), Date().timeIntervalSince(newest) < Self.stale else { continue }
            if layer != candidate { layer = candidate; frames = [] }
            let wanted = times.suffix(r.frames).compactMap { t in RadarLayer.date(t).map { (t, $0) } }
            let missing = wanted.filter { w in !frames.contains { $0.time == w.1 } }
            let v = r.viewport
            // The newest first, so there's something to see at once; the rest together.
            var loaded: [RadarFrame] = []
            if let last = missing.last, let f = await Self.fetch(candidate, v, last) {
                loaded = [f]
                merge(loaded, wanted.map(\.1), v)
            }
            guard !Task.isCancelled else { return }
            await withTaskGroup(of: RadarFrame?.self) { group in
                for w in missing.dropLast() { group.addTask { await Self.fetch(candidate, v, w) } }
                for await f in group { if let f { loaded.append(f) } }
            }
            guard !Task.isCancelled else { return }
            merge(loaded, wanted.map(\.1), v)
            if !frames.isEmpty { failed = false; return }
        }
        if !Task.isCancelled, frames.isEmpty { failed = true }
    }

    private func merge(_ new: [RadarFrame], _ wanted: [Date], _ v: RadarViewport) {
        guard viewport == v, !new.isEmpty else { return }
        let fresh = new.filter { n in !frames.contains { $0.time == n.time } }
        // Keep what another display (or the smaller view) asked for only while it's recent.
        let oldest = wanted.first ?? .distantPast
        frames = (frames + fresh).filter { $0.time >= oldest }.sorted { $0.time < $1.time }
    }

    private nonisolated static func fetch(_ l: RadarLayer, _ v: RadarViewport, _ t: (String, Date)) async -> RadarFrame? {
        guard let data = try? await WeatherHTTP.get(l.imageURL(v, time: t.0), accept: "image/png"), let image = NSImage(data: data) else { return nil }
        return RadarFrame(time: t.1, image: image)
    }
}
