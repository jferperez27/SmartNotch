import Foundation

extension KeyedDecodingContainer {
    /// Missing keys fall back to the default (so older files keep loading); a key that is
    /// present with the wrong type still throws, which makes the whole file fall back.
    func value<T: Decodable>(_ key: Key, _ fallback: T) throws -> T {
        try decodeIfPresent(T.self, forKey: key) ?? fallback
    }
}

/// Everything the user can configure, persisted as versioned JSON.
struct DisplayConfig: Codable, Equatable {
    static let currentVersion = 4

    var version = DisplayConfig.currentVersion
    var preset: Preset = .ambient
    var slots = Slots()
    var rules = Rules()
    var behavior = Behavior()
    var extras = Extras()
    /// Pages of widget tiles shown when the notch expands.
    var workspace = Workspace.default
    /// Per-display on/off, keyed by display UUID. Missing = enabled.
    var displays: [String: Bool] = [:]
    /// The first-launch welcome/setup flow has been completed (or skipped).
    var onboarded = false
    /// Where an unfinished introduction was left (an `IntroStep`), to pick up from there.
    var introStep: String?
    /// Tips (`IntroTip`) still to be shown once. Filled when the introduction ends.
    var pendingTips: [String] = []
    /// What greetings call you. Nil: never asked, use the Mac account's first name. Empty: no name.
    var userName: String?

    enum Preset: String, Codable, CaseIterable, Identifiable {
        case ambient, monitor, minimal, custom
        var id: String { rawValue }
        var title: String {
            switch self {
            case .ambient: return "Ambient"
            case .monitor: return "Monitor"
            case .minimal: return "Minimal"
            case .custom: return "Custom"
            }
        }
        var summary: String {
            switch self {
            case .ambient: return "Album art left, visualizer right, while music plays"
            case .monitor: return "CPU left, network right, always visible"
            case .minimal: return "Nothing until you hover"
            case .custom: return "Your own arrangement"
            }
        }
    }

    /// The collapsed placements: beside the camera (wings) and on hover (peek). What the notch
    /// shows once expanded is the `workspace`.
    struct Slots: Codable, Equatable {
        var leftWing: WidgetKind = .nowPlayingArt
        var rightWing: WidgetKind = .visualizer
        /// What the notch shows on hover (before expanding).
        var peek: WidgetKind = .nowPlayingTitle

