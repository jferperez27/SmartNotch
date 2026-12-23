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
    let timer: TimerService
    let market: MarketService
    let activity = ActivityCenter()
    let camera = CameraService()
    let audio: AudioLevelService
    let updates = UpdateChecker()
    let agents: AgentStore
    let lyrics: LyricsService
    let messages: MessagesService
    let mail: MailService
    let weather: WeatherService
    let arrival: ArrivalService
    let reminders: RemindersProviding
    /// nil while the shelf is switched off; created on demand so a disabled shelf touches no disk.
    private(set) var shelf: ShelfStore?
    private let shelfDirectory: URL
    let fullscreen = FullscreenMonitor()
    private(set) var sharing: ScreenSharingDetecting
    private(set) var statusItem: StatusItemController?
    private(set) lazy var settingsWindow = SettingsWindowController(context: self)
    private(set) lazy var updateWindow = UpdateWindowController(updates: updates)
    private(set) lazy var intro = IntroController(context: self)
    private(set) lazy var editMode: EditModeController = {
        let e = EditModeController(context: self)
        // The notch steps aside while its pages are spread out on screen.
        e.onActiveChanged = { [weak self] on in
            self?.applySuppression()
            self?.intro.editingChanged(active: on)
        }
        return e
    }()

    private var config: DisplayConfig
    private var runtime = RuntimeState()
    private(set) var plan: WingPlan
    private var bag = Set<AnyCancellable>()
    private var lastShownPage: String?
    /// Inputs of the last content pushed to the notches; unchanged inputs skip the rebuild.
    private var lastContentKey: ContentKey?

    /// Providers are injectable so tests never touch real hardware state.
    init(configURL: URL = ConfigStore.defaultURL, mediaProvider: MediaProvider? = nil,
         statsProvider: StatsProvider? = nil, sharingDetector: ScreenSharingDetecting? = nil,
         calendarProvider: CalendarProvider? = nil, quoteProvider: QuoteProvider? = nil,
         shelfDirectory: URL = ShelfStore.defaultDirectory, activitySources: [TransientActivity.Kind: ActivityEventSource]? = nil,
         audioLevelService: AudioLevelService? = nil, agentDirectory: AgentDirectory = .default,
         lyricsProvider: LyricsProvider? = nil, messagesProvider: MessagesProvider? = nil,
         mailProvider: MailProvider? = nil, weatherService: WeatherService? = nil,
         presenceMonitor: PresenceMonitoring? = nil, remindersProvider: RemindersProviding? = nil,
         stateDefaults: UserDefaults = .standard) {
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
        timer = TimerService(defaults: stateDefaults)
        messages = MessagesService(provider: messagesProvider ?? ChatDBMessagesProvider())
        mail = MailService(provider: mailProvider ?? GmailProvider())
        weather = weatherService ?? WeatherService()
        arrival = ArrivalService(presence: presenceMonitor, defaults: stateDefaults)
        reminders = remindersProvider ?? EventKitRemindersProvider()
        self.shelfDirectory = shelfDirectory
        let sources: [TransientActivity.Kind: ActivityEventSource] = activitySources
            ?? [.charging: ChargingActivitySource(), .bluetooth: BluetoothActivitySource(), .focus: FocusActivitySource(),
                .volume: VolumeActivitySource(), .brightness: BrightnessActivitySource(),
                .lowBattery: LowBatteryActivitySource(), .thermal: ThermalActivitySource(),
                .memoryPressure: MemoryPressureActivitySource(), .network: NetworkActivitySource()]
        for (kind, source) in sources { activity.register(kind, source: source) }

        // Lyrics strip: keep the playing song's lyrics loaded, and size the strip once they arrive.
        // (Here rather than in start() because it touches no hardware.)
        media.$nowPlaying
            .receive(on: RunLoop.main)
            .sink { [unowned self] np in
                updateLyricsStrip()
            }
            .store(in: &bag)
        lyrics.$state
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [unowned self] _ in updateLyricsStrip() }
            .store(in: &bag)
    }

    var widgetEnvironment: WidgetEnvironment {
        return sharedEnvironment
    }

    private var sharedEnvironment: WidgetEnvironment {
        WidgetEnvironment(media: media, stats: stats, calendar: calendar, timer: timer, market: market,
                          activity: activity, camera: camera, audio: audio, agents: agents, shelf: shelf,
                          lyrics: config.extras.lyrics ? lyrics : nil,
                          albumArtScale: config.behavior.albumArtScale,
                          rotationItems: rotationItems(),
                          rotationInterval: config.behavior.rotationInterval,
                          showWidget: { [weak self] w in self?.expanded.show(w) },
                          openFull: { [weak self] w, item in
                              guard let self else { return }
                              if let item { stats.openOn = item }
                              withAnimation(.easeOut(duration: 0.2)) { if !self.expanded.openFull(w) { self.stats.openOn = nil } }
                          },
                          messages: config.extras.messages ? messages : nil,
                          mail: config.extras.mail ? mail : nil,
                          setComposing: { [weak self] on in self?.setComposing(on) },
                          openSettingsPage: { [weak self] page in self?.settingsWindow.show(page: page) },
                          weather: config.extras.weather ? weather : nil,
                          headerBattery: config.extras.headerBattery,
                          enterEditMode: { [weak self] in self?.enterEditMode() },
                          intro: intro)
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
        coordinator.onControllerCreated = { [unowned self] c in
            c.contextMenu = { [unowned self, unowned c] in contextMenu(for: c) }
            c.onStripHoverChanged = { [unowned self] inside in lyrics.stripHovered = inside }
            c.onHoverChanged = { [unowned self, unowned c] inside in
                intro.hoverChanged(c, inside: inside)
                if inside {
                    activity.pointerArrived()
                    if c.viewModel.phase == .expanded { glowSeen() }
                }
            }
            c.onPhaseChanged = { [unowned self, unowned c] old, new in
                if new == .expanded { arrivalOpened(on: c) }
                // Seen = open on the card with the pointer on it (not the takeover playing alone).
                if new == .expanded, c.viewModel.isHovering { glowSeen() }
                if old >= .peek, new < .peek { notchClosed(); glowMaybeDone() }
                if old < .peek, new >= .peek { notchOpening() }
                if new == .expanded, expanded.card != nil { cardShown = true }
                intro.phaseChanged(c, to: new)
            }
            applyLiveState(to: c)
        }
        coordinator.onReconciled = { [unowned self] in intro.refresh() }
        // Show a shelf tab only when the shelf is on; drag-enter jumps to it.

        // On the next turn of the run loop: @Published emits before the value changes, and resizing the
        // wings right then makes SwiftUI redraw at once, leaving an open player showing the old state.
        media.$nowPlaying
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [unowned self] np in
                let playing = np?.isPlaying ?? false
                if playing != runtime.mediaPlaying { intro.musicChanged(playing: playing) }
                runtime.mediaPlaying = playing
                runtime.hasTrack = np != nil
                runtime.titleWidth = np.map { TitleRoom.measure($0.title) } ?? 0
                refreshWings()
            }
            .store(in: &bag)
        agents.$isActive
            .removeDuplicates()
            .sink { [unowned self] active in runtime.agentsActive = active; refreshWings() }
            .store(in: &bag)
        agents.$agents
            .map { list in AgentLogic.visible(list, now: Date()).first?.state == .waiting }.removeDuplicates()
            .sink { [unowned self] waiting in runtime.agentWaiting = waiting; refreshWings() }
            .store(in: &bag)
        // @Published emits before the value changes, so apply on the next turn of the run loop.
        lock.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [unowned self] in applyLocks() }
            .store(in: &bag)
        media.$accent
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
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
        // A meeting about to start peeks on its own (`meetingAlert`); expanding shows its card with Join.
        calendar.onMeetingSoon = { [unowned self] event in
            presentCard(.meeting(event), peekFor: 8)
        }
        // $state fires before the value is stored. Starting rebuilds the notch's views, so wait until
        // it is: views built too early would read the old state and miss the change.
        timer.$state
            .map(\.phase).removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [unowned self] phase in runtime.timerRunning = phase != .idle; refreshWings() }
            .store(in: &bag)
        timer.nextMeeting = { [unowned self] date in FocusPlan.nextMeeting(calendar.events, at: date) }
        timer.onFinish = { [unowned self] stage, mode in
            NSSound(named: "Glass")?.play()
            let title = mode == .pomodoro ? "\(stage.title) over" : "Timer"
            activity.present(.timerDone(title: title))
        }
        activity.onChange = { [unowned self] a in
            runtime.activity = a
            refreshWings()
            // The hello has tucked away unopened: ⌘ goes back to being just ⌘.
            if a == nil, !anyExpanded { commandTap.stop() }
        }
        messages.onIncoming = { [unowned self] thread, msg in announce(thread, msg) }
        weather.onAlert = { [unowned self] alert, level, change in announceWeather(alert, level: level, change: change) }
        arrival.onArrival = { [unowned self] kind, away, log in
            guard !intro.isRunning else { return }
            Task { await showArrival(kind, away: away, log: log) }
        }
        agents.onTransition = { [unowned self] a in
            arrival.record(.agent(name: a.project ?? a.name, state: a.state))
            activity.present(.agent(name: a.project ?? a.name, title: a.title, state: a.state, provider: a.resolvedProvider))
        }
        weather.onRainSoon = { [unowned self] start in
            activity.present(.rainSoon(minutes: RainSoonTracker.minutesText(until: start, now: Date())))
        }
        mail.onArrival = { [unowned self] item in announce(item) }
        weather.$activeAlerts
            .dropFirst().receive(on: RunLoop.main)
            .sink { [unowned self] in weatherChanged($0) }
            .store(in: &bag)
        // Page changes resize the notch (some pages are taller) and refresh Gmail when it comes into view.
        expanded.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [unowned self] in
                syncArrival()
                let page = (expanded.card.map { "card:\($0.title)|" } ?? "") + (expanded.currentPage?.id ?? "") + "|\(expanded.weatherView)"
                guard page != lastShownPage else { return }
                lastShownPage = page
                coordinator.controllers.values.forEach(applyExpandedSize)
                if expanded.currentPage?.contains(.mail) == true { mail.refresh() }
            }
            .store(in: &bag)
        configStore.$config
            .sink { [unowned self] in applyConfig($0) }
            .store(in: &bag)

        fullscreen.onChange = { [unowned self] _ in applySuppression() }
        sharing.onChange = { [unowned self] _ in applySuppression() }

        updates.onNewVersion = { [unowned self] in updateWindow.show(quietly: true) }
        updates.startAutomaticChecks { [unowned self] in configStore.config.behavior.autoCheckUpdates }
        coordinator.start()
        intro.startIfNeeded()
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
        weather.configure(WeatherService.Settings())
        arrival.setEnabled(false)
        commandTap.stop()
        activity.setEnabled([])
        stats.setPinned([])
        fullscreen.stop()
        sharing.stop()
        coordinator.stop()
    }

    func showSettings() { settingsWindow.show() }
    /// Edit mode: the notch's pages full screen, jiggling, to rearrange (long-press a widget).
    func enterEditMode(display: CGDirectDisplayID? = nil) { editMode.enter(display: display) }

    /// Right-click on a notch.
    func contextMenu(for c: NotchWindowController) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem("Customize Notch…", symbol: "square.grid.3x1.below.line.grid.1x2") { [weak self] in
            self?.enterEditMode(display: c.displayID)
        })
        let locked = lock.isLocked(c.displayID)
        menu.addItem(ClosureMenuItem(locked ? "Unlock" : "Keep Open", symbol: locked ? "lock.open" : "lock") { [weak self] in
            self?.lock.toggle(c.displayID)
        })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem("Settings…", symbol: "gearshape") { [weak self] in self?.showSettings() })
        return menu
    }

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

        expanded.setPages(WidgetCatalog.visiblePages(new))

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
        calendar.meetingLead = e.calendar && e.meetingAlert ? TimeInterval(e.meetingLeadMinutes * 60) : nil
        agents.setEnabled(e.agents)
        camera.setEnabled(e.mirror)
        messages.setEnabled(e.messages)
        (mail.provider as? GmailProvider)?.configure(clientID: e.gmailClientID.trimmingCharacters(in: .whitespaces),
                                                      onlyPrimary: e.mailPrimaryOnly)
        mail.setEnabled(e.mail)
        if !(e.weather && e.severeWeatherAlerts) { alertGlow = nil }
        weather.configure(WeatherService.Settings(enabled: e.weather, mode: e.weatherLocationMode, place: e.weatherPlace,
                                                  severeAlerts: e.severeWeatherAlerts, advisories: e.weatherAdvisories,
                                                  rainSoon: e.rainSoonAlert))

        arrival.settings = ArrivalLogic.Settings(morning: e.morningCard, dayStartHour: e.dayStartHour,
                                                 morningMinAway: e.morningMinAwayHours * 3600, morningOffAfterNoon: e.morningOffAfterNoon,
                                                 welcomeBack: e.welcomeBack, welcomeBackMinAway: TimeInterval(e.welcomeBackMinutes * 60))
        arrival.setEnabled(e.morningCard || e.welcomeBack)
        // Reminders access is asked for when that section is switched on, not before.
        if e.morningCard, e.morningReminders, !remindersAsked {
            remindersAsked = true
            Task { _ = await reminders.dueBy(Date()) }
        }

        var kinds = Set<TransientActivity.Kind>()
        if e.chargingActivity { kinds.insert(.charging) }
        if e.lowBatteryActivity { kinds.insert(.lowBattery) }
        if e.thermalActivity { kinds.insert(.thermal) }
        if e.memoryPressureActivity { kinds.insert(.memoryPressure) }
        if e.wifiActivity || e.vpnActivity { kinds.insert(.network) }
        if e.weather && e.severeWeatherAlerts { kinds.insert(.weatherAlert) }
        if e.weather && e.rainSoonAlert { kinds.insert(.rainSoon) }
        if let net = activity.source(for: .network) as? NetworkActivitySource {
            net.reportWiFi = e.wifiActivity
            net.reportVPN = e.vpnActivity
        }
        (activity.source(for: .lowBattery) as? LowBatteryActivitySource)?.setLevels(e.lowBatteryLevels)
        if e.bluetoothActivity { kinds.insert(.bluetooth) }
        if e.focusActivity { kinds.insert(.focus) }
        if e.volumeActivity { kinds.insert(.volume) }
        if e.brightnessActivity { kinds.insert(.brightness) }
        if e.timer { kinds.insert(.timer) }
        if e.agents && e.agentAlerts { kinds.insert(.agent) }
        if e.messages && e.messageAlerts { kinds.insert(.message) }
        if e.mail && e.mailAlerts { kinds.insert(.mail) }
        if e.morningCard || e.welcomeBack { kinds.insert(.hello) }
        activity.setEnabled(kinds)

        if !e.lyrics { lyrics.reset() }
        if !e.timer, timer.isActive { timer.reset() }
        if e.shelf, shelf == nil { shelf = ShelfStore(directory: shelfDirectory) }
        if !e.shelf { shelf = nil }
        for c in coordinator.controllers.values { configureShelf(on: c) }
    }

    /// Quotes are fetched only when the market feature is on and something can show them: a wing or
    /// peek slot set to Market, a Market tile in the workspace, or a live rotating widget that cycles through it.
    static func marketNeeded(_ c: DisplayConfig, _ plan: WingPlan) -> Bool {
        guard c.extras.market else { return false }
        if usesWidget(.market, c) || WidgetCatalog.anyVisible(c, \.usesMarket) { return true }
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
                intro.fileDropped()
                expanded.show(.shelf)
                return true
            },
            targeted: { [weak self, weak c] on in
                guard on, let self else { return }
                self.expanded.show(.shelf)
                vm.send(.click)
                if let c { intro.fileArrived(on: c) }
            })
    }

    /// Real audio capture runs only when the setting is on and a visualizer wing is actually live.
    static func shouldCaptureAudio(_ c: DisplayConfig, _ plan: WingPlan) -> Bool {
        let vis = (plan.leftLive && plan.left == .visualizer) || (plan.rightLive && plan.right == .visualizer)
        return c.behavior.audioReactiveVisualizer && vis
    }

    /// What the rotating widget cycles through right now (see `WingPlanner.rotationItems`).
    func rotationItems() -> [WidgetKind] {
        WingPlanner.rotationItems(configured: config.behavior.rotationItems, plan: plan,
                                  agentsActive: config.extras.agents && runtime.agentsActive,
                                  agentsInRotation: config.extras.agentsInRotation)
    }

    static func dockHeight(_ c: DisplayConfig) -> CGFloat { c.behavior.tabPlacement == .dock ? 38 : 0 }

    /// Whether anything on screen can show media; if not, the media provider is stopped.
    static func usesMedia(_ c: DisplayConfig) -> Bool {
        let s = c.slots
        return s.leftWing.usesMedia || s.rightWing.usesMedia || s.peek.usesMedia || WidgetCatalog.anyVisible(c, \.usesMedia)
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
        coordinator.setSuppression(displays: fs, all: share || editMode.isActive)
        intro.refresh()
    }

    /// Re-derives wing widths, pinned stats demand and live-activity state.
    func refreshWings() {
        plan = WingPlanner.plan(config: config, state: runtime)
        stats.setPinned(WingPlanner.pinnedMetrics(plan, rotationItems: rotationItems()))
        market.configure(symbol: config.extras.marketSymbol)
        market.setEnabled(Self.marketNeeded(config, plan))
        audio.setActive(Self.shouldCaptureAudio(config, plan))
        // Rebuilding the content swaps every notch's view tree, so only do it when an input changed
        // (most refreshes are play/pause or timer ticks that leave the wing plan as it was).
        // A title or a waiting agent only resizes the wings, so they're left out: the wings glide instead of swapping views.
        var shown = plan; shown.titleWidth = 0; shown.agentWaiting = false
        var look = config; look.introStep = nil; look.pendingTips = []; look.userName = nil   // nothing drawn from these
        let key = ContentKey(config: look, plan: shown, hasShelf: shelf != nil, rotation: rotationItems())
        let rebuild = key != lastContentKey
        lastContentKey = key
        for c in coordinator.controllers.values {
            if rebuild { c.updateContent(contentFactory(for: c.displayID)) }
            applyLiveState(to: c)
        }
    }

    private struct ContentKey: Equatable {
        var config: DisplayConfig
        var plan: WingPlan
        var hasShelf: Bool
        var rotation: [WidgetKind]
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
            vm?.phase == .expanded && self?.expanded.currentTakesKeyboard == true
        }
        applyExpandedSize(c)
        c.viewModel.accentColor = media.accent
        c.viewModel.alertGlow = alertGlow
        syncArrival(c)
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

    private func applyExpandedSize(_ c: NotchWindowController) {
        let h = expanded.currentHeight.rawValue
        c.viewModel.setLayout { $0.expandedSize.height = h }
    }

    // MARK: Alert cards

    /// Shows `card` when the notch next expands, and peeks now so it's noticed. Hovering the peek
    /// expands straight onto the card.
    func presentCard(_ card: NotchCard, peekFor duration: TimeInterval) {
        offerCard(card, validFor: duration)
        coordinator.controllers.values.forEach { $0.viewModel.send(.transientPeek(duration: duration)) }
    }

    /// Shows `card` if the notch opens within `validFor` seconds (nil: until it next opens).
    /// Used by alerts that announce themselves in the wings.
    func offerCard(_ card: NotchCard, validFor: TimeInterval?) {
        expanded.card = card
        cardDeadline = validFor.flatMap { $0.isFinite ? Date().addingTimeInterval($0) : nil }
        cardShown = false
        syncArrival()
    }

    /// When an offered card goes stale if the notch hasn't opened (nil = it waits).
    private var cardDeadline: Date?
    /// The notch has opened (peeked for it, or expanded) since the card was offered. Only then
    /// does closing the notch retire the card: a peek that was already showing for something else
    /// (a track change) ending doesn't count.
    private var cardShown = false

    /// A notch is opening: drop a card whose alert has come and gone unnoticed.
    func notchOpening() {
        guard let card = expanded.card else { return }
        if let d = cardDeadline, d < Date() { expanded.card = nil; syncArrival(); return }
        if case .arrival = card {
            // Opening for a message or an agent that wants attention: the greeting steps aside and
            // waits. A peek (a new track) isn't seeing it either; `onPhaseChanged` marks it shown.
            if let kind = activity.current?.kind, [.message, .mail, .agent].contains(kind) {
                deferredArrival = card
                expanded.card = nil
            }
            return
        }
        cardShown = true
    }

    /// Every notch is back to rest: a card that was seen has had its moment.
    func notchClosed() {
        guard !coordinator.controllers.values.contains(where: { $0.viewModel.phase >= .peek }) else { return }
        commandTap.stop()
        if let d = deferredArrival {
            deferredArrival = nil
            // Something else may have been offered meanwhile; that wins.
            if expanded.card == nil { expanded.card = d; cardShown = false; syncArrival() }
            return
        }
        guard cardShown else { return }
        if keepArrival() { return }
        // A warning that took over the notch keeps its card until the user has looked at it:
        // the takeover falling back on its own doesn't count.
        guard alertGlow == nil || glowAcknowledged else { return }
        if expanded.card != nil { expanded.card = nil }
        cardDeadline = nil
        cardShown = false
        syncArrival()
    }

    // MARK: Morning card & Welcome back

    private var remindersAsked = false

    /// Builds the card from what's on hand (fetching the weather if it's stale, for at most a few
    /// seconds) and opens the notch onto it.
    func showArrival(_ kind: ArrivalCardKind, away: TimeInterval, log: AwayLog) async {
        guard let brief = await buildBrief(kind, away: away, log: log, now: Date()) else { return }
        // Let the displays settle after waking before opening the notch.
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        presentArrival(brief)
    }

    /// Says a quiet hello in the wings. The full greeting waits for the first hover (or a ⌘ tap
    /// while the hello is up), so nothing opens on its own.
    func presentArrival(_ brief: MorningBrief) {
        arrivalBails = 0
        deferredArrival = nil
        offerCard(.arrival(brief), validFor: Self.arrivalWaits(brief.kind))
        if anyExpanded { cardShown = true; arrivalOpenedAt = Date(); return }   // already looking at the notch
        activity.present(.hello(ArrivalHello(brief: brief, now: brief.asOf ?? Date())))
        commandTap.onTap = { [weak self] in self?.commandTapped() }
        commandTap.start()
    }

    /// How long an unopened greeting waits before it's stale.
    static func arrivalWaits(_ kind: ArrivalCardKind) -> TimeInterval { kind == .morning ? 2 * 3600 : 30 * 60 }
    /// After it has been seen, reopening the notch this soon shows it again, without the wake-up.
    static let arrivalRevisit: TimeInterval = 60

    private let commandTap = CommandTapWatcher()
    private var arrivalOpenedAt: Date?
    /// Times the greeting was left before it had played out.
    private var arrivalBails = 0
    /// The greeting, set aside while the notch is open for something else.
    private var deferredArrival: NotchCard?

    /// A greeting is on offer and hasn't been seen.
    var arrivalWaiting: Bool {
        guard case .arrival(let b)? = expanded.card, !b.settled else { return false }
        return cardDeadline.map { $0 > Date() } ?? true
    }

    private func syncArrival() { coordinator.controllers.values.forEach(syncArrival) }

    private func syncArrival(_ c: NotchWindowController) {
        c.viewModel.setOpensOnHover(arrivalWaiting)
        let sky: Bool
        if case .arrival? = expanded.card { sky = true } else { sky = false }
        if c.viewModel.hidesAccentGlow != sky { c.viewModel.hidesAccentGlow = sky }
    }

    /// The notch has fully opened on the greeting (nil display: tests).
    func arrivalOpened(on c: NotchWindowController?, at now: Date = Date()) {
        guard case .arrival(let b)? = expanded.card else { return }
        cardShown = true
        arrivalOpenedAt = now
        if case .hello? = activity.current { activity.dismiss() }
        guard let c, !b.settled, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let night = ArrivalHello.isNight(b.asOf ?? Date())
        c.viewModel.dawnGlow = (night ? GreetingColors.event : GreetingColors.sun).opacity(0.8)
        Task { [weak c] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            c?.viewModel.dawnGlow = nil
        }
    }

    /// The notch closed on the greeting. Left early: it plays again next time (once). Seen: it
    /// stays a little longer as a finished card, then the workspace is back. True = keep the card.
    private func keepArrival() -> Bool {
        guard case .arrival(var b)? = expanded.card, !b.settled, let opened = arrivalOpenedAt else { return false }
        let now = Date()
        if now.timeIntervalSince(opened) < WakeTimeline.seenAfter, arrivalBails == 0, arrivalWaiting {
            arrivalBails += 1
        } else {
            b.settled = true
            expanded.card = .arrival(b)
            cardDeadline = now.addingTimeInterval(Self.arrivalRevisit)
        }
        cardShown = false
        syncArrival()
        return true
    }

    /// ⌘ tapped while the greeting is on offer: open it on the display being used, or close it.
    func commandTapped() {
        let all = coordinator.controllers.values.filter { !$0.isSuppressed }
        if let open = all.first(where: { $0.viewModel.phase == .expanded }) {
            open.viewModel.send(.collapseNow)
            return
        }
        guard arrivalWaiting else { commandTap.stop(); return }
        let pointer = NSEvent.mouseLocation
        let target = all.first { $0.metrics.screenFrame.contains(pointer) } ?? all.first
        target?.viewModel.send(.transientExpand(duration: 12))
    }

    /// The name greetings use: the one given, or else the Mac account's.
    var greetingName: String? { GreetingName.resolve(saved: configStore.config.userName, account: NSFullUserName()) }

    func buildBrief(_ kind: ArrivalCardKind, away: TimeInterval, log: AwayLog, now: Date) async -> MorningBrief? {
        let e = config.extras
        var b = MorningBrief(kind: kind, title: "Welcome back", subtitle: "You were away \(ArrivalLogic.durationText(away))")
        if kind == .morning {
            let greeting = ArrivalLogic.greeting(at: now)
            b.title = GreetingName.greet(greeting, greetingName)
            b.subtitle = now.formatted(.dateTime.weekday(.wide).month(.wide).day())
            if e.weather {
                await withTaskGroup(of: Void.self) { g in
                    g.addTask { await self.weather.refreshReportIfStale() }
                    g.addTask { try? await Task.sleep(nanoseconds: 4_000_000_000) }
                    await g.next(); g.cancelAll()
                }
                b.weather = MorningBriefBuilder.weather(weather.report)
            }
            if e.morningReminders, let due = await reminders.dueBy(MorningBriefBuilder.endOfDay(now, dayStartHour: e.dayStartHour)) {
                b.remindersDue = due
            }
            b.batteryPercent = MorningBriefBuilder.battery(BatterySampler.sample(includeHealth: false),
                                                           lowAt: e.lowBatteryLevels.max() ?? 20)
        }
        if e.calendar {
            b.calendar = MorningBriefBuilder.calendar(calendar.events, now: now, dayStartHour: e.dayStartHour, kind: kind)
        }
        b.recap = log.items
        b.moments = log.moments
        b.away = away
        // Welcome back with nothing missed and nothing coming up isn't worth opening the notch for.
        if kind == .welcomeBack, b.recap.isEmpty, b.calendar == nil { return nil }
        return b
    }

    // MARK: Weather alerts

    /// Warnings peek (amber) or stay up until seen (red, optionally with a sound); expanding shows
    /// the full text. Watches and advisories never peek: they're listed from the expanded view.
    func announceWeather(_ alert: WeatherAlert, level: WeatherAlertLevel, change: WeatherAlertChange) {
        let e = config.extras
        guard e.weather, e.severeWeatherAlerts, level > .advisory || change == .cancelled && level > .advisory else { return }
        if change != .cancelled { arrival.record(.weather(event: alert.event)) }
        // An all-clear must not bring the old warning back once it has been read.
        if change == .cancelled, activity.waiting(.weatherAlert) { activity.dismiss() }
        if change != .cancelled { announcedWeather.insert(alert.id) }
        let a = TransientActivity.weatherAlert(event: alert.event, level: level, change: change, until: alert.until)
        activity.present(a)
        let others = change == .cancelled ? [] : weather.activeAlerts.filter { $0.id != alert.id && !alert.references.contains($0.id) }
        if change == .cancelled {
            expanded.weatherView = .summary
            glowAlertIDs.subtract(alert.references + [alert.id])
            if glowAlertIDs.isEmpty { alertGlow = nil }
        }
        if let plan = WeatherTakeover.plan(level: level, change: change, enabled: e.severeWeatherTakeover) {
            takeOver(with: .weather(WeatherService.worstFirst([alert] + others)), plan: plan, alertID: alert.id)
        } else {
            offerCard(.weather(WeatherService.worstFirst([alert] + others)), validFor: a.duration)
        }
        if level == .extreme, change != .cancelled, e.severeWeatherSound { NSSound(named: "Sosumi")?.play() }
    }

    /// Real alerts announced and not yet over.
    private var announcedWeather: Set<String> = []

    /// Warnings run out without a message saying so. When the last announced one is gone, take down
    /// what would otherwise wait for the pointer: the wings, the glow, and a notch left open.
    func weatherChanged(_ active: [WeatherAlert]) {
        guard !announcedWeather.isEmpty else { return }
        let alive = Set(active.flatMap { [$0.id] + $0.references })
        guard announcedWeather.isDisjoint(with: alive) else { return }
        announcedWeather = []
        if case .weatherAlert(_, _, let change, _) = activity.current, change != .cancelled { activity.dismiss() }
        guard case .weather = expanded.card, alertGlow != nil else { return }
        resetCards()
        alertGlow = nil
        coordinator.controllers.values.filter { !$0.viewModel.isHovering }.forEach { $0.viewModel.send(.collapseNow) }
    }

    // MARK: Attention (severe weather takeover)

    /// The glow around every notch; set on each display's view model.
    private(set) var alertGlow: AlertGlow? {
        didSet {
            guard alertGlow != oldValue else { return }
            coordinator.controllers.values.forEach { $0.viewModel.alertGlow = alertGlow }
            intro.refresh()
            if alertGlow == nil { glowAlertIDs = []; glowAcknowledged = false; glowPulseTask?.cancel() }
        }
    }
    private var glowAlertIDs: Set<String> = []
    private var glowAcknowledged = false
    private var glowPulseTask: Task<Void, Never>?

    /// Opens every notch onto `card` and lights the glow. A tornado warning stays open until the
    /// pointer has come and gone; the glow then clears when the notch closes.
    private func takeOver(with card: NotchCard, plan: WeatherTakeover.Plan, alertID: String) {
        offerCard(card, validFor: nil)
        coordinator.controllers.values.forEach { $0.viewModel.send(.transientExpand(duration: plan.expandFor)) }
        glowAlertIDs.insert(alertID)
        glowAcknowledged = false
        alertGlow = WeatherTakeover.merge(alertGlow, plan.glow)
        glowPulseTask?.cancel()
        glowPulseTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(plan.pulseFor * 1_000_000_000))
            guard !Task.isCancelled, let self, self.alertGlow != nil else { return }
            self.alertGlow?.pulsing = false
        }
    }

    /// The pointer reached the notch: the user has seen it. Stop pulsing; clear once it closes.
    private func glowSeen() {
        guard alertGlow != nil else { return }
        glowAcknowledged = true
        alertGlow?.pulsing = false
    }

    private func glowMaybeDone() {
        guard glowAcknowledged, !coordinator.controllers.values.contains(where: { $0.viewModel.phase >= .peek }) else { return }
        alertGlow = nil
    }

    func clearAlertGlow() { alertGlow = nil }

    /// Drops any card and its bookkeeping (dev Clear everything, or alerts that are over).
    func resetCards() {
        expanded.card = nil
        cardDeadline = nil
        cardShown = false
        deferredArrival = nil
        commandTap.stop()
        syncArrival()
    }

    // MARK: Messages & mail alerts

    private var anyExpanded: Bool { coordinator.controllers.values.contains { $0.viewModel.phase == .expanded } }

    private func announce(_ thread: ChatThread, _ msg: ChatMessage) {
        let e = config.extras
        if e.messages { arrival.record(.message(from: thread.title)) }
        guard e.messages, e.messageAlerts else { return }
        activity.present(.message(from: thread.title, text: e.alertPreviews ? msg.preview : nil,
                                  avatar: thread.avatar, isGroup: thread.isGroup))
        messages.focusID = thread.id
        // Clicking the alert opens straight onto the conversation.
        if !anyExpanded { expanded.show(.messages) }
    }

    private func announce(_ item: MailItem) {
        let e = config.extras
        if e.mail { arrival.record(.mail(from: item.sender)) }
        guard e.mail, e.mailAlerts else { return }
        activity.present(.mail(from: item.sender, subject: e.alertPreviews ? item.subject : nil))
        mail.focusID = item.id
        if !anyExpanded { expanded.show(.mail) }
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
