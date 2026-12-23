import SwiftUI

/// The weather alert card: what to do and where the storm is, the large radar, or the official
/// text. Follows the service, so an updated warning updates the card.
struct StormCard: View {
    let shown: [WeatherAlert]
    @ObservedObject var weather: WeatherService
    @ObservedObject var radar: RadarService
    @ObservedObject var model: ExpandedModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { ctx in
            let alerts = StormStory.current(shown, active: weather.activeAlerts, now: ctx.date)
            if let main = alerts.first {
                let story = StormStory(main, you: weather.coordinate, now: ctx.date, metric: weather.settings.unit == .celsius)
                Group {
                    switch model.weatherView {
                    case .text: WeatherAlertsCard(alerts: alerts)
                    case .radar:
                        if let v = viewport(main, story) { StormRadar(alert: main, story: story, viewport: v, you: weather.coordinate, others: others(alerts), radar: radar, now: ctx.date) }
                        else { WeatherAlertsCard(alerts: alerts) }
                    case .summary: summary(main, story, count: alerts.count, others: others(alerts), now: ctx.date)
                    }
                }
                .task(id: request(main, story)) { if let r = request(main, story) { await radar.run(r) } }
            }
        }
    }

    // MARK: Radar

    private func others(_ alerts: [WeatherAlert]) -> [WeatherAlert] {
        let listed = Array(alerts.dropFirst()).filter { !$0.outline.isEmpty }
        return listed + radar.warnings.filter { w in !listed.contains { $0.id == w.id } }
    }

    /// Watches look at the region around you; warnings at the warned area and you.
    private func viewport(_ a: WeatherAlert, _ s: StormStory) -> RadarViewport? {
        guard !a.isCancel else { return nil }
        guard let you = weather.coordinate else { return RadarViewport.fitting(a.outline, minKilometres: 60) }
        if s.isWatch { return RadarViewport.fitting([GeoPoint(you)], minKilometres: 340) }
        return a.outline.isEmpty ? nil : RadarViewport.fitting(a.outline + [GeoPoint(you)], minKilometres: 60)
    }

    private func request(_ a: WeatherAlert, _ s: StormStory) -> RadarService.Request? {
        guard model.weatherView != .text, let v = viewport(a, s) else { return nil }
        let station = s.isWatch ? nil : weather.coordinate.flatMap { RadarStations.nearest(to: $0)?.id }
        return .init(viewport: v, station: station, frames: model.weatherView == .radar ? 8 : 1, warnings: s.isWatch)
    }

    // MARK: Summary

    private func summary(_ a: WeatherAlert, _ s: StormStory, count: Int, others: [WeatherAlert], now: Date) -> some View {
        let tint: Color = s.isWatch || a.isCancel ? .white : WeatherAlertLevel.classify(event: a.event, severity: a.severity).tint
        let v = viewport(a, s)
        return HStack(alignment: .top, spacing: 16) {
            if let v {
                GeometryReader { geo in
                    let crop = Self.crop(v, a, s, you: weather.coordinate, in: geo.size, at: now)
                    StormMap(viewport: v, alert: a, kind: s.kind, others: others, you: weather.coordinate, basemap: radar.basemap,
                             frame: radar.frames.last?.image, markerTime: radar.frames.last?.time ?? now)
                        .scaleEffect(crop.scale, anchor: .topLeading)
                        .offset(crop.offset)
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                        .clipped()
                }
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.8), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
                .frame(width: 280)
                .padding(.leading, -ExpandedContainer.sideInset).padding(.top, -4).padding(.bottom, -ExpandedContainer.bottomInset)
                .contentShape(Rectangle())
                .onTapGesture { show(.radar) }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(s.label).font(.notch(11, .bold)).foregroundStyle(tint.opacity(s.isWatch ? 0.7 : 1)).lineLimit(1)
                Text(s.headline).font(.notch(23, .bold)).foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.7)
                Text(s.advice).font(.notch(12, .semibold)).foregroundStyle(.white.opacity(0.92)).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                if let w = s.whereabouts {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(w).foregroundStyle(.white.opacity(0.75))
                        if let b = s.basis { Text(b).foregroundStyle(.white.opacity(0.5)) }
                    }
                    .font(.notch(10, .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    if v != nil { pill("Open radar", strong: true) { show(.radar) } }
                    pill(count > 1 ? "All \(count) alerts" : "Full alert", strong: v == nil) { show(.text) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let until = a.until, !a.isCancel {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(StormStory.remaining(until: until, now: now)).font(.notchDigits(s.isWatch ? 17 : 22, .bold)).foregroundStyle(.white)
                    Text("until \(WeatherAlertStyle.time(until, now: now))").font(.notch(10, .semibold)).foregroundStyle(.white.opacity(0.6))
                }
                .fixedSize()
                .padding(.trailing, 28)
            }
        }
        .padding(.top, 2)
    }

    /// Shows you and the storm (or just you), at full scale when they fit.
    static func crop(_ v: RadarViewport, _ a: WeatherAlert, _ s: StormStory, you: Coordinate?, in size: CGSize, at now: Date) -> (scale: CGFloat, offset: CGSize) {
        let full = RadarViewport.size
        var points: [CGPoint] = you.map { [v.point(GeoPoint($0))] } ?? []
        if s.isWarning, let m = a.storm.motion, let p = StormStory.position(m, near: you, at: now) { points.append(v.point(p)) }
        if points.isEmpty { points = [CGPoint(x: full.width / 2, y: full.height / 2)] }
        let xs = points.map(\.x), ys = points.map(\.y)
        let least = max(size.width / full.width, size.height / full.height)
        let fit = min((size.width - 110) / max(1, xs.max()! - xs.min()!), (size.height - 60) / max(1, ys.max()! - ys.min()!))
        let scale = min(1, max(least, s.isWatch ? 0.6 : fit))
        func place(_ mid: CGFloat, _ visible: CGFloat, _ whole: CGFloat) -> CGFloat { min(0, max(visible - whole * scale, visible / 2 - mid * scale)) }
        return (scale, CGSize(width: place((xs.max()! + xs.min()!) / 2 + 10, size.width, full.width),
                              height: place((ys.max()! + ys.min()!) / 2, size.height, full.height)))
    }

    private func pill(_ title: String, strong: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.notch(11, .bold)).foregroundStyle(strong ? .black : .white)
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(Capsule().fill(strong ? Color.white : .white.opacity(0.14)))
        }
        .buttonStyle(PressScaleStyle())
    }

    private func show(_ v: ExpandedModel.WeatherView) { withAnimation(.easeOut(duration: 0.2)) { model.weatherView = v } }
}

