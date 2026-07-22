import Foundation

struct StorageSnapshot {
    var freeGB: Double
    var totalGB: Double
    var status: HealthStatus
}

/// `statfs` on the boot volume — one syscall, no subprocess, no `df` spawn.
/// Sampled on a long interval by MonitorEngine since free disk space moves
/// slowly compared to everything else in this app.
enum StorageCollector {
    static func sample() -> StorageSnapshot {
        var stats = statfs()
        guard statfs("/", &stats) == 0 else {
            return StorageSnapshot(freeGB: 0, totalGB: 0, status: .green)
        }

        let bytesPerGB = 1_073_741_824.0
        let blockSize = Double(stats.f_bsize)
        let freeGB = (Double(stats.f_bavail) * blockSize) / bytesPerGB
        let totalGB = (Double(stats.f_blocks) * blockSize) / bytesPerGB

        // Local models eat storage fast (multi-GB per model). Under 20GB
        // free is genuinely tight for pulling a new model; under 10GB risks
        // failed pulls and general system flakiness.
        let status: HealthStatus
        if freeGB >= 20 {
            status = .green
        } else if freeGB >= 10 {
            status = .yellow
        } else {
            status = .red
        }

        return StorageSnapshot(freeGB: freeGB, totalGB: totalGB, status: status)
    }
}
