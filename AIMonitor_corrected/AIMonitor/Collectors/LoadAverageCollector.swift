import Foundation

/// Reads the classic 1/5/15-minute load average via `getloadavg(3)` — a
/// single libc call, no subprocess, no sampling delta needed (the kernel
/// already smooths this itself). This is the same number `uptime`/`w`
/// print, and the same one every sysadmin has used for decades to answer
/// "is this machine backed up with work."
///
/// Status is normalized against core count rather than a fixed number,
/// since "load average of 8" means something completely different on a
/// 4-core vs. a 12-core Mac. A 1-minute load at or above the core count
/// means the CPU run queue is, on average, never empty — work is queuing,
/// not just running.
enum LoadAverageCollector {
    static func sample() -> LoadAverageSnapshot {
        var loads = [Double](repeating: 0, count: 3)
        let result = getloadavg(&loads, 3)

        let coreCount = Double(max(ProcessInfo.processInfo.activeProcessorCount, 1))

        guard result == 3 else {
            return LoadAverageSnapshot(oneMinute: 0, fiveMinute: 0, fifteenMinute: 0, status: .green)
        }

        let ratio = loads[0] / coreCount
        let status: HealthStatus
        if ratio < 1.0 {
            status = .green
        } else if ratio < 1.5 {
            status = .yellow
        } else {
            status = .red
        }

        return LoadAverageSnapshot(
            oneMinute: loads[0],
            fiveMinute: loads[1],
            fifteenMinute: loads[2],
            status: status
        )
    }
}
