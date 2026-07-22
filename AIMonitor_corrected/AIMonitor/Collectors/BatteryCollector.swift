import Foundation
import IOKit.ps

/// Native IOKit power-source read — used to halve refresh frequency while
/// on battery, per the "monitor shouldn't be the workload" principle.
enum BatteryCollector {
    static func sample() -> BatterySnapshot {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sourcesRef = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue(),
              let sources = sourcesRef as? [CFTypeRef],
              let source = sources.first,
              let descRef = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue(),
              let description = descRef as? [String: Any],
              let state = description[kIOPSPowerSourceStateKey] as? String
        else {
            return BatterySnapshot(onACPower: true)
        }

        return BatterySnapshot(onACPower: state == kIOPSACPowerValue)
    }
}