/// The radar filling the notch, with the instruction kept on top and the last scans to play back.
struct StormRadar: View {
    let alert: WeatherAlert
    let story: StormStory
    let viewport: RadarViewport
    let you: Coordinate?
    let others: [WeatherAlert]
    @ObservedObject var radar: RadarService
    let now: Date

    /// Which scan is shown; nil follows the newest.
    @State private var picked: Date?
    @State private var playing: Task<Void, Never>?

    private var index: Int { picked.flatMap { t in radar.frames.firstIndex { $0.time == t } } ?? max(0, radar.frames.count - 1) }
    private var isNewest: Bool { index >= radar.frames.count - 1 }

    var body: some View {
        let frame = radar.frames.indices.contains(index) ? radar.frames[index] : nil
        ZStack(alignment: .top) {
            HStack(alignment: .top) {
                instruction
                Spacer()
                if let until = alert.until {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(StormStory.remaining(until: until, now: now)).font(.notchDigits(19, .bold))
                        Text("until \(WeatherAlertStyle.time(until, now: now))").font(.notch(10, .semibold)).foregroundStyle(.white.opacity(0.7))
                    }
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(.black.opacity(0.78)))
                    .padding(.trailing, 26)
                }
            }
            .padding(.leading, -4)
            scrubber(frame).frame(maxHeight: .infinity, alignment: .bottom).padding(.horizontal, -4)
        }
        // Behind, not beside: the map is wider than the page's margins and must not widen them.
        .background {
            StormMap(viewport: viewport, alert: alert, kind: story.kind, others: others, you: you, basemap: radar.basemap,
                     frame: frame?.image, markerTime: isNewest ? frame?.time ?? now : nil)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .padding(.horizontal, -ExpandedContainer.sideInset).padding(.top, -4).padding(.bottom, -ExpandedContainer.bottomInset)
        }
        .onDisappear { stop() }
    }

    private var instruction: some View {
        let onAmber = story.kind == .stormWarning
        return VStack(alignment: .leading, spacing: 3) {
            Text(story.label).font(.notch(10, .bold)).opacity(0.8)
            Text(story.headline).font(.notch(story.isWatch ? 17 : 21, .heavy))
            Text(story.advice).font(.notch(11, .semibold)).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(onAmber ? .black : .white)
        .frame(width: 236, alignment: .leading)
        .padding(.horizontal, 13).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 15, style: .continuous)
            .fill(story.kind == .tornadoWarning ? Color(red: 0.81, green: 0.15, blue: 0.13) : onAmber ? StatTone.warn : .black.opacity(0.78)))
    }

    private func scrubber(_ frame: RadarFrame?) -> some View {
        HStack(spacing: 11) {
            Button { playing == nil ? play() : stop() } label: {
                Image(systemName: playing == nil ? "play.fill" : "pause.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(.black)
                    .frame(width: 26, height: 26).background(Circle().fill(.white))
            }
            .buttonStyle(PressScaleStyle())
            .disabled(radar.frames.count < 2)
            .help("Play the recent scans")
            GeometryReader { g in
                let n = max(1, radar.frames.count - 1)
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.22)).frame(height: 4)
                    Capsule().fill(.white).frame(width: g.size.width * CGFloat(index) / CGFloat(n), height: 4)
                    Circle().fill(.white).frame(width: 12, height: 12).offset(x: (g.size.width - 12) * CGFloat(radar.frames.count < 2 ? n : index) / CGFloat(n))
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                    guard radar.frames.count > 1 else { return }
                    stop()
                    let i = min(n, max(0, Int((d.location.x / g.size.width * CGFloat(n)).rounded())))
                    picked = i == n ? nil : radar.frames[i].time
                })
            }
            .frame(height: 24)
            VStack(alignment: .trailing, spacing: 0) {
                Text(status(frame)).font(.notchDigits(11, .bold)).foregroundStyle(isOld(frame) ? StatTone.warn : .white)
                Text("NOAA radar, Apple Maps").font(.notch(8.5, .medium)).foregroundStyle(.white.opacity(0.55))
            }
            .frame(width: 150, alignment: .trailing)
        }
        .padding(.horizontal, 11).frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.black.opacity(0.82)))
    }

    private func isOld(_ f: RadarFrame?) -> Bool { f.map { isNewest && now.timeIntervalSince($0.time) > 10 * 60 } ?? radar.failed }

    private func status(_ f: RadarFrame?) -> String {
        guard let f else { return radar.failed ? "Radar isn’t loading" : "Loading radar…" }
        let t = WeatherAlertStyle.time(f.time, now: now)
        guard isNewest else { return t }
        let m = max(0, Int(now.timeIntervalSince(f.time) / 60))
        return m < 1 ? "\(t), just now" : "\(t), \(m) min ago"
    }

    private func play() {
        let times = radar.frames.map(\.time)
        playing = Task { @MainActor in
            for t in times {
                picked = t
                try? await Task.sleep(nanoseconds: 450_000_000)
                if Task.isCancelled { return }
            }
            picked = nil
            playing = nil
        }
    }

    private func stop() { playing?.cancel(); playing = nil }
}
