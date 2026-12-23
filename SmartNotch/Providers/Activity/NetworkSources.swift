import Foundation
import Combine
import Network
import CoreWLAN
import AppKit

/// What the network alerts care about in a path update.
struct NetworkSnapshot: Equatable {
    var wifi: Bool
    var vpn: Bool

    /// VPN clients route through tunnel interfaces named utun*, ipsec* or ppp*.
    static func isTunnel(_ name: String) -> Bool {
        ["utun", "ipsec", "ppp"].contains { name.hasPrefix($0) }
    }

    init(wifi: Bool, vpn: Bool) { self.wifi = wifi; self.vpn = vpn }

    /// From a path: Wi-Fi when the path is usable and a Wi-Fi interface is among its interfaces;
    /// VPN when a tunnel interface is.
    init(satisfied: Bool, interfaces: [(name: String, isWiFi: Bool)]) {
        wifi = satisfied && interfaces.contains { $0.isWiFi }
        vpn = satisfied && interfaces.contains { Self.isTunnel($0.name) }
    }
}

enum NetworkChange: Equatable {
    case wifiConnected(name: String?)
    case wifiDisconnected
    case vpnConnected
    case vpnDisconnected
}

/// Turns path updates into alerts. Pure, driven by explicit times:
/// - a change only counts once it has held for `settle` seconds, so a blip that flaps back
///   within that window produces nothing;
/// - right after the Mac wakes (`quiet(until:)`), changes are absorbed silently: every wake
///   reconnects Wi-Fi, which isn't news;
/// - if Wi-Fi itself changed, that's the one alert (a VPN drops with it anyway).
struct NetworkSettler: Equatable {
    static let settle: TimeInterval = 5

    private(set) var committed: NetworkSnapshot?
    private(set) var latest: NetworkSnapshot?
    private(set) var changedAt: Date?
    private var quietUntil: Date?

    /// Records an update; returns when to call `settle(now:)`, if a change is pending.
    mutating func observe(_ s: NetworkSnapshot, now: Date) -> Date? {
        guard let committed else { self.committed = s; latest = s; return nil }
        if s == latest { return changedAt.map { $0.addingTimeInterval(Self.settle) } }
        latest = s
        if s == committed { changedAt = nil; return nil }   // flapped back
        changedAt = now
        return now.addingTimeInterval(Self.settle)
    }

    mutating func quiet(until date: Date) { quietUntil = date }

    /// Commits a change that has held long enough; returns the alert for it, if any.
    mutating func settle(now: Date, wifi wantWiFi: Bool = true, vpn wantVPN: Bool = true) -> NetworkChange? {
        guard let committed, let latest, let changedAt, now.timeIntervalSince(changedAt) >= Self.settle - 0.01 else { return nil }
        self.committed = latest
        self.changedAt = nil
        if let q = quietUntil, changedAt < q { return nil }
        if latest.wifi != committed.wifi {
            return wantWiFi ? (latest.wifi ? .wifiConnected(name: nil) : .wifiDisconnected) : nil
        }
        if latest.vpn != committed.vpn, wantVPN { return latest.vpn ? .vpnConnected : .vpnDisconnected }
        return nil
    }
}

@MainActor
protocol NetworkPathProviding: AnyObject {
    func start(_ onUpdate: @escaping (NetworkSnapshot) -> Void)
    func stop()
    /// The current Wi-Fi network's name, only if macOS gives it without asking for anything
    /// (since macOS 14 it needs Location access, which this never requests).
    func wifiName() -> String?
}

/// `NWPathMonitor`: pushed by the system, no polling.
@MainActor
final class SystemNetworkPath: NetworkPathProviding {
    private var monitor: NWPathMonitor?
    private let queue = DispatchQueue(label: "dev.smartnotch.network-path", qos: .utility)

    func start(_ onUpdate: @escaping (NetworkSnapshot) -> Void) {
        guard monitor == nil else { return }
        let m = NWPathMonitor()
        m.pathUpdateHandler = { path in
            let snapshot = NetworkSnapshot(satisfied: path.status == .satisfied,
                                           interfaces: path.availableInterfaces.map { ($0.name, $0.type == .wifi) })
            DispatchQueue.main.async { MainActor.assumeIsolated { onUpdate(snapshot) } }
        }
        m.start(queue: queue)
        monitor = m
    }

    func stop() {
        monitor?.cancel()
        monitor = nil
    }

    func wifiName() -> String? {
        guard let ssid = CWWiFiClient.shared().interface()?.ssid(), !ssid.isEmpty else { return nil }
        return ssid
    }
}

#if DEBUG
@MainActor
final class MockNetworkPath: NetworkPathProviding {
    private var onUpdate: ((NetworkSnapshot) -> Void)?
    var name: String? = "Harbor Guest"
    var isRunning: Bool { onUpdate != nil }
    func start(_ onUpdate: @escaping (NetworkSnapshot) -> Void) { self.onUpdate = onUpdate }
    func stop() { onUpdate = nil }
    func wifiName() -> String? { name }
    func send(_ s: NetworkSnapshot) { onUpdate?(s) }
}
#endif

/// Wi-Fi dropped / reconnected, VPN on / off.
@MainActor
final class NetworkActivitySource: ActivityEventSource {
    private let subject = PassthroughSubject<TransientActivity, Never>()
    private let provider: NetworkPathProviding
    private var settler = NetworkSettler()
    private var settleTask: Task<Void, Never>?
    private var wakeObserver: NSObjectProtocol?
    var reportWiFi = true
    var reportVPN = true
    /// Changes in this window after waking are absorbed.
    static let wakeQuiet: TimeInterval = 30
    var now: () -> Date = Date.init
    var events: AnyPublisher<TransientActivity, Never> { subject.eraseToAnyPublisher() }

    init(provider: NetworkPathProviding? = nil) { self.provider = provider ?? SystemNetworkPath() }

    func start() {
        guard wakeObserver == nil else { return }
        settler = NetworkSettler()
        provider.start { [weak self] s in self?.update(s) }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.didWake() }
        }
    }

    func stop() {
        provider.stop()
        settleTask?.cancel(); settleTask = nil
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
    }

    func didWake() { settler.quiet(until: now().addingTimeInterval(Self.wakeQuiet)) }

    private func update(_ s: NetworkSnapshot) {
        let due = settler.observe(s, now: now())
        settleTask?.cancel(); settleTask = nil
        guard let due else { return }
        settleTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, due.timeIntervalSince(self?.now() ?? due)) * 1e9))
            guard !Task.isCancelled else { return }
            self?.settleNow()
        }
    }

    /// Exposed for tests (which drive the clock instead of sleeping).
    func settleNow() {
        guard var change = settler.settle(now: now(), wifi: reportWiFi, vpn: reportVPN) else { return }
        if case .wifiConnected = change { change = .wifiConnected(name: provider.wifiName()) }
        subject.send(.network(change))
    }
}
