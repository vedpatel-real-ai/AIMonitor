import Foundation

/// The app watching itself. Two native, near-free calls:
///   - task_info(TASK_VM_INFO) for phys_footprint (matches what Activity
///     Monitor shows as "Memory" for this process).
///   - getrusage(RUSAGE_SELF) for cumulative CPU time, diffed against the
///     previous sample (same delta approach as CPUCollector) to get a %.
/// If this collector ever reports numbers that violate the app's own
/// performance budget, that is a bug, not a metric to shrug at — see
/// MonitorEngine's selfMonitorInterval and the README's stated targets.
enum SelfMonitorCollector {
    private static var previousCPUTime: Double?
    private static var previousSampleDate: Date?

    static func sample(lastTickDurationMs: Double, activeCollectors: Int) -> SelfMonitorSnapshot {
        let memoryMB = residentMemoryMB()
        let cpuPercent = cpuUsagePercent()

        // Budget: a menu bar monitoring tool has no business sustaining
        // more than ~1-2% CPU or double-digit MB RSS. Anything past that
        // consistently means a collector regressed.
        let status: HealthStatus
        if cpuPercent < 3 && memoryMB < 60 {
            status = .green
        } else if cpuPercent < 8 && memoryMB < 120 {
            status = .yellow
        } else {
            status = .red
        }

        return SelfMonitorSnapshot(
            cpuPercent: cpuPercent,
            memoryMB: memoryMB,
            activeCollectors: activeCollectors,
            lastTickDurationMs: lastTickDurationMs,
            status: status
        )
    }

    private static func residentMemoryMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)

        let result = withUnsafeMutablePointer(to: &info) { ptr -> kern_return_t in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }

        guard result == KERN_SUCCESS else { return 0 }
        return Double(info.phys_footprint) / 1_048_576.0
    }

    private static func cpuUsagePercent() -> Double {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }

        let userSeconds = Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1_000_000
        let systemSeconds = Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1_000_000
        let totalCPUSeconds = userSeconds + systemSeconds

        let now = Date()
        defer {
            previousCPUTime = totalCPUSeconds
            previousSampleDate = now
        }

        guard let prevCPU = previousCPUTime, let prevDate = previousSampleDate else {
            return 0
        }

        let wallElapsed = now.timeIntervalSince(prevDate)
        guard wallElapsed > 0 else { return 0 }

        let cpuDelta = totalCPUSeconds - prevCPU
        return max(0, min(100, (cpuDelta / wallElapsed) * 100))
    }
}
