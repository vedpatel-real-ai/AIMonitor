import Foundation

/// Per-logical-core CPU load via `host_processor_info(PROCESSOR_CPU_LOAD_INFO)`
/// — the same native call Activity Monitor's per-core CPU history uses,
/// still no subprocess. `CPUCollector` gives you the aggregate; this fills
/// in the gap the audit report flagged: a single core pegged at 100% while
/// the rest sit idle (a single-threaded bottleneck) looks identical to
/// "35% average load spread evenly" in the aggregate number alone, and
/// those two situations call for different action.
///
/// IMPORTANT CAVEAT: the order cores are returned in is NOT documented by
/// Apple to map to a fixed physical layout. This deliberately does not
/// claim to know which indices are P-cores vs. E-cores — labeling that
/// wrong would be worse than not labeling it at all. If you want that
/// mapping, cross-reference against `sysctl hw.perflevel0.logicalcpu` /
/// `hw.perflevel1.logicalcpu` (perflevel0 = performance, perflevel1 =
/// efficiency) and confirm empirically on your own machine — don't trust
/// index order alone.
enum PerCoreCPUCollector {
    private static var previous: [(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32)] = []

    static func sample() -> PerCoreCPUSnapshot {
        var numCPUs: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCpuInfo: mach_msg_type_number_t = 0

        let result = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &numCPUs,
            &cpuInfo,
            &numCpuInfo
        )

        guard result == KERN_SUCCESS, let info = cpuInfo else {
            return PerCoreCPUSnapshot(coreLoads: [])
        }
        defer {
            let size = vm_size_t(numCpuInfo) * vm_size_t(MemoryLayout<integer_t>.size)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: UnsafeMutableRawPointer(info)), size)
        }

        var current: [(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32)] = []
        current.reserveCapacity(Int(numCPUs))
        for i in 0..<Int(numCPUs) {
            let base = Int(CPU_STATE_MAX) * i
            let user = UInt32(info[base + Int(CPU_STATE_USER)])
            let system = UInt32(info[base + Int(CPU_STATE_SYSTEM)])
            let idle = UInt32(info[base + Int(CPU_STATE_IDLE)])
            let nice = UInt32(info[base + Int(CPU_STATE_NICE)])
            current.append((user, system, idle, nice))
        }

        // First call (or core count changed, which shouldn't happen but
        // would if this were ever ported to Intel with hot-plug — it
        // isn't) has nothing to diff against.
        guard previous.count == current.count, !previous.isEmpty else {
            previous = current
            return PerCoreCPUSnapshot(coreLoads: Array(repeating: 0, count: current.count))
        }

        var loads: [Double] = []
        loads.reserveCapacity(current.count)
        for i in 0..<current.count {
            let userDelta = Double(current[i].user &- previous[i].user)
            let systemDelta = Double(current[i].system &- previous[i].system)
            let idleDelta = Double(current[i].idle &- previous[i].idle)
            let niceDelta = Double(current[i].nice &- previous[i].nice)
            let totalDelta = userDelta + systemDelta + idleDelta + niceDelta
            let busy = totalDelta > 0 ? ((userDelta + systemDelta + niceDelta) / totalDelta) * 100 : 0
            loads.append(busy)
        }

        previous = current
        return PerCoreCPUSnapshot(coreLoads: loads)
    }
}
