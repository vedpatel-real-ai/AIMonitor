import AppKit

/// Menu bar shows a colored dot *plus* a compact number (free RAM %) so the
/// "I just want the number fast" case never requires opening the dropdown.
/// The dropdown itself still holds every metric — now with a Healthy /
/// Moderate / Risk label next to each one, and a freshness line that's kept
/// current without any recurring timer of its own (see menuWillOpen below).
/// Still no SwiftUI dashboard window, no charts, no animation — a plain
/// NSMenu rebuilt only when a snapshot actually changes, which costs nothing
/// while the menu is closed.
final class StatusBarController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let engine: MonitorEngine
    private var lastSnapshot: SystemSnapshot
    private let dashboardController: DashboardWindowController

    init(engine: MonitorEngine) {
        self.engine = engine
        self.lastSnapshot = engine.latest
        self.dashboardController = DashboardWindowController(engine: engine)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        if let button = statusItem.button {
            button.image = StatusBarController.dot(for: .green)
            button.imagePosition = .imageLeft
        }
        statusItem.menu = buildMenu(for: engine.latest)
        statusItem.menu?.delegate = self
        refreshGlance(with: engine.latest)

        engine.addUpdateListener { [weak self] snapshot in
            guard let self else { return }
            self.lastSnapshot = snapshot
            self.refreshGlance(with: snapshot)
            self.statusItem.menu = self.buildMenu(for: snapshot)
            self.statusItem.menu?.delegate = self
        }

        engine.onStatusEscalation = { _, new in
            // Only alert on the way to red — yellow chatter (a routine
            // swap blip, a brief thermal dip) isn't worth interrupting for.
            guard new == .red else { return }
            StatusBarController.notify(
                title: "AI Monitor",
                message: "System health dropped to red — check the menu bar dropdown."
            )
        }
    }

    /// Updates the always-visible dot, compact RAM-free text, and hover
    /// tooltip. Runs only when a new snapshot actually arrives (from
    /// MonitorEngine's own schedule), never on a separate timer — so this
    /// is just a few string/image assignments per update, not a redraw loop.
    private func refreshGlance(with snapshot: SystemSnapshot) {
        guard let button = statusItem.button else { return }
        button.image = StatusBarController.dot(for: snapshot.overallStatus)
        // Primary glance is GB, not %, per the brief — "I want to know
        // Total available RAM in GB" — shown as available/total so the
        // number is self-contained without needing to open the dropdown.
        // Both values come straight from MemorySnapshot's already-correct
        // Activity-Monitor-equivalent formula (see MemoryCollector), just
        // formatted differently — no new math introduced here.
        button.title = String(
            format: " %.1f/%.0fGB",
            snapshot.memory.availableGB,
            snapshot.memory.totalGB
        )
        button.toolTip = StatusBarController.tooltipSummary(for: snapshot)
    }

    private static func tooltipSummary(for snapshot: SystemSnapshot) -> String {
        var lines = [
            "AI Monitor — \(snapshot.overallStatus.label)",
            String(
                format: "Memory: %.1f GB available of %.1f GB (%.0f%%) · Pressure: %@",
                snapshot.memory.availableGB,
                snapshot.memory.totalGB,
                snapshot.memory.availablePercent,
                snapshot.memory.pressureLevel.label
            ),
            "Swap: \(String(format: "%.1f", snapshot.swap.usedGB)) GB (\(snapshot.swap.status.label))",
            "CPU: \(Int(snapshot.cpu.usedPercent))% (\(snapshot.cpu.status.label))",
            String(
                format: "Load avg: %.2f, %.2f, %.2f (%@)",
                snapshot.loadAverage.oneMinute,
                snapshot.loadAverage.fiveMinute,
                snapshot.loadAverage.fifteenMinute,
                snapshot.loadAverage.status.label
            ),
            "Thermal limit: \(snapshot.thermal.speedLimit)% (\(snapshot.thermal.status.label))",
            "Battery health: \(Int(snapshot.batteryHealth.maxCapacityPercent))% · \(snapshot.batteryHealth.cycleCount) cycles (\(snapshot.batteryHealth.status.label))",
            "Updated \(StatusBarController.relativeTime(since: snapshot.timestamp))"
        ]
        if snapshot.ollama.isRunning {
            let sizeText = snapshot.ollama.sizeUnknown
                ? "size unknown"
                : String(format: "%.1f GB", snapshot.ollama.modelMemoryGB)
            lines.insert("Ollama: running (\(sizeText))", at: 2)
        }
        return lines.joined(separator: "\n")
    }

    private static func dot(for status: HealthStatus) -> NSImage {
        let size = NSSize(width: 14, height: 14)
        let image = NSImage(size: size)
        image.lockFocus()
        let color: NSColor
        switch status {
        case .green: color = .systemGreen
        case .yellow: color = .systemYellow
        case .red: color = .systemRed
        }
        color.setFill()
        NSBezierPath(ovalIn: NSRect(x: 2, y: 2, width: 10, height: 10)).fill()
        image.unlockFocus()
        image.isTemplate = false
        return image
    }

    private func buildMenu(for snapshot: SystemSnapshot) -> NSMenu {
        let menu = NSMenu()

        func staticItem(_ title: String) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            i.isEnabled = false
            return i
        }

        let openDashboard = NSMenuItem(title: "Open Dashboard…", action: #selector(openDashboard), keyEquivalent: "d")
        openDashboard.target = self
        menu.addItem(openDashboard)
        menu.addItem(NSMenuItem.separator())

        // Every row pairs the raw number with a plain-English read of it —
        // "Healthy" / "Moderate" / "Risk" — driven by the same HealthStatus
        // each collector already computes, so this is a label lookup, not
        // new analysis logic bolted on top.
        menu.addItem(staticItem(String(
            format: "Memory: %.1f GB available of %.1f GB total (%.0f%%) — Pressure: %@",
            snapshot.memory.availableGB,
            snapshot.memory.totalGB,
            snapshot.memory.availablePercent,
            snapshot.memory.pressureLevel.label
        )))
        menu.addItem(staticItem(String(
            format: "  used %.1f GB · wired %.1f GB · compressed %.1f GB · cached files %.1f GB",
            snapshot.memory.usedGB,
            snapshot.memory.wiredGB,
            snapshot.memory.compressedGB,
            snapshot.memory.cachedFilesGB
        )))
        menu.addItem(staticItem(String(format: "Swap: %.1f / %.1f GB — %@", snapshot.swap.usedGB, snapshot.swap.totalGB, snapshot.swap.status.label)))
        menu.addItem(staticItem(String(format: "CPU: %.0f%% — %@", snapshot.cpu.usedPercent, snapshot.cpu.status.label)))
        menu.addItem(staticItem(String(
            format: "Load average: %.2f, %.2f, %.2f (1m/5m/15m) — %@",
            snapshot.loadAverage.oneMinute,
            snapshot.loadAverage.fiveMinute,
            snapshot.loadAverage.fifteenMinute,
            snapshot.loadAverage.status.label
        )))
        if !snapshot.perCoreCPU.coreLoads.isEmpty {
            let perCore = snapshot.perCoreCPU.coreLoads.enumerated()
                .map { i, load in "C\(i): \(Int(load))%" }
                .joined(separator: "  ")
            menu.addItem(staticItem("  \(perCore)"))
        }
        menu.addItem(staticItem("Thermal speed limit: \(snapshot.thermal.speedLimit)% — \(snapshot.thermal.status.label)"))

        if snapshot.ollama.isRunning {
            let models = snapshot.ollama.loadedModels.isEmpty
                ? "loading…"
                : snapshot.ollama.loadedModels.joined(separator: ", ")
            let sizeText = snapshot.ollama.sizeUnknown
                ? "size unknown"
                : String(format: "%.1f GB", snapshot.ollama.modelMemoryGB)
            menu.addItem(staticItem("Ollama: running (\(models), \(sizeText)) — \(snapshot.ollama.status.label)"))
        } else {
            menu.addItem(staticItem("Ollama: idle"))
        }

        if let busy = snapshot.gpu.busyPercent {
            menu.addItem(staticItem(String(format: "GPU active: %.0f%% — %@", busy, snapshot.gpu.status.label)))
        } else if snapshot.ollama.isRunning && !snapshot.gpu.available {
            menu.addItem(staticItem("GPU: unavailable (see README — sudoers setup)"))
        }

        menu.addItem(NSMenuItem.separator())

        menu.addItem(staticItem("Power: \(snapshot.battery.onACPower ? "AC" : "Battery")"))
        menu.addItem(staticItem(String(format: "Battery health: %.0f%% max capacity — %@", snapshot.batteryHealth.maxCapacityPercent, snapshot.batteryHealth.status.label)))
        menu.addItem(staticItem("Charge cycles: \(snapshot.batteryHealth.cycleCount) / 1000 rated"))

        menu.addItem(NSMenuItem.separator())

        // This item's title is rewritten in menuWillOpen(_:) right before
        // display — not on a timer — so "how stale is this?" is always
        // accurate at the moment you actually look, at zero background cost.
        let freshness = staticItem("Last updated: \(StatusBarController.absoluteTime(snapshot.timestamp))")
        freshness.tag = Self.freshnessTag
        menu.addItem(freshness)

        // The app watching itself — if this line ever looks bad, that's a
        // regression in AI Monitor, not in whatever it's monitoring.
        menu.addItem(staticItem(String(
            format: "AI Monitor: %.1f%% CPU, %.0f MB — %@",
            snapshot.selfMonitor.cpuPercent,
            snapshot.selfMonitor.memoryMB,
            snapshot.selfMonitor.status.label
        )))
        menu.addItem(NSMenuItem.separator())

        let refresh = NSMenuItem(title: "Refresh Now", action: #selector(refreshNow), keyEquivalent: "r")
        refresh.target = self
        menu.addItem(refresh)

        let quit = NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        return menu
    }

    private static let freshnessTag = 9001

    /// NSMenuDelegate — fires only at the instant the user actually clicks
    /// the status item, so recomputing one relative-time string here is
    /// the entire cost; there's no background timer keeping it "live".
    func menuWillOpen(_ menu: NSMenu) {
        guard let item = menu.item(withTag: Self.freshnessTag) else { return }
        item.title = "Last updated: \(StatusBarController.absoluteTime(lastSnapshot.timestamp)) (\(StatusBarController.relativeTime(since: lastSnapshot.timestamp)))"
    }

    private static func absoluteTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.timeStyle = .medium
        return formatter.string(from: date)
    }

    private static func relativeTime(since date: Date) -> String {
        let seconds = Int(Date().timeIntervalSince(date))
        if seconds < 2 { return "just now" }
        if seconds < 60 { return "\(seconds)s ago" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)m ago" }
        return "\(minutes / 60)h ago"
    }

    @objc private func refreshNow() {
        engine.refreshNow()
    }

    @objc private func openDashboard() {
        dashboardController.show()
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }

    private static func notify(title: String, message: String) {
        // One osascript call on a rare state transition — not on any
        // polling path, so it doesn't matter that it's a subprocess.
        let script = "display notification \"\(message)\" with title \"\(title)\""
        _ = ProcessRunner.run("/usr/bin/osascript", args: ["-e", script])
    }
}
