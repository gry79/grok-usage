#if canImport(AppKit)
import AppKit

@MainActor
enum MenuBarApp {
    static func start() {
        // `app.run()` does not return. The delegate stays alive as a local
        // for that whole call. `NSApplication.delegate` does not retain it.
        let delegate = AppDelegate()
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: StatusItemController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let controller = StatusItemController(model: UsageModel(paths: .live()))
        self.controller = controller
        controller.start()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
#endif
