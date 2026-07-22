import Foundation

struct UptimeSnapshot {
    var bootDate: Date
}

/// `sysctl kern.boottime` — a single sysctlbyname call. Boot time doesn't
/// change while the machine is up, so MonitorEngine only ever needs to read
/// this once and can derive "uptime" for display by diffing against `now`
/// at render time — no repeated sampling needed at all.
enum UptimeCollector {
    static func sample() -> UptimeSnapshot {
        var boottime = timeval()
        var size = MemoryLayout<timeval>.size

        let result = sysctlbyname("kern.boottime", &boottime, &size, nil, 0)
        guard result == 0, boottime.tv_sec > 0 else {
            return UptimeSnapshot(bootDate: Date())
        }

        return UptimeSnapshot(bootDate: Date(timeIntervalSince1970: TimeInterval(boottime.tv_sec)))
    }
}
