import SwiftUI

extension ConfigStore {
    func binding<T>(_ keyPath: WritableKeyPath<DisplayConfig, T>) -> Binding<T> {
        Binding(get: { self.config[keyPath: keyPath] }, set: { v in self.edit { $0[keyPath: keyPath] = v } })
    }
}

// MARK: Pages

/// Settings are grouped by what someone wants to do ("change what the notch shows",
/// "turn lyrics on"), not by how the config file is laid out.
enum SettingsPage: String, CaseIterable, Identifiable, Hashable {
    case layout, appearance, interaction, visibility
    case music, widgets, activities, weather, communication, agents
    case general

    var id: String { rawValue }

    static let groups: [(title: String, pages: [SettingsPage])] = [
        ("Notch", [.layout, .appearance, .interaction, .visibility]),
        ("Features", [.music, .widgets, .activities, .weather, .communication, .agents]),
        ("App", [.general]),
    ]

    var title: String {
        switch self {
        case .layout: return "Layout"
        case .appearance: return "Appearance"
        case .interaction: return "Hover & Click"
        case .visibility: return "When & Where"
        case .music: return "Music & Lyrics"
        case .widgets: return "Widgets"
        case .activities: return "Live Activities"
        case .weather: return "Weather"
        case .communication: return "Messages & Mail"
        case .agents: return "AI Agents"
        case .general: return "General"
        }
    }

    var summary: String {
        switch self {
        case .layout: return "Choose what appears beside and inside the notch"
        case .appearance: return "Style, colors and artwork"
        case .interaction: return "How the notch responds to the pointer"
        case .visibility: return "Which displays show the notch, and when it hides"
        case .music: return "Lyrics, track announcements and the visualizer"
        case .widgets: return "Shelf, calendar, timer, mirror, market and rotating info"
        case .activities: return "Brief pop-ups when something on your Mac changes"
        case .weather: return "Severe-weather alerts, rain soon and today's forecast"
        case .communication: return "Read and reply to iMessages and Gmail from the notch"
        case .agents: return "Follow AI coding agents from the notch"
        case .general: return "Startup, updates and your configuration file"
        }
    }

    var symbol: String {
        switch self {
        case .layout: return "rectangle.3.group"
        case .appearance: return "paintbrush.fill"
        case .interaction: return "cursorarrow.rays"
        case .visibility: return "eye.fill"
        case .music: return "music.note"
        case .widgets: return "square.grid.2x2.fill"
        case .activities: return "bolt.fill"
        case .weather: return "cloud.sun.fill"
        case .communication: return "bubble.left.and.text.bubble.right.fill"
        case .agents: return "sparkles"
        case .general: return "gearshape.fill"
        }
    }

    var tint: Color {
        switch self {
        case .layout: return .blue
        case .appearance: return .purple
        case .interaction: return .teal
        case .visibility: return .indigo
        case .music: return .pink
        case .widgets: return .orange
        case .activities: return .yellow
        case .weather: return .cyan
        case .communication: return .green
        case .agents: return .mint
        case .general: return .gray
        }
    }

    /// Extra words people might search for, so search finds a page by the setting, not just its name.
    private var keywords: String {
        switch self {
        case .layout: return "preset wings slots peek widget tabs expanded order drag ambient monitor minimal custom"
        case .appearance: return "ambient mode always visible strip balance symmetric accent color album art size tab buttons dock inline"
        case .interaction: return "hover expand peek collapse delay timing haptic tap lock button"
        case .visibility: return "displays monitors external pill fullscreen screen sharing hide playing recording"
        case .music:
            let words = "lyrics lrclib strip pill track title song toast visualizer audio screen recording"
            return words
        case .widgets: return "shelf files calendar event meeting join zoom teams meet webex reminder timer pomodoro mirror camera market stocks symbol quote rotating rotation"
        case .activities: return "charger battery charging low battery thermal throttling hot temperature memory pressure morning card welcome back greeting day start reminders recap wifi wi-fi network vpn volume brightness bluetooth headphones focus do not disturb"
        case .weather: return "weather forecast temperature rain severe tornado thunderstorm flood warning watch advisory national weather service location city zip"
        case .communication: return "imessage messages sms text chat reply gmail email mail inbox google oauth notifications full disk access contacts"
        case .agents: return "claude code ai agent progress hooks alerts"
        case .general: return "launch login startup updates version configuration file reset defaults introduction intro tutorial setup welcome stats polling interval"
        }
    }

    func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return true }
        let haystack = "\(title) \(summary) \(keywords)".lowercased()
        return q.split(separator: " ").allSatisfy { haystack.contains($0) }
    }
}

struct SettingsView: View {
    let context: AppContext
    @ObservedObject var store: ConfigStore
    @State private var page: SettingsPage?
    @State private var query = ""

