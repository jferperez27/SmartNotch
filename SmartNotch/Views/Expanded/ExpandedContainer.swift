import SwiftUI

/// The expanded notch body: the selected workspace page's tiles. Page buttons live either in the floating dock below the notch (`NotchDock`)
/// or inline in the band beside the camera; the page fills the area below that band.
struct ExpandedContainer: View {
    let layout: NotchLayout
    let env: WidgetEnvironment
    @ObservedObject var model: ExpandedModel
    @ObservedObject var lock: NotchLockState
    let display: CGDirectDisplayID
    var openSettings: () -> Void = {}

    private var usesDock: Bool { layout.dockHeight > 0 }
    static let sideInset: CGFloat = 30
    static let bottomInset: CGFloat = 14
    /// Width the page's tile grid gets inside the expanded body.
    static func contentWidth(_ layout: NotchLayout) -> CGFloat {
        layout.bodySize(for: .expanded).width - 2 * sideInset
    }

    var body: some View {
        VStack(spacing: 0) {
            Group { if usesDock { band } else { tabBar } }
                .frame(height: layout.notch.height)
            Group {
                if let card = model.card {
                    NotchCardView(card: card, env: env, model: model, close: {
                        withAnimation(.easeOut(duration: 0.2)) {
                            // From the radar or the full text, × goes back to the summary first.
                            if model.weatherView != .summary { model.weatherView = .summary } else { model.card = nil }
                        }
                    })
                } else if let page = model.currentPage {
                    PageGrid(page: page, env: env, width: Self.contentWidth(layout), aimed: model.introAim == .tile)
                }
            }
            .id(model.card.map { "card:\($0.title)" } ?? model.currentPage?.id)
            .transition(.opacity)
            .padding(.horizontal, Self.sideInset)
            .padding(.top, 4)
            .padding(.bottom, Self.bottomInset)
            .frame(maxHeight: .infinity)
            .zIndex(-1)   // a greeting's sky reaches up behind the band
        }
    }

    private func openWeather(_ alerts: [WeatherAlert]) {
        withAnimation(.easeOut(duration: 0.2)) { model.card = .weather(alerts) }
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(model.pages) { page in
                    let selected = model.currentPage?.id == page.id
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) { model.select(page.id) }
                    } label: {
                        Image(systemName: page.symbol)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(selected ? 1 : 0.4))
                            .frame(width: 28, height: 22)
                            .background(Capsule().fill(.white.opacity(selected ? 0.14 : 0)))
                            .aimed(model.aims(at: page), Capsule())
                    }
                    .buttonStyle(PressScaleStyle())
                    .help(page.title)
                }
            }
            .padding(.leading, 30)
            Spacer(minLength: layout.notch.width + 16)
            if let weather = env.weather { WeatherAlertPill(weather: weather, open: openWeather).padding(.trailing, 6) }
            LockButton(lock: lock, display: display).aimed(model.introAim == .lock, Capsule())
            Button(action: openSettings) {
                Image(systemName: "gearshape.fill").font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.4)).frame(width: 28, height: 22)
            }
            .buttonStyle(PressScaleStyle())
            .padding(.trailing, 30)
            .help("Settings")
        }
    }

    /// With the tabs in the dock, the strips beside the camera show where you are and the time.
    private var band: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: model.card?.symbol ?? model.currentPage?.symbol ?? "square").font(.system(size: 10, weight: .semibold))
                Text((model.card?.title ?? model.currentPage?.title ?? "").uppercased()).font(.notch(9, .bold)).tracking(0.8).lineLimit(1)
            }
            .foregroundStyle(.white.opacity(0.45))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 30)
            Color.clear.frame(width: layout.notch.width + 16)
            HStack(spacing: 6) {
                if let weather = env.weather { WeatherAlertPill(weather: weather, open: openWeather) }
                if lock.isLocked(display) {
                    Image(systemName: "lock.fill").font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.55))
                        .transition(.opacity.combined(with: .scale))
                }
                if env.headerBattery { HeaderBattery() }
                TimelineView(.everyMinute) { ctx in
                    Text(ctx.date, format: .dateTime.hour().minute()).font(.notchDigits(10.5, .semibold)).fixedSize()
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.trailing, 30)
        }
    }
}
