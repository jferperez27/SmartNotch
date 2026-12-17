import SwiftUI

/// The expanded notch body. Tabs live either in the floating dock below the notch (`NotchDock`)
/// or inline in the band beside the camera; the selected tab fills the area below that band.
struct ExpandedContainer: View {
    let layout: NotchLayout
    let env: WidgetEnvironment
    @ObservedObject var model: ExpandedModel
    @ObservedObject var lock: NotchLockState
    let display: CGDirectDisplayID
    var openSettings: () -> Void = {}

    private var usesDock: Bool { layout.dockHeight > 0 }

    var body: some View {
        VStack(spacing: 0) {
            Group { if usesDock { band } else { tabBar } }
                .frame(height: layout.notch.height)
            ZStack {
                switch model.currentTab {
                case .nowPlaying: NowPlayingExpandedView(media: env.media, lyrics: env.lyrics, artScale: env.albumArtScale)
                case .stats: StatsTab(stats: env.stats)
                case .agents: AgentsTabView(store: env.agents)
                case .shelf:
                    if let shelf = env.shelf { ShelfTabView(shelf: shelf) }
                case .calendar: CalendarTabView(calendar: env.calendar)
                case .timer: TimerTabView(timer: env.timer)
                case .mirror: MirrorTabView(camera: env.camera)
                case .messages:
                    if let m = env.messages { MessagesTabView(messages: m, setComposing: env.setComposing) }
                case .mail:
                    if let m = env.mail {
                        MailTabView(mail: m, setComposing: env.setComposing, openSettings: { env.openSettingsPage(.communication) })
                    }
                }
            }
            .id(model.currentTab)
            .transition(.opacity)
            .padding(.horizontal, 30)
            .padding(.top, 4)
            .padding(.bottom, 14)
            .frame(maxHeight: .infinity)
        }
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(model.tabs) { tab in
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) { model.selected = tab }
                    } label: {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(model.currentTab == tab ? 1 : 0.4))
                            .frame(width: 28, height: 22)
                            .background(Capsule().fill(.white.opacity(model.currentTab == tab ? 0.14 : 0)))
                    }
                    .buttonStyle(PressScaleStyle())
                    .help(tab.title)
                }
            }
            .padding(.leading, 30)
            Spacer(minLength: layout.notch.width + 16)
            LockButton(lock: lock, display: display)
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
                Image(systemName: model.currentTab.symbol).font(.system(size: 10, weight: .semibold))
                Text(model.currentTab.title.uppercased()).font(.notch(9, .bold)).tracking(0.8)
            }
            .foregroundStyle(.white.opacity(0.45))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 30)
            Color.clear.frame(width: layout.notch.width + 16)
            HStack(spacing: 6) {
                if lock.isLocked(display) {
                    Image(systemName: "lock.fill").font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.55))
                        .transition(.opacity.combined(with: .scale))
                }
                TimelineView(.periodic(from: .now, by: 15)) { ctx in
                    Text(ctx.date, format: .dateTime.hour().minute()).font(.notchDigits(10.5, .semibold))
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.trailing, 30)
        }
    }
}
