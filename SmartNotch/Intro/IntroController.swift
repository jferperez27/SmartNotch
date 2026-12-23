import AppKit
import Combine
import CoreBluetooth
import SwiftUI

/// What the introduction asks you to look at, drawn as a ring around the real thing.
enum IntroAim: Equatable { case notch, page(String), otherPages, lock, tile }

/// Features offered on the "add to your notch" step. Each asks macOS for permission when switched on.
enum IntroExtra: CaseIterable {
    case calendar, weather, airPods

    var setting: WritableKeyPath<DisplayConfig, Bool> {
        switch self {
        case .calendar: return \.extras.calendar
        case .weather: return \.extras.weather
        case .airPods: return \.extras.bluetoothActivity
        }
    }
}

/// Runs the introduction (`IntroFlow`) on the real notch, with a caption hanging below it, and the two
/// tips that come later. Nothing here runs, and no window exists, unless one of them is showing.
@MainActor
final class IntroController: ObservableObject {
    enum Showing: Equatable { case caption, farewell, tip(IntroTip) }

    /// Nil while the introduction isn't running.
    @Published private(set) var flow: IntroFlow?
    @Published private(set) var facts = IntroFacts()
    @Published private(set) var showing: Showing?
    @Published var typedName = ""
    /// Switches macOS said no to.
    @Published private(set) var denied: Set<IntroExtra> = []

    private unowned let context: AppContext
    private var store: ConfigStore { context.configStore }
    /// Shown again on request: nothing is saved but a finished replay's tips and a new name.
    private var replaying = false
    private var asked: Set<IntroExtra> = []
    private var pageBefore = ""
    private weak var anchor: NotchWindowController?
    private var panel: IntroPanel?
    private var size = CGSize(width: 480, height: 170)
    private let wakeUp = WakeUpController()
    private var bag = Set<AnyCancellable>()
    private var anchorBag: AnyCancellable?
    private var advanceTask: Task<Void, Never>?
    private var leaveTask: Task<Void, Never>?
    private var hideTask: Task<Void, Never>?
    private var musicTask: Task<Void, Never>?
    private var bluetoothTask: Task<Void, Never>?

    init(context: AppContext) { self.context = context }

    var isRunning: Bool { flow != nil }

    // MARK: Start and finish

    /// At launch, once the notches exist.
    func startIfNeeded() {
        let c = store.config
        guard let step = IntroStart.step(onboarded: c.onboarded, savedStep: c.introStep, hadSettings: store.hadFile) else {
            if !c.onboarded { store.edit { $0.onboarded = true } }
            return
        }
        begin(at: step)
    }

    /// From Settings or the menu bar: from the top, whatever happened before.
    func start(at step: IntroStep = .hello) { begin(at: step.rawValue) }

