import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var context: AppContext?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Unit tests are hosted inside the app; don't spin up real panels for them.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }
        let context = AppContext()
        self.context = context
        context.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        context?.stop()
    }
}
