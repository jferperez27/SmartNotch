import Foundation

// The introduction a person sees the first time SmartNotch opens, taught in the notch itself: a
// caption hangs below it and waits for each gesture. Everything here is plain values, so the order,
// skipping, resuming and finishing are tests. `IntroController` runs it.

enum IntroStep: String, CaseIterable {
    case hello, name, open, page, lock, arrange, add, done

    /// The notch is held open while this step is up, so nobody loses their place.
    var holdsNotchOpen: Bool { [.page, .lock, .arrange, .add].contains(self) }
    /// Waits for a gesture, and moves on by itself once it's been done.
    var isGesture: Bool { [.open, .page, .lock, .arrange].contains(self) }
}

/// What this Mac and this setup look like; it changes a few words and drops steps that can't work.
struct IntroFacts: Equatable {
    var hasNotch = true
    /// Resting the pointer on the notch opens it (otherwise it takes a click).
    var hoverOpens = true
    var pageCount = 2
    /// The page the person is asked to open is the music page.
    var asksForMusic = true
    var musicPlaying = false
}

struct IntroFlow: Equatable {
    /// `midway`: locked, and waiting to see that the notch stays.
    enum Stage: Equatable { case waiting, midway, succeeded }
    enum Event: Equatable { case next, back, opened, pageChanged, locked, unlocked, pointerLeft, editingEnded }
    enum Outcome: Equatable { case none, stageChanged, moved, finished }

    let steps: [IntroStep]
    private(set) var index: Int
    private(set) var stage: Stage = .waiting

    /// Starts at `saved` if the introduction was left there (a step that no longer applies, or one
    /// from another version, starts over).
    init(facts: IntroFacts, resumingAt saved: String? = nil) {
        let steps = IntroStep.allCases.filter { $0 != .page || facts.pageCount > 1 }
        self.steps = steps
        index = saved.flatMap(IntroStep.init(rawValue:)).flatMap(steps.firstIndex(of:)) ?? 0
    }

    var step: IntroStep { steps[index] }
    var isFirst: Bool { index == 0 }
    var isLast: Bool { index == steps.count - 1 }

    mutating func handle(_ event: Event) -> Outcome {
        switch event {
        case .next:
            guard !isLast else { return .finished }
            index += 1
            stage = .waiting
            return .moved
        case .back:
            guard !isFirst else { return .none }
            index -= 1
            stage = .waiting
            return .moved
        case .opened: return advance(.open, from: .waiting, to: .succeeded)
        case .pageChanged: return advance(.page, from: .waiting, to: .succeeded)
        case .locked: return advance(.lock, from: .waiting, to: .midway)
        case .unlocked: return advance(.lock, from: .midway, to: .waiting)
        case .pointerLeft: return advance(.lock, from: .midway, to: .succeeded)
        case .editingEnded: return advance(.arrange, from: .waiting, to: .succeeded)
        }
    }

    private mutating func advance(_ on: IntroStep, from: Stage, to: Stage) -> Outcome {
        guard step == on, stage == from else { return .none }
        stage = to
        return .stageChanged
    }
}

/// Whether the introduction opens by itself at launch.
enum IntroStart {
    /// The step to start at, or nil to stay quiet. A settings file that never mentions the introduction
    /// belongs to someone who used SmartNotch before it existed: they know their way around.
    static func step(onboarded: Bool, savedStep: String?, hadSettings: Bool) -> String? {
        guard !onboarded else { return nil }
        if let savedStep { return savedStep }
        return hadSettings ? nil : IntroStep.hello.rawValue
    }
}

/// The caption's words. Kept together so they can be read (and tested) as one script.
enum IntroCopy {
    static func title(_ step: IntroStep, _ stage: IntroFlow.Stage, _ f: IntroFacts) -> String {
        if stage == .succeeded {
            switch step {
            case .open: return "That’s it. Move away and it closes again."
            case .page: return !f.asksForMusic ? "That’s all there is to it."
                : f.musicPlaying ? "Your music, on a record. Click it to pause." : "Your music plays here."
            case .lock: return "Still open. Click the lock again to let it close."
            case .arrange: return "Do that whenever you like."
            default: break
            }
        }
        switch step {
        case .hello: return "Hello. This is SmartNotch."
        case .name: return "What should I call you?"
        case .open: return f.hoverOpens ? "Point at the notch" : "Click the notch"
        case .page: return "Each icon is a page"
        case .lock: return "Need it to stay? Lock it"
        case .arrange: return "Press and hold any widget"
        case .add: return "Want more up here?"
        case .done: return "You’re all set"
        }
    }

    static func body(_ step: IntroStep, _ stage: IntroFlow.Stage, _ f: IntroFacts) -> String {
        guard stage != .succeeded else { return "" }
        switch step {
        case .hello:
            return "It lives up here, \(f.hasNotch ? "around the camera" : "at the top of your screen"). Four things are worth knowing, and they take about a minute."
        case .name: return ""   // the greeting itself, as you type (see `GreetingName.preview`)
        case .open: return f.hoverOpens ? "Rest your pointer on it for a moment." : "One click opens it."
        case .page: return f.asksForMusic ? "Click the music note." : "Click a different one."
        case .lock: return stage == .midway ? "Now move your pointer away." : "Click the lock, then move your pointer away."
        case .arrange: return "Like moving apps on an iPhone. Press Done when you’ve had a look."
        case .add: return "Turn on what you’d use. macOS asks for permission as you do, and never before."
        case .done: return "Right-click the notch for Settings. You can replay this from there."
        }
    }

    static func nextTitle(_ step: IntroStep) -> String {
        switch step {
        case .hello: return "Show Me"
        case .done: return "Start"
        default: return "Continue"
        }
    }

    static func skipTitle(_ step: IntroStep) -> String { step == .hello ? "Not Now" : "Skip" }
    static let skippedTitle = "No problem"
    static let skippedBody = "The introduction is in Settings whenever you want it."
}

/// The name greetings use.
enum GreetingName {
    static let limit = 24

    /// What was typed, tidied: one line, single spaces, not too long for the space beside the camera.
    static func clean(_ typed: String) -> String {
        let words = typed.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(words.prefix(limit)).trimmingCharacters(in: .whitespaces)
    }

    /// `saved` is nil until someone has been asked: then the Mac account's first name is used. An empty
    /// answer means no name at all.
    static func resolve(saved: String?, account: String) -> String? {
        guard let saved else { return ArrivalLogic.firstName(account) }
        let name = clean(saved)
        return name.isEmpty ? nil : name
    }

    static func greet(_ greeting: String, _ name: String?) -> String { name.map { "\(greeting), \($0)" } ?? greeting }

    /// Shown under the name field as it's typed.
    static func preview(typed: String, at now: Date, calendar: Calendar = .current) -> String {
        let name = clean(typed)
        return "“\(greet(ArrivalLogic.greeting(at: now, calendar: calendar), name.isEmpty ? nil : name)).” It stays on this Mac."
    }
}

/// Two things worth saying later, when they can be seen: the first song, and the first dragged file.
enum IntroTip: String, CaseIterable {
    case music, shelf

    var title: String { self == .music ? "That’s your music" : "Drop it here" }
    var body: String {
        self == .music ? "Point at the notch to see the record. Drag the needle to skip ahead."
                       : "The shelf holds files until you drag them out again."
    }

    /// Each is said once (`pending` loses it), and never over something more important.
    static func canShow(_ tip: IntroTip, pending: [String], introRunning: Bool, alertShowing: Bool, notchHidden: Bool) -> Bool {
        pending.contains(tip.rawValue) && !introRunning && !alertShowing && !notchHidden
    }
}
