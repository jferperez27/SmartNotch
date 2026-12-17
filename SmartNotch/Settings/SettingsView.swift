import SwiftUI

extension ConfigStore {
    func binding<T>(_ keyPath: WritableKeyPath<DisplayConfig, T>) -> Binding<T> {
        Binding(get: { self.config[keyPath: keyPath] }, set: { v in self.edit { $0[keyPath: keyPath] = v } })
    }
}

struct SettingsView: View {
    let context: AppContext
    @ObservedObject var store: ConfigStore

    init(context: AppContext) {
        self.context = context
        store = context.configStore
    }

    var body: some View {
        TabView {
            DisplaySettingsView(store: store).tabItem { Label("Display", systemImage: "rectangle.topthird.inset.filled") }
            BehaviorSettingsView(store: store).tabItem { Label("Behavior", systemImage: "hand.point.up.left") }
            RulesSettingsView(store: store).tabItem { Label("Rules", systemImage: "checklist") }
            DisplaysSettingsView(store: store).tabItem { Label("Displays", systemImage: "display.2") }
            ExtrasSettingsView(store: store).tabItem { Label("Extras", systemImage: "puzzlepiece.extension") }
            GeneralSettingsView(store: store).tabItem { Label("General", systemImage: "gearshape") }
        }
        .padding(16)
        .frame(width: 760, height: 640)
    }
}

// MARK: Display (preview + slots + tabs)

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

struct DisplaySettingsView: View {
    @ObservedObject var store: ConfigStore
    @StateObject private var preview = NotchPreviewModel(notch: CGSize(width: 208, height: 37))

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                NotchPreview(model: preview)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Preset").font(.headline)
                    Picker("Preset", selection: Binding(get: { store.config.preset }, set: { store.apply(preset: $0) })) {
                        ForEach(DisplayConfig.Preset.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden()
                    Text(store.config.preset.summary).font(.caption).foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Slots").font(.headline)
                    HStack(alignment: .top, spacing: 12) {
                        SlotTarget(title: "Left wing", kind: store.binding(\.slots.leftWing))
                        SlotTarget(title: "Peek (on hover)", kind: store.binding(\.slots.peek))
                        SlotTarget(title: "Right wing", kind: store.binding(\.slots.rightWing))
                    }
                    Text("Drag a widget onto a slot, or use the menu.").font(.caption).foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], alignment: .leading, spacing: 8) {
                        ForEach(WidgetKind.allCases.filter { $0 != .none }) { w in
                            WidgetChip(kind: w).draggable(w.rawValue)
                        }
                    }
                }

                TabOrderEditor(store: store)
            }
            .padding(4)
        }
        .onAppear { preview.update(config: store.config) }
        .onChange(of: store.config) { _, new in preview.update(config: new) }
    }
}

struct TabOrderEditor: View {
    @ObservedObject var store: ConfigStore