    init(context: AppContext, initialPage: SettingsPage = .layout) {
        self.context = context
        store = context.configStore
        _page = State(initialValue: initialPage)
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $page) {
                ForEach(SettingsPage.groups, id: \.title) { group in
                    let pages = group.pages.filter { $0.matches(query) }
                    if !pages.isEmpty {
                        Section(group.title) {
                            ForEach(pages) { p in SidebarRow(page: p).tag(p) }
                        }
                    }
                }
            }
            .searchable(text: $query, placement: .sidebar, prompt: "Search")
            .navigationSplitViewColumnWidth(210)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            let current = page ?? .layout
            detail(for: current)
                .id(current)
        }
        // Set on the AppKit window directly: bridged through SwiftUI, only the subtitle arrives
        // and the window reads "Untitled".
        .background(WindowTitle(title: (page ?? .layout).title, subtitle: (page ?? .layout).summary))
        .frame(width: 900, height: 660)
        .onChange(of: query) { _, q in
            let hits = SettingsPage.allCases.filter { $0.matches(q) }
            if let page, hits.contains(page) { return }
            if let first = hits.first { page = first }
        }
    }

    @ViewBuilder
    private func detail(for page: SettingsPage) -> some View {
        switch page {
        case .layout: LayoutSettingsView(store: store, openEditor: { context.enterEditMode() })
        case .appearance: AppearanceSettingsView(store: store)
        case .interaction: InteractionSettingsView(store: store)
        case .visibility: VisibilitySettingsView(store: store)
        case .music: MusicSettingsView(store: store)
        case .widgets: WidgetsSettingsView(store: store)
        case .activities: ActivitiesSettingsView(store: store)
        case .weather: WeatherSettingsView(store: store, weather: context.weather)
        case .communication: CommunicationSettingsView(store: store, messages: context.messages, mail: context.mail)
        case .agents: AgentsSettingsView(store: store)
        case .general: GeneralSettingsView(store: store, updates: context.updates, replayIntro: { context.intro.start() },
                                                showUpdate: { context.updateWindow.show(check: $0) })
        }
    }
}

struct SidebarRow: View {
    let page: SettingsPage
    var body: some View {
        Label {
            Text(page.title)
        } icon: {
            Image(systemName: page.symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(page.tint.gradient))
        }
        .padding(.vertical, 2)
    }
}

// MARK: Shared building blocks

/// A feature switch with an icon, a one-line explanation and (optionally) the system
/// permission it will ask for. Its own options only appear while it is on.
struct FeatureToggle<Options: View>: View {
    let title: String
    let detail: String
    let symbol: String
    var permission: String? = nil
    @Binding var isOn: Bool
    @ViewBuilder var options: () -> Options

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 14))
                    .foregroundStyle(isOn ? Color.accentColor : .secondary)
                    .frame(width: 22)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let permission {
                        Label(permission, systemImage: "hand.raised.fill")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
        if isOn { options().padding(.leading, 32) }
    }
}

extension FeatureToggle where Options == EmptyView {
    init(title: String, detail: String, symbol: String, permission: String? = nil, isOn: Binding<Bool>) {
        self.init(title: title, detail: detail, symbol: symbol, permission: permission, isOn: isOn) { EmptyView() }
    }
}

struct ValueSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double? = nil
    let format: (Double) -> String

    var body: some View {
        HStack {
            Text(title)
            if let step { Slider(value: $value, in: range, step: step) } else { Slider(value: $value, in: range) }
            Text(format(value)).monospacedDigit().foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
        }
    }
}

struct Footnote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: Layout (preview + preset + slots + tabs)

struct WidgetChip: View {
    let kind: WidgetKind
    var body: some View {
        Label(kind.title, systemImage: kind.symbol)
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(.quaternary))
    }
}

struct SlotTarget: View {
    let title: String
    @Binding var kind: WidgetKind
    @State private var targeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack {
                WidgetChip(kind: kind)
                Spacer(minLength: 0)
                Menu {
                    ForEach(WidgetKind.allCases) { w in Button { kind = w } label: { Label(w.title, systemImage: w.symbol) } }
                } label: { Image(systemName: "chevron.up.chevron.down").font(.caption) }
                .menuStyle(.borderlessButton).fixedSize()
            }
            .padding(8)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(targeted ? Color.accentColor : Color.secondary.opacity(0.3),
                              style: StrokeStyle(lineWidth: targeted ? 2 : 1, dash: targeted ? [] : [4])))
        }
        .dropDestination(for: String.self) { items, _ in
            guard let k = items.first.flatMap(WidgetKind.init(rawValue:)) else { return false }
            kind = k
            return true
        } isTargeted: { targeted = $0 }
    }
}

struct LayoutSettingsView: View {
    @ObservedObject var store: ConfigStore
    var openEditor: () -> Void = {}
    @StateObject private var preview = NotchPreviewModel(notch: CGSize(width: 208, height: 37))

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                NotchPreview(model: preview)
                    .frame(maxWidth: .infinity)

