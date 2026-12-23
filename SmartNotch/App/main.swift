import AppKit

// `SmartNotch agent …`: report agent progress, then exit without starting the app.
if CommandLine.arguments.count > 1, CommandLine.arguments[1] == "agent" {
    exit(AgentCLI.run(Array(CommandLine.arguments.dropFirst(2))))
}

// Writing to a pipe whose reader has exited (the media helper) must fail with EPIPE, not kill the app.
signal(SIGPIPE, SIG_IGN)

// Menu bar agent: no Dock icon (also enforced by LSUIElement in the Info.plist).
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
