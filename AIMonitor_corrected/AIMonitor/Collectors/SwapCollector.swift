import Foundation

/// Reads `vm.swapusage` via sysctlbyname directly — same data
/// `sysctl vm.swapusage` prints, no subprocess needed.
enum SwapCollector {
    static func sample() -> SwapSnapshot {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size

        let result = sysctlbyname("vm.swapusage", &usage, &size, nil, 0)
        guard result == 0 else {
            return SwapSnapshot(usedGB: 0, totalGB: 0, status: .green)
        }

        let bytesPerGB = 1_073_741_824.0
        let usedGB = Double(usage.xsu_used) / bytesPerGB
        let totalGB = Double(usage.xsu_total) / bytesPerGB

        // Bands from the checklist: under ~1-2GB is normal, 2-4GB is worth
        // watching, climbing past that (and not settling) is the real signal.
        let status: HealthStatus
        if usedGB < 2 {
            status = .green
        } else if usedGB < 4 {
            status = .yellow
        } else {
            status = .red
        }

        return SwapSnapshot(usedGB: usedGB, totalGB: totalGB, status: status)
    }
}
