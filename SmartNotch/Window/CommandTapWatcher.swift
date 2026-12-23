import AppKit

/// Recognizes ⌘ pressed and released on its own, quickly: not ⌘C, not ⌘-click, not ⌘ held while
/// thinking. Pure; fed with samples.
struct CommandTap: Equatable {
    struct Sample: Equatable {
        var command: Bool
        /// Shift, option, control or fn is down too.
        var otherModifiers: Bool
        /// Counts key presses, clicks and scrolling so far; any change spoils the tap.
        var inputs: UInt32
        var time: TimeInterval
    }

    static let maxHold: TimeInterval = 0.45
    private var last: Sample?
    /// Set while ⌘ is down and nothing else has happened.
    private var pressed: Sample?

    /// True when this sample completes a tap.
    mutating func feed(_ s: Sample) -> Bool {
        defer { last = s }
        guard let last else { return false }   // already down when watching began: not a tap
        if s.command {
            if !last.command { pressed = s.otherModifiers || s.inputs != last.inputs ? nil : s }
            else if s.otherModifiers || s.inputs != pressed?.inputs { pressed = nil }
            return false
        }
        defer { pressed = nil }
        guard let p = pressed else { return false }
        return !s.otherModifiers && s.inputs == p.inputs && s.time - p.time <= Self.maxHold
    }
}

/// Watches for a ⌘ tap while a greeting is on offer. It samples the modifier keys and how many
/// (not which) keys have been pressed, neither of which needs a permission, and runs only for the
/// few seconds the greeting is showing.
@MainActor
final class CommandTapWatcher {
    var onTap: (() -> Void)?
    private var tap = CommandTap()
    private var timer: Timer?
    var isWatching: Bool { timer != nil }

    func start() {
        guard timer == nil else { return }
        tap = CommandTap()
        let t = Timer(timeInterval: 1.0 / 40, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.tap.feed(Self.sample()) else { return }
                self.onTap?()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() { timer?.invalidate(); timer = nil }

    private static func sample() -> CommandTap.Sample {
        let flags = NSEvent.modifierFlags.intersection([.command, .shift, .option, .control, .function])
        let inputs = [CGEventType.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel]
            .reduce(UInt32(0)) { $0 &+ CGEventSource.counterForEventType(.combinedSessionState, eventType: $1) }
        return CommandTap.Sample(command: flags.contains(.command), otherModifiers: !flags.subtracting(.command).isEmpty,
                                 inputs: inputs, time: ProcessInfo.processInfo.systemUptime)
    }

    deinit { timer?.invalidate() }
}
