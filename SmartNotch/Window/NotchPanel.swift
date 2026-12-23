import AppKit
import SwiftUI

/// Borderless, non-activating panel that floats above the menu bar on every Space.
final class NotchPanel: NSPanel {
    static let levelAboveMenuBar = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)

    init(frame: CGRect) {
        super.init(contentRect: frame,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = Self.levelAboveMenuBar
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        acceptsMouseMovedEvents = true
        canHide = false
        // Collapsed state must never steal clicks from the menu bar.
        ignoresMouseEvents = true
    }

    /// Whether the panel may take the keyboard right now (an expanded tab with a text field).
    /// Non-activating, so typing a reply never brings SmartNotch forward or hides your app.
    var keyboardGate: (() -> Bool)?

    override var canBecomeKey: Bool { keyboardGate?() ?? false }

    /// Hands the keyboard back to whatever app you were in.
    func giveUpKeyboard() {
        guard isKeyWindow else { return }
        orderOut(nil)
        orderFrontRegardless()
    }
    override var canBecomeMain: Bool { false }

    /// AppKit normally pushes windows below the menu bar; the notch lives inside it.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Hosting view that handles clicks even though the panel never becomes key.
final class NotchHostingView<Content: View>: NSHostingView<Content> {
    /// Right-click handler (the notch's context menu). Nil = default behavior.
    var onRightClick: ((NSEvent, NSView) -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func rightMouseDown(with event: NSEvent) {
        if let onRightClick { onRightClick(event, self) } else { super.rightMouseDown(with: event) }
    }
}

/// A menu item that runs a closure (no target/selector plumbing).
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, symbol: String? = nil, key: String = "", handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: key)
        target = self
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func run() { handler() }
}
