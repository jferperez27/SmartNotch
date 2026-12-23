import SwiftUI

/// Wings for a transient live activity. Left = icon, right = detail.
struct ActivityWings: View {
    let activity: TransientActivity
    let layout: NotchLayout

    var body: some View {
        if case .hello(let hello) = activity {
            HelloWings(hello: hello, layout: layout)
        } else {
            HStack(spacing: 0) {
                left.frame(width: layout.leftWing)
                Spacer(minLength: layout.notch.width)
                right.frame(width: layout.rightWing)
            }
        }
    }

    @ViewBuilder private var left: some View {
        switch activity {
        case .charging(let pct): BatteryFillIcon(percent: pct)
        case .bluetooth: Image(systemName: "airpodspro").font(.system(size: 16, weight: .medium)).foregroundStyle(.white)
        case .focus(let on, _):
            Image(systemName: on ? "moon.fill" : "moon").font(.system(size: 14, weight: .semibold))
                .foregroundStyle(on ? Color(red: 0.62, green: 0.55, blue: 1.0) : .white.opacity(0.6))
        case .timerDone: Image(systemName: "bell.fill").font(.system(size: 14)).foregroundStyle(StatTone.warn)
        case .volume(let pct): Image(systemName: Self.volumeSymbol(pct)).font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
        case .brightness(let pct): Image(systemName: pct >= 50 ? "sun.max.fill" : "sun.min.fill").font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
        case .agent(_, _, let state, let provider):
            let tint: Color = state == .waiting ? StatTone.warn : state == .failed ? StatTone.bad : StatTone.good
            AgentMark(provider: provider, size: 21)
                .overlay(alignment: .bottomTrailing) {
                    ZStack {
                        Circle().fill(tint)
                        Image(systemName: state == .waiting ? "hand.raised.fill" : state == .failed ? "exclamationmark" : "checkmark")
                            .font(.system(size: 6.5, weight: .heavy)).foregroundStyle(.black)
                    }
                    .frame(width: 12, height: 12)
                    .background(Circle().stroke(.black, lineWidth: 1.5))
                    .offset(x: 4, y: 1)
                }
        case .message(let from, _, let avatar, let isGroup):
            ChatAvatar(thread: ChatThread(id: "", title: from, groupName: nil, isGroup: isGroup, handles: [], service: .iMessage,
                                          messages: [], unread: 0, avatar: avatar), size: 22, badge: false)
        case .mail:
            ZStack {
                Circle().fill(MailColors.gmail).frame(width: 22, height: 22)
                Image(systemName: "envelope.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
            }
        case .lowBattery(let pct, let urgency, _):
            LowBatteryIcon(percent: pct, tint: urgency.tint, pulsing: urgency == .critical)
        case .thermal:
            Image(systemName: "thermometer.high").font(.system(size: 15, weight: .semibold)).foregroundStyle(activity.urgency.tint)
        case .network(let change):
            let (symbol, tint): (String, Color) = {
                switch change {
                case .wifiConnected: return ("wifi", .white)
                case .wifiDisconnected: return ("wifi.slash", StatTone.warn)
                case .vpnConnected: return ("lock.shield.fill", StatTone.good)
                case .vpnDisconnected: return ("lock.open.fill", .white.opacity(0.75))
                }
            }()
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(tint)
        case .weatherAlert(let event, _, let change, _):
            Image(systemName: change == .cancelled ? "checkmark.shield.fill" : WeatherAlertStyle.symbol(event))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(change == .cancelled ? StatTone.good : activity.urgency.tint)
        case .rainSoon:
            Image(systemName: "cloud.rain.fill").font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color(red: 0.45, green: 0.72, blue: 1.0))
        case .hello: EmptyView()   // drawn by HelloWings
        case .memoryPressure:
            Image(systemName: "memorychip.fill").font(.system(size: 15, weight: .semibold)).foregroundStyle(activity.urgency.tint)
        }
    }

