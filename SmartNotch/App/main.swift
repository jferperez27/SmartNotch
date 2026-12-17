import AppKit

// `SmartNotch agent …`: report agent progress, then exit without starting the app.
if CommandLine.arguments.count > 1, CommandLine.arguments[1] == "agent" {
    exit(AgentCLI.run(Array(CommandLine.arguments.dropFirst(2))))
}

// Menu bar agent: no Dock icon (also enforced by LSUIElement in the Info.plist).
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
