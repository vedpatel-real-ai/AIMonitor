import Foundation

/// Reads aggregate CPU ticks via host_statistics(HOST_CPU_LOAD_INFO) — same
/// native call `top`/Activity Monitor use under the hood, no subprocess.
/// Usage is a *delta* between two samples (ticks don't mean anything on
/// their own), so this enum keeps the previous sample as static state.
/// Cheap enough to call every 2-3s without it registering as its own load.
enum CPUCollector {
    private static var previous: host_cpu_load_info?

    static func sample() -> CPUSnapshot {
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        var info = host_cpu_load_info()

        let result = withUnsafeMutablePointer(to: &info) { ptr -> kern_return_t in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }

        guard result == KERN_SUCCESS else {
            return CPUSnapshot(usedPercent: 0, status: .green)
        }

        defer { previous = info }

        guard let prev = previous else {
            // First call has nothing to diff against — report 0 rather than
            // a meaningless number, next tick a few seconds later will be
            // accurate.
            return CPUSnapshot(usedPercent: 0, status: .green)
        }

        let userDelta = Double(info.cpu_ticks.0 &- prev.cpu_ticks.0)
        let systemDelta = Double(info.cpu_ticks.1 &- prev.cpu_ticks.1)
        let idleDelta = Double(info.cpu_ticks.2 &- prev.cpu_ticks.2)
        let niceDelta = Double(info.cpu_ticks.3 &- prev.cpu_ticks.3)

        let totalDelta = userDelta + systemDelta + idleDelta + niceDelta
        guard totalDelta > 0 else {
            return CPUSnapshot(usedPercent: 0, status: .green)
        }

        let usedPercent = ((userDelta + systemDelta + niceDelta) / totalDelta) * 100

        // Sustained high CPU is the signal for "something is limiting
        // inference," not a momentary spike — bands are intentionally
        // generous since short bursts during token generation are normal.
        let status: HealthStatus
        if usedPercent < 70 {
            status = .green
        } else if usedPercent < 90 {
            status = .yellow
        } else {
            status = .red
        }

        return CPUSnapshot(usedPercent: usedPercent, status: status)
    }
}
