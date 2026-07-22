import Foundation

/// Three-tier status shared by every collector, so the status bar dot and
/// the dropdown always agree on what "worst thing right now" means.
enum HealthStatus: Int, Comparable {
    case green = 0
    case yellow = 1
    case red = 2

    static func < (lhs: HealthStatus, rhs: HealthStatus) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// Plain-English label shown next to every number in the dropdown —
    /// this is a static string lookup, not a computation, so attaching it
    /// to every menu row costs nothing measurable.
    var label: String {
        switch self {
        case .green: return "Healthy"
        case .yellow: return "Moderate"
        case .red: return "Risk"
        }
    }

}

/// Mirrors the kernel's own three-tier memory pressure signal — the same
/// one that drives Activity Monitor's color-coded "Memory Pressure" graph
/// and macOS's app-jetsam behavior. See `MemoryPressureMonitor`.
enum MemoryPressureLevel: Int, Comparable {
    case normal = 0
    case warning = 1
    case critical = 2

    static func < (lhs: MemoryPressureLevel, rhs: MemoryPressureLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    var status: HealthStatus {
        switch self {
        case .normal: return .green
        case .warning: return .yellow
        case .critical: return .red
        }
    }

    var label: String {
        switch self {
        case .normal: return "Normal"
        case .warning: return "Warning"
        case .critical: return "Critical"
        }
    }
}

/// All byte fields are physical bytes, derived from `host_statistics64`
/// (HOST_VM_INFO64) plus `hw.memsize` for the true physical-RAM total —
/// see MemoryCollector.swift for exactly how each one is computed and why,
/// and AUDIT_REPORT.md for the full derivation against Activity Monitor.
struct MemorySnapshot {
    var totalBytes: UInt64
    /// Activity-Monitor-equivalent "used" — total minus `availableBytes`.
    var usedBytes: UInt64
    /// Activity-Monitor-equivalent "available": (free - speculative) +
    /// file-backed/cached pages. NOT the same thing as literal free pages
    /// — see the doc comment on MemoryCollector.sample().
    var availableBytes: UInt64
    var wiredBytes: UInt64
    var compressedBytes: UInt64
    /// Anonymous (non-file-backed) resident memory — internal_page_count.
    /// Close to, but not bit-for-bit identical to, Activity Monitor's
    /// per-process-summed "App Memory" figure; see AUDIT_REPORT.md.
    var appMemoryBytes: UInt64
    /// File-backed pages — external_page_count. Reclaimable essentially
    /// for free; never label this "unavailable."
    var cachedFilesBytes: UInt64
    var pressureLevel: MemoryPressureLevel
    var status: HealthStatus

    var usedPercent: Double {
        totalBytes > 0 ? Double(usedBytes) / Double(totalBytes) * 100 : 0
    }

    var availablePercent: Double {
        totalBytes > 0 ? Double(availableBytes) / Double(totalBytes) * 100 : 100
    }

