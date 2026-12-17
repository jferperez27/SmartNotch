import SwiftUI
import AVFoundation

/// Hosts an `AVCaptureVideoPreviewLayer` for the live camera feed.
struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession
    var mirrored: Bool

    func makeNSView(context: Context) -> PreviewNSView {
        let v = PreviewNSView()
        v.previewLayer.session = session
        v.previewLayer.videoGravity = .resizeAspectFill
        return v
    }

    func updateNSView(_ view: PreviewNSView, context: Context) {
        view.previewLayer.session = session
        if let conn = view.previewLayer.connection, conn.isVideoMirroringSupported {
            conn.automaticallyAdjustsVideoMirroring = false
            conn.isVideoMirrored = mirrored
        }
    }

    final class PreviewNSView: NSView {
        let previewLayer = AVCaptureVideoPreviewLayer()
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer = CALayer()
            layer?.addSublayer(previewLayer)
        }
        required init?(coder: NSCoder) { nil }
        override func layout() {
            super.layout()
            previewLayer.frame = bounds
        }
    }
}

/// The Mirror tab. Shows the preview when authorized, otherwise a state-appropriate prompt.
struct MirrorTabView: View {
    @ObservedObject var camera: CameraService

    var body: some View {
        ZStack {
            switch camera.authState {
            case .authorized:
                CameraPreview(session: camera.session, mirrored: camera.mirrored)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(alignment: .bottomTrailing) {
                        Button { camera.mirrored.toggle() } label: {
                            Image(systemName: camera.mirrored ? "arrow.left.arrow.right" : "arrow.left.arrow.right.circle")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(6)
                                .background(Circle().fill(.black.opacity(0.4)))
                        }
                        .buttonStyle(PressScaleStyle())
                        .padding(8)
                        .help("Flip horizontally")
                    }
            case .notDetermined:
                prompt("camera", "Mirror", "Use the front camera as a mirror.", "Enable Camera") { camera.requestAccess() }
            case .denied, .restricted:
                prompt("camera.badge.ellipsis", "Camera access is off",
                       "Allow it in System Settings → Privacy & Security → Camera.", "Open Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                        NSWorkspace.shared.open(url)
                    }
                }
            case .noDevice:
                message("video.slash", "No camera found")
            }
        }
        .onAppear { camera.setVisible(true) }
        .onDisappear { camera.setVisible(false) }
    }

    private func prompt(_ symbol: String, _ title: String, _ sub: String, _ button: String, _ action: @escaping () -> Void) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 22, weight: .semibold))
            Text(title).font(.notch(12, .semibold))
            Text(sub).font(.notch(10)).foregroundStyle(.white.opacity(0.4)).multilineTextAlignment(.center)
            Button(button, action: action)
                .buttonStyle(PressScaleStyle())
                .font(.notch(11, .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(Capsule().fill(.white.opacity(0.14)))
                .padding(.top, 2)
        }
        .foregroundStyle(.white.opacity(0.6))
    }

    private func message(_ symbol: String, _ title: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 20, weight: .semibold))
            Text(title).font(.notch(12, .medium))
        }
        .foregroundStyle(.white.opacity(0.45))
    }
}
