import Foundation
import Combine

/// Thin bridge between MonitorEngine (a plain class with a listener list)
/// and SwiftUI (which wants an ObservableObject). Holds no logic of its
/// own — just re-publishes whatever the engine already computed.
final class DashboardViewModel: ObservableObject {
    @Published private(set) var snapshot: SystemSnapshot
    @Published private(set) var isLiveMonitoring: Bool = false

    let history: HistoryStore
    private let engine: MonitorEngine

    init(engine: MonitorEngine) {
        self.engine = engine
        self.snapshot = engine.latest
        self.history = engine.history
        engine.addUpdateListener { [weak self] snapshot in
            self?.snapshot = snapshot
        }
    }

    func setLiveMonitoring(_ enabled: Bool) {
        engine.setLiveMonitoring(enabled)
        isLiveMonitoring = enabled
    }

    func refreshNow() {
        engine.refreshNow()
    }
}
