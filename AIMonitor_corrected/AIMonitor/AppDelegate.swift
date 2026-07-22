import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var engine: MonitorEngine!
    private var statusBarController: StatusBarController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        engine = MonitorEngine()
        statusBarController = StatusBarController(engine: engine)
        engine.start()
    }
}
