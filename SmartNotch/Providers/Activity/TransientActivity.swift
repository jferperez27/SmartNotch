import Foundation
import Combine
import CoreGraphics

/// Short-lived things that briefly take over the wings.
enum TransientActivity: Equatable {
    case charging(percent: Int)
    case bluetooth(name: String, batteryPercent: Int?)
    case focus(isOn: Bool, name: String?)
    case timerDone(title: String)
    case volume(percent: Int)
    case brightness(percent: Int)
    /// An agent finished, failed, or needs you.
    case agent(name: String, title: String?, state: AgentStatus.State, provider: AgentProvider = .other)
    /// A new iMessage / text. `text` is nil when previews are off.
    case message(from: String, text: String?, avatar: Data?, isGroup: Bool)
    /// A new email in the Gmail inbox. `subject` is nil when previews are off.
    case mail(from: String, subject: String?)
    /// The Mac's battery crossed one of the low-battery levels. `minutesRemaining` is macOS's
    /// estimate, only filled in for the critical level.
    case lowBattery(percent: Int, urgency: AlertUrgency, minutesRemaining: Int?)
    /// The Mac reached a serious (or critical) thermal state: macOS is slowing it down.
    case thermal(critical: Bool)
    /// The system reported memory pressure; `app` is the biggest user, when one could be found.
    case memoryPressure(critical: Bool, app: String?, bytes: UInt64?)
    /// Wi-Fi dropped or came back, a VPN connected or disconnected.
    case network(NetworkChange)
    /// An official weather alert for your location was issued, extended or cancelled.
    case weatherAlert(event: String, level: WeatherAlertLevel, change: WeatherAlertChange, until: Date?)
    /// Rain is about to start after a dry stretch.
    case rainSoon(minutes: Int)
    /// The quiet hello on coming back to the Mac; hovering it opens the full greeting.
    case hello(ArrivalHello)

    var duration: TimeInterval {
        switch self {
        case .charging: return 2.2
        case .bluetooth: return 3.5
        case .focus: return 2.5
        case .timerDone: return 4
        case .volume: return 1.4
        case .brightness: return 1.4
        case .agent(_, _, let state, _): return state == .waiting ? 6 : 4.5
        case .message: return 5
        case .mail: return 5
        case .lowBattery(_, let urgency, _):
            switch urgency {
            case .quiet, .notice: return 3
            case .elevated: return 5
            case .critical: return 15
            }
        case .thermal(let critical): return critical ? 6 : 4.5
        case .memoryPressure(let critical, _, _): return critical ? 6 : 5
        case .network: return 3
        case .weatherAlert(_, let level, let change, _):
            if change == .cancelled { return 5 }
            return level == .extreme ? .infinity : 10
        case .rainSoon: return 5
        case .hello: return HelloTimeline.duration
        }
    }

    /// Hovering the notch counts as having seen it: the alert goes away instead of waiting out
    /// its duration. Used by alerts that stay up for a long time.
    var dismissesOnHover: Bool { urgency >= .critical }

    /// How urgent this is. Critical alerts aren't lost to a passing volume or brightness change:
    /// they come back once it's done.
    var urgency: AlertUrgency {
        switch self {
        case .lowBattery(_, let u, _): return u
        case .thermal(let critical): return critical ? .elevated : .notice
        case .memoryPressure(let critical, _, _): return critical ? .elevated : .notice
        case .weatherAlert(_, let level, let change, _): return change == .cancelled ? .quiet : level.urgency
        default: return .notice
        }
    }

    /// Width of the (left, right) wing while this activity is showing.
    var wingWidths: (left: CGFloat, right: CGFloat) {
        switch self {
        case .charging: return (58, 84)
        case .bluetooth: return (58, 136)
        case .focus: return (58, 92)
        case .timerDone: return (58, 92)
        case .volume: return (46, 110)
        case .brightness: return (46, 110)
        case .agent(_, _, _, let provider): return (58, provider == .other ? 160 : 190)
        case .message: return (58, 190)
        case .mail: return (58, 190)
        case .lowBattery(_, let urgency, let minutes):
            return (58, urgency == .critical && minutes != nil ? 120 : 92)
        case .thermal: return (58, 130)
        case .memoryPressure(_, let app, _): return (58, app == nil ? 140 : 200)
        case .network(let change):
            if case .wifiConnected(let name?) = change { return (58, min(200, 110 + CGFloat(name.count) * 5)) }
            return (58, 120)
        case .weatherAlert(let event, _, _, _): return (58, min(220, max(150, 40 + CGFloat(event.count) * 6.5)))
        case .rainSoon: return (58, 150)
        case .hello(let h): return (h.wingWidth, h.wingWidth)
        }
    }

    var kind: Kind {
        switch self {
        case .charging: return .charging
        case .bluetooth: return .bluetooth
        case .focus: return .focus
        case .timerDone: return .timer
        case .volume: return .volume
        case .brightness: return .brightness
        case .agent: return .agent
        case .message: return .message
        case .mail: return .mail
        case .lowBattery: return .lowBattery
        case .thermal: return .thermal
        case .memoryPressure: return .memoryPressure
        case .network: return .network
        case .weatherAlert: return .weatherAlert
        case .rainSoon: return .rainSoon
        case .hello: return .hello
        }
    }

    enum Kind: String { case charging, bluetooth, focus, timer, volume, brightness, agent, message, mail, lowBattery, thermal, memoryPressure, network, weatherAlert, rainSoon, hello }
}

/// How loud an alert is. Shared by every alert so colors and timing stay consistent:
/// quiet → only in the expanded view, notice → amber peek, elevated → orange and longer,
/// critical → red, stays up until seen.
enum AlertUrgency: Int, Comparable, Codable {
    case quiet, notice, elevated, critical
    static func < (a: AlertUrgency, b: AlertUrgency) -> Bool { a.rawValue < b.rawValue }
}

/// A source of transient activities. Must do nothing (no observers, no timers) until `start()`.
@MainActor
protocol ActivityEventSource: AnyObject {
    var events: AnyPublisher<TransientActivity, Never> { get }
    func start()
    func stop()
}

/// Controllable source for tests and the DEBUG menu.
@MainActor
final class MockActivitySource: ActivityEventSource {
    private let subject = PassthroughSubject<TransientActivity, Never>()
    private(set) var isRunning = false
    var events: AnyPublisher<TransientActivity, Never> { subject.eraseToAnyPublisher() }
    func start() { isRunning = true }
    func stop() { isRunning = false }
    func emit(_ a: TransientActivity) { if isRunning { subject.send(a) } }
}
