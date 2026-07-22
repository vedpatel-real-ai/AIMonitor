import Foundation

/// Drives all collectors on independent schedules instead of polling
/// everything on one tight loop. Cheap native-API metrics (memory, swap,
/// CPU) run often; subprocess-backed metrics (thermal, ollama) run less
/// often; the genuinely expensive one (GPU/powermetrics) only runs at all
/// while Ollama is confirmed running. Everything doubles its interval on
/// battery — except while Live Monitoring is active, which is a deliberate,
/// user-initiated, time-boxed trade of a bit more CPU for real-time graphs,
/// and turns itself off the instant the dashboard closes.
final class MonitorEngine {
    private(set) var latest: SystemSnapshot
    /// Bounded ring-buffer history for every graphed metric — safe to hand
    /// straight to the dashboard, grows for exactly one hour then holds
    /// steady forever.
    let history = HistoryStore()

    /// Multicast rather than a single closure — the status bar dropdown
    /// and the SwiftUI dashboard both need every snapshot, and neither
    /// should silently clobber the other's subscription.
    private var updateListeners: [(SystemSnapshot) -> Void] = []
    func addUpdateListener(_ listener: @escaping (SystemSnapshot) -> Void) {
        updateListeners.append(listener)
    }

    /// Fires only when overall status gets worse than it was — never on
    /// every tick, so it can't turn into notification spam.
    var onStatusEscalation: ((HealthStatus, HealthStatus) -> Void)?

    private(set) var isLiveMonitoring = false

    private var lastMemoryCheck = Date.distantPast
    private var lastSwapCheck = Date.distantPast
    private var lastCPUCheck = Date.distantPast
    private var lastThermalCheck = Date.distantPast
    private var lastOllamaCheck = Date.distantPast
    private var lastGPUCheck = Date.distantPast
    private var lastBatteryHealthCheck = Date.distantPast
    private var lastStorageCheck = Date.distantPast

    private var timer: Timer?
    private var lastReportedStatus: HealthStatus = .green
    private let bootDate: Date

    // --- Reentrancy guard ---
    // Only ever set/read from the main thread (Timer callbacks and the
    // DispatchQueue.main.async block at the end of tick() both run there),
    // so this plain Bool needs no lock. Without this, a slow subprocess
    // tick (GPU/powermetrics) could still be running when the next
    // heartbeat fires — especially at the 1s Live Monitoring cadence —
    // and two concurrent tick bodies would race on `self.latest`, on
    // `history`, and on the static previous-sample state inside
    // CPUCollector/PerCoreCPUCollector/SelfMonitorCollector. Skipping a
    // beat is strictly safer than corrupting a delta calculation.
    private var isTicking = false

    // --- Adaptive self-throttle ---
    // "Smart" in the sense the brief asked for: if AI Monitor itself
    // sustains yellow/red on its own CPU/RAM budget for a few ticks in a
    // row (SelfMonitorCollector's job is exactly to notice this), every
    // interval gets an extra multiplier until it recovers. This is the
    // backstop that makes "safe to run 24/7" an enforced property rather
    // than just a design intention — if something regresses (a collector
    // starts leaking, a subprocess hangs and backs up), the app widens
    // its own polling instead of quietly staying over budget forever.
    private var consecutiveOverBudgetTicks = 0
    private var safetyMultiplier: TimeInterval = 1

    // Base intervals in seconds (doubled while on battery, halved while
    // Live Monitoring is on — for the cheap native ones only; subprocess
    // calls like thermal/ollama/GPU keep their normal cadence even in Live
    // Monitoring, since spawning more of those is exactly the kind of
    // wakeup/CPU cost this app isn't supposed to add).
    private let memoryInterval: TimeInterval = 10
    private let swapInterval: TimeInterval = 20
    private let cpuInterval: TimeInterval = 5
    private let thermalInterval: TimeInterval = 10
    private let ollamaInterval: TimeInterval = 8
    private let gpuInterval: TimeInterval = 15
    private let heartbeat: TimeInterval = 5
    private let liveHeartbeat: TimeInterval = 1
    // Free disk space moves over hours, not seconds.
    private let storageInterval: TimeInterval = 120
    // Cycle count and max-capacity drift over weeks, not seconds, and the
    // read itself is a single cheap IOKit property lookup regardless — but
    // there's no reason to ever repeat it more than a few times an hour.
    // Not doubled on battery like the others: it's already this infrequent.
    private let batteryHealthInterval: TimeInterval = 300

