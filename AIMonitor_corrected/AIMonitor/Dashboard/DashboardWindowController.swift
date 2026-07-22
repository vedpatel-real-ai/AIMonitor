import AppKit
import SwiftUI

/// Owns the dashboard window's lifecycle. The window is created lazily on
/// first open, not at app launch — "must not consume rendering resources
/// while closed" starts with "don't even build it until asked."
///
/// Live Monitoring is tied directly to window visibility: opening the
/// window turns it on, closing OR minimizing turns it off. There is no
/// path where Live Monitoring can keep running with nothing on screen to
/// show it in.
final class DashboardWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let engine: MonitorEngine
    private let viewModel: DashboardViewModel

    init(engine: MonitorEngine) {
        self.engine = engine
        self.viewModel = DashboardViewModel(engine: engine)
        super.init()
    }

    func show() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            engine.setLiveMonitoring(true)
            return
        }

        let hosting = NSHostingController(rootView: DashboardView(viewModel: viewModel))
        let newWindow = NSWindow(contentViewController: hosting)
        newWindow.title = "AI Monitor"
        newWindow.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        newWindow.setContentSize(NSSize(width: 640, height: 720))
        newWindow.center()
        newWindow.isReleasedWhenClosed = false
        newWindow.delegate = self

        self.window = newWindow
        newWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        engine.setLiveMonitoring(true)
    }

    func windowWillClose(_ notification: Notification) {
        engine.setLiveMonitoring(false)
    }

    func windowDidMiniaturize(_ notification: Notification) {
        engine.setLiveMonitoring(false)
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        engine.setLiveMonitoring(true)
    }
}