    var totalGB: Double { Double(totalBytes) / 1_073_741_824.0 }
    var usedGB: Double { Double(usedBytes) / 1_073_741_824.0 }
    var availableGB: Double { Double(availableBytes) / 1_073_741_824.0 }
    var wiredGB: Double { Double(wiredBytes) / 1_073_741_824.0 }
    var compressedGB: Double { Double(compressedBytes) / 1_073_741_824.0 }
    var appMemoryGB: Double { Double(appMemoryBytes) / 1_073_741_824.0 }
    var cachedFilesGB: Double { Double(cachedFilesBytes) / 1_073_741_824.0 }
}

struct SwapSnapshot {
    var usedGB: Double
    var totalGB: Double
    var status: HealthStatus
}

struct ThermalSnapshot {
    var speedLimit: Int
    var status: HealthStatus
}

struct OllamaSnapshot {
    var isRunning: Bool
    var loadedModels: [String]
    var modelMemoryGB: Double
    /// True when `ollama ps`'s SIZE column couldn't be parsed for one or
    /// more running models — distinct from a genuine 0 GB. Never show
    /// "0.0 GB" to the user when this is true; show "unknown" instead.
    /// See OllamaCollector for why this can happen (Ollama output format
    /// isn't a stable contract this app controls).
    var sizeUnknown: Bool
    var status: HealthStatus
}

struct GPUSnapshot {
    var available: Bool
    var busyPercent: Double?
    var status: HealthStatus
}

struct BatterySnapshot {
    var onACPower: Bool
}

/// Battery wear — distinct from `BatterySnapshot` (which is about *power
/// source*, sampled every tick). This is about long-term battery *health*
/// and changes over weeks, not seconds, so it lives on its own long-interval
/// schedule in MonitorEngine.
struct BatteryHealthSnapshot {
    var cycleCount: Int
    var maxCapacityPercent: Double
    var status: HealthStatus
}

struct CPUSnapshot {
    var usedPercent: Double
    var status: HealthStatus
}

/// Classic Unix load average (1/5/15 min) via `getloadavg(3)` — a single
/// cheap libc call, no subprocess. Complements instantaneous CPU% with a
/// trend: CPU% tells you "right now," load average tells you "has the
/// queue of runnable work been building." Genuinely useful for spotting a
/// model run that's been quietly saturating the machine for minutes even
/// if the current instant looks fine.
struct LoadAverageSnapshot {
    var oneMinute: Double
    var fiveMinute: Double
    var fifteenMinute: Double
    var status: HealthStatus
}

/// Per-logical-core busy percentage via `host_processor_info`. Order of
/// cores as returned by the kernel is NOT documented/guaranteed by Apple
/// to correspond to a fixed P-core/E-core layout, so this deliberately
/// does not label any core as "performance" or "efficiency" — it only
/// reports "core N: X% busy." Useful for spotting one core pegged at
/// 100% (single-threaded bottleneck) vs. load spread evenly (parallel
/// inference actually using multiple cores).
struct PerCoreCPUSnapshot {
    var coreLoads: [Double]
}

/// The app's own footprint — see SelfMonitorCollector for the budget this
/// status is judged against.
struct SelfMonitorSnapshot {
    var cpuPercent: Double
    var memoryMB: Double
    var activeCollectors: Int
    var lastTickDurationMs: Double
    var status: HealthStatus
}

/// The AI Workload Summary's five-tier read, distinct from the per-metric
/// three-tier HealthStatus. Computed by HealthEngine from *combinations* of
/// metrics rather than any single threshold — see HealthEngine.swift.
enum WorkloadHealth: Int, Comparable {
    case excellent = 0
    case healthy = 1
    case moderate = 2
    case heavyLoad = 3
    case critical = 4

    static func < (lhs: WorkloadHealth, rhs: WorkloadHealth) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    var label: String {
        switch self {
        case .excellent: return "Excellent"
        case .healthy: return "Healthy"
        case .moderate: return "Moderate"
        case .heavyLoad: return "Heavy Load"
        case .critical: return "Critical"
        }
    }
}

/// The output of HealthEngine.analyze(_:) — a plain-English read of the
/// whole snapshot, not just a re-statement of the numbers. `rootCause` is
/// only populated once something is actually degraded; a healthy snapshot
/// has nothing to explain.
struct HealthAnalysis {
    var workload: WorkloadHealth
    var headline: String
    var explanation: String
    var rootCause: String?
    var recommendation: String?
    var canContinueCurrentModel: Bool
}

struct SystemSnapshot {
    var memory: MemorySnapshot
    var swap: SwapSnapshot
    var cpu: CPUSnapshot
    var loadAverage: LoadAverageSnapshot
    var perCoreCPU: PerCoreCPUSnapshot
    var thermal: ThermalSnapshot
    var ollama: OllamaSnapshot
    var gpu: GPUSnapshot
    var battery: BatterySnapshot
    var batteryHealth: BatteryHealthSnapshot
    var selfMonitor: SelfMonitorSnapshot
    var storage: StorageSnapshot
    var uptime: UptimeSnapshot
    var analysis: HealthAnalysis
    var timestamp: Date

    /// The dot in the menu bar always reflects the single worst metric,
    /// not an average — a red thermal reading shouldn't get diluted by
    /// three green metrics sitting next to it. `selfMonitor` deliberately
    /// stays out of this: the app running slightly hot is a bug report for
    /// the developer, not something that should turn the user's own Mac
    /// status red.
    var overallStatus: HealthStatus {
        max(memory.status,
            max(swap.status,
                max(cpu.status,
                    max(loadAverage.status,
                        max(thermal.status,
                            max(ollama.status,
                                max(gpu.status, batteryHealth.status)))))))
    }
}