    init() {
        // Start listening for kernel memory-pressure transitions immediately
        // on launch, before the first tick — it's event-driven, so the
        // sooner it's subscribed, the sooner it reflects reality rather
        // than defaulting to .normal.
        _ = MemoryPressureMonitor.shared

        bootDate = UptimeCollector.sample().bootDate
        latest = SystemSnapshot(
            memory: MemorySnapshot(
                totalBytes: 0, usedBytes: 0, availableBytes: 0,
                wiredBytes: 0, compressedBytes: 0, appMemoryBytes: 0, cachedFilesBytes: 0,
                pressureLevel: .normal, status: .green
            ),
            swap: SwapSnapshot(usedGB: 0, totalGB: 0, status: .green),
            cpu: CPUSnapshot(usedPercent: 0, status: .green),
            loadAverage: LoadAverageSnapshot(oneMinute: 0, fiveMinute: 0, fifteenMinute: 0, status: .green),
            perCoreCPU: PerCoreCPUSnapshot(coreLoads: []),
            thermal: ThermalSnapshot(speedLimit: 100, status: .green),
            ollama: OllamaSnapshot(isRunning: false, loadedModels: [], modelMemoryGB: 0, sizeUnknown: false, status: .green),
            gpu: GPUSnapshot(available: true, busyPercent: nil, status: .green),
            battery: BatterySnapshot(onACPower: true),
            batteryHealth: BatteryHealthSnapshot(cycleCount: 0, maxCapacityPercent: 100, status: .green),
            selfMonitor: SelfMonitorSnapshot(cpuPercent: 0, memoryMB: 0, activeCollectors: 0, lastTickDurationMs: 0, status: .green),
            storage: StorageSnapshot(freeGB: 0, totalGB: 0, status: .green),
            uptime: UptimeSnapshot(bootDate: bootDate),
            analysis: HealthAnalysis(workload: .healthy, headline: "Starting up", explanation: "Gathering first readings…", rootCause: nil, recommendation: nil, canContinueCurrentModel: true),
            timestamp: Date()
        )
    }

    func start() {
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: heartbeat, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    /// Called when the dashboard window opens/closes. This is the ONLY
    /// place refresh rate ever goes up — never automatic, never silent,
    /// and it self-reverts (see DashboardWindowController) the moment the
    /// window isn't visible, so there's no way to accidentally leave the
    /// app running hot in the background.
    func setLiveMonitoring(_ enabled: Bool) {
        guard enabled != isLiveMonitoring else { return }
        isLiveMonitoring = enabled

        timer?.invalidate()
        let interval = enabled ? liveHeartbeat : heartbeat
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.tick()
        }
        if enabled { tick() }
    }

    /// Forces every collector to run on the next tick, bypassing their
    /// individual intervals — backs the "Refresh Now" menu item.
    func refreshNow() {
        lastMemoryCheck = .distantPast
        lastSwapCheck = .distantPast
        lastCPUCheck = .distantPast
        lastThermalCheck = .distantPast
        lastOllamaCheck = .distantPast
        lastGPUCheck = .distantPast
        lastBatteryHealthCheck = .distantPast
        lastStorageCheck = .distantPast
        tick()
    }

