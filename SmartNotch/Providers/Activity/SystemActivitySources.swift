import Foundation
import Combine
import CoreAudio
import IOBluetooth
import Intents

/// Fires once when AC power is connected. Listens to the shared power-source notification, so
/// it is entirely event-driven.
@MainActor
final class ChargingActivitySource: ActivityEventSource {
    private let subject = PassthroughSubject<TransientActivity, Never>()
    private let power: PowerSourceProviding
    private var token: Int?
    private var wasPluggedIn: Bool?
    var events: AnyPublisher<TransientActivity, Never> { subject.eraseToAnyPublisher() }

    init(power: PowerSourceProviding? = nil) { self.power = power ?? SystemPowerSource.shared }

    func start() {
        guard token == nil else { return }
        wasPluggedIn = power.current()?.isPluggedIn
        token = power.addObserver { [weak self] in self?.powerChanged() }
    }

    func stop() {
        if let token { power.removeObserver(token) }
        token = nil
    }

    private func powerChanged() {
        guard let b = power.current() else { return }
        defer { wasPluggedIn = b.isPluggedIn }
        if wasPluggedIn == false, b.isPluggedIn { subject.send(.charging(percent: Int(b.percent.rounded()))) }
    }
}

/// Bluetooth audio devices (AirPods, headphones, speakers) connecting.
@MainActor
final class BluetoothActivitySource: ActivityEventSource {
    private let subject = PassthroughSubject<TransientActivity, Never>()
    private var registration: IOBluetoothUserNotification?
    var events: AnyPublisher<TransientActivity, Never> { subject.eraseToAnyPublisher() }

    func start() {
        guard registration == nil else { return }
        registration = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(deviceConnected(_:device:)))
    }

    func stop() {
        registration?.unregister()
        registration = nil
    }

    @objc private func deviceConnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        // Major device class 4 = Audio/Video (headsets, headphones, speakers).
        guard device.deviceClassMajor == 4 else { return }
        let name = device.name ?? "Bluetooth device"
        subject.send(.bluetooth(name: name, batteryPercent: Self.battery(for: device)))
    }

    /// Best effort: battery percentage is not public API for audio devices, so read the
    /// Bluetooth daemon's cache. Returns nil when unavailable.
    static func battery(for device: IOBluetoothDevice) -> Int? {
        guard let addr = device.addressString?.replacingOccurrences(of: "-", with: ":").lowercased(),
              let cache = (UserDefaults(suiteName: "/Library/Preferences/com.apple.Bluetooth")?.dictionary(forKey: "DeviceCache")),
              let entry = cache.first(where: { $0.key.lowercased() == addr })?.value as? [String: Any] else { return nil }
        return BluetoothBattery.percent(from: entry)
    }
}

enum BluetoothBattery {
    /// Picks the lowest of whichever pod/case values exist (that's what's actionable), or the single value.
    static func percent(from entry: [String: Any]) -> Int? {
        let keys = ["BatteryPercentLeft", "BatteryPercentRight", "BatteryPercentCase", "BatteryPercentSingle", "BatteryPercent"]
        let values = keys.compactMap { (entry[$0] as? NSNumber)?.intValue }.filter { $0 > 0 && $0 <= 100 }
        let pods = keys.prefix(2).compactMap { (entry[$0] as? NSNumber)?.intValue }.filter { $0 > 0 }
        return (pods.min() ?? values.min())
    }
}

/// Focus on/off. macOS exposes only a boolean (and only with the user's permission), and no
/// change notification, so this checks every few seconds, and only while the feature is enabled.
@MainActor
final class FocusActivitySource: ActivityEventSource {
    private let subject = PassthroughSubject<TransientActivity, Never>()
    private var task: Task<Void, Never>?
    private var last: Bool?
    var interval: TimeInterval = 5
    var events: AnyPublisher<TransientActivity, Never> { subject.eraseToAnyPublisher() }

    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            let granted = await withCheckedContinuation { cont in
                INFocusStatusCenter.default.requestAuthorization { cont.resume(returning: $0 == .authorized) }
            }
            guard granted else { return }   // degrade silently: no permission, no events
            while !Task.isCancelled {
                self?.check()
                try? await Task.sleep(nanoseconds: UInt64((self?.interval ?? 5) * 1e9))
            }
        }
    }

    func stop() { task?.cancel(); task = nil; last = nil }

    private func check() {
        guard let on = INFocusStatusCenter.default.focusStatus.isFocused else { return }
        defer { last = on }
        if let last, last != on { subject.send(.focus(isOn: on, name: nil)) }
    }
}


/// Fires when the system output volume changes. Uses CoreAudio block listeners on the default
/// output device, so it is fully event-driven and needs no permission. It does not suppress the
/// stock macOS volume HUD (that would require killing a system process); it shows SmartNotch's
/// own indicator alongside it.
@MainActor
final class VolumeActivitySource: ActivityEventSource {
    private let subject = PassthroughSubject<TransientActivity, Never>()
    var events: AnyPublisher<TransientActivity, Never> { subject.eraseToAnyPublisher() }

    private var device = AudioObjectID(kAudioObjectUnknown)
    private var started = false
    private var lastPercent: Int = -1
    private let queue = DispatchQueue(label: "dev.smartnotch.volume")

