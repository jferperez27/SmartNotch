import AppKit
import EventKit

/// When the user leaves (sleep, screens off, screen locked, switched user) and comes back
/// (unlocked, or woke without a lock). Notifications only; no polling.
@MainActor
protocol PresenceMonitoring: AnyObject {
    func start(away: @escaping (Date) -> Void, back: @escaping (Date) -> Void)
    func stop()
}

@MainActor
final class SystemPresenceMonitor: PresenceMonitoring {
    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []

    func start(away: @escaping (Date) -> Void, back: @escaping (Date) -> Void) {
        guard tokens.isEmpty else { return }
        let ws = NSWorkspace.shared.notificationCenter
        let dist = DistributedNotificationCenter.default()
        func on(_ center: NotificationCenter, _ name: Notification.Name, _ body: @escaping () -> Void) {
            tokens.append((center, center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { body() }
            }))
        }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            on(ws, name) { away(Date()) }
        }
        on(dist, Notification.Name("com.apple.screenIsLocked")) { away(Date()) }
        on(dist, Notification.Name("com.apple.screenIsUnlocked")) { back(Date()) }
        on(ws, NSWorkspace.sessionDidBecomeActiveNotification) { back(Date()) }
        // Waking straight to the desktop (no password after sleep) has no unlock; with a lock
        // screen, the unlock notification follows instead.
        on(ws, NSWorkspace.screensDidWakeNotification) { if !Self.screenIsLocked { back(Date()) } }
    }

    func stop() {
        for (center, token) in tokens { center.removeObserver(token) }
        tokens = []
    }

    static var screenIsLocked: Bool {
        guard let d = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (d["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }
}

#if DEBUG
@MainActor
final class MockPresenceMonitor: PresenceMonitoring {
    private var away: ((Date) -> Void)?
    private var back: ((Date) -> Void)?
    var isRunning: Bool { away != nil }
    func start(away: @escaping (Date) -> Void, back: @escaping (Date) -> Void) { self.away = away; self.back = back }
    func stop() { away = nil; back = nil }
    func leave(at d: Date) { away?(d) }
    func returnBack(at d: Date) { back?(d) }
}
#endif

// MARK: Reminders

@MainActor
protocol RemindersProviding: AnyObject {
    /// Titles of incomplete reminders due by the end of `day` (overdue included). Asks for
    /// Reminders access the first time; nil when refused.
    func dueBy(_ end: Date) async -> [String]?
}

@MainActor
final class EventKitRemindersProvider: RemindersProviding {
    private var store: EKEventStore?

    func dueBy(_ end: Date) async -> [String]? {
        let store = self.store ?? EKEventStore()
        self.store = store
        guard (try? await store.requestFullAccessToReminders()) == true else { return nil }
        let pred = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: end, calendars: nil)
        let titles: [String] = await withCheckedContinuation { cont in
            store.fetchReminders(matching: pred) { items in
                cont.resume(returning: (items ?? []).compactMap { $0.title }.filter { !$0.isEmpty })
            }
        }
        return titles
    }
}

#if DEBUG
@MainActor
final class MockRemindersProvider: RemindersProviding {
    var titles: [String]? = ["Water the plants", "Send the Riverton invoice"]
    private(set) var asked = 0
    func dueBy(_ end: Date) async -> [String]? { asked += 1; return titles }
}
#endif
