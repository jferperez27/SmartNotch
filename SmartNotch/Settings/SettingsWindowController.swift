import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController {
    private var window: NSWindow?
    private var pendingPage: SettingsPage?
    private unowned let context: AppContext

    init(context: AppContext) { self.context = context }

    /// Opens Settings, on `page` if given (rebuilding the window so it starts there).
    func show(page: SettingsPage? = nil) {
        if let page, window != nil {
            window?.close()
            window = nil
            pendingPage = page
        } else if let page {
            pendingPage = page
        }
        if window == nil {
            let start = SettingsPage.layout
            let host = NSHostingController(rootView: SettingsView(context: context, initialPage: pendingPage ?? start))
            pendingPage = nil
            // Let SwiftUI drive the toolbar (sidebar search) of this AppKit window; SettingsView sets
            // the title and subtitle itself.
            host.sceneBridgingOptions = [.toolbars]
            let w = NSWindow(contentViewController: host)
            w.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
            w.toolbarStyle = .unified
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
