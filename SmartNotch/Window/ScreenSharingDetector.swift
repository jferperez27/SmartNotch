import AppKit
import ScreenCaptureKit

struct SharingWindow: Equatable {
    var owner: String
    var title: String
}

enum SharingHeuristics {
    /// ScreenCaptureKit can't say "someone is capturing you", but every sharing tool puts up
    /// a recognisable indicator window. This looks for those.
    static func looksLikeSharing(_ windows: [SharingWindow]) -> Bool {
        windows.contains { w in
            let owner = w.owner.lowercased(), title = w.title.lowercased()
            if owner == "screencaptureui" || owner.contains("screensharing") { return true }
            if owner == "zoom.us" && (title.contains("share toolbar") || title.contains("share statusbar") || title.contains("screen share")) { return true }
            if owner.contains("teams") && title.contains("sharing") { return true }
            if title.contains("is sharing your screen") || title.contains("stop sharing") || title.contains("you're sharing")
                || title.contains("you are sharing") { return true }
            if owner == "control center" && title.contains("screen recording") { return true }
            return false
        }
    }
}

@MainActor
protocol ScreenSharingDetecting: AnyObject {
    var onChange: ((Bool) -> Void)? { get set }
    var isSharing: Bool { get }
    func start()
    func stop()
}

/// Polls ScreenCaptureKit's window list every few seconds, but only while the rule is enabled.
/// Needs Screen Recording permission to read window titles; without it the heuristic can only
/// use owner names. Independently of detection, the panel is excluded from captures via
/// `sharingType = .none` while the rule is on, so it never appears in a shared screen.
@MainActor
final class ScreenCaptureKitSharingDetector: ScreenSharingDetecting {
    var onChange: ((Bool) -> Void)?
    private(set) var isSharing = false
    private var task: Task<Void, Never>?
    var interval: TimeInterval = 3

    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.poll()
                try? await Task.sleep(nanoseconds: UInt64((self?.interval ?? 3) * 1e9))
            }
        }
    }

    func stop() {
        task?.cancel(); task = nil
        if isSharing { isSharing = false; onChange?(false) }
    }

    private func poll() async {
        let windows: [SharingWindow]
        if let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) {
            windows = content.windows.map { SharingWindow(owner: $0.owningApplication?.applicationName ?? "", title: $0.title ?? "") }
        } else {
            // No permission: fall back to owner names from the (permission-free) CG list.
            windows = FullscreenDetector.currentWindows().map { SharingWindow(owner: $0.ownerName, title: "") }
        }
        let now = SharingHeuristics.looksLikeSharing(windows)
        if now != isSharing { isSharing = now; onChange?(now) }
    }
}

/// Hand-driven detector for the DEBUG menu and tests.
@MainActor
final class MockSharingDetector: ScreenSharingDetecting {
    var onChange: ((Bool) -> Void)?
    private(set) var isSharing = false
    private(set) var isRunning = false
    func start() { isRunning = true }
    func stop() { isRunning = false; set(false) }
    func set(_ sharing: Bool) {
        guard isRunning || !sharing, sharing != isSharing else { return }
        isSharing = sharing
        onChange?(sharing)
    }
}
