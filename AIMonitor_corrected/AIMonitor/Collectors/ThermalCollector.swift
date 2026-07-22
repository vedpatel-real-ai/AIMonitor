import Foundation

/// Two signals, deliberately combined rather than either one alone:
///
///   - `ProcessInfo.processInfo.thermalState` — fully public Swift API,
///     no subprocess, the exact state Apple's own docs recommend apps
///     watch (`.nominal` / `.fair` / `.serious` / `.critical`). This is
///     the primary, always-correct signal for "is the system under
///     thermal stress," and is what drives status here.
///   - `pmset -g therm`'s `CPU_Speed_Limit` — has no public API
///     replacement, so this remains one of the few genuine subprocess
///     spawns in the app. `pmset` itself is cheap (unlike
///     `powermetrics`), and MonitorEngine only calls this every ~10-20s.
///     Kept as a secondary, finer-grained *percentage* reading (Apple's
///     categorical thermalState alone can't distinguish "5% throttled"
///     from "40% throttled"), and as a fallback if `pmset`'s output ever
///     changes format — `thermalState` still drives status either way.
enum ThermalCollector {
    static func sample() -> ThermalSnapshot {
        let thermalState = ProcessInfo.processInfo.thermalState

        var speedLimit = 100
        if let output = ProcessRunner.run("/usr/bin/pmset", args: ["-g", "therm"]) {
            for line in output.split(separator: "\n") {
                guard line.contains("CPU_Speed_Limit") else { continue }
                let parts = line.split(separator: "=")
                if parts.count == 2, let value = Int(parts[1].trimmingCharacters(in: .whitespaces)) {
                    speedLimit = value
                }
            }
        }

        // Status comes from the public, documented thermalState — not
        // from a hand-picked speedLimit percentage threshold. Apple's own
        // guidance ties .serious/.critical directly to "reduce work now,"
        // which is a more defensible mapping than an arbitrary percentage
        // this app invented.
        let status: HealthStatus
        switch thermalState {
        case .nominal, .fair:
            status = .green
        case .serious:
            status = .yellow
        case .critical:
            status = .red
        @unknown default:
            status = .green
        }

        return ThermalSnapshot(speedLimit: speedLimit, status: status)
    }
}
