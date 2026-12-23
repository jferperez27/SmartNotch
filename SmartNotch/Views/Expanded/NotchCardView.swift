import SwiftUI

/// An alert's card in the expanded notch (see `NotchCard`). The × returns to the workspace.
struct NotchCardView: View {
    let card: NotchCard
    let env: WidgetEnvironment
    @ObservedObject var model: ExpandedModel
    var close: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            if card != .introAdd { closeButton }
        }
    }

    private var closeButton: some View {
        Button(action: close) {
            Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white.opacity(overRadar ? 0.9 : 0.5))
                .frame(width: 20, height: 20)
                .background(Circle().fill(overRadar ? .black.opacity(0.78) : .white.opacity(0.08)))
        }
        .buttonStyle(PressScaleStyle())
        .help("Back")
    }

    private var overRadar: Bool { if case .weather = card { return model.weatherView == .radar } else { return false } }

    @ViewBuilder private var content: some View {
        switch card {
        case .meeting(let event): MeetingCard(event: event)
        case .weather(let alerts):
            if let weather = env.weather { StormCard(shown: alerts, weather: weather, radar: weather.radar, model: model) }
            else { WeatherAlertsCard(alerts: alerts) }
        case .arrival(let brief): ArrivalCard(brief: brief)
        case .introAdd: if let intro = env.intro { IntroAddCard(intro: intro) }
        }
    }
}

/// The meeting about to start: title, time, where, and a big Join button when there's a link.
struct MeetingCard: View {
    let event: CalendarEvent

    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            VStack(alignment: .leading, spacing: 5) {
                Text(event.title).font(.notch(17, .bold)).lineLimit(2)
                HStack(spacing: 6) {
                    Text(MeetingCard.timeRange(event)).font(.notchDigits(11.5, .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text(CalendarLogic.countdownText(until: event.start, now: ctx.date))
                            .font(.notchDigits(11.5, .semibold)).foregroundStyle(StatTone.warn)
                    }
                }
                if let place = MeetingCard.place(event) {
                    Label(place, systemImage: "mappin.and.ellipse").font(.notch(11)).lineLimit(1)
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
            Spacer(minLength: 8)
            if let url = event.joinURL {
                Button { NSWorkspace.shared.open(url) } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "video.fill").font(.system(size: 18, weight: .semibold))
                        Text("Join").font(.notch(12, .bold))
                    }
                    .foregroundStyle(.black)
                    .frame(width: 76, height: 64)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(StatTone.good))
                }
                .buttonStyle(PressScaleStyle())
                .help(url.host ?? url.absoluteString)
                .padding(.trailing, 26)
            }
        }
        .padding(.leading, 6)
    }

    static func timeRange(_ e: CalendarEvent) -> String {
        let f = Date.FormatStyle.dateTime.hour().minute()
        return "\(e.start.formatted(f)) – \(e.end.formatted(f))"
    }

    /// The location, unless it's just the meeting link again.
    static func place(_ e: CalendarEvent) -> String? {
        guard let loc = e.location?.trimmingCharacters(in: .whitespacesAndNewlines), !loc.isEmpty,
              !loc.lowercased().hasPrefix("http") else { return nil }
        return loc
    }
}

/// Full text of the weather alerts in effect, worst first, each with when it ends and who issued it.
struct WeatherAlertsCard: View {
    let alerts: [WeatherAlert]

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(alerts) { a in
                    let level = WeatherAlertLevel.classify(event: a.event, severity: a.severity)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Image(systemName: WeatherAlertStyle.symbol(a.event)).font(.system(size: 12, weight: .semibold))
                            Text(a.event).font(.notch(14, .bold))
                        }
                        .foregroundStyle(level.tint)
                        Text([a.until.map { "Until \(WeatherAlertStyle.time($0))" }, a.source].compactMap { $0 }.joined(separator: " · "))
                            .font(.notch(10.5, .semibold)).foregroundStyle(.white.opacity(0.6))
                        if let areas = a.areas { Text(areas).font(.notch(10)).foregroundStyle(.white.opacity(0.45)).lineLimit(2) }
                        Text(a.description).font(.notch(11)).foregroundStyle(.white.opacity(0.85))
                            .fixedSize(horizontal: false, vertical: true)
                        if let i = a.instruction, !i.isEmpty {
                            Text(i).font(.notch(11, .semibold)).foregroundStyle(.white)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                Text("Not an official warning system. Follow local authorities and emergency alerts.")
                    .font(.notch(9.5)).foregroundStyle(.white.opacity(0.4))
            }
            .padding(.trailing, 30)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// In the expanded band: the weather alerts in effect, as a small pill that opens their card.
struct WeatherAlertPill: View {
    @ObservedObject var weather: WeatherService
    let open: ([WeatherAlert]) -> Void

    var body: some View {
        if let first = weather.activeAlerts.first {
            let level = WeatherAlertLevel.classify(event: first.event, severity: first.severity)
            Button { open(weather.activeAlerts) } label: {
                let more = weather.activeAlerts.count > 1 ? " +\(weather.activeAlerts.count - 1)" : ""
                // The full event name when it fits beside the clock, else its last word ("Warning").
                ViewThatFits(in: .horizontal) {
                    label(first.event + more)
                    label((first.event.split(separator: " ").last.map(String.init) ?? first.event) + more)
                    Image(systemName: WeatherAlertStyle.symbol(first.event)).font(.system(size: 9, weight: .bold))
                }
                .foregroundStyle(level.tint)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(Capsule().fill(.white.opacity(0.08)))
            }
            .buttonStyle(PressScaleStyle())
            .help("\(first.event): show the full alert")
        }
    }

    private func label(_ text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: WeatherAlertStyle.symbol(weather.activeAlerts.first?.event ?? "")).font(.system(size: 9, weight: .bold))
            Text(text).font(.notch(9.5, .semibold)).lineLimit(1).fixedSize()
        }
    }
}
