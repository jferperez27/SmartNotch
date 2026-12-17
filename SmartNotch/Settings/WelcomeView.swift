import AppKit
import SwiftUI

/// First-launch setup: welcome → pick a look (live preview) → extras → finish.
/// Every choice writes straight to the config, so the real notch updates as you go.
@MainActor
final class WelcomeWindowController {
    private var window: NSWindow?
    private unowned let context: AppContext

    init(context: AppContext) { self.context = context }

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 680, height: 600),
                             styleMask: [.titled, .closable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            let start = 0
            w.contentView = NSHostingView(rootView: WelcomeView(store: context.configStore, initialStep: start) { [weak self] in self?.finish() })
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func finish() {
        context.configStore.edit { $0.onboarded = true }
        window?.close()
    }
}

struct WelcomeView: View {
    @ObservedObject var store: ConfigStore
    var onFinish: () -> Void

    @State private var step: Int

    init(store: ConfigStore, initialStep: Int = 0, onFinish: @escaping () -> Void) {
        self.store = store
        self.onFinish = onFinish
        _step = State(initialValue: initialStep)
    }
    @StateObject private var preview = NotchPreviewModel(notch: CGSize(width: 208, height: 37))
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var launchError: String?

    private let steps = ["Welcome", "Look", "Extras", "Done"]

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                switch step {
                case 0: welcome
                case 1: look
                case 2: extras
                default: done
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.opacity)
            .padding(.horizontal, 40)
            .padding(.top, 36)

            footer
        }
        .frame(width: 680, height: 600)
        .background(.background)
        .animation(.easeInOut(duration: 0.25), value: step)
        .onAppear { preview.update(config: store.config); preview.phase = .wings }
        .onChange(of: store.config) { _, new in preview.update(config: new) }
    }

    // MARK: Steps

    private var welcome: some View {
        VStack(spacing: 18) {
            Spacer()
            ZStack {
                NotchShape(topRadius: 10, bottomRadius: 22).fill(.black).frame(width: 180, height: 64)
                HStack(spacing: 46) {
                    Image(systemName: "music.note").foregroundStyle(.pink)
                    Image(systemName: "waveform").foregroundStyle(.pink)
                }
                .font(.system(size: 16, weight: .semibold))
                .offset(y: 4)
            }
            Text("Welcome to SmartNotch").font(.system(size: 30, weight: .bold, design: .rounded))
            Text("Your notch becomes a quiet, live info surface: what's playing, how your Mac is doing, and what's next — without opening a window.")
                .font(.system(size: 14, design: .rounded)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).frame(maxWidth: 460)
            VStack(alignment: .leading, spacing: 10) {
                tip("cursorarrow.motionlines", "Hover the notch to peek; click or keep hovering to expand.")
                tip("menubar.rectangle", "Settings live in the capsule icon in your menu bar.")
                tip("lock.shield", "Nothing asks for permission until you turn on a feature that needs it.")
            }
            .padding(.top, 8)
            Spacer()
        }
    }

    private var look: some View {
        VStack(alignment: .leading, spacing: 16) {
            header("Pick a look", "You can change any of this later in Settings.")
            NotchPreview(model: preview, scale: 0.86)
                .frame(maxWidth: .infinity)
            HStack(spacing: 10) {
                ForEach([DisplayConfig.Preset.ambient, .monitor, .minimal]) { p in
                    presetCard(p)
                }
            }
            Toggle(isOn: store.binding(\.behavior.ambientMode)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Always visible (ambient mode)").font(.system(size: 13, weight: .semibold))
                    Text("Keep a live strip around the notch while you work instead of hiding it.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)
            Spacer(minLength: 0)
        }
    }

    private var extras: some View {
        VStack(alignment: .leading, spacing: 14) {
            header("Extras", "Turn on what you want. Items marked with a lock ask macOS for permission when enabled.")
            Form {
                Toggle("File shelf — drag files onto the notch", isOn: store.binding(\.extras.shelf))
                Toggle("Timer & Pomodoro", isOn: store.binding(\.extras.timer))
                Toggle("Charging, volume & brightness indicators", isOn: Binding(
                    get: { store.config.extras.chargingActivity },
                    set: { on in store.edit { $0.extras.chargingActivity = on; $0.extras.volumeActivity = on; $0.extras.brightnessActivity = on } }))
                HStack {
                    Toggle("Market ticker", isOn: store.binding(\.extras.market))
                    TextField("Symbol", text: store.binding(\.extras.marketSymbol))
                        .labelsHidden()
                        .frame(width: 90).textFieldStyle(.roundedBorder)
                        .disabled(!store.config.extras.market)
                }
                Toggle(isOn: store.binding(\.extras.calendar)) { Label("Next calendar event", systemImage: "lock.fill") }
                Toggle(isOn: store.binding(\.extras.bluetoothActivity)) { Label("AirPods & Bluetooth audio", systemImage: "lock.fill") }
                Toggle(isOn: store.binding(\.extras.mirror)) { Label("Mirror (camera)", systemImage: "lock.fill") }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            Spacer(minLength: 0)
        }
    }

    private var done: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "checkmark.circle.fill").font(.system(size: 54)).foregroundStyle(.green)
            Text("You're set").font(.system(size: 28, weight: .bold, design: .rounded))
            Text("SmartNotch is running in your menu bar.").foregroundStyle(.secondary)
            Toggle("Launch SmartNotch at login", isOn: Binding(get: { launchAtLogin }, set: { on in
                launchError = LaunchAtLogin.set(on)
                launchAtLogin = LaunchAtLogin.isEnabled
            }))
            .toggleStyle(.switch)
            .padding(.top, 6)
            if let launchError { Text(launchError).font(.caption).foregroundStyle(.red) }
            VStack(alignment: .leading, spacing: 10) {
                tip("arrow.triangle.2.circlepath", "Assign “Rotating Info” to a wing to cycle music, memory, events and markets.")
                tip("slider.horizontal.3", "Settings → Display lets you drag widgets into each wing.")
                tip("terminal", "Run `smartnotch` in Terminal to launch, rebuild or quit.")
            }
            .padding(.top, 10)
            Spacer()
        }
    }

    // MARK: Pieces

    private var footer: some View {
        HStack {
            HStack(spacing: 6) {
                ForEach(steps.indices, id: \.self) { i in
                    Capsule().fill(i == step ? Color.accentColor : Color.secondary.opacity(0.3))
                        .frame(width: i == step ? 18 : 7, height: 7)
                }
            }
            Spacer()
            if step < steps.count - 1 {
                Button("Skip") { onFinish() }.buttonStyle(.borderless).foregroundStyle(.secondary)
            }
            if step > 0 { Button("Back") { step -= 1 } }
            Button(step == steps.count - 1 ? "Start Using SmartNotch" : "Continue") {
                if step == steps.count - 1 { onFinish() } else { step += 1 }
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 18)
        .background(.bar)
    }

    private func header(_ title: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 24, weight: .bold, design: .rounded))
            Text(sub).font(.callout).foregroundStyle(.secondary)
        }
    }

    private func tip(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).frame(width: 20).foregroundStyle(.secondary)
            Text(text).font(.system(size: 13))
        }
    }

    private func presetCard(_ p: DisplayConfig.Preset) -> some View {
        let selected = store.config.preset == p
        return Button { store.apply(preset: p) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(p.title).font(.system(size: 13, weight: .semibold))
                Text(p.summary).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
    }
}