    static func volumeSymbol(_ pct: Int) -> String {
        switch pct {
        case ...0: return "speaker.slash.fill"
        case 1...33: return "speaker.wave.1.fill"
        case 34...66: return "speaker.wave.2.fill"
        default: return "speaker.wave.3.fill"
        }
    }

    @ViewBuilder private var right: some View {
        switch activity {
        case .charging(let pct):
            VStack(alignment: .leading, spacing: 0) {
                Text("\(pct)%").font(.notchDigits(13, .bold)).foregroundStyle(StatTone.good)
                Text("Charging").font(.notch(8.5, .medium)).foregroundStyle(.white.opacity(0.55))
            }
        case .bluetooth(let name, let battery):
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(.notch(11, .semibold)).lineLimit(1)
                HStack(spacing: 3) {
                    Text(battery.map { "\($0)%" } ?? "Connected").font(.notchDigits(9.5))
                        .foregroundStyle((battery ?? 100) <= 20 ? StatTone.bad : .white.opacity(0.6))
                }
            }
            .frame(maxWidth: layout.rightWing - 16, alignment: .leading)
        case .focus(let on, let name):
            VStack(alignment: .leading, spacing: 0) {
                Text(name ?? "Focus").font(.notch(11, .semibold))
                Text(on ? "On" : "Off").font(.notch(9, .medium)).foregroundStyle(.white.opacity(0.55))
            }
        case .timerDone(let title):
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.notch(11, .semibold))
                Text("Done").font(.notch(9, .medium)).foregroundStyle(.white.opacity(0.55))
            }
        case .volume(let pct), .brightness(let pct):
            HStack(spacing: 6) {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.18))
                        Capsule().fill(.white).frame(width: max(2, g.size.width * CGFloat(pct) / 100))
                    }
                }
                .frame(height: 4)
                Text("\(pct)%").font(.notchDigits(10, .semibold)).foregroundStyle(.white.opacity(0.7)).frame(width: 30, alignment: .trailing)
            }
            .frame(maxWidth: layout.rightWing - 14)
        case .agent(let name, let title, let state, let provider):
            VStack(alignment: .leading, spacing: 0) {
                Text(title ?? name).font(.notch(11, .semibold)).lineLimit(1)
                HStack(spacing: 3) {
                    if provider != .other {
                        Text(provider.displayName).foregroundStyle(provider.accent)
                        Text("·").foregroundStyle(.white.opacity(0.35))
                    }
                    Text(state == .waiting ? "\(name) needs you" : state == .failed ? "\(name) failed" : "\(name) finished")
                        .foregroundStyle(state == .waiting ? StatTone.warn : state == .failed ? StatTone.bad : .white.opacity(0.55))
                }
                .font(.notch(9, .medium)).lineLimit(1)
            }
            .frame(maxWidth: layout.rightWing - 14, alignment: .leading)
        case .message(let from, let text, _, _):
            VStack(alignment: .leading, spacing: 0) {
                Text(from).font(.notch(11, .semibold)).lineLimit(1)
                Text(text ?? "New message").font(.notch(9, .medium)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            }
            .frame(maxWidth: layout.rightWing - 14, alignment: .leading)
        case .mail(let from, let subject):
            VStack(alignment: .leading, spacing: 0) {
                Text(from).font(.notch(11, .semibold)).lineLimit(1)
                Text(subject ?? "New email").font(.notch(9, .medium)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            }
            .frame(maxWidth: layout.rightWing - 14, alignment: .leading)
        case .lowBattery(let pct, let urgency, let minutes):
            VStack(alignment: .leading, spacing: 0) {
                Text("\(pct)%").font(.notchDigits(13, .bold)).foregroundStyle(urgency.tint)
                Text(minutes.map { "Low · \(DurationText.hoursMinutes($0)) left" } ?? "Low battery")
                    .font(.notch(8.5, .medium)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            }
            .frame(maxWidth: layout.rightWing - 14, alignment: .leading)
        case .thermal(let critical):
            AlertLines(title: "Mac is throttling", detail: critical ? "Very hot · slowed down a lot" : "Running hot",
                       tint: activity.urgency.tint, width: layout.rightWing - 14)
        case .network(let change):
            switch change {
            case .wifiConnected(let name):
                AlertLines(title: name ?? "Wi-Fi connected", detail: name == nil ? nil : "Wi-Fi connected", tint: .white, width: layout.rightWing - 14)
            case .wifiDisconnected:
                AlertLines(title: "Wi-Fi disconnected", detail: nil, tint: StatTone.warn, width: layout.rightWing - 14)
            case .vpnConnected:
                AlertLines(title: "VPN connected", detail: nil, tint: .white, width: layout.rightWing - 14)
            case .vpnDisconnected:
                AlertLines(title: "VPN disconnected", detail: nil, tint: .white, width: layout.rightWing - 14)
            }
        case .weatherAlert(let event, _, let change, let until):
            AlertLines(title: event, detail: WeatherAlertStyle.detail(event: event, change: change, until: until),
                       tint: activity.urgency.tint, width: layout.rightWing - 14)
        case .rainSoon(let minutes):
            AlertLines(title: "Rain starting in ~\(minutes) min", detail: nil, tint: .white, width: layout.rightWing - 14)
        case .hello: EmptyView()
        case .memoryPressure(let critical, let app, let bytes):
            AlertLines(title: critical ? "Memory pressure critical" : "Memory pressure high",
                       detail: app.map { name in bytes.map { "\(name) is using \(MemoryHogLogic.text($0))" } ?? name } ?? "Close something you don't need",
                       tint: activity.urgency.tint, width: layout.rightWing - 14)
        }
    }
}

