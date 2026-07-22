import Foundation

/// Observes macOS's own memory-pressure notifications via the public
/// Dispatch API — `DispatchSource.makeMemoryPressureSource`. This is the
/// exact kernel signal that:
///   - drives Activity Monitor's color-coded "Memory Pressure" graph
///   - triggers `UIApplication`/`NSApplication` low-memory behavior
///   - is what `memory_pressure(1)` and the `-l warn`/`-l critical` jetsam
///     levels are built on
///
/// Architectural note: this replaces the old approach of trying to
/// *re-derive* a pressure-like signal every tick from raw
/// `vm_statistics64` page counts (free/inactive ratios with hand-picked
/// thresholds). That approach is exactly why the app disagreed with both
/// Activity Monitor and `memory_pressure` — those tools don't compute
/// pressure from a simple free-page ratio either; the kernel computes it
/// internally from page-reclaim-rate and jetsam thresholds that aren't
/// fully exposed, and this is the supported public way to read the
/// result. It is event-driven, not polled: the kernel pushes a
/// notification exactly when the level changes, so there's no reason for
/// any collector to re-derive it from scratch on a timer.
final class MemoryPressureMonitor {
    static let shared = MemoryPressureMonitor()

    /// Defaults to `.normal` until the first callback fires. In practice
    /// this source's handler is invoked promptly after `resume()` to
    /// reflect current state, but if the app is ever observed to start up
    /// mid-pressure and under-report for the first tick or two, that is a
    /// known limitation of relying solely on the public event API rather
    /// than a private synchronous read — see AUDIT_REPORT.md.
    private(set) var currentLevel: MemoryPressureLevel = .normal

    private var source: DispatchSourceMemoryPressure?

    private init() {
        let source = DispatchSource.makeMemoryPressureSource(
            eventMask: [.normal, .warning, .critical],
            queue: DispatchQueue.global(qos: .utility)
        )
        source.setEventHandler { [weak self, weak source] in
            guard let self, let source else { return }
            let data = source.data
            if data.contains(.critical) {
                self.currentLevel = .critical
            } else if data.contains(.warning) {
                self.currentLevel = .warning
            } else {
                self.currentLevel = .normal
            }
        }
        source.resume()
        self.source = source
    }
}