                step(1, "Start from a preset", "A ready-made arrangement. Changing anything below switches to Custom.") {
                    Picker("Preset", selection: Binding(get: { store.config.preset }, set: { store.apply(preset: $0) })) {
                        ForEach(DisplayConfig.Preset.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    Footnote(store.config.preset.summary)
                }

                step(2, "Fill the slots", "Drag a widget onto a slot, or pick one from its menu.") {
                    HStack(alignment: .top, spacing: 12) {
                        SlotTarget(title: "Left of the notch", kind: store.binding(\.slots.leftWing))
                        SlotTarget(title: "On hover", kind: store.binding(\.slots.peek))
                        SlotTarget(title: "Right of the notch", kind: store.binding(\.slots.rightWing))
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], alignment: .leading, spacing: 8) {
                        ForEach(WidgetKind.allCases.filter { $0 != .none }) { w in
                            WidgetChip(kind: w).draggable(w.rawValue)
                        }
                    }
                }

                step(3, "Arrange the workspace", "What you see after clicking the notch: pages of widgets, side by side.") {
                    WorkspaceSummary(store: store, openEditor: openEditor)
                }
            }
            .padding(24)
        }
        .onAppear { preview.update(config: store.config) }
        .onChange(of: store.config) { _, new in preview.update(config: new) }
    }

    private func step<C: View>(_ n: Int, _ title: String, _ hint: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("\(n)").font(.caption.bold()).foregroundStyle(.white)
                    .frame(width: 18, height: 18).background(Circle().fill(Color.accentColor))
                Text(title).font(.headline)
            }
            Footnote(hint)
            content()
        }
    }
}

/// Summary of the workspace pages, with a way into the editor where they're arranged.
struct WorkspaceSummary: View {
    @ObservedObject var store: ConfigStore
    let openEditor: () -> Void

    var body: some View {
        let visible = Set(WidgetCatalog.visiblePages(store.config).map(\.id))
        VStack(alignment: .leading, spacing: 8) {
            ForEach(store.config.workspace.pages) { page in
                HStack(spacing: 8) {
                    Image(systemName: page.symbol).frame(width: 18)
                    Text(page.title).fontWeight(.medium)
                    Text(page.items.compactMap { WidgetCatalog.descriptor($0.widget)?.title }.joined(separator: ", "))
                        .foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    if !visible.contains(page.id) { Text("Hidden").font(.caption).foregroundStyle(.tertiary) }
                }
                .font(.callout)
            }
            HStack {
                Button("Customize Notch…", action: openEditor)
                Spacer()
                Footnote("Tip: press and hold any widget in the open notch to customize it. Pages whose widgets are all off stay hidden.")
            }
            .padding(.top, 4)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.quaternary.opacity(0.5)))
    }
}

// MARK: Appearance

struct AppearanceSettingsView: View {
    @ObservedObject var store: ConfigStore