/// Title in the alert's color over a dimmer detail line.
struct AlertLines: View {
    let title: String
    let detail: String?
    let tint: Color
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.notch(11, .semibold)).foregroundStyle(tint).lineLimit(1)
            if let detail {
                Text(detail).font(.notch(9, .medium)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            }
        }
        .frame(maxWidth: width, alignment: .leading)
    }
}

/// Battery outline with a thin fill in the alert's color; the critical one breathes gently.
struct LowBatteryIcon: View {
    let percent: Int
    let tint: Color
    var pulsing = false

    var body: some View {
        // This one stays until it's seen, so the breathing must not cost anything.
        if pulsing { LoopingView(motion: Self.breathing) { icon }.frame(width: 26, height: 13) } else { icon }
    }

    private static let breathing = LoopMotion.sampled(duration: 1.8) { .init(opacity: 0.725 + 0.275 * cos($0 * 2 * .pi)) }

    private var icon: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 3.5, style: .continuous).stroke(tint.opacity(0.9), lineWidth: 1.3)
                .frame(width: 26, height: 13)
            RoundedRectangle(cornerRadius: 2, style: .continuous).fill(tint)
                .frame(width: max(2.5, 22 * CGFloat(percent) / 100), height: 9).padding(.leading, 2)
        }
        .overlay(alignment: .trailing) {
            RoundedRectangle(cornerRadius: 1).fill(tint.opacity(0.9)).frame(width: 2, height: 5).offset(x: 3)
        }
    }
}

/// Battery glyph whose fill animates up to the current charge as the activity appears.
struct BatteryFillIcon: View {
    let percent: Int
    @State private var shown = 0.0

    var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 3.5, style: .continuous).stroke(.white.opacity(0.75), lineWidth: 1.3)
                .frame(width: 26, height: 13)
            RoundedRectangle(cornerRadius: 2, style: .continuous).fill(StatTone.good)
                .frame(width: max(2, 22 * shown), height: 9).padding(.leading, 2)
            Image(systemName: "bolt.fill").font(.system(size: 8, weight: .bold)).foregroundStyle(.black.opacity(0.75))
                .frame(width: 26)
        }
        .overlay(alignment: .trailing) {
            RoundedRectangle(cornerRadius: 1).fill(.white.opacity(0.75)).frame(width: 2, height: 5).offset(x: 3)
        }
        .onAppear { withAnimation(.easeOut(duration: 1.2)) { shown = Double(percent) / 100 } }
    }
}