    private var volumeAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyVolumeScalar, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    private var defaultDeviceAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)

    func start() {
        guard !started else { return }
        started = true
        attachToDefaultDevice()
        // Re-attach when the default output device changes.
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &defaultDeviceAddress, queue, deviceBlock)
        lastPercent = currentPercent() ?? -1
    }

    /// Removes both listeners. CoreAudio matches listeners by block identity, so the same block
    /// objects must be passed back; before this, every off/on toggle leaked a device listener.
    func stop() {
        guard started else { return }
        started = false
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &defaultDeviceAddress, queue, deviceBlock)
        if device != kAudioObjectUnknown {
            AudioObjectRemovePropertyListenerBlock(device, &volumeAddress, queue, volumeBlock)
            device = AudioObjectID(kAudioObjectUnknown)
        }
    }

    private lazy var deviceBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        Task { @MainActor in
            guard let self, self.started else { return }
            self.attachToDefaultDevice()
        }
    }

    private lazy var volumeBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        Task { @MainActor in self?.volumeChanged() }
    }

    private func attachToDefaultDevice() {
        var newDevice = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &defaultDeviceAddress, 0, nil, &size, &newDevice)
        guard status == noErr, newDevice != kAudioObjectUnknown, newDevice != device else { return }
        if device != kAudioObjectUnknown {
            AudioObjectRemovePropertyListenerBlock(device, &volumeAddress, queue, volumeBlock)
        }
        device = newDevice
        if AudioObjectHasProperty(device, &volumeAddress) {
            AudioObjectAddPropertyListenerBlock(device, &volumeAddress, queue, volumeBlock)
        }
    }

    private func currentPercent() -> Int? {
        guard device != kAudioObjectUnknown, AudioObjectHasProperty(device, &volumeAddress) else { return nil }
        var scalar: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(device, &volumeAddress, 0, nil, &size, &scalar) == noErr else { return nil }
        return Int((scalar * 100).rounded())
    }

    private func volumeChanged() {
        guard let pct = currentPercent(), pct != lastPercent else { return }
        lastPercent = pct
        subject.send(.volume(percent: pct))
    }
}

/// Screen-brightness changes. Brightness has no public read API, so this uses the private
/// `DisplayServices` framework, resolved at runtime with dlsym. If the symbol is missing or the
/// Mac doesn't answer (some external displays), the source simply emits nothing — it degrades.
///
/// It registers for DisplayServices' change notifications. Until the first notification proves
/// they're delivered on this Mac it keeps a slow safety poll (every 2 s; 4 Hz if registration
/// failed); once one arrives the poll stops for good, so the steady state has no timer at all
/// (the old code woke the main thread 4×/s forever).
@MainActor
final class BrightnessActivitySource: ActivityEventSource {
    private typealias GetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias RegisterFn = @convention(c) (CGDirectDisplayID, UnsafeRawPointer?, CFNotificationCallback) -> Int32
    private typealias UnregisterFn = @convention(c) (CGDirectDisplayID, UnsafeRawPointer?) -> Int32
    private let subject = PassthroughSubject<TransientActivity, Never>()
    var events: AnyPublisher<TransientActivity, Never> { subject.eraseToAnyPublisher() }

    private let getBrightness: GetBrightnessFn?
    private let register: RegisterFn?
    private let unregister: UnregisterFn?
    private var task: Task<Void, Never>?
    private var last: Int = -1
    private var registeredDisplay: CGDirectDisplayID?
    /// Set once a change notification has actually arrived; polling is unnecessary after that.
    private(set) var notificationsProven = false
    var interval: TimeInterval = 0.25
    private static weak var active: BrightnessActivitySource?

    init() {
        let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
        getBrightness = dlsym(handle, "DisplayServicesGetBrightness").map { unsafeBitCast($0, to: GetBrightnessFn.self) }
        register = dlsym(handle, "DisplayServicesRegisterForBrightnessChangeNotifications").map { unsafeBitCast($0, to: RegisterFn.self) }
        unregister = dlsym(handle, "DisplayServicesUnregisterForBrightnessChangeNotifications").map { unsafeBitCast($0, to: UnregisterFn.self) }
    }

    func start() {
        guard task == nil, registeredDisplay == nil, getBrightness != nil else { return }
        last = currentPercent() ?? -1
        if let register {
            // The observer is just the display id (as Lunar does); the callback reaches us through a
            // weak static, so a late notification can never touch a freed object.
            let display = CGMainDisplayID()
            Self.active = self
            if register(display, UnsafeRawPointer(bitPattern: UInt(display)), { _, _, _, _, _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { BrightnessActivitySource.active?.notified() } }
            }) == 0 {
                registeredDisplay = display
            }
        }
        if !notificationsProven { startPolling() }
    }

    /// Seconds between safety polls: slow while notifications are expected, fast without them.
    var pollInterval: TimeInterval { registeredDisplay == nil ? interval : Self.safetyInterval }
    static let safetyInterval: TimeInterval = 2

    func stop() {
        task?.cancel(); task = nil
        if let d = registeredDisplay {
            _ = unregister?(d, UnsafeRawPointer(bitPattern: UInt(d)))
            registeredDisplay = nil
        }
        last = -1
    }

    private func startPolling() {
        task = Task { [weak self] in
            while !Task.isCancelled {
                self?.check()
                try? await Task.sleep(nanoseconds: UInt64((self?.pollInterval ?? 0.25) * 1e9))
            }
        }
    }

    private func notified() {
        guard registeredDisplay != nil else { return }   // arrived after stop()
        if !notificationsProven {
            notificationsProven = true
            task?.cancel(); task = nil
        }
        check()
    }

    private func currentPercent() -> Int? {
        guard let getBrightness else { return nil }
        var value: Float = 0
        guard getBrightness(CGMainDisplayID(), &value) == 0, value >= 0, value <= 1 else { return nil }
        return Int((value * 100).rounded())
    }

    private func check() {
        guard let pct = currentPercent(), pct != last else { return }
        defer { last = pct }
        // Skip the first reading (last == -1) so we don't fire a spurious activity on start.
        if last >= 0 { subject.send(.brightness(percent: pct)) }
    }
}
