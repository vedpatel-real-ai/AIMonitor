import Foundation
import IOKit

/// Reads cycle count and max-capacity (battery health) straight from the
/// `AppleSmartBattery` IORegistry entry — the same source `system_profiler
/// SPPowerDataType` and third-party tools (coconutBattery, iStat Menus) use
/// under the hood, minus the subprocess. A single IOKit service lookup plus
/// two property reads; no shell spawn, no parsing, no polling loop of its
/// own — MonitorEngine calls this on a multi-minute interval because this
/// data changes over weeks, not seconds.
enum BatteryHealthCollector {
    static func sample() -> BatteryHealthSnapshot {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else {
            return BatteryHealthSnapshot(cycleCount: 0, maxCapacityPercent: 100, status: .green)
        }
        defer { IOObjectRelease(service) }

        func intProperty(_ key: String) -> Int? {
            guard let cfValue = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0) else {
                return nil
            }
            return (cfValue.takeRetainedValue() as? NSNumber)?.intValue
        }

        let cycleCount = intProperty("CycleCount") ?? 0

        // Apple Silicon Macs (this app targets an M-series MacBook Air)
        // expose "MaxCapacity" already normalized to a 0-100 percentage of
        // design capacity — that percentage *is* battery health. Older
        // Intel-era keys reported raw mAh instead, so this falls back to
        // computing the ratio manually if a >100 raw value shows up.
        let healthPercent: Double
        if let maxCapacity = intProperty("MaxCapacity"), maxCapacity <= 100 {
            healthPercent = Double(maxCapacity)
        } else if let rawMax = intProperty("AppleRawMaxCapacity"),
                  let design = intProperty("DesignCapacity"), design > 0 {
            healthPercent = (Double(rawMax) / Double(design)) * 100
        } else {
            healthPercent = 100
        }

        // Bands taken directly from Apple's own published battery guidance:
        // "designed to retain up to 80% of original capacity" is Apple's own
        // replacement line (their "Service Recommended" flag), so red starts
        // there. Yellow gives a heads-up band before that point.
        let capacityStatus: HealthStatus
        if healthPercent >= 90 {
            capacityStatus = .green
        } else if healthPercent >= 80 {
            capacityStatus = .yellow
        } else {
            capacityStatus = .red
        }

        // Apple's support table rates MacBook Air/Pro batteries (2010+,
        // which includes this M5 MacBook Air) for 1000 cycles before the
        // 80%-capacity guarantee no longer applies. Yellow at 800 gives a
        // real heads-up window rather than a last-minute flag at 999.
        let cycleStatus: HealthStatus
        if cycleCount < 800 {
            cycleStatus = .green
        } else if cycleCount < 1000 {
            cycleStatus = .yellow
        } else {
            cycleStatus = .red
        }

        return BatteryHealthSnapshot(
            cycleCount: cycleCount,
            maxCapacityPercent: healthPercent,
            status: max(capacityStatus, cycleStatus)
        )
    }
}