        init() {}
        init(left: WidgetKind, right: WidgetKind, peek: WidgetKind) {
            leftWing = left; rightWing = right; self.peek = peek
        }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            leftWing = try c.value(.leftWing, .nowPlayingArt)
            rightWing = try c.value(.rightWing, .visualizer)
            peek = try c.value(.peek, .nowPlayingTitle)
        }
    }

    struct Rules: Codable, Equatable {
        /// Hide all wings unless media is playing.
        var wingsOnlyWhilePlaying = true
        var hideInFullscreen = false
        var hideDuringScreenSharing = false

        init() {}
        init(wingsOnlyWhilePlaying: Bool, hideInFullscreen: Bool = false, hideDuringScreenSharing: Bool = false) {
            self.wingsOnlyWhilePlaying = wingsOnlyWhilePlaying
            self.hideInFullscreen = hideInFullscreen
            self.hideDuringScreenSharing = hideDuringScreenSharing
        }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            wingsOnlyWhilePlaying = try c.value(.wingsOnlyWhilePlaying, true)
            hideInFullscreen = try c.value(.hideInFullscreen, false)
            hideDuringScreenSharing = try c.value(.hideDuringScreenSharing, false)
        }
    }

    enum TabPlacement: String, Codable, CaseIterable, Identifiable {
        case dock, inline
        var id: String { rawValue }
        var title: String { self == .dock ? "Floating bar below the notch" : "Inside the notch, beside the camera" }
    }

    enum LyricsStripStyle: String, Codable, CaseIterable, Identifiable {
        case tab, pill
        var id: String { rawValue }
        var title: String { self == .tab ? "Tab attached to the notch" : "Floating pill below the notch" }
    }

    enum AccentSource: String, Codable, CaseIterable, Identifiable {
        case artwork, white
        var id: String { rawValue }
        var title: String { self == .artwork ? "From album artwork" : "Always white" }
    }

    struct Behavior: Codable, Equatable {
        var hover = HoverTiming()
        var haptics = true
        var trackChangeToast = true
        var syntheticPill = true
        var accent: AccentSource = .artwork
        /// Stats polling interval in seconds.
        var statsInterval: Double = 2
        /// Look for a new version at launch and once a day (official releases only).
        var autoCheckUpdates = true
        /// Expanded album-art size multiplier (0.6…1.4).
        var albumArtScale: Double = 1.0
        /// Ambient mode: the notch never fully collapses; it rests as a live info strip.
        var ambientMode = false
        /// Keep both wings the same width so the notch never looks lopsided.
        var symmetricWings = true
        /// Where the expanded view's tab buttons live.
        var tabPlacement: TabPlacement = .dock
        /// What the lock button locks: just the notch you clicked, or every display's.
        var lockScope: NotchLockState.Scope = .thisDisplay
        /// Drive the visualizer from real system audio (needs Screen Recording permission).
        var audioReactiveVisualizer = false
        /// Seconds each item shows before the rotating widget advances.
        var rotationInterval: Double = 5
        /// What the rotating widget cycles through, in order.
        var rotationItems: [WidgetKind] = [.nowPlayingTitle, .memory, .nextEvent]

        init() {}
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            hover = try c.value(.hover, HoverTiming())
            haptics = try c.value(.haptics, true)
            trackChangeToast = try c.value(.trackChangeToast, true)
            syntheticPill = try c.value(.syntheticPill, true)
            accent = try c.value(.accent, .artwork)
            statsInterval = try c.value(.statsInterval, 2)
            autoCheckUpdates = try c.value(.autoCheckUpdates, true)
            albumArtScale = try c.value(.albumArtScale, 1.0)
            ambientMode = try c.value(.ambientMode, false)
            symmetricWings = try c.value(.symmetricWings, true)
            tabPlacement = try c.value(.tabPlacement, .dock)
            lockScope = try c.value(.lockScope, .thisDisplay)
            audioReactiveVisualizer = try c.value(.audioReactiveVisualizer, false)
            rotationInterval = try c.value(.rotationInterval, 5)
            rotationItems = try c.value(.rotationItems, [.nowPlayingTitle, .memory, .nextEvent])
        }
    }

    /// Optional features. Each costs nothing while off. Anything that triggers a system
    /// permission prompt (Calendar, Bluetooth, Focus) is opt-in, so a first launch asks for nothing.
    struct Extras: Codable, Equatable {
        var shelf = true
        var calendar = false
        /// With the calendar on: peek `meetingLeadMinutes` before each meeting, with a Join button.
        var meetingAlert = true
        var meetingLeadMinutes = 5
        var timer = true
        var chargingActivity = true
        /// Alert when the battery drops past each of `lowBatteryLevels` (percent), once per level.
        var lowBatteryActivity = true
        /// Battery percentage next to the clock in the expanded notch's header.
        var headerBattery = true
        var lowBatteryLevels: [Int] = LowBatteryTracker.defaultLevels
        /// "Mac is throttling" when it gets too hot.
        var thermalActivity = true
        /// "Memory pressure high", naming the app using the most.
        var memoryPressureActivity = true
        /// Wi-Fi dropping or reconnecting.
        var wifiActivity = true
        /// A VPN connecting or disconnecting.
        var vpnActivity = true
        var bluetoothActivity = false
        var focusActivity = false
        var volumeActivity = true
        var brightnessActivity = true
        var market = false
        /// Symbol for the market widget (Yahoo-style: MGC=F = Micro Gold futures, AAPL, ^GSPC…).
        var marketSymbol = "MGC=F"
        var mirror = false
        /// Weather: conditions for the morning card plus the alerts below. Needs a location.
        var weather = false
        var weatherLocationMode: WeatherLocationMode = .automatic
        /// The typed city / ZIP, geocoded and rounded (used when `weatherLocationMode == .place`).
        var weatherPlace: SavedPlace?
        /// Official severe-weather alerts (US: National Weather Service).
        var severeWeatherAlerts = true
        /// Play a sound for tornado warnings and extreme alerts.
        var severeWeatherSound = true
        /// Warnings open the notch onto their details with a glow around it (tornado: until seen).
        var severeWeatherTakeover = true
        /// Also list watches and advisories (expanded view only, no peek).
        var weatherAdvisories = false
        /// "Rain starting in ~15 min".
        var rainSoonAlert = true
        /// The morning card: on the first unlock of the day after being away a while.
        var morningCard = true
        /// The day starts at this hour (before it, it still counts as yesterday).
        var dayStartHour = 5
        /// Hours the Mac must have been asleep or locked for the morning card.
        var morningMinAwayHours: Double = 4
        /// Don't show the morning card after noon.
        var morningOffAfterNoon = false
        /// Reminders due today on the morning card (asks for Reminders access when turned on).
        var morningReminders = false
        /// A smaller card after being away during the day: what you missed and what's next.
        var welcomeBack = true
        var welcomeBackMinutes = 45
        /// Show AI agents' progress (Claude Code via hooks, or anything using `smartnotch agent`).
        var agents = true
        /// Flash the wings when an agent finishes, fails, or needs you.
        var agentAlerts = true
        /// Add agents to the rotating widget while any are active.
        var agentsInRotation = true
        /// Lyrics in the Now Playing tab (and the strip below, if on). On by default; it sends the
        /// playing song's title, artist and album to lrclib.net.
        var lyrics = true
        /// With lyrics on: show the current line in a strip under the collapsed notch while playing.
        /// This looks up every song that plays, not only when the lyrics panel is open.
        var lyricsStrip = true
        var lyricsStripStyle: LyricsStripStyle = .tab
        /// iMessage conversations and replies (reads chat.db: needs Full Disk Access).
        var messages = false
        /// Gmail's unread inbox, with archive / star / reply (signs in with Google).
        var mail = false
        /// Pop the wings when a message or email arrives.
        var messageAlerts = true
        var mailAlerts = true
        /// Show the text of a new message in the alert (off = just who it's from).
        var alertPreviews = true
        /// Only mail in Gmail's Primary category.
        var mailPrimaryOnly = true
        /// The user's own Google OAuth client ID ("Desktop app" type). Its secret is in the keychain.
        var gmailClientID = ""

        init() {}
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            shelf = try c.value(.shelf, true)
            calendar = try c.value(.calendar, false)
            meetingAlert = try c.value(.meetingAlert, true)
            meetingLeadMinutes = try c.value(.meetingLeadMinutes, 5)
            timer = try c.value(.timer, true)
            chargingActivity = try c.value(.chargingActivity, true)
            lowBatteryActivity = try c.value(.lowBatteryActivity, true)
            headerBattery = try c.value(.headerBattery, true)
            lowBatteryLevels = try c.value(.lowBatteryLevels, LowBatteryTracker.defaultLevels)
            thermalActivity = try c.value(.thermalActivity, true)
            memoryPressureActivity = try c.value(.memoryPressureActivity, true)
            wifiActivity = try c.value(.wifiActivity, true)
            vpnActivity = try c.value(.vpnActivity, true)
            bluetoothActivity = try c.value(.bluetoothActivity, false)
            focusActivity = try c.value(.focusActivity, false)
            volumeActivity = try c.value(.volumeActivity, true)
            brightnessActivity = try c.value(.brightnessActivity, true)
            market = try c.value(.market, false)
            marketSymbol = try c.value(.marketSymbol, "MGC=F")
            mirror = try c.value(.mirror, false)
            weather = try c.value(.weather, false)
            weatherLocationMode = try c.value(.weatherLocationMode, .automatic)
            weatherPlace = try c.decodeIfPresent(SavedPlace.self, forKey: .weatherPlace)
            severeWeatherAlerts = try c.value(.severeWeatherAlerts, true)
            severeWeatherSound = try c.value(.severeWeatherSound, true)
            severeWeatherTakeover = try c.value(.severeWeatherTakeover, true)
            weatherAdvisories = try c.value(.weatherAdvisories, false)
            rainSoonAlert = try c.value(.rainSoonAlert, true)
            morningCard = try c.value(.morningCard, true)
            dayStartHour = try c.value(.dayStartHour, 5)
            morningMinAwayHours = try c.value(.morningMinAwayHours, 4)
            morningOffAfterNoon = try c.value(.morningOffAfterNoon, false)
            morningReminders = try c.value(.morningReminders, false)
            welcomeBack = try c.value(.welcomeBack, true)
            welcomeBackMinutes = try c.value(.welcomeBackMinutes, 45)
            agents = try c.value(.agents, true)
            agentAlerts = try c.value(.agentAlerts, true)
            agentsInRotation = try c.value(.agentsInRotation, true)
            lyrics = try c.value(.lyrics, true)
            lyricsStrip = try c.value(.lyricsStrip, true)
            lyricsStripStyle = try c.value(.lyricsStripStyle, .tab)
            messages = try c.value(.messages, false)
            mail = try c.value(.mail, false)
            messageAlerts = try c.value(.messageAlerts, true)
            mailAlerts = try c.value(.mailAlerts, true)
            alertPreviews = try c.value(.alertPreviews, true)
            mailPrimaryOnly = try c.value(.mailPrimaryOnly, true)
            gmailClientID = try c.value(.gmailClientID, "")
        }
    }

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        version = try c.value(.version, Self.currentVersion)
        preset = try c.value(.preset, .ambient)
        slots = try c.value(.slots, Slots())
        rules = try c.value(.rules, Rules())
        behavior = try c.value(.behavior, Behavior())
        extras = try c.value(.extras, Extras())
        workspace = try c.value(.workspace, Workspace.default)
        displays = try c.value(.displays, [:])
        onboarded = try c.value(.onboarded, false)
        introStep = try c.decodeIfPresent(String.self, forKey: .introStep)
        pendingTips = try c.value(.pendingTips, [])
        userName = try c.decodeIfPresent(String.self, forKey: .userName)
    }

    // MARK: Presets

    static func slots(for preset: Preset) -> (Slots, Rules)? {
        switch preset {
        case .ambient:
            return (Slots(left: .nowPlayingArt, right: .visualizer, peek: .nowPlayingTitle),
                    Rules(wingsOnlyWhilePlaying: true))
        case .monitor:
            return (Slots(left: .cpu, right: .network, peek: .nowPlayingTitle),
                    Rules(wingsOnlyWhilePlaying: false))
        case .minimal:
            return (Slots(left: .none, right: .none, peek: .nowPlayingTitle),
                    Rules(wingsOnlyWhilePlaying: false))
        case .custom:
            return nil
        }
    }

    /// Applies a preset's slots and wing rule, keeping the workspace, behavior, displays and the other rules.
    func applying(preset new: Preset) -> DisplayConfig {
        var out = self
        out.preset = new
        if let (slots, rules) = Self.slots(for: new) {
            out.slots = slots
            out.rules.wingsOnlyWhilePlaying = rules.wingsOnlyWhilePlaying
        }
        return out
    }

    /// Editing slots by hand turns any preset into "Custom".
    mutating func markCustomIfDiverged() {
        guard preset != .custom, let (slots, rules) = Self.slots(for: preset) else { return }
        if slots != self.slots || rules.wingsOnlyWhilePlaying != self.rules.wingsOnlyWhilePlaying { preset = .custom }
    }

    func isEnabled(displayUUID: String) -> Bool { displays[displayUUID] ?? true }
}