    private func tick() {
        // Reentrancy guard — see the doc comment on `isTicking`. Checked
        // and set here, synchronously, on whichever thread called tick()
        // (always main: Timer callbacks, and start()/refreshNow() are
        // themselves always called from the main thread).
        guard !isTicking else { return }
        isTicking = true

        // Off the main thread so a slow subprocess (thermal/GPU) never
        // freezes the status bar item, its dropdown, or the dashboard.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }

            let tickStart = Date()
            let onBattery = !BatteryCollector.sample().onACPower
            let batteryMultiplier: TimeInterval = onBattery ? 2 : 1
            // Live Monitoring only speeds up the free, native-API
            // collectors — memory/swap/CPU. Everything subprocess-backed
            // keeps its normal cadence regardless.
            let liveMultiplier: TimeInterval = self.isLiveMonitoring ? 0.4 : 1
            // Adaptive backoff — see `safetyMultiplier`'s doc comment.
            // Stacks on top of the other two rather than replacing them.
            let cheapMultiplier = batteryMultiplier * liveMultiplier * self.safetyMultiplier
            let now = tickStart

            var snapshot = self.latest
            var activeCollectors = 0

            if now.timeIntervalSince(self.lastMemoryCheck) >= self.memoryInterval * cheapMultiplier {
                snapshot.memory = MemoryCollector.sample()
                self.lastMemoryCheck = now
                activeCollectors += 1
            }
            if now.timeIntervalSince(self.lastSwapCheck) >= self.swapInterval * cheapMultiplier {
                snapshot.swap = SwapCollector.sample()
                self.lastSwapCheck = now
                activeCollectors += 1
            }
            if now.timeIntervalSince(self.lastCPUCheck) >= self.cpuInterval * cheapMultiplier {
                snapshot.cpu = CPUCollector.sample()
                // Same cadence as aggregate CPU — both come from the same
                // family of cheap native host_statistics-style calls, no
                // reason to schedule them separately.
                snapshot.loadAverage = LoadAverageCollector.sample()
                snapshot.perCoreCPU = PerCoreCPUCollector.sample()
                self.lastCPUCheck = now
                activeCollectors += 1
            }
            if now.timeIntervalSince(self.lastThermalCheck) >= self.thermalInterval * batteryMultiplier * self.safetyMultiplier {
                snapshot.thermal = ThermalCollector.sample()
                self.lastThermalCheck = now
                activeCollectors += 1
            }
            if now.timeIntervalSince(self.lastOllamaCheck) >= self.ollamaInterval * batteryMultiplier * self.safetyMultiplier {
                snapshot.ollama = OllamaCollector.sample()
                self.lastOllamaCheck = now
                activeCollectors += 1
            }

            if snapshot.ollama.isRunning,
               now.timeIntervalSince(self.lastGPUCheck) >= self.gpuInterval {
                snapshot.gpu = GPUCollector.sample(ollamaRunning: true)
                self.lastGPUCheck = now
                activeCollectors += 1
            } else if !snapshot.ollama.isRunning {
                // Sleep the GPU reading the instant Ollama stops — no
                // stale "GPU busy" number lingering after generation ends.
                snapshot.gpu = GPUSnapshot(available: snapshot.gpu.available, busyPercent: nil, status: .green)
            }

            snapshot.battery = BatterySnapshot(onACPower: !onBattery)

            if now.timeIntervalSince(self.lastBatteryHealthCheck) >= self.batteryHealthInterval {
                snapshot.batteryHealth = BatteryHealthCollector.sample()
                self.lastBatteryHealthCheck = now
                activeCollectors += 1
            }

            if now.timeIntervalSince(self.lastStorageCheck) >= self.storageInterval * batteryMultiplier * self.safetyMultiplier {
                snapshot.storage = StorageCollector.sample()
                self.lastStorageCheck = now
                activeCollectors += 1
            }

            // Boot time never changes after launch — no repeated syscall,
            // just re-derive elapsed time from the value cached at init.
            snapshot.uptime = UptimeSnapshot(bootDate: self.bootDate)

            snapshot.timestamp = now

            // Health analysis is pure computation over data already
            // collected this tick, plus recent swap history for the
            // climbing/flat check — no extra collectors, no extra cost.
            snapshot.analysis = HealthEngine.analyze(snapshot, swapHistory: self.history.swap.points)

            // Self-monitoring runs last so lastTickDurationMs reflects the
            // actual cost of everything above it in this same tick.
            let tickDurationMs = Date().timeIntervalSince(tickStart) * 1000
            snapshot.selfMonitor = SelfMonitorCollector.sample(
                lastTickDurationMs: tickDurationMs,
                activeCollectors: activeCollectors
            )

            // Adaptive backoff decision for the *next* tick — one-tick lag
            // is fine for a safety valve reacting to a sustained trend, not
            // a single spike. Three consecutive over-budget ticks (not one)
            // before backing off, so a single momentary blip (e.g. the
            // Live Monitoring window opening) doesn't trigger it.
            if snapshot.selfMonitor.status >= .yellow {
                self.consecutiveOverBudgetTicks += 1
            } else {
                self.consecutiveOverBudgetTicks = 0
            }
            if self.consecutiveOverBudgetTicks >= 3 {
                self.safetyMultiplier = 2
            } else if self.consecutiveOverBudgetTicks == 0 {
                self.safetyMultiplier = 1
            }

            self.history.record(snapshot)

            DispatchQueue.main.async {
                self.latest = snapshot
                self.isTicking = false
                for listener in self.updateListeners {
                    listener(snapshot)
                }

                let overall = snapshot.overallStatus
                if overall > self.lastReportedStatus {
                    self.onStatusEscalation?(self.lastReportedStatus, overall)
                }
                self.lastReportedStatus = overall
            }
        }
    }
}
