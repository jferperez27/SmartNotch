import AppKit

/// Menu bar item: Settings, Quit, and (DEBUG builds) the review menu.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    unowned let context: AppContext

    init(context: AppContext) {
        self.context = context
        super.init()
        item.button?.image = NSImage(systemSymbolName: "capsule.fill", accessibilityDescription: "SmartNotch")
        item.button?.image?.isTemplate = true
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        rebuild(menu)
    }

    func menuNeedsUpdate(_ menu: NSMenu) { rebuild(menu) }

    private func rebuild(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(action("Customize Notch…", #selector(openEditor)))
        menu.addItem(action("Settings…", #selector(openSettings), key: ","))
        menu.addItem(action("Welcome & Setup…", #selector(openWelcome)))
        if context.updates.isSupported {
            menu.addItem(.separator())
            if let item = context.updates.available {
                menu.addItem(action("Update to SmartNotch \(item.version)…", #selector(showUpdate)))
            } else {
                menu.addItem(action("Check for Updates…", #selector(checkUpdates)))
            }
        }
        menu.addItem(.separator())
        menu.addItem(action("Quit SmartNotch", #selector(quit), key: "q"))
    }

    func action(_ title: String, _ sel: Selector, key: String = "", tag: Int = 0) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        i.target = self
        i.tag = tag
        return i
    }

    @objc private func openSettings() { context.showSettings() }
    @objc private func openEditor() { context.enterEditMode() }
    @objc private func openWelcome() { context.showWelcome() }
    @objc private func checkUpdates() { context.updateWindow.show(check: true) }
    @objc private func showUpdate() { context.updateWindow.show() }
    @objc private func quit() { NSApp.terminate(nil) }

}
