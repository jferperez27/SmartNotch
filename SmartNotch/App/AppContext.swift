import AppKit
import SwiftUI
import Combine

/// Composition root. Owns the services and pushes the current `DisplayConfig` into them,
/// so any settings change takes effect immediately without a relaunch.
@MainActor
final class AppContext {
    let configStore: ConfigStore
    let coordinator = NotchCoordinator()
    let media: MediaService
    let stats: StatsService
    let expanded = ExpandedModel()
    let lock = NotchLockState()
    let calendar: CalendarService
    let timer = TimerService()
    let market: MarketService
    let activity = ActivityCenter()
    let camera = CameraService()
    let audio: AudioLevelService
    let updates = UpdateChecker()
    let agents: AgentStore
    let lyrics: LyricsService
    let messages: MessagesService
    let mail: MailService
    /// nil while the shelf is switched off; created on demand so a disabled shelf touches no disk.
    private(set) var shelf: ShelfStore?
    private let shelfDirectory: URL
    let fullscreen = FullscreenMonitor()
    private(set) var sharing: ScreenSharingDetecting
    private(set) var statusItem: StatusItemController?
    private(set) lazy var settingsWindow = SettingsWindowController(context: self)
    private(set) lazy var welcomeWindow = WelcomeWindowController(context: self)

    private var config: DisplayConfig
    private var runtime = RuntimeState()
    private(set) var plan: WingPlan
    private var bag = Set<AnyCancellable>()

