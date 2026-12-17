import SwiftUI

/// Drives the live preview in Settings with the same content builder and views as the real
/// notch, fed by mock providers so it always has something to show.
@MainActor
final class NotchPreviewModel: ObservableObject {
    let vm: NotchViewModel
    let media = MediaService(provider: MockMediaProvider())
    let stats = StatsService(provider: MockStatsProvider())
    let expanded = ExpandedModel()
    let lock = NotchLockState()
    let calendar = CalendarService(provider: MockCalendarProvider())
    let timer = TimerService()
    let market = MarketService(provider: MockQuoteProvider())
    let activity = ActivityCenter()
    let camera = CameraService()
    let audio = AudioLevelService(provider: MockAudioLevelProvider())
    let agents = AgentStore(directory: AgentDirectory(url: FileManager.default.temporaryDirectory.appendingPathComponent("smartnotch-preview-agents")))
    @Published var phase: NotchPhase = .wings { didSet { vm.send(.forcePhase(phase)) } }
    private var config = DisplayConfig()

    init(notch: CGSize) {
        vm = NotchViewModel(notch: notch)
        media.setDemanded(true)
        audio.setActive(true)
    }

    private var environment: WidgetEnvironment {
        WidgetEnvironment(media: media, stats: stats, calendar: calendar, timer: timer, market: market, activity: activity, camera: camera, audio: audio, agents: agents, shelf: nil)
    }

    func update(config new: DisplayConfig) {
        config = new
        expanded.tabs = AppContext.visibleTabs(new)
        if !expanded.tabs.contains(expanded.selected), let first = expanded.tabs.first { expanded.selected = first }
        let plan = WingPlanner.plan(config: new, state: RuntimeState(mediaPlaying: true, eventImminent: false))
        stats.setPinned(WingPlanner.pinnedMetrics(plan))
        market.setEnabled(new.extras.market)
        vm.content = NotchContentBuilder(config: new, plan: plan, env: environment,
                                         expanded: expanded, lock: lock, display: 0).factory()
        vm.setLayout {
            $0.leftWing = plan.leftWidth
            $0.rightWing = plan.rightWidth
            $0.dockHeight = AppContext.dockHeight(new)
        }
        vm.send(.liveActivityChanged(plan.isLive))
        vm.send(.forcePhase(phase))
    }
}

struct NotchPreview: View {
    @ObservedObject var model: NotchPreviewModel
    /// Shrinks the full-size notch canvas to fit the host window.
    var scale: CGFloat = 0.9

    var body: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .top) {
                // Fake desktop with a menu bar so the notch's blend into the bezel is visible.
                LinearGradient(colors: [Color(red: 0.16, green: 0.20, blue: 0.42), Color(red: 0.42, green: 0.22, blue: 0.48)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Rectangle().fill(.black.opacity(0.35)).frame(height: model.vm.layout.notch.height * scale)
                    .frame(maxHeight: .infinity, alignment: .top)
                NotchRootView(model: model.vm, ignoresSafeArea: false)
                    .frame(width: NotchWindowController.panelSize.width, height: NotchWindowController.panelSize.height)
                    .scaleEffect(scale, anchor: .top)
            }
            .frame(width: NotchWindowController.panelSize.width * scale,
                   height: NotchWindowController.panelSize.height * scale - 8, alignment: .top)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.1)))

            Picker("Preview state", selection: $model.phase) {
                ForEach(NotchPhase.allCases, id: \.self) { Text($0.description.capitalized).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }
}
