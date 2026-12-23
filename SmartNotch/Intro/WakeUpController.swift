import AppKit
import SwiftUI

/// Plays `WakeUpTimeline` in a window of its own over a notch, which stays asleep underneath until the
/// two look the same and can swap. Clicking the notch skips it.
@MainActor
final class WakeUpController {
    /// Stillness before the first knock: long enough to believe it's an ordinary notch.
    static let lead = 0.8
    private static let size = CGSize(width: 880, height: 420)

    private(set) weak var notch: NotchWindowController?
    private var screen = CGRect.zero
    private var panel: NSPanel?
    let tracker = HoverTracker()
    private var task: Task<Void, Never>?
    private var handOver: (() -> Void)?

    var isPlaying: Bool { panel != nil }

    /// `handOver` runs once, as the shape starts moving into its place beside the camera, or at once if
    /// it's skipped or stopped early.
    func play(on c: NotchWindowController, wing: CGFloat, handOver: @escaping () -> Void) {
        finish(fading: false)
        notch = c
        screen = c.metrics.screenFrame
        self.handOver = handOver
        c.setAsleep(true)

        let line = WakeUpTimeline(notch: c.metrics.notchSize, wing: wing, eyesInset: WingsContainer.edgeInset + NotchFace.wingWidth / 2)
        let start = Date().addingTimeInterval(Self.lead)
        let frame = CGRect(x: c.metrics.notchRect.midX - Self.size.width / 2, y: screen.maxY - Self.size.height,
                           width: Self.size.width, height: Self.size.height)
        let p = NotchPanel(frame: frame)
        p.level = NSWindow.Level(rawValue: NotchPanel.levelAboveMenuBar.rawValue + 1)
        p.sharingType = c.panel.sharingType
        let host = NotchHostingView(rootView: WakeUpView(line: line, start: start))
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: Self.size)
        p.contentView = host
        panel = p

        // Only the notch itself takes clicks, whatever size it is right now.
        let mid = c.metrics.notchRect.midX, top = screen.maxY
        tracker.hotRect = {
            let b = line.body(max(0, Date().timeIntervalSince(start)))
            return CGRect(x: mid + b.x - b.half, y: top - b.height, width: 2 * b.half, height: b.height + 40)
        }
        tracker.onInsideChanged = { [weak p] in p?.ignoresMouseEvents = !$0 }
        tracker.onClick = { [weak self] in self?.finish(fading: true) }
        p.orderFrontRegardless()
        tracker.start()

        task = Task { [weak self] in
            await Self.sleep(until: start.addingTimeInterval(WakeUpTimeline.settleAt))
            guard !Task.isCancelled else { return }
            self?.passOn()
            await Self.sleep(until: start.addingTimeInterval(WakeUpTimeline.duration))
            guard !Task.isCancelled else { return }
            self?.finish(fading: true)
        }
    }

    /// Ends it early if its notch has gone, moved or been hidden.
    func checkNotch(in all: [CGDirectDisplayID: NotchWindowController]) {
        guard isPlaying else { return }
        if let notch, !notch.isSuppressed, notch.metrics.screenFrame == screen, all.values.contains(where: { $0 === notch }) { return }
        finish(fading: false)
    }

    /// Wakes the real notch and takes this one away.
    func finish(fading: Bool) {
        guard let p = panel else { return }
        task?.cancel(); task = nil
        tracker.stop()
        panel = nil
        p.ignoresMouseEvents = true
        notch?.setAsleep(false)
        passOn()
        guard fading else { p.close(); return }
        Task {
            try? await Task.sleep(nanoseconds: 100_000_000)   // the notch below is back on screen first
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; p.animator().alphaValue = 0 },
                                                 completionHandler: { p.contentView = nil; p.close() })
        }
    }

    private func passOn() {
        let f = handOver
        handOver = nil
        f?()
    }

    private static func sleep(until date: Date) async {
        try? await Task.sleep(nanoseconds: UInt64(max(0, date.timeIntervalSinceNow) * 1e9))
    }
}
