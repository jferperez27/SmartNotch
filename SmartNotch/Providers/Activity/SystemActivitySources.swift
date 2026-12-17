import Foundation
import Combine
import IOKit.ps
import CoreAudio
import IOBluetooth
import Intents

/// Fires once when AC power is connected. Uses the power-source change notification, so it
/// is entirely event-driven.
@MainActor
final class ChargingActivitySource: ActivityEventSource {
    private let subject = PassthroughSubject<TransientActivity, Never>()
    private var runLoopSource: CFRunLoopSource?
    private var wasPluggedIn: Bool?
    var events: AnyPublisher<TransientActivity, Never> { subject.eraseToAnyPublisher() }

    func start() {
        guard runLoopSource == nil else { return }
        wasPluggedIn = BatterySampler.sample()?.isPluggedIn
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let src = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let me = Unmanaged<ChargingActivitySource>.fromOpaque(ctx).takeUnretainedValue()
            MainActor.assumeIsolated { me.powerChanged() }
        }, context)?.takeRetainedValue() else { return }
        runLoopSource = src
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .defaultMode)
    }

    func stop() {
        if let src = runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .defaultMode) }
        runLoopSource = nil
    }

    private func powerChanged() {
        guard let b = BatterySampler.sample() else { return }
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
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &defaultDeviceAddress, queue) { [weak self] _, _ in
            Task { @MainActor in self?.attachToDefaultDevice() }
        }
        lastPercent = currentPercent() ?? -1
    }

    func stop() {
        started = false
        if device != kAudioObjectUnknown {
            AudioObjectRemovePropertyListenerBlock(device, &volumeAddress, queue, volumeBlock)
        }
    }

    private lazy var volumeBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        Task { @MainActor in self?.volumeChanged() }
    }

    private func attachToDefaultDevice() {
        var newDevice = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &defaultDeviceAddress, 0, nil, &size, &newDevice)
        guard status == noErr, newDevice != kAudioObjectUnknown else { return }
        if device != kAudioObjectUnknown, device != newDevice {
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
/// Polls at ~4 Hz only while enabled; no polling otherwise.
@MainActor
final class BrightnessActivitySource: ActivityEventSource {
    private typealias GetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private let subject = PassthroughSubject<TransientActivity, Never>()
    var events: AnyPublisher<TransientActivity, Never> { subject.eraseToAnyPublisher() }

    private let getBrightness: GetBrightnessFn?
    private var task: Task<Void, Never>?
    private var last: Int = -1
    var interval: TimeInterval = 0.25

    init() {
        let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
        getBrightness = dlsym(handle, "DisplayServicesGetBrightness").map { unsafeBitCast($0, to: GetBrightnessFn.self) }
    }

    func start() {
        guard task == nil, getBrightness != nil else { return }
        last = currentPercent() ?? -1
        task = Task { [weak self] in
            while !Task.isCancelled {
                self?.check()
                try? await Task.sleep(nanoseconds: UInt64((self?.interval ?? 0.25) * 1e9))
            }
        }
    }

    func stop() { task?.cancel(); task = nil; last = -1 }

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
