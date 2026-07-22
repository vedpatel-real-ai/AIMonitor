import Foundation

/// Reads memory statistics straight from the kernel via `host_statistics64`
/// (HOST_VM_INFO64) — no subprocess, no `vm_stat`/`top` spawn — and reports
/// them the way Activity Monitor does, not the way a naive free-page ratio
/// does. See AUDIT_REPORT.md for the full before/after derivation.
///
/// The single most important fact this collector has to get right:
/// **"free" and "available" are not the same number on macOS, and neither
/// one is what most people mean by "free RAM."**
///
///   - `vm_stat`'s "Pages free" / `top`'s "PhysMem: ... unused" is the
///     LITERAL free-page count — pages sitting completely idle. macOS
///     deliberately keeps this small, because idle RAM used for file
///     cache is strictly more useful than idle RAM sitting empty. Seeing
///     tens of MB of "unused" on a 16GB Mac is completely normal and is
///     not a low-memory condition.
///   - Activity Monitor's "Memory Used" / the free-vs-used bar is built
///     from a different formula: `(free_count - speculative_count) +
///     external_page_count`, i.e. literal free pages (minus speculative,
///     which the kernel counts as "free" but hasn't actually validated
///     yet) PLUS every file-backed/cached page, because those are
///     reclaimable instantly and shouldn't count as "used." This is the
///     formula this collector now uses (`availableBytes` below), sourced
///     from Apple's own `vm_stat.tproj/vm_stat.c`.
///   - `memory_pressure`'s "System-wide memory free percentage" is a
///     third, kernel-internal number (`memorystatus_get_level`) driven by
///     jetsam/reclaim thresholds, not by any of the above ratios — which
///     is exactly why relying on the health *status* (green/yellow/red)
///     should come from the kernel's own pressure signal
///     (`MemoryPressureMonitor`, using the public `DispatchSource`
///     memory-pressure API) rather than from a hand-picked percentage
///     threshold computed here. This collector no longer invents its own
///     thresholds for status — it reports whatever the kernel is already
///     reporting.
enum MemoryCollector {
    static func sample() -> MemorySnapshot {
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        var stats = vm_statistics64_data_t()

        let result = withUnsafeMutablePointer(to: &stats) { ptr -> kern_return_t in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }

        // Physical RAM total comes from `hw.memsize`, NOT from summing
        // vm_statistics64 page categories. The previous implementation
        // used `free + inactive + active + wired + compressed` as its
        // denominator — that silently omits speculative, purgeable, and
        // throttled pages, so the denominator itself was smaller than
        // actual physical memory. A shrunk denominator inflates every
        // percentage computed from it, which was a second, independent
        // source of the reported bug beyond the free-vs-available
        // confusion. `hw.memsize` is the same source Activity Monitor,
        // `sysctl hw.memsize`, and `system_profiler` all agree on.
        var physMem: UInt64 = 0
        var physMemSize = MemoryLayout<UInt64>.size
        sysctlbyname("hw.memsize", &physMem, &physMemSize, nil, 0)

        guard result == KERN_SUCCESS, physMem > 0 else {
            return MemorySnapshot(
                totalBytes: physMem,
                usedBytes: 0,
                availableBytes: physMem,
                wiredBytes: 0,
                compressedBytes: 0,
                appMemoryBytes: 0,
                cachedFilesBytes: 0,
                pressureLevel: .normal,
                status: .green
            )
        }

        let pageSize = UInt64(vm_kernel_page_size)

        let freeCount = UInt64(stats.free_count)
        let speculativeCount = UInt64(stats.speculative_count)
        // File-backed pages (mmap'd files, cached file content) — this is
        // macOS's "Cached Files," and it is reclaimable near-instantly.
        // Never label this as unavailable/used-forever memory.
        let externalCount = UInt64(stats.external_page_count)
        // Anonymous pages (malloc'd heap, stacks, etc.) — closest native
        // approximation to Activity Monitor's per-process-summed
        // "App Memory" bucket. Not bit-identical to Activity Monitor
        // (which sums live process footprints), but tracks it closely and
        // needs no subprocess or per-process enumeration to compute.
        let internalCount = UInt64(stats.internal_page_count)
        let wireCount = UInt64(stats.wire_count)
        let compressorCount = UInt64(stats.compressor_page_count)

        // Activity Monitor / vm_stat's "available" formula:
        // (free - speculative) + external_page_count.
        let availablePages = (freeCount >= speculativeCount ? freeCount - speculativeCount : 0) + externalCount
        let availableBytes = availablePages * pageSize
        let usedBytes = physMem > availableBytes ? physMem - availableBytes : 0

        // Status is no longer computed from a percentage threshold here —
        // it comes straight from the kernel's own pressure signal, which
        // is also what decides when macOS actually starts reclaiming or
        // jetsam-ing processes. A percentage threshold picked by this app
        // has no relationship to that real behavior and is exactly what
        // caused it to disagree with Activity Monitor's status coloring.
        let pressureLevel = MemoryPressureMonitor.shared.currentLevel

        return MemorySnapshot(
            totalBytes: physMem,
            usedBytes: usedBytes,
            availableBytes: availableBytes,
            wiredBytes: wireCount * pageSize,
            compressedBytes: compressorCount * pageSize,
            appMemoryBytes: internalCount * pageSize,
            cachedFilesBytes: externalCount * pageSize,
            pressureLevel: pressureLevel,
            status: pressureLevel.status
        )
    }
}
