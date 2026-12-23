import AppKit
import SwiftUI

/// The Software Update window: what's new, one Update button, and how it's going.
@MainActor
final class UpdateWindowController {
    private let updates: UpdateChecker
    private var window: NSWindow?

    init(updates: UpdateChecker) { self.updates = updates }

    /// `check`: the user asked, so look right away and show the answer. `quietly`: nobody asked,
    /// so appear without taking the keyboard from the app in front.
    func show(check: Bool = false, quietly: Bool = false) {
        if window == nil {
            let host = NSHostingController(rootView: UpdateView(updates: updates, close: { [weak self] in self?.window?.close() }))
            host.sizingOptions = .preferredContentSize
            let w = NSWindow(contentViewController: host)
            w.title = "Software Update"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        if quietly {
            window?.orderFrontRegardless()
        } else {
            NSApp.activate(ignoringOtherApps: true)
            window?.makeKeyAndOrderFront(nil)
        }
        if check { Task { await updates.check() } }
    }
}

struct UpdateView: View {
    @ObservedObject var updates: UpdateChecker
    var close: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let item = updates.available, !item.notes.isEmpty {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(item.notes.split(separator: "\n").enumerated()), id: \.offset) { _, line in
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Text("•").accessibilityHidden(true)
                                    Text(line).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                    }
                    .frame(height: 130)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                    .padding(.top, 6)
                }
                progress
                buttons.padding(.top, 8)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private var title: String {
        if let item = updates.available { return "SmartNotch \(item.version) is available" }
        switch updates.phase {
        case .failed: return "Couldn’t check for updates"
        case .upToDate: return "SmartNotch is up to date"
        default: return "Checking for updates…"
        }
    }

    private var detail: String {
        switch updates.phase {
        case .failed(let error): return error.localizedDescription
        case .downloading: return "Downloading…"
        case .installing: return "Installing. SmartNotch will reopen in a moment."
        default:
            return updates.available == nil ? "You have version \(updates.currentVersion)."
                : "You have version \(updates.currentVersion). SmartNotch closes and reopens to update; your settings stay as they are."
        }
    }

    @ViewBuilder private var progress: some View {
        switch updates.phase {
        case .checking, .installing: ProgressView().progressViewStyle(.linear).padding(.top, 6)
        case .downloading(let done): ProgressView(value: done).padding(.top, 6)
        default: EmptyView()
        }
    }

    private var buttons: some View {
        HStack {
            Spacer()
            if updates.available != nil {
                if case .failed = updates.phase {
                    Button("Open GitHub") { NSWorkspace.shared.open(UpdateChecker.downloadPage); close() }
                }
                Button("Later", action: close).keyboardShortcut(.cancelAction).disabled(updates.phase.isBusy)
                Button(isFailed ? "Try Again" : "Update") {
                    Task { await updates.install { NSApp.terminate(nil) } }
                }
                .keyboardShortcut(.defaultAction).disabled(updates.phase.isBusy)
            } else {
                Button("OK", action: close).keyboardShortcut(.defaultAction)
            }
        }
    }

    private var isFailed: Bool { if case .failed = updates.phase { true } else { false } }
}
