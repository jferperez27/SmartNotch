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
    case agent(name: String, title: String?, state: AgentStatus.State)
    /// A new iMessage / text. `text` is nil when previews are off.
    case message(from: String, text: String?, avatar: Data?, isGroup: Bool)
    /// A new email in the Gmail inbox. `subject` is nil when previews are off.
    case mail(from: String, subject: String?)

    var duration: TimeInterval {
        switch self {
        case .charging: return 2.2
        case .bluetooth: return 3.5
        case .focus: return 2.5
        case .timerDone: return 4
        case .volume: return 1.4
        case .brightness: return 1.4
        case .agent(_, _, let state): return state == .waiting ? 6 : 4.5
        case .message: return 5
        case .mail: return 5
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
        case .agent: return (58, 160)
        case .message: return (58, 190)
        case .mail: return (58, 190)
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
        }
    }

    enum Kind: String { case charging, bluetooth, focus, timer, volume, brightness, agent, message, mail }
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