    private func begin(at step: String) {
        hideTask?.cancel()
        if flow != nil { leave() }
        flow = nil
        wakeUp.finish(fading: false)
        replaying = store.config.onboarded
        typedName = store.config.userName ?? ArrivalLogic.firstName(NSFullUserName()) ?? ""
        denied = []; asked = []
        anchor = pickAnchor()
        readFacts()
        let flow = IntroFlow(facts: facts, resumingAt: step)
        self.flow = flow
        watch()
        guard flow.step == .hello, let c = anchor, !c.isSuppressed, !paused,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            showing = .caption
            enter()
            return
        }
        // It wakes up first. Saved now, so quitting halfway through still counts as never introduced.
        if !replaying { store.edit { $0.introStep = IntroStep.hello.rawValue } }
        showing = nil
        refresh()
        wakeUp.play(on: c, wing: Self.hello("Hello").wingWidth) { [weak self] in
            guard let self, self.flow != nil else { return }
            enter()
            advanceTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 550_000_000)
                guard !Task.isCancelled, let self else { return }
                showing = .caption
                refresh()
            }
        }
    }

    func next() {
        if flow?.step == .name {
            let name = GreetingName.clean(typedName)
            store.edit { $0.userName = name }
            send(.next)
            say(GreetingName.greet("Hello", context.greetingName))
            return
        }
        send(.next)
    }

    func back() { send(.back) }
    func skip() { end(skipped: true) }

    private func send(_ event: IntroFlow.Event) {
        guard var f = flow else { return }
        let outcome = f.handle(event)
        switch outcome {
        case .none: return
        case .finished: end(skipped: false)
        case .stageChanged: flow = f; stageChanged()
        case .moved:
            leave()
            flow = f
            enter()
        }
    }

    private func end(skipped: Bool) {
        guard flow != nil else { return }
        leave()
        flow = nil
        bag = []
        if !replaying || !skipped {
            store.edit {
                $0.onboarded = true
                $0.introStep = nil
                $0.pendingTips = IntroTip.allCases.map(\.rawValue)
            }
        }
        if skipped, !replaying {
            showing = .farewell
            announce("\(IntroCopy.skippedTitle). \(IntroCopy.skippedBody)")
            hide(after: 5)
        } else {
            showing = nil
        }
        refresh()
        musicChanged(playing: context.media.isPlaying)
    }

    // MARK: Steps

    private func enter() {
        guard let step = flow?.step else { return }
        readFacts()
        if !replaying { store.edit { $0.introStep = step.rawValue } }
        let vm = anchor?.viewModel
        switch step {
        case .hello: say("Hello")
        case .open:
            unlock()
            vm?.send(.setHeld(false))
            vm?.send(.collapseNow)
        case .page:
            // The page to click must not be the one already showing.
            if let music = musicPage, context.expanded.currentPage?.id == music.id,
               let other = context.expanded.pages.first(where: { $0.id != music.id }) { context.expanded.select(other.id) }
            pageBefore = context.expanded.currentPage?.id ?? ""
        case .lock: unlock()
        case .arrange:
            if let p = context.expanded.pages.first(where: { $0.items.count > 1 }) { context.expanded.select(p.id) }
        case .add, .name, .done: break
        }
        if !step.holdsNotchOpen { vm?.send(.setHeld(false)) }
        announce(step == .name ? IntroCopy.title(step, .waiting, facts)
                               : IntroCopy.title(step, .waiting, facts) + ". " + IntroCopy.body(step, .waiting, facts))
        refresh()
        // The keyboard is taken only because a button here was just pressed.
        if step == .name, panel?.isVisible == true { panel?.makeKey() }
    }

    /// Undoes what the current step set up.
    private func leave() {
        advanceTask?.cancel(); leaveTask?.cancel(); bluetoothTask?.cancel()
        panel?.giveUpKeyboard()
        setAim(nil)
        guard let step = flow?.step else { return }
        if step == .hello, case .hello? = context.activity.current { context.activity.dismiss() }
        if step == .lock { unlock() }
        if step == .add, context.expanded.card == .introAdd { context.expanded.card = nil }
        anchor?.viewModel.send(.setHeld(false))
    }

    private func stageChanged() {
        guard let f = flow else { return }
        let body = IntroCopy.body(f.step, f.stage, facts)
        announce(f.stage == .midway ? body : IntroCopy.title(f.step, f.stage, facts))
        leaveTask?.cancel()
        if f.stage == .midway {
            // Locked from the keyboard, or by "Do it for me": there's no pointer to move away.
            leaveTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard !Task.isCancelled, let self, self.anchor?.viewModel.isHovering != true else { return }
                self.pointerLeft()
            }
        } else if f.stage == .succeeded {
            advanceTask?.cancel()
            advanceTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 2_800_000_000)
                guard !Task.isCancelled else { return }
                self?.send(.next)
            }
            // From here only the lock holds the notch, so clicking it really does let go.
            if f.step == .lock { anchor?.viewModel.send(.setHeld(false)) }
        }
        refresh()
    }

    /// Does the current step's gesture, for anyone who can't or would rather watch.
    func doItForMe() {
        guard let f = flow, f.stage == .waiting, !paused, let c = anchor else { return }
        switch f.step {
        case .open: c.viewModel.send(.transientExpand(duration: 6))
        case .page:
            let e = context.expanded
            if let id = (musicPage ?? e.pages.first { $0.id != pageBefore })?.id { withAnimation(.easeOut(duration: 0.2)) { e.select(id) } }
        case .lock: context.lock.setLocked(true, display: c.displayID)
        case .arrange: context.enterEditMode(display: c.displayID)
        default: break
        }
    }

    // MARK: What the notch reports

    func phaseChanged(_ c: NotchWindowController, to phase: NotchPhase) {
        guard c === anchor else { return }
        if phase == .expanded {
            if !paused { send(.opened) }
            if showing == .tip(.music) {
                dismissTip()
                if context.expanded.card == nil { context.expanded.openFull(.nowPlaying) }
            }
        } else {
            if showing == .tip(.shelf) { dismissTip() }
            // Something let go of the notch (its menu closed): bring it back, once this change is done.
            if holdsOpen { DispatchQueue.main.async { [weak self] in self?.refresh() } }
        }
    }

    func hoverChanged(_ c: NotchWindowController, inside: Bool) {
        if c === anchor, !inside { pointerLeft() }
    }

    private func pointerLeft() {
        guard let c = anchor, context.lock.isLocked(c.displayID) else { return }
        send(.pointerLeft)
    }

    func editingChanged(active: Bool) {
        if !active { send(.editingEnded) }
        refresh()
    }

    private func watch() {
        bag = []
        context.expanded.objectWillChange.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                if paused != wasPaused { refresh() }
                guard let id = context.expanded.currentPage?.id, context.expanded.card == nil, id != pageBefore else { return }
                send(.pageChanged)
            }.store(in: &bag)
        context.lock.objectWillChange.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, let c = anchor else { return }
                send(context.lock.isLocked(c.displayID) ? .locked : .unlocked)
            }.store(in: &bag)
        context.calendar.$access.sink { [weak self] in if $0 == .denied { self?.refusedIfAsked(.calendar) } }.store(in: &bag)
        context.weather.$status.sink { [weak self] in if $0 == .locationDenied { self?.refusedIfAsked(.weather) } }.store(in: &bag)
    }

    // MARK: Switches

    func isOn(_ extra: IntroExtra) -> Bool { store.config[keyPath: extra.setting] }

    func set(_ extra: IntroExtra, on: Bool) {
        denied.remove(extra)
        if on { asked.insert(extra) } else { asked.remove(extra) }
        store.edit { $0[keyPath: extra.setting] = on }
        objectWillChange.send()
        bluetoothTask?.cancel()
        // Bluetooth has no "denied" event, so look until macOS's question has been answered.
        guard extra == .airPods, on, context.activity.source(for: .bluetooth) is BluetoothActivitySource else { return }
        bluetoothTask = Task { [weak self] in
            for _ in 0..<120 {
                switch CBManager.authorization {
                case .denied, .restricted: self?.refusedIfAsked(.airPods); return
                case .allowedAlways: return
                default: try? await Task.sleep(nanoseconds: 500_000_000)
                }
                if Task.isCancelled { return }
            }
        }
    }

    /// The services report from inside a change they're still making, so answer on the next turn.
    private func refusedIfAsked(_ extra: IntroExtra) {
        DispatchQueue.main.async { [weak self] in
            if self?.asked.contains(extra) == true { self?.refused(extra) }
        }
    }

    /// macOS said no: the switch goes back off and says where to change that.
    func refused(_ extra: IntroExtra) {
        asked.remove(extra)
        denied.insert(extra)
        store.edit { $0[keyPath: extra.setting] = false }
        announce("macOS said no. You can change that in System Settings.")
    }

    // MARK: Tips

    /// The first time something plays (once the new-track peek has gone), say what it is.
    func musicChanged(playing: Bool) {
        musicTask?.cancel()
        guard playing, store.config.pendingTips.contains(IntroTip.music.rawValue) else { return }
        musicTask = Task { [weak self] in
            while true {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled, let self else { return }
                let c = self.pickAnchor()
                let busy = (c?.viewModel.phase ?? .expanded) >= .peek || self.context.activity.current != nil
                    || self.context.editMode.isActive || self.showing != nil
                if !busy, self.show(.music, on: c) { return }
            }
        }
    }

    /// A file is being dragged onto the notch.
    func fileArrived(on c: NotchWindowController) { show(.shelf, on: c) }
    func fileDropped() { if showing == .tip(.shelf) { dismissTip() } }

    @discardableResult
    private func show(_ tip: IntroTip, on c: NotchWindowController?) -> Bool {
        guard let c, IntroTip.canShow(tip, pending: store.config.pendingTips, introRunning: isRunning,
                                      alertShowing: context.alertGlow != nil || context.expanded.card != nil,
                                      notchHidden: c.isSuppressed || tip == .music && Self.isFullscreen(c.displayID)) else { return false }
        store.edit { $0.pendingTips.removeAll { $0 == tip.rawValue } }
        anchor = c
        showing = .tip(tip)
        announce("\(tip.title). \(tip.body)")
        refresh()
        if tip == .music { hide(after: 8) } else { hideTask?.cancel() }
        return true
    }

    private static func isFullscreen(_ display: CGDirectDisplayID) -> Bool {
        FullscreenDetector.fullscreenDisplays(windows: FullscreenDetector.currentWindows(), screens: NSScreen.screens.map(ScreenInfo.init),
                                              primaryHeight: NSScreen.screens.first?.frame.height ?? 0,
                                              ignoringPID: ProcessInfo.processInfo.processIdentifier).contains(display)
    }

    func dismissTip() {
        hideTask?.cancel()
        guard flow == nil else { return }
        showing = nil
        refresh()
    }

    private func hide(after seconds: Double) {
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
            if !Task.isCancelled { self?.dismissTip() }
        }
    }

    // MARK: The notch

    private var musicPage: WorkspacePage? {
        context.expanded.pages.first { $0.items.contains { $0.widget == .nowPlaying && $0.size == .full } }
    }

    private func readFacts() {
        facts = IntroFacts(hasNotch: anchor.map { !$0.metrics.isSynthetic } ?? true,
                           hoverOpens: store.config.behavior.hover.hoverExpands,
                           pageCount: context.expanded.pages.count, asksForMusic: musicPage != nil,
                           musicPlaying: context.media.isPlaying)
    }

    /// The Mac's own screen, else the main display.
    private func pickAnchor() -> NotchWindowController? {
        let all = context.coordinator.controllers
        return all.values.first { !$0.metrics.isSynthetic } ?? all[CGMainDisplayID()] ?? all.values.first
    }

    /// A weather warning has the notch: the introduction waits until it's over.
    private var paused: Bool {
        if context.alertGlow != nil { return true }
        if case .weather? = context.expanded.card { return true }
        return false
    }

    private var wasPaused = false

    private var holdsOpen: Bool {
        guard let f = flow, !paused, !context.editMode.isActive else { return false }
        return f.step.holdsNotchOpen && !(f.step == .lock && f.stage == .succeeded)
    }

    private func say(_ words: String) { context.activity.present(.hello(Self.hello(words))) }

    private static func hello(_ words: String) -> ArrivalHello {
        var hello = ArrivalHello(brief: MorningBrief(kind: .morning, title: words, subtitle: ""), now: Date())
        hello.night = false
        hello.offersMore = false
        hello.awake = true
        return hello
    }

    private func unlock() {
        guard let c = anchor, context.lock.isLocked(c.displayID) else { return }
        context.lock.setLocked(false, display: c.displayID)
        c.viewModel.send(.setPinned(false))
    }

    private var aim: IntroAim? {
        guard let f = flow, f.stage == .waiting, !paused else { return nil }
        switch f.step {
        case .open: return .notch
        case .page: return musicPage.map { .page($0.id) } ?? .otherPages
        case .lock: return .lock
        case .arrange: return .tile
        default: return nil
        }
    }

    private func setAim(_ aim: IntroAim?) {
        if context.expanded.introAim != aim { context.expanded.introAim = aim }
        for c in context.coordinator.controllers.values {
            let on = aim == .notch && c === anchor
            if c.viewModel.aimed != on { c.viewModel.aimed = on }
        }
    }

    // MARK: The caption's window

    /// Brings the notch and the caption in line with the current step. Called whenever either may
    /// have drifted: displays come and go, alerts take over, edit mode opens.
    func refresh() {
        if paused { wakeUp.finish(fading: false) } else { wakeUp.checkNotch(in: context.coordinator.controllers) }
        if showing != nil, anchor == nil || !context.coordinator.controllers.values.contains(where: { $0 === anchor }) {
            anchor = pickAnchor()
        }
        wasPaused = paused
        setAim(aim)
        guard showing != nil, let c = anchor, !c.isSuppressed, !(paused && flow != nil) else {
            if paused, flow != nil { anchor?.viewModel.send(.setHeld(false)) }
            panel?.orderOut(nil)
            anchorBag = nil
            if showing == nil { panel?.contentView = nil; panel = nil }
            return
        }
        if holdsOpen {
            if flow?.step == .add, context.expanded.card == nil { context.offerCard(.introAdd, validFor: nil) }
            c.viewModel.send(.transientExpand(duration: .infinity))
            c.viewModel.send(.setHeld(true))
        }
        let isNew = panel?.isVisible != true
        let p = panel ?? makePanel()
        p.sharingType = context.coordinator.excludeFromCapture ? .none : .readOnly
        anchorBag = c.viewModel.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.place(animated: true) }
        place(animated: !isNew)
        if isNew {
            p.alphaValue = 0
            p.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { $0.duration = 0.25; p.animator().alphaValue = 1 }
        }
    }

    private func makePanel() -> IntroPanel {
        let p = IntroPanel(size: size)
        p.takesKeyboard = { [weak self] in self?.flow?.step == .name && self?.showing == .caption }
        let host = NotchHostingView(rootView: IntroOverlayView(model: self))
        host.sizingOptions = []
        p.contentView = host
        panel = p
        return p
    }

    /// The caption's own size (shadow included), measured as it's drawn.
    func resized(_ new: CGSize) {
        guard new != size, new.width > 0 else { return }
        size = new
        place(animated: false)
    }

    private var placed = CGRect.zero

    private func place(animated: Bool) {
        guard let c = anchor, let panel else { return }
        let vm = c.viewModel, l = vm.layout
        var below = l.bodySize(for: vm.shapePhase).height + l.accessoryHeight(for: vm.shapePhase)
        if vm.shapePhase == .wings, l.lyricsStrip > 0 { below += l.lyricsStrip + NotchLayout.lyricsPillGap }
        let top = c.metrics.screenFrame.maxY - below - IntroOverlayView.gap + IntroOverlayView.margin
        let frame = CGRect(x: (c.metrics.notchRect.midX - size.width / 2).rounded(), y: (top - size.height).rounded(),
                           width: size.width, height: size.height)
        guard frame != placed || panel.frame != frame else { return }
        let sameTarget = frame == placed
        placed = frame
        if animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            guard !sameTarget else { return }   // already on its way
            NSAnimationContext.runAnimationGroup {
                $0.duration = 0.4
                $0.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 1.15, 0.45, 1)
                panel.animator().setFrame(frame, display: true)
            }
        } else {
            panel.setFrame(frame, display: true)
        }
    }

    private func announce(_ text: String) {
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}

/// Holds the caption or a tip. Never activates SmartNotch, and takes the keyboard only for the name.
final class IntroPanel: NSPanel {
    var takesKeyboard: () -> Bool = { false }

    init(size: CGSize) {
        super.init(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = NotchPanel.levelAboveMenuBar
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        canHide = false
        appearance = NSAppearance(named: .darkAqua)
        title = "Introduction"
    }

    override var canBecomeKey: Bool { takesKeyboard() }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    /// Hands the keyboard back to whatever app you were in.
    func giveUpKeyboard() {
        guard isKeyWindow else { return }
        makeFirstResponder(nil)
        orderOut(nil)
        orderFrontRegardless()
    }
}