    /// Providers are injectable so tests never touch real hardware state.
    init(configURL: URL = ConfigStore.defaultURL, mediaProvider: MediaProvider? = nil,
         statsProvider: StatsProvider? = nil, sharingDetector: ScreenSharingDetecting? = nil,
         calendarProvider: CalendarProvider? = nil, quoteProvider: QuoteProvider? = nil,
         shelfDirectory: URL = ShelfStore.defaultDirectory, activitySources: [TransientActivity.Kind: ActivityEventSource]? = nil,
         audioLevelService: AudioLevelService? = nil, agentDirectory: AgentDirectory = .default,
         lyricsProvider: LyricsProvider? = nil, messagesProvider: MessagesProvider? = nil,
         mailProvider: MailProvider? = nil) {
        configStore = ConfigStore(url: configURL)
        config = configStore.config
        plan = WingPlanner.plan(config: configStore.config, state: RuntimeState())
        media = MediaService(provider: mediaProvider ?? CompositeMediaProvider())
        stats = StatsService(provider: statsProvider ?? SystemStatsProvider())
        sharing = sharingDetector ?? ScreenCaptureKitSharingDetector()
        agents = AgentStore(directory: agentDirectory)
        lyrics = LyricsService(provider: lyricsProvider ?? LRCLibLyricsProvider())
        audio = audioLevelService ?? AudioLevelService(provider: SystemAudioLevelProvider())
        calendar = CalendarService(provider: calendarProvider ?? EventKitCalendarProvider())
        market = MarketService(provider: quoteProvider ?? ChartQuoteProvider())
        messages = MessagesService(provider: messagesProvider ?? ChatDBMessagesProvider())
        mail = MailService(provider: mailProvider ?? GmailProvider())
        self.shelfDirectory = shelfDirectory
        let sources: [TransientActivity.Kind: ActivityEventSource] = activitySources
            ?? [.charging: ChargingActivitySource(), .bluetooth: BluetoothActivitySource(), .focus: FocusActivitySource(),
                .volume: VolumeActivitySource(), .brightness: BrightnessActivitySource()]
        for (kind, source) in sources { activity.register(kind, source: source) }

        // Lyrics strip: keep the playing song's lyrics loaded, and size the strip once they arrive.
        // (Here rather than in start() because it touches no hardware.)
        media.$nowPlaying
            .receive(on: RunLoop.main)
            .sink { [unowned self] _ in updateLyricsStrip() }
            .store(in: &bag)
        lyrics.$state
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [unowned self] _ in updateLyricsStrip() }
            .store(in: &bag)
    }

    var widgetEnvironment: WidgetEnvironment {
        WidgetEnvironment(media: media, stats: stats, calendar: calendar, timer: timer, market: market,
                          activity: activity, camera: camera, audio: audio, agents: agents, shelf: shelf,
                          lyrics: config.extras.lyrics ? lyrics : nil,
                          albumArtScale: config.behavior.albumArtScale,
                          rotationItems: rotationItems(),
                          rotationInterval: config.behavior.rotationInterval,
                          openTab: { [weak self] tab in self?.expanded.selected = tab },
                          messages: config.extras.messages ? messages : nil,
                          mail: config.extras.mail ? mail : nil,
                          setComposing: { [weak self] on in self?.setComposing(on) },
                          openSettingsPage: { [weak self] page in self?.settingsWindow.show(page: page) })
    }

    /// A reply field in the notch took or lost the keyboard: hold the notch open while typing.
    func setComposing(_ on: Bool) {
        for c in coordinator.controllers.values where c.viewModel.phase == .expanded || !on {
            if on { c.panel.makeKey() }
            c.viewModel.send(.setHeld(on))
        }
    }

    // MARK: Lifecycle

    func start() {
        statusItem = StatusItemController(context: self)
        coordinator.makeContent = { [unowned self] id in contentFactory(for: id) }
        coordinator.onControllerCreated = { [unowned self] c in applyLiveState(to: c) }
        // Show a shelf tab only when the shelf is on; drag-enter jumps to it.

        media.$nowPlaying
            .removeDuplicates()
            .sink { [unowned self] np in
                // @Published emits in willSet, so use the emitted value rather than media.isPlaying.
                runtime.mediaPlaying = np?.isPlaying ?? false
                runtime.hasTrack = np != nil
                refreshWings()
            }
            .store(in: &bag)
        agents.$isActive
            .removeDuplicates()
            .sink { [unowned self] active in runtime.agentsActive = active; refreshWings() }
            .store(in: &bag)
        agents.onTransition = { [unowned self] a in
            activity.present(.agent(name: a.project ?? a.name, title: a.title, state: a.state))
        }
        // @Published emits before the value changes, so apply on the next turn of the run loop.
        lock.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [unowned self] in applyLocks() }
            .store(in: &bag)
        media.$accent
            .removeDuplicates()
            .sink { [unowned self] c in coordinator.controllers.values.forEach { $0.viewModel.accentColor = c } }
            .store(in: &bag)
        media.trackChanged
            .sink { [unowned self] _ in
                guard config.behavior.trackChangeToast, config.slots.peek != .none else { return }
                coordinator.controllers.values.forEach { $0.viewModel.send(.transientPeek(duration: 3)) }
            }
            .store(in: &bag)
        calendar.$imminent
            .map { $0 != nil }.removeDuplicates()
            .sink { [unowned self] imminent in runtime.eventImminent = imminent; refreshWings() }
            .store(in: &bag)
        calendar.onEventBecameImminent = { [unowned self] _ in
            coordinator.controllers.values.forEach { $0.viewModel.send(.transientPeek(duration: 6)) }
        }
        timer.$state
            .map(\.phase).removeDuplicates()
            .sink { [unowned self] phase in runtime.timerRunning = phase != .idle; refreshWings() }
            .store(in: &bag)
        timer.onFinish = { [unowned self] stage, mode in
            NSSound(named: "Glass")?.play()
            let title = mode == .pomodoro ? "\(stage.title) over" : "Timer"
            activity.present(.timerDone(title: title))
        }
        activity.onChange = { [unowned self] a in runtime.activity = a; refreshWings() }
        messages.onIncoming = { [unowned self] thread, msg in announce(thread, msg) }
        mail.onArrival = { [unowned self] item in announce(item) }
        expanded.$selected
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [unowned self] tab in
                coordinator.controllers.values.forEach(applyExpandedSize)
                if tab == .mail { mail.refresh() }
            }
            .store(in: &bag)
        configStore.$config
            .sink { [unowned self] in applyConfig($0) }
            .store(in: &bag)

        fullscreen.onChange = { [unowned self] _ in applySuppression() }
        sharing.onChange = { [unowned self] _ in applySuppression() }

        if config.behavior.autoCheckUpdates { updates.checkInBackground() }
        if !config.onboarded { showWelcome() }
        coordinator.start()
    }

    func stop() {
        media.setDemanded(false)
        calendar.setEnabled(false)
        agents.setEnabled(false)
        camera.setEnabled(false)
        audio.setActive(false)
        market.setEnabled(false)
        messages.setEnabled(false)
        mail.setEnabled(false)
        activity.setEnabled([])
        stats.setPinned([])
        fullscreen.stop()
        sharing.stop()
        coordinator.stop()
    }

    func showSettings() { settingsWindow.show() }
    func showWelcome() { welcomeWindow.show() }

    // MARK: Config → world

    func applyConfig(_ new: DisplayConfig) {
        let old = config
        config = new
        let b = new.behavior

        var timing = b.hover
        timing.peekEnabled = new.slots.peek != .none
        coordinator.setTiming(timing)
        coordinator.hapticsEnabled = b.haptics
        coordinator.ambientMode = b.ambientMode
        lock.scope = b.lockScope
        coordinator.isDisplayEnabled = { id in new.isEnabled(displayUUID: DisplayIdentity.uuid(for: id)) }
        if old.displays != new.displays { coordinator.reconcile() }
        coordinator.syntheticPillEnabled = b.syntheticPill

        stats.interval = b.statsInterval
        media.accentFromArtwork = b.accent == .artwork
        updates.feedURL = b.updateFeedURL.isEmpty ? nil : URL(string: b.updateFeedURL)

        expanded.tabs = Self.visibleTabs(new)
        if !expanded.tabs.contains(expanded.selected), let first = expanded.tabs.first { expanded.selected = first }

        applyExtras(new)
        updateLyricsStrip()
        updateRuleMonitors()
        media.setDemanded(Self.usesMedia(new))
        refreshWings()
    }

    /// Starts or stops each optional feature. Anything switched off is not running at all.
    private func applyExtras(_ c: DisplayConfig) {
        let e = c.extras
        calendar.setEnabled(e.calendar)
        agents.setEnabled(e.agents)
        camera.setEnabled(e.mirror)
        messages.setEnabled(e.messages)
        (mail.provider as? GmailProvider)?.configure(clientID: e.gmailClientID.trimmingCharacters(in: .whitespaces),
                                                      onlyPrimary: e.mailPrimaryOnly)
        mail.setEnabled(e.mail)

        var kinds = Set<TransientActivity.Kind>()
        if e.chargingActivity { kinds.insert(.charging) }
        if e.bluetoothActivity { kinds.insert(.bluetooth) }
        if e.focusActivity { kinds.insert(.focus) }
        if e.volumeActivity { kinds.insert(.volume) }
        if e.brightnessActivity { kinds.insert(.brightness) }
        if e.timer { kinds.insert(.timer) }
        if e.agents && e.agentAlerts { kinds.insert(.agent) }
        if e.messages && e.messageAlerts { kinds.insert(.message) }
        if e.mail && e.mailAlerts { kinds.insert(.mail) }
        activity.setEnabled(kinds)

        if !e.lyrics { lyrics.reset() }
        if !e.timer, timer.isActive { timer.reset() }
        if e.shelf, shelf == nil { shelf = ShelfStore(directory: shelfDirectory) }
        if !e.shelf { shelf = nil }
        for c in coordinator.controllers.values { configureShelf(on: c) }
    }

    /// Quotes are fetched only when the market feature is on and something can show them: a wing or
    /// peek slot set to Market, or a live rotating widget that cycles through it.
    static func marketNeeded(_ c: DisplayConfig, _ plan: WingPlan) -> Bool {
        guard c.extras.market else { return false }
        if usesWidget(.market, c) { return true }
        let rotatingLive = (plan.leftLive && plan.left == .rotating) || (plan.rightLive && plan.right == .rotating)
        return rotatingLive && WingPlanner.effectiveRotationItems(c.behavior.rotationItems, plan: plan).contains(.market)
    }

    static func usesWidget(_ w: WidgetKind, _ c: DisplayConfig) -> Bool {
        c.slots.leftWing == w || c.slots.rightWing == w || c.slots.peek == w
    }

    /// Wires the notch's drop target and drag detection to the shelf (or removes them).
    private func configureShelf(on c: NotchWindowController) {
        c.fileDragEnabled = shelf != nil
        guard shelf != nil else { c.viewModel.fileDrop = nil; return }
        let vm = c.viewModel
        c.viewModel.fileDrop = FileDropHandler(
            perform: { [weak self] urls in
                guard let self, let shelf, !urls.isEmpty else { return false }
                shelf.add(urls)
                expanded.selected = .shelf
                return true
            },
            targeted: { [weak self] on in
                guard on, let self else { return }
                if self.expanded.tabs.contains(.shelf) { self.expanded.selected = .shelf }
                vm.send(.click)
            })
    }

    /// Tabs the user ordered, minus any whose feature is switched off.
    /// Real audio capture runs only when the setting is on and a visualizer wing is actually live.
    static func shouldCaptureAudio(_ c: DisplayConfig, _ plan: WingPlan) -> Bool {
        let vis = (plan.leftLive && plan.left == .visualizer) || (plan.rightLive && plan.right == .visualizer)
        return c.behavior.audioReactiveVisualizer && vis
    }

    /// What the rotating widget cycles through right now: the configured items (minus a title
    /// already shown in the other wing), plus agents while any are active.
    func rotationItems() -> [WidgetKind] {
        var items = WingPlanner.effectiveRotationItems(config.behavior.rotationItems, plan: plan)
        if config.extras.agents, config.extras.agentsInRotation, runtime.agentsActive, !items.contains(.agents) {
            items.insert(.agents, at: 0)
        }
        return items
    }

    static func dockHeight(_ c: DisplayConfig) -> CGFloat { c.behavior.tabPlacement == .dock ? 38 : 0 }

    static func visibleTabs(_ c: DisplayConfig) -> [ExpandedTab] {
        let tabs = c.slots.expandedTabs.filter { tab in
            switch tab {
            case .shelf: return c.extras.shelf
            case .calendar: return c.extras.calendar
            case .timer: return c.extras.timer
            case .agents: return c.extras.agents
            case .mirror: return c.extras.mirror
            case .messages: return c.extras.messages
            case .mail: return c.extras.mail
            default: return true
            }
        }
        return tabs.isEmpty ? [.nowPlaying] : tabs
    }

    /// Whether anything on screen can show media; if not, the media provider is stopped.
    static func usesMedia(_ c: DisplayConfig) -> Bool {
        let s = c.slots
        return s.leftWing.usesMedia || s.rightWing.usesMedia || s.peek.usesMedia || visibleTabs(c).contains(.nowPlaying)
    }

    private func updateRuleMonitors() {
        if config.rules.hideInFullscreen { fullscreen.start() } else { fullscreen.stop() }
        if config.rules.hideDuringScreenSharing { sharing.start() } else { sharing.stop() }
        coordinator.setExcludedFromCapture(config.rules.hideDuringScreenSharing)
        applySuppression()
    }

    private func applySuppression() {
        let fs = config.rules.hideInFullscreen ? fullscreen.displays : []
        let share = config.rules.hideDuringScreenSharing && sharing.isSharing
        coordinator.setSuppression(displays: fs, all: share)
    }

    /// Re-derives wing widths, pinned stats demand and live-activity state.
    func refreshWings() {
        plan = WingPlanner.plan(config: config, state: runtime)
        stats.setPinned(WingPlanner.pinnedMetrics(plan, rotationItems: rotationItems()))
        market.configure(symbol: config.extras.marketSymbol)
        market.setEnabled(Self.marketNeeded(config, plan))
        audio.setActive(Self.shouldCaptureAudio(config, plan))
        for c in coordinator.controllers.values {
            c.updateContent(contentFactory(for: c.displayID))
            applyLiveState(to: c)
        }
    }

    /// Each display gets its own content so its lock button controls its own notch.
    private func contentFactory(for display: CGDirectDisplayID) -> NotchContentFactory {
        NotchContentBuilder(config: config, plan: plan, env: widgetEnvironment, expanded: expanded,
                            lock: lock, display: display,
                            openSettings: { [weak self] in self?.showSettings() }).factory()
    }

    /// Pushes the lock state to each display's notch.
    private func applyLocks() {
        lock.retain(only: Set(coordinator.controllers.keys))
        for c in coordinator.controllers.values { c.viewModel.send(.setPinned(lock.isLocked(c.displayID))) }
    }

    private func applyLiveState(to c: NotchWindowController) {
        configureShelf(on: c)
        let vm = c.viewModel
        c.panel.keyboardGate = { [weak self, weak vm] in
            vm?.phase == .expanded && self?.expanded.currentTab.wantsTallLayout == true
        }
        applyExpandedSize(c)
        c.viewModel.accentColor = media.accent
        c.viewModel.setLayout {
            $0.leftWing = plan.leftWidth
            $0.rightWing = plan.rightWidth
            $0.dockHeight = Self.dockHeight(config)
            $0.lyricsStrip = lyricsStripHeight
            $0.lyricsStyle = config.extras.lyricsStripStyle
        }
        c.viewModel.send(.liveActivityChanged(plan.isLive))
        c.viewModel.send(.setPinned(lock.isLocked(c.displayID)))
    }

    /// Messages and Gmail open taller than the other tabs (the panel is 256 pt; the dock needs 46).
    static func expandedHeight(for tab: ExpandedTab) -> CGFloat { tab.wantsTallLayout ? 204 : 180 }

    private func applyExpandedSize(_ c: NotchWindowController) {
        let h = Self.expandedHeight(for: expanded.currentTab)
        c.viewModel.setLayout { $0.expandedSize.height = h }
    }

    // MARK: Messages & mail alerts

    private var anyExpanded: Bool { coordinator.controllers.values.contains { $0.viewModel.phase == .expanded } }

    private func announce(_ thread: ChatThread, _ msg: ChatMessage) {
        let e = config.extras
        guard e.messages, e.messageAlerts else { return }
        activity.present(.message(from: thread.title, text: e.alertPreviews ? msg.preview : nil,
                                  avatar: thread.avatar, isGroup: thread.isGroup))
        messages.focusID = thread.id
        // Clicking the alert opens straight onto the conversation.
        if !anyExpanded, expanded.tabs.contains(.messages) { expanded.selected = .messages }
    }

    private func announce(_ item: MailItem) {
        let e = config.extras
        guard e.mail, e.mailAlerts else { return }
        activity.present(.mail(from: item.sender, subject: e.alertPreviews ? item.subject : nil))
        mail.focusID = item.id
        if !anyExpanded, expanded.tabs.contains(.mail) { expanded.selected = .mail }
    }

    // MARK: Lyrics strip

    static let lyricsStripHeight: CGFloat = 22
    private(set) var lyricsStripHeight: CGFloat = 0

    private var lyricsStripWanted: Bool { config.extras.lyrics && config.extras.lyricsStrip }

    /// Loads lyrics for the playing song while the strip is on, and shows the strip only while
    /// playing a song that has synced lyrics.
    func updateLyricsStrip() {
        let np = media.nowPlaying
        if lyricsStripWanted, let np, np.isPlaying { lyrics.load(for: np) }
        var height: CGFloat = 0
        if lyricsStripWanted, np?.isPlaying == true, case .loaded(let l) = lyrics.state, l.isSynced {
            height = Self.lyricsStripHeight
        }
        let style = config.extras.lyricsStripStyle
        for c in coordinator.controllers.values {
            c.viewModel.setLayout { $0.lyricsStrip = height; $0.lyricsStyle = style }
        }
        lyricsStripHeight = height
    }

    func injectSharingDetector(_ d: ScreenSharingDetecting) {
        sharing.stop()
        sharing = d
        sharing.onChange = { [unowned self] _ in applySuppression() }
        updateRuleMonitors()
    }
}
