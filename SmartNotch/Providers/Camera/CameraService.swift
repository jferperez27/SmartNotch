import AVFoundation
import Combine

/// UI-facing camera authorization state.
enum CameraAuthState: Equatable { case notDetermined, authorized, denied, restricted, noDevice }

/// Pure decisions, so they can be unit-tested without a camera.
enum CameraLogic {
    static func state(from status: AVAuthorizationStatus) -> CameraAuthState {
        switch status {
        case .notDetermined: return .notDetermined
        case .authorized: return .authorized
        case .denied: return .denied
        case .restricted: return .restricted
        @unknown default: return .denied
        }
    }

    /// The session runs only when the feature is on, the Mirror tab is visible, and access is granted.
    /// Everything off ⇒ the camera is never powered, so the feature costs nothing when unused.
    static func shouldRun(enabled: Bool, visible: Bool, auth: CameraAuthState) -> Bool {
        enabled && visible && auth == .authorized
    }
}

/// Owns the `AVCaptureSession`. Non-isolated so start/stop/configure run off the main actor,
/// as AVFoundation wants; safe to hold from the main actor.
final class CameraSessionController: @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "dev.smartnotch.camera")
    private var configured = false

    func start() {
        queue.async { [self] in
            if !configured { configure() }
            guard session.inputs.isEmpty == false, !session.isRunning else { return }
            session.startRunning()
        }
    }

    func stop() {
        queue.async { [self] in
            guard session.isRunning else { return }
            session.stopRunning()
        }
    }

    private func configure() {
        configured = true
        session.beginConfiguration()
        session.sessionPreset = .high
        let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
            ?? AVCaptureDevice.default(for: .video)
        if let device, let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
            session.addInput(input)
        }
        session.commitConfiguration()
    }
}

/// The "Mirror" feature: a live front-camera preview in an expanded tab. Thin glue over
/// `CameraSessionController`; all branching logic lives in `CameraLogic`.
@MainActor
final class CameraService: ObservableObject {
    @Published private(set) var authState: CameraAuthState = .notDetermined
    /// Flip the preview horizontally so it reads like a mirror.
    @Published var mirrored = true

    let controller = CameraSessionController()
    var session: AVCaptureSession { controller.session }

    private var enabled = false
    private var visible = false

    init() { refreshAuthorization() }

    func setEnabled(_ on: Bool) { guard on != enabled else { return }; enabled = on; refresh() }
    func setVisible(_ on: Bool) { guard on != visible else { return }; visible = on; refresh() }

    func refreshAuthorization() {
        if AVCaptureDevice.default(for: .video) == nil {
            authState = .noDevice
        } else {
            authState = CameraLogic.state(from: AVCaptureDevice.authorizationStatus(for: .video))
        }
    }

    /// Triggers the one-time TCC prompt; the result flows back through `authState`.
    func requestAccess() {
        AVCaptureDevice.requestAccess(for: .video) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    private func refresh() {
        refreshAuthorization()
        if CameraLogic.shouldRun(enabled: enabled, visible: visible, auth: authState) {
            controller.start()
        } else {
            controller.stop()
        }
    }
}
