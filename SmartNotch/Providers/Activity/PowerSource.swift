import Foundation
import IOKit.ps

/// The Mac's battery and power adapter, as the activity sources see them.
@MainActor
protocol PowerSourceProviding: AnyObject {
    /// Current reading; nil on a Mac without a battery.
    func current() -> BatteryStats?
    /// Starts calling `onChange` whenever the power source changes (plugging in, each percent).
    /// Returns a token for `removeObserver`.
    func addObserver(_ onChange: @escaping () -> Void) -> Int
    func removeObserver(_ token: Int)
}

/// One `IOPSNotificationCreateRunLoopSource` for the whole app, shared by every source that cares
/// about power (charger connected, low battery). The run loop source exists only while at least
/// one observer is registered, so with both features off nothing is listening.
@MainActor
final class SystemPowerSource: PowerSourceProviding {
    static let shared = SystemPowerSource()

    private var runLoopSource: CFRunLoopSource?
    private var observers: [Int: () -> Void] = [:]
    private var nextToken = 0

    func current() -> BatteryStats? { BatterySampler.sample(includeHealth: false) }

    func addObserver(_ onChange: @escaping () -> Void) -> Int {
        nextToken += 1
        observers[nextToken] = onChange
        if runLoopSource == nil { attach() }
        return nextToken
    }

    func removeObserver(_ token: Int) {
        observers[token] = nil
        if observers.isEmpty, let src = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .defaultMode)
            runLoopSource = nil
        }
    }

    var isListening: Bool { runLoopSource != nil }

    private func attach() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let me = Unmanaged<SystemPowerSource>.fromOpaque(ctx).takeUnretainedValue()
            MainActor.assumeIsolated { me.changed() }
        }, context)?.takeRetainedValue() else { return }
        runLoopSource = src
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
    }

    private func changed() {
        for callback in Array(observers.values) { callback() }
    }
}

/// Scriptable power source for tests and `--mock` launches.
@MainActor
final class MockPowerSource: PowerSourceProviding {
    var battery: BatteryStats?
    private var observers: [Int: () -> Void] = [:]
    private var nextToken = 0
    var observerCount: Int { observers.count }

    init(percent: Double = 80, pluggedIn: Bool = false) {
        battery = BatteryStats(percent: percent, isCharging: pluggedIn, isPluggedIn: pluggedIn, minutesRemaining: nil)
    }

    func current() -> BatteryStats? { battery }
    func addObserver(_ onChange: @escaping () -> Void) -> Int {
        nextToken += 1; observers[nextToken] = onChange; return nextToken
    }
    func removeObserver(_ token: Int) { observers[token] = nil }

    /// Changes the reading and notifies, as the system would.
    func set(percent: Double, pluggedIn: Bool, minutesRemaining: Int? = nil) {
        battery = BatteryStats(percent: percent, isCharging: pluggedIn, isPluggedIn: pluggedIn, minutesRemaining: minutesRemaining)
        for callback in Array(observers.values) { callback() }
    }
}