    var body: some View {
        let tabs = store.config.slots.expandedTabs
        let missing = ExpandedTab.allCases.filter { !tabs.contains($0) }
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Expanded tabs").font(.headline)
                Spacer()
                Menu("Add Tab") {
                    ForEach(missing) { t in Button { store.edit { $0.slots.expandedTabs.append(t) } } label: { Label(t.title, systemImage: t.symbol) } }
                }
                .disabled(missing.isEmpty).fixedSize()
            }
            List {
                ForEach(tabs) { tab in
                    HStack {
                        Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                        Label(tab.title, systemImage: tab.symbol)
                        Spacer()
                        Button { store.edit { $0.slots.expandedTabs.removeAll { $0 == tab } } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).disabled(tabs.count <= 1)
                    }
                }
                .onMove { from, to in store.edit { $0.slots.expandedTabs.move(fromOffsets: from, toOffset: to) } }
            }
            .frame(height: CGFloat(max(tabs.count, 1)) * 30 + 12)
            .scrollDisabled(true)
            Text("Drag to reorder. Tabs for features that are switched off in Extras are hidden.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: Behavior

struct BehaviorSettingsView: View {
    @ObservedObject var store: ConfigStore

    var body: some View {
        Form {
            Section("Hover") {
                seconds("Peek after", store.binding(\.behavior.hover.peekDwell), 0.05...0.5)
                Toggle("Expand when hovering", isOn: store.binding(\.behavior.hover.hoverExpands))
                seconds("Expand after", store.binding(\.behavior.hover.expandDwell), 0.2...1.2)
                    .disabled(!store.config.behavior.hover.hoverExpands)
                seconds("Collapse after leaving", store.binding(\.behavior.hover.collapseDelay), 0.1...1.5)
                Text("Clicking the notch always expands it immediately.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Feedback") {
                Toggle("Haptic tap when expanding", isOn: store.binding(\.behavior.haptics))
                Toggle("Show new track title when the song changes", isOn: store.binding(\.behavior.trackChangeToast))
                Picker("Accent color", selection: store.binding(\.behavior.accent)) {
                    ForEach(DisplayConfig.AccentSource.allCases) { Text($0.title).tag($0) }
                }
            }
            Section("Ambient") {
                Toggle("Keep the notch always visible (ambient mode)", isOn: store.binding(\.behavior.ambientMode))
                Toggle("Balance wings (same width on both sides)", isOn: store.binding(\.behavior.symmetricWings))
                Picker("Tab buttons", selection: store.binding(\.behavior.tabPlacement)) {
                    ForEach(DisplayConfig.TabPlacement.allCases) { Text($0.title).tag($0) }
                }
                Picker("The lock button locks", selection: store.binding(\.behavior.lockScope)) {
                    ForEach(NotchLockState.Scope.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Audio-reactive visualizer (asks for Screen Recording)", isOn: store.binding(\.behavior.audioReactiveVisualizer))
                Text("The notch rests as a live strip instead of collapsing, so Now Playing and system info stay in view while you work.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text("Album art size")
                    Slider(value: store.binding(\.behavior.albumArtScale), in: 0.6...1.4, step: 0.05)
                    Text(String(format: "%.0f%%", store.config.behavior.albumArtScale * 100)).monospacedDigit().frame(width: 52, alignment: .trailing)
                }
                HStack {
                    Text("Rotate every")
                    Slider(value: store.binding(\.behavior.rotationInterval), in: 2...20, step: 1)
                    Text(String(format: "%.0f s", store.config.behavior.rotationInterval)).monospacedDigit().frame(width: 52, alignment: .trailing)
                }
                RotationItemsEditor(store: store)
                Text("Assign the “Rotating Info” widget to a wing (Display tab) to see it cycle.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Polling") {
                HStack {
                    Text("System stats interval")
                    Slider(value: store.binding(\.behavior.statsInterval), in: 0.5...10, step: 0.5)
                    Text(String(format: "%.1f s", store.config.behavior.statsInterval)).monospacedDigit().frame(width: 52, alignment: .trailing)
                }
                Text("Stats are only sampled while something on screen shows them.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func seconds(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        HStack {
            Text(title)
            Slider(value: value, in: range)
            Text(String(format: "%.2f s", value.wrappedValue)).monospacedDigit().frame(width: 52, alignment: .trailing)
        }
    }
}

// MARK: Rules

struct RulesSettingsView: View {
    @ObservedObject var store: ConfigStore
    var body: some View {
        Form {
            Section("Visibility") {
                Toggle("Show wings only while media is playing", isOn: store.binding(\.rules.wingsOnlyWhilePlaying))
                Toggle("Hide everything in fullscreen apps", isOn: store.binding(\.rules.hideInFullscreen))
                Toggle("Hide during screen sharing", isOn: store.binding(\.rules.hideDuringScreenSharing))
                Text("Screen-sharing detection uses ScreenCaptureKit and may ask for Screen Recording permission. While this rule is on, the notch is also excluded from captures and recordings.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: Displays

struct DisplaysSettingsView: View {
    @ObservedObject var store: ConfigStore
    @State private var displays = DisplayIdentity.connected()

    var body: some View {
        Form {
            Section("Show the notch on") {
                ForEach(displays) { d in
                    Toggle(isOn: Binding(get: { store.config.isEnabled(displayUUID: d.id) },
                                         set: { on in store.edit { $0.displays[d.id] = on } })) {
                        VStack(alignment: .leading) {
                            Text(d.name)
                            Text(d.hasNotch ? "Hardware notch" : "No notch: shows a pill at top-center")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section {
                Toggle("Draw a pill on displays without a notch", isOn: store.binding(\.behavior.syntheticPill))
            }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            displays = DisplayIdentity.connected()
        }
    }
}

// MARK: General

struct GeneralSettingsView: View {
    @ObservedObject var store: ConfigStore
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var launchError: String?

    var body: some View {
        Form {
            Section("Startup") {
                Toggle("Launch at login", isOn: Binding(get: { launchAtLogin }, set: { on in
                    launchError = LaunchAtLogin.set(on)
                    launchAtLogin = LaunchAtLogin.isEnabled
                }))
                if let launchError { Text(launchError).font(.caption).foregroundStyle(.red) }
                if LaunchAtLogin.needsApproval {
                    Text("Approve SmartNotch in System Settings → General → Login Items.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Updates") {
                Toggle("Check for updates on launch", isOn: store.binding(\.behavior.autoCheckUpdates))
                TextField("Appcast URL (JSON)", text: store.binding(\.behavior.updateFeedURL))
                    .textFieldStyle(.roundedBorder)
                Text("A JSON feed like {\"version\":\"1.2.0\",\"url\":\"https://…\",\"notes\":\"…\"}. Leave empty to disable. SmartNotch checks and notifies; it opens the download page rather than auto-installing (the build is ad-hoc signed).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Configuration") {
                LabeledContent("File", value: store.url.path).textSelection(.enabled)
                if let w = store.loadWarning { Text(w).font(.caption).foregroundStyle(.orange) }
                HStack {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([store.url]) }
                    Button("Reset to Defaults", role: .destructive) { store.resetToDefaults() }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: Extras (filled in with Phase 5 features)

struct ExtrasSettingsView: View {
    @ObservedObject var store: ConfigStore
    var body: some View {
        Form {
            Section("Tabs and widgets") {
                Toggle("File shelf", isOn: store.binding(\.extras.shelf))
                Toggle("Calendar: next event (asks for Calendar access)", isOn: store.binding(\.extras.calendar))
                Toggle("Timer / Pomodoro", isOn: store.binding(\.extras.timer))
                Toggle("Market widget", isOn: store.binding(\.extras.market))
                TextField("Symbol (e.g. MGC=F, GC=F, AAPL, ^GSPC)", text: store.binding(\.extras.marketSymbol))
                    .textFieldStyle(.roundedBorder)
                    .disabled(!store.config.extras.market)
                Text("Put Market in a wing, or tick it under Behavior → Ambient → Rotation. Quotes come from a public, unofficial feed and may be delayed.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Mirror (asks for Camera access)", isOn: store.binding(\.extras.mirror))
            }
            Section("Agents") {
                Toggle("Show AI agent progress", isOn: store.binding(\.extras.agents))
                Toggle("Alert when an agent finishes or needs you", isOn: store.binding(\.extras.agentAlerts))
                    .disabled(!store.config.extras.agents)
                Toggle("Add agents to the rotating widget while active", isOn: store.binding(\.extras.agentsInRotation))
                    .disabled(!store.config.extras.agents)
                Text("Claude Code: run `smartnotch agent install-hooks` once. Anything else can report with `smartnotch agent update --id … --title … --progress 0.4`.")
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Section("Transient live activities") {
                Toggle("Charger connected", isOn: store.binding(\.extras.chargingActivity))
                Toggle("Volume changes", isOn: store.binding(\.extras.volumeActivity))
                Toggle("Brightness changes", isOn: store.binding(\.extras.brightnessActivity))
                Toggle("Bluetooth audio connected (asks for Bluetooth access)", isOn: store.binding(\.extras.bluetoothActivity))
                Toggle("Focus mode changes (asks for Focus access)", isOn: store.binding(\.extras.focusActivity))
            }
            Text("Anything switched off here is never started and costs nothing.").font(.caption).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }
}

/// Pick which items the Rotating Info widget cycles through, and reorder them.
struct RotationItemsEditor: View {
    @ObservedObject var store: ConfigStore
    /// Items that make sense to rotate through.
    static let candidates: [WidgetKind] = [.nowPlayingTitle, .memory, .cpu, .network, .battery, .temps, .nextEvent, .clock, .market, .agents]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("ROTATION").font(.caption2).foregroundStyle(.tertiary)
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