    var body: some View {
        Form {
            Section {
                FeatureToggle(title: "Ambient mode",
                              detail: "The notch rests as a live strip instead of collapsing, so Now Playing and system info stay in view.",
                              symbol: "rectangle.inset.topleft.filled",
                              isOn: store.binding(\.behavior.ambientMode))
                Toggle("Keep both sides the same width", isOn: store.binding(\.behavior.symmetricWings))
                Picker("Tab buttons", selection: store.binding(\.behavior.tabPlacement)) {
                    ForEach(DisplayConfig.TabPlacement.allCases) { Text($0.title).tag($0) }
                }
            } header: { Text("Notch") }

            Section("Color and artwork") {
                Picker("Accent color", selection: store.binding(\.behavior.accent)) {
                    ForEach(DisplayConfig.AccentSource.allCases) { Text($0.title).tag($0) }
                }
                ValueSlider(title: "Album art size", value: store.binding(\.behavior.albumArtScale), range: 0.6...1.4, step: 0.05) {
                    String(format: "%.0f%%", $0 * 100)
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: Hover & Click

struct InteractionSettingsView: View {
    @ObservedObject var store: ConfigStore
    @State private var showTiming = false

    var body: some View {
        Form {
            Section {
                Toggle("Expand when hovering", isOn: store.binding(\.behavior.hover.hoverExpands))
                Toggle("Haptic tap when expanding", isOn: store.binding(\.behavior.haptics))
                Picker("The lock button locks", selection: store.binding(\.behavior.lockScope)) {
                    ForEach(NotchLockState.Scope.allCases) { Text($0.title).tag($0) }
                }
            } footer: { Footnote("Clicking the notch always expands it immediately.") }

            Section {
                DisclosureGroup("Timing", isExpanded: $showTiming) {
                    ValueSlider(title: "Peek after", value: store.binding(\.behavior.hover.peekDwell), range: 0.05...0.5, format: Self.seconds)
                    ValueSlider(title: "Expand after", value: store.binding(\.behavior.hover.expandDwell), range: 0.2...1.2, format: Self.seconds)
                        .disabled(!store.config.behavior.hover.hoverExpands)
                    ValueSlider(title: "Collapse after leaving", value: store.binding(\.behavior.hover.collapseDelay), range: 0.1...1.5, format: Self.seconds)
                }
            } header: { Text("Advanced") }
        }
        .formStyle(.grouped)
    }

    static func seconds(_ v: Double) -> String { String(format: "%.2f s", v) }
}

// MARK: When & Where

struct VisibilitySettingsView: View {
    @ObservedObject var store: ConfigStore
    @State private var displays = DisplayIdentity.connected()

    var body: some View {
        Form {
            Section("Show the notch on") {
                ForEach(displays) { d in
                    Toggle(isOn: Binding(get: { store.config.isEnabled(displayUUID: d.id) },
                                         set: { on in store.edit { $0.displays[d.id] = on } })) {
                        Label {
                            VStack(alignment: .leading) {
                                Text(d.name)
                                Text(d.hasNotch ? "Built-in notch" : "No notch: shows a pill at the top center")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: d.hasNotch ? "laptopcomputer" : "display") }
                    }
                }
                Toggle("Draw a pill on displays without a notch", isOn: store.binding(\.behavior.syntheticPill))
            }
            Section {
                Toggle("Show the sides only while music is playing", isOn: store.binding(\.rules.wingsOnlyWhilePlaying))
                Toggle("Hide in fullscreen apps", isOn: store.binding(\.rules.hideInFullscreen))
                FeatureToggle(title: "Hide while sharing your screen",
                              detail: "Also keeps the notch out of screenshots and recordings.",
                              symbol: "rectangle.on.rectangle",
                              permission: "Asks for Screen Recording access",
                              isOn: store.binding(\.rules.hideDuringScreenSharing))
            } header: { Text("Hide automatically") }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            displays = DisplayIdentity.connected()
        }
    }
}

// MARK: Music & Lyrics

struct MusicSettingsView: View {
    @ObservedObject var store: ConfigStore

    var body: some View {
        Form {
            Section {
                FeatureToggle(title: "Lyrics",
                              detail: "Synced lyrics in Now Playing. Song details are looked up on lrclib.net.",
                              symbol: "quote.bubble",
                              isOn: store.binding(\.extras.lyrics)) {
                    Toggle("Show the current line under the notch", isOn: store.binding(\.extras.lyricsStrip))
                    if store.config.extras.lyricsStrip {
                        Picker("Style", selection: store.binding(\.extras.lyricsStripStyle)) {
                            ForEach(DisplayConfig.LyricsStripStyle.allCases) { Text($0.title).tag($0) }
                        }
                    }
                }
            }
            Section {
                FeatureToggle(title: "Announce new tracks",
                              detail: "Briefly show the title when the song changes.",
                              symbol: "music.note.list",
                              isOn: store.binding(\.behavior.trackChangeToast))
                FeatureToggle(title: "Audio-reactive visualizer",
                              detail: "Drive the visualizer from what's actually playing.",
                              symbol: "waveform",
                              permission: "Asks for Screen Recording access",
                              isOn: store.binding(\.behavior.audioReactiveVisualizer))
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: Widgets

struct WidgetsSettingsView: View {
    @ObservedObject var store: ConfigStore

    var body: some View {
        Form {
            Section {
                FeatureToggle(title: "File shelf", detail: "A place in the notch to keep files handy.",
                              symbol: "tray.full", isOn: store.binding(\.extras.shelf))
                FeatureToggle(title: "Calendar", detail: "Your next event, in the notch.",
                              symbol: "calendar", permission: "Asks for Calendar access",
                              isOn: store.binding(\.extras.calendar)) {
                    Toggle("Peek before a meeting starts", isOn: store.binding(\.extras.meetingAlert))
                    if store.config.extras.meetingAlert {
                        Stepper(value: store.binding(\.extras.meetingLeadMinutes), in: 1...30) {
                            HStack {
                                Text("How long before")
                                Spacer()
                                Text("\(store.config.extras.meetingLeadMinutes) min").monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                        Footnote("Skips all-day and declined events. A Zoom, Google Meet, Teams or Webex link gets a Join button.")
                    }
                }
                FeatureToggle(title: "Timer and Pomodoro", detail: "Countdowns that live in the notch.",
                              symbol: "timer", isOn: store.binding(\.extras.timer))
                FeatureToggle(title: "Mirror", detail: "A quick camera check before a call.",
                              symbol: "person.crop.square", permission: "Asks for Camera access",
                              isOn: store.binding(\.extras.mirror))
                FeatureToggle(title: "Market", detail: "A live quote. From a public, unofficial feed; may be delayed.",
                              symbol: "chart.line.uptrend.xyaxis", isOn: store.binding(\.extras.market)) {
                    TextField("Symbol", text: store.binding(\.extras.marketSymbol), prompt: Text("e.g. AAPL, ^GSPC, GC=F"))
                }
            } header: { Text("Features") } footer: {
                Footnote("Anything switched off is never started and costs nothing.")
            }

            Section {
                ValueSlider(title: "Switch every", value: store.binding(\.behavior.rotationInterval), range: 2...20, step: 1) {
                    String(format: "%.0f s", $0)
                }
                RotationItemsEditor(store: store)
            } header: { Text("Rotating info") } footer: {
                Footnote("Cycles through the items you tick. Put the Rotating Info widget in a slot on the Layout page to see it.")
            }
        }
        .formStyle(.grouped)
    }
}

/// Pick which items the Rotating Info widget cycles through.
struct RotationItemsEditor: View {
    @ObservedObject var store: ConfigStore
    /// Items that make sense to rotate through.
    static let candidates: [WidgetKind] = [.nowPlayingTitle, .memory, .cpu, .network, .battery, .temps, .nextEvent, .clock, .market, .agents]

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(Self.candidates) { kind in
                let on = store.config.behavior.rotationItems.contains(kind)
                Toggle(isOn: Binding(get: { on }, set: { want in
                    store.edit { c in
                        if want { if !c.behavior.rotationItems.contains(kind) { c.behavior.rotationItems.append(kind) } }
                        else { c.behavior.rotationItems.removeAll { $0 == kind } }
                        if c.behavior.rotationItems.isEmpty { c.behavior.rotationItems = [.clock] }
                    }
                })) { Label(kind.title, systemImage: kind.symbol) }
                .toggleStyle(.checkbox)
            }
        }
    }
}

// MARK: Live Activities

struct ActivitiesSettingsView: View {
    @ObservedObject var store: ConfigStore

    var body: some View {
        Form {
            Section {
                FeatureToggle(title: "Charger connected", detail: "Battery level when you plug in.",
                              symbol: "battery.100.bolt", isOn: store.binding(\.extras.chargingActivity))
                FeatureToggle(title: "Low battery", detail: "Once at each level as the battery runs down; plugging in resets them. The last level stays up until you point at the notch.",
                              symbol: "battery.25", isOn: store.binding(\.extras.lowBatteryActivity)) {
                    LowBatteryLevelsEditor(store: store)
                }
                FeatureToggle(title: "Battery next to the clock", detail: "The battery level in the expanded notch's header, with a bolt while charging. Hidden on Macs without a battery.",
                              symbol: "battery.75", isOn: store.binding(\.extras.headerBattery))
                FeatureToggle(title: "Mac is throttling", detail: "When your Mac gets hot enough that macOS slows it down.",
                              symbol: "thermometer.high", isOn: store.binding(\.extras.thermalActivity))
                FeatureToggle(title: "Memory pressure", detail: "When memory runs short, with the app using the most. At most once every 10 minutes.",
                              symbol: "memorychip", isOn: store.binding(\.extras.memoryPressureActivity))
                FeatureToggle(title: "Wi-Fi", detail: "When Wi-Fi drops or reconnects. Blips shorter than 5 seconds and reconnecting after sleep are ignored. Shows the network's name only where macOS allows it without Location access.",
                              symbol: "wifi", isOn: store.binding(\.extras.wifiActivity))
                FeatureToggle(title: "VPN", detail: "When a VPN connects or disconnects.",
                              symbol: "lock.shield", isOn: store.binding(\.extras.vpnActivity))
                FeatureToggle(title: "Volume", detail: "When you change the volume.",
                              symbol: "speaker.wave.2.fill", isOn: store.binding(\.extras.volumeActivity))
                FeatureToggle(title: "Brightness", detail: "When you change the screen brightness.",
                              symbol: "sun.max.fill", isOn: store.binding(\.extras.brightnessActivity))
                FeatureToggle(title: "Bluetooth audio", detail: "When headphones or speakers connect.",
                              symbol: "headphones", permission: "Asks for Bluetooth access",
                              isOn: store.binding(\.extras.bluetoothActivity))
                FeatureToggle(title: "Focus", detail: "When a Focus mode turns on or off.",
                              symbol: "moon.fill", permission: "Asks for Focus access",
                              isOn: store.binding(\.extras.focusActivity))
            } footer: { Footnote("Each appears in the notch for a moment, then gets out of the way.") }

            Section {
                TextField("Your name", text: Binding(get: { store.config.userName ?? ArrivalLogic.firstName(NSFullUserName()) ?? "" },
                                                     set: { name in store.edit { $0.userName = name } }),
                          prompt: Text("No name"))
                FeatureToggle(title: "Morning card",
                              detail: "A quiet hello beside the camera on your first unlock of the day. Hover the notch or tap ⌘ to watch the sun wake up and see your day.",
                              symbol: "sun.horizon.fill", isOn: store.binding(\.extras.morningCard)) {
                    Stepper(value: store.binding(\.extras.dayStartHour), in: 0...11) {
                        LabeledContent("Day starts at") { Text(Self.hourText(store.config.extras.dayStartHour)).monospacedDigit() }
                    }
                    Stepper(value: store.binding(\.extras.morningMinAwayHours), in: 1...12, step: 1) {
                        LabeledContent("After being away at least") { Text("\(Int(store.config.extras.morningMinAwayHours)) h").monospacedDigit() }
                    }
                    Toggle("Not after noon", isOn: store.binding(\.extras.morningOffAfterNoon))
                    Toggle("Reminders due today", isOn: store.binding(\.extras.morningReminders))
                    if store.config.extras.morningReminders {
                        Label("Asks for Reminders access", systemImage: "hand.raised.fill").font(.caption2).foregroundStyle(.secondary)
                    }
                    Footnote("Weather and calendar appear when those features are on. The recap only lists alerts SmartNotch itself showed; it never reads other apps' notifications.")
                }
                FeatureToggle(title: "Welcome back",
                              detail: "The same hello when you come back during the day. Hover or tap ⌘ to see what you missed and what's next. Never instead of the morning card.",
                              symbol: "hand.wave.fill", isOn: store.binding(\.extras.welcomeBack)) {
                    Stepper(value: store.binding(\.extras.welcomeBackMinutes), in: 15...240, step: 15) {
                        LabeledContent("After being away at least") { Text(ArrivalLogic.durationText(TimeInterval(store.config.extras.welcomeBackMinutes * 60))).monospacedDigit() }
                    }
                }
            } header: { Text("Coming back to your Mac") }
        }
        .formStyle(.grouped)
    }

    static func hourText(_ h: Int) -> String {
        var c = DateComponents(); c.hour = h; c.minute = 0
        return (Calendar.current.date(from: c) ?? Date()).formatted(.dateTime.hour())
    }
}

/// Three steppers for the low-battery levels, highest (amber) to lowest (red).
struct LowBatteryLevelsEditor: View {
    @ObservedObject var store: ConfigStore
    private static let labels = [("First alert", "amber"), ("Second alert", "orange"), ("Last alert", "red, stays up")]

    var body: some View {
        let levels = store.config.extras.lowBatteryLevels
        ForEach(0..<min(levels.count, Self.labels.count), id: \.self) { i in
            Stepper(value: Binding(get: { (store.config.extras.lowBatteryLevels.indices.contains(i) ? store.config.extras.lowBatteryLevels[i] : 5) },
                                   set: { v in store.edit { c in
                                       if c.extras.lowBatteryLevels.indices.contains(i) { c.extras.lowBatteryLevels[i] = v }
                                   } }),
                    in: 1...60, step: 1) {
                HStack {
                    Text(Self.labels[i].0)
                    Text(Self.labels[i].1).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text("\(levels[i])%").monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
        if LowBatteryTracker.normalize(levels) != levels {
            Footnote("Levels are used highest first; equal levels count once.")
        }
    }
}

// MARK: Weather

struct WeatherSettingsView: View {
    @ObservedObject var store: ConfigStore
    @ObservedObject var weather: WeatherService
    @State private var placeText = ""
    @State private var lookingUp = false
    @State private var lookupFailed = false

    private var e: DisplayConfig.Extras { store.config.extras }

    var body: some View {
        Form {
            Section {
                FeatureToggle(title: "Weather",
                              detail: "Today's conditions for the morning card, plus the alerts below.",
                              symbol: "cloud.sun.fill",
                              permission: e.weatherLocationMode == .automatic
                                ? "Asks once for your location. It's rounded to about 1 km before it's sent to Open-Meteo and the National Weather Service"
                                : "Your place is looked up once with Apple, then rounded to about 1 km before it's sent to the weather services",
                              isOn: store.binding(\.extras.weather))
            }

            if e.weather {
                Section("Location") {
                    Picker("Weather for", selection: store.binding(\.extras.weatherLocationMode)) {
                        ForEach(WeatherLocationMode.allCases) { Text($0.title).tag($0) }
                    }
                    if e.weatherLocationMode == .place {
                        HStack {
                            TextField("City or ZIP code", text: $placeText, prompt: Text("e.g. Denver, CO or 80202"))
                                .onSubmit(lookUp)
                            Button(lookingUp ? "Looking up…" : "Look Up", action: lookUp)
                                .disabled(lookingUp || placeText.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                        if let p = e.weatherPlace {
                            Label("Using \(p.name)", systemImage: "mappin.circle.fill").foregroundStyle(.secondary)
                        }
                        if lookupFailed { Label("Couldn't find that place", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                    } else {
                        switch weather.status {
                        case .locationDenied:
                            HStack {
                                Label("Location access is off", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                Spacer()
                                Button("Open Privacy Settings") {
                                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")!)
                                }
                            }
                            Footnote("Allow SmartNotch under Location Services, or type a city instead.")
                        case .locating: Label("Finding your location…", systemImage: "location").foregroundStyle(.secondary)
                        case .ready: Label("Using this Mac's location", systemImage: "location.fill").foregroundStyle(.secondary)
                        default: EmptyView()
                        }
                    }
                }

                Section {
                    FeatureToggle(title: "Severe weather alerts",
                                  detail: "Tornado warnings and anything rated Extreme stay up in red until you point at the notch; other warnings (severe thunderstorm, flash flood…) peek in amber. Tornado and thunderstorm watches show calmly beside the notch, without a sound. Checks every 3 minutes, and up to every 30 seconds while a watch or warning is in effect.",
                                  symbol: "exclamationmark.triangle.fill",
                                  isOn: store.binding(\.extras.severeWeatherAlerts)) {
                        Toggle("Open the notch for warnings, with a glow", isOn: store.binding(\.extras.severeWeatherTakeover))
                            .help("Tornado warnings and extreme alerts stay open with a pulsing red glow until you've seen them; other warnings open for a few seconds with an amber glow.")
                        Toggle("Play a sound for tornado warnings and extreme alerts", isOn: store.binding(\.extras.severeWeatherSound))
                        Toggle("Also list advisories and other watches (in the expanded notch only, no pop-up)", isOn: store.binding(\.extras.weatherAdvisories))
                        if let c = weather.coordinate, SevereWeatherSources.source(for: c) == nil {
                            Label("Not available for this location yet: alerts come from the US National Weather Service.",
                                  systemImage: "info.circle").foregroundStyle(.secondary)
                        }
                    }
                } footer: {
                    Footnote("A convenience, not a warning system. SmartNotch can be late, miss alerts or stop working, and it does not replace Wireless Emergency Alerts, NOAA Weather Radio, local sirens or official sources. United States only for now (National Weather Service). Storm cards show NOAA radar over Apple Maps, which are asked for the area around you while a card is open.")
                }

                Section {
                    FeatureToggle(title: "Rain soon",
                                  detail: "\"Rain starting in ~15 min\" when rain is about to begin after a dry spell; at most once per spell. Checks Open-Meteo's 15-minute forecast every 15 minutes.",
                                  symbol: "cloud.rain.fill", isOn: store.binding(\.extras.rainSoonAlert))
                }

                if let r = weather.report {
                    Section("Now") {
                        Label("\(WeatherText.temperature(r.temperature, r.unit)) · \(r.condition.text)" +
                              (r.high.map { " · high \(WeatherText.temperature($0, r.unit))" } ?? ""),
                              systemImage: r.condition.symbol)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { placeText = e.weatherPlace?.query ?? "" }
    }

    private func lookUp() {
        let text = placeText.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        lookingUp = true; lookupFailed = false
        Task {
            let place = await weather.location.geocode(text)
            lookingUp = false
            if let place { store.edit { $0.extras.weatherPlace = place } } else { lookupFailed = true }
        }
    }
}

// MARK: Messages & Mail

struct CommunicationSettingsView: View {
    @ObservedObject var store: ConfigStore
    @ObservedObject var messages: MessagesService
    @ObservedObject var mail: MailService
    @State private var clientID = ""
    @State private var clientSecret = ""
    @State private var showSetup = false

    var body: some View {
        Form {
            Section {
                FeatureToggle(title: "Messages",
                              detail: "Your recent iMessage and SMS conversations, with a reply box. Replies go out through the Messages app.",
                              symbol: "message.fill",
                              permission: "Asks for Full Disk Access (to read Messages), Contacts (for names) and control of Messages (to send)",
                              isOn: store.binding(\.extras.messages)) {
                    Toggle("Pop the notch when a message arrives", isOn: store.binding(\.extras.messageAlerts))
                    if messages.access == .needsFullDiskAccess {
                        HStack {
                            Label("Full Disk Access is off", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            Spacer()
                            Button("Open Privacy Settings") {
                                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                            }
                        }
                        Footnote("Add SmartNotch under Full Disk Access. It only ever reads Messages' database, and picks up the change by itself.")
                    } else if messages.access == .granted {
                        Label("Reading \(messages.threads.count) recent conversations", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                FeatureToggle(title: "Gmail",
                              detail: "Unread mail as a quick triage card: archive, mark read, star or reply in a click.",
                              symbol: "envelope.fill",
                              permission: "Signs in with Google in your browser; mail goes straight from Google to this Mac",
                              isOn: store.binding(\.extras.mail)) {
                    Toggle("Pop the notch when new mail arrives", isOn: store.binding(\.extras.mailAlerts))
                    Toggle("Only the Primary inbox", isOn: store.binding(\.extras.mailPrimaryOnly))
                }
            }

            if store.config.extras.mail {
                Section("Google account") {
                    switch mail.account {
                    case .signedIn(let email):
                        LabeledContent("Signed in as") {
                            HStack { Text(email); Button("Sign Out") { mail.signOut() } }
                        }
                    case .signingIn:
                        LabeledContent("Signing in") { Text("Finish in your browser…").foregroundStyle(.secondary) }
                    case .needsSetup:
                        Footnote("Add your OAuth client below, then sign in.")
                    case .failed(let m):
                        LabeledContent("Couldn't connect") {
                            HStack { Text(m).foregroundStyle(.red).lineLimit(2); Button("Try Again") { mail.signIn() } }
                        }
                    case .signedOut:
                        LabeledContent("Not signed in") { Button("Sign in with Google") { mail.signIn() } }
                    }
                }

                Section {
                    TextField("Client ID", text: $clientID, prompt: Text("1234-abcd.apps.googleusercontent.com"))
                        .onSubmit(saveClient)
                    SecureField("Client secret", text: $clientSecret, prompt: Text("GOCSPX-…"))
                        .onSubmit(saveClient)
                    HStack {
                        Button("Save") { saveClient() }
                            .disabled(clientID.trimmingCharacters(in: .whitespaces) == store.config.extras.gmailClientID
                                      && clientSecret == (Keychain.read(Keychain.clientSecret) ?? ""))
                        Spacer()
                        Button("Open Google Cloud Console") {
                            NSWorkspace.shared.open(URL(string: "https://console.cloud.google.com/apis/credentials")!)
                        }
                    }
                    DisclosureGroup("How to get these (about 3 minutes, once)", isExpanded: $showSetup) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("1. In Google Cloud, create a project and enable the **Gmail API**.")
                            Text("2. Under **OAuth consent screen**, choose External and add your address as a test user.")
                            Text("3. Under **Credentials**, create an **OAuth client ID** of type **Desktop app**.")
                            Text("4. Paste its ID and secret here, then sign in.")
                            Footnote("While the app is in Testing, Google signs you out every 7 days. Publishing it (no review needed for your own use) keeps you signed in. The secret is stored in your keychain.")
                        }
                        .font(.callout)
                        .padding(.top, 4)
                    }
                } header: {
                    Text("Your Google OAuth client")
                } footer: {
                    Footnote("SmartNotch ships no Google credentials of its own, so your mail never depends on anyone else's project.")
                }
            }

            if store.config.extras.messages || store.config.extras.mail {
                Section {
                    Toggle("Show message text and subjects in alerts", isOn: store.binding(\.extras.alertPreviews))
                    Footnote("Off: alerts only say who it's from. Hide the notch while sharing your screen under When & Where.")
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            clientID = store.config.extras.gmailClientID
            clientSecret = Keychain.read(Keychain.clientSecret) ?? ""
            showSetup = store.config.extras.gmailClientID.isEmpty
        }
    }

    private func saveClient() {
        let secret = clientSecret.trimmingCharacters(in: .whitespaces)
        if secret.isEmpty { Keychain.delete(Keychain.clientSecret) } else { Keychain.write(secret, for: Keychain.clientSecret) }
        let id = clientID.trimmingCharacters(in: .whitespaces)
        if id == store.config.extras.gmailClientID {
            // Same ID, new secret: re-apply so the provider picks the secret up.
            (mail.provider as? GmailProvider)?.configure(clientID: "", onlyPrimary: store.config.extras.mailPrimaryOnly)
            (mail.provider as? GmailProvider)?.configure(clientID: id, onlyPrimary: store.config.extras.mailPrimaryOnly)
        } else {
            store.edit { $0.extras.gmailClientID = id }
        }
    }
}

// MARK: AI Agents

struct AgentsSettingsView: View {
    @ObservedObject var store: ConfigStore

    var body: some View {
        Form {
            Section {
                FeatureToggle(title: "Show agent progress",
                              detail: "See what your coding agents are doing, and when they're done.",
                              symbol: "sparkles", isOn: store.binding(\.extras.agents)) {
                    Toggle("Alert when an agent finishes or needs you", isOn: store.binding(\.extras.agentAlerts))
                    Toggle("Add active agents to Rotating Info", isOn: store.binding(\.extras.agentsInRotation))
                }
            }
            if store.config.extras.agents {
                Section("Connect an agent") {
                    LabeledContent("Claude Code") {
                        Text("smartnotch agent install-hooks").font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    }
                    LabeledContent("Anything else") {
                        Text("smartnotch agent update --id … --title … --progress 0.4")
                            .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    }
                    Footnote("Run these once in Terminal. Claude Code then reports on its own.")
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: General

struct GeneralSettingsView: View {
    @ObservedObject var store: ConfigStore
    @ObservedObject var updates: UpdateChecker
    var replayIntro: () -> Void
    /// Opens the update window; true to check first.
    var showUpdate: (Bool) -> Void
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var launchError: String?
    @State private var showAdvanced = false
    @State private var confirmReset = false

    var body: some View {
        Form {
            Section("Startup") {
                Toggle("Launch at login", isOn: Binding(get: { launchAtLogin }, set: { on in
                    launchError = LaunchAtLogin.set(on)
                    launchAtLogin = LaunchAtLogin.isEnabled
                }))
                if let launchError { Text(launchError).font(.caption).foregroundStyle(.red) }
                if LaunchAtLogin.needsApproval {
                    Footnote("Approve SmartNotch in System Settings → General → Login Items.")
                }
                LabeledContent("Introduction") {
                    Button("Replay Introduction", action: replayIntro)
                }
            }
            Section("Updates") {
                LabeledContent("Version", value: updates.currentVersion)
                if updates.isSupported {
                    Toggle("Check for updates automatically", isOn: store.binding(\.behavior.autoCheckUpdates))
                    Footnote("Looks on GitHub when SmartNotch opens and once a day. Nothing is installed until you click Update.")
                    LabeledContent(updates.available.map { "SmartNotch \($0.version) is available" } ?? "Check for a new version") {
                        if updates.available != nil { Button("Update…") { showUpdate(false) } } else { Button("Check Now") { showUpdate(true) } }
                    }
                } else {
                    Footnote("This copy was built from source. Update it in Terminal with: smartnotch update")
                }
            }
            Section {
                DisclosureGroup("Advanced", isExpanded: $showAdvanced) {
                    ValueSlider(title: "System stats interval", value: store.binding(\.behavior.statsInterval), range: 0.5...10, step: 0.5) {
                        String(format: "%.1f s", $0)
                    }
                    Footnote("Stats are only sampled while something on screen shows them.")
                    LabeledContent("Configuration file", value: store.url.path).textSelection(.enabled)
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([store.url]) }
                }
            }
            if let w = store.loadWarning {
                Section { Text(w).font(.caption).foregroundStyle(.orange) }
            }
            Section {
                HStack {
                    Spacer()
                    Button("Reset All Settings…", role: .destructive) { confirmReset = true }
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Reset all settings to their defaults?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) { store.resetToDefaults() }
        } message: {
            Text("Your layout, features and preferences go back to how they were on first launch.")
        }
    }
}

/// Keeps the hosting window's title and subtitle in step with the selected page.
private struct WindowTitle: NSViewRepresentable {
    var title: String
    var subtitle: String

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let (title, subtitle) = (title, subtitle)
        DispatchQueue.main.async {
            view.window?.title = title
            view.window?.subtitle = subtitle
        }
    }
}
