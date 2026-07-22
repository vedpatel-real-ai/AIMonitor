# AI Monitor — Monitoring Engine Audit

**Scope:** full review of every collector, the health engine, and the dashboard/status-bar UI. **Fixed and shipped:** the memory subsystem (the reported bug) plus a thermal-signal correction. Everything else was reviewed against Activity Monitor's known behavior and is documented below with its verdict.

I could not compile or run this on macOS from this environment (no Apple toolchain available here), so treat the corrected code as reviewed-and-reasoned, not build-verified — run it through Xcode and the validation commands in §6 before shipping.

---

## 1. Root cause of the reported bug

Your numbers: app said **22–25% free**, `memory_pressure` said **45% free**, `top` said **PhysMem: 15G used, 65M unused**. All three can be true simultaneously — they are three *different definitions of "free"* colliding, and the app's implementation was the least defensible of the three.

**File:** `Collectors/MemoryCollector.swift`, function `sample()`.

There were two independent bugs stacked on top of each other:

### Bug 1 — "free" was computed as `free + inactive`, not the Activity Monitor formula

```swift
// OLD — wrong
let freePercent = ((free + inactive) / total) * 100
```

This equates *all* inactive pages with reclaimable memory. That's not correct: inactive pages include both file-backed cache (instantly reclaimable) and anonymous inactive memory (not reclaimable without compressing or swapping it first). Meanwhile it does **not** count `external_page_count` (file-backed/cached pages that Apple's own formula explicitly adds), and it ignores `speculative_count` (pages the kernel already counts inside `free_count` that haven't actually been touched/validated yet — counting them as "free" overstates it).

Apple's own tool gets this right. From `vm_stat.tproj/vm_stat.c` (the same source Activity Monitor's memory numbers are built on):

```
available = (free_count - speculative_count) + external_page_count
```

That's the formula now implemented.

### Bug 2 — the denominator wasn't actual physical memory

```swift
// OLD — wrong
let total = free + inactive + active + wired + compressed
```

This omits `speculative_count`, `purgeable_count`, and `throttled_count` entirely. Any page in one of those queues at sample time shrinks this "total" below your Mac's actual RAM — which inflates every percentage computed from it. The fix reads `hw.memsize` via `sysctlbyname` for the true physical total, the same source Activity Monitor, `sysctl hw.memsize`, and `system_profiler` all agree on.

Combined, these two bugs are enough to plausibly produce a 20-point gap from Activity Monitor on a real machine, in the direction you saw (app reporting *less* free than reality).

### Bug 3 (architectural) — "free" was being used as both a number and a status signal

Even after fixing the math, a raw percentage is the wrong thing to threshold for health status. `memory_pressure`'s 45% figure itself doesn't come from a percentage-of-total formula — it comes from `memorystatus_get_level()`, a kernel-internal call driven by page-reclaim-rate and jetsam thresholds that aren't publicly exposed as a formula at all. There is no percentage threshold this app can hand-pick that will reliably agree with the kernel's own notion of "under pressure." So instead of inventing another threshold, the fix wires status directly to the same public signal Activity Monitor's Memory Pressure graph itself is driven by.

---

## 2. What changed

| File | Change |
|---|---|
| `Models.swift` | `MemorySnapshot` replaced: was `{freePercent, status}`, now carries `totalBytes/usedBytes/availableBytes/wiredBytes/compressedBytes/appMemoryBytes/cachedFilesBytes/pressureLevel/status` plus derived `%`/GB accessors. New `MemoryPressureLevel` enum (`.normal/.warning/.critical`, mirrors the kernel's own tiers). |
| `Collectors/MemoryCollector.swift` | Rewritten. Uses the Activity-Monitor `(free - speculative) + external` formula for "available," `hw.memsize` for the true total, and reports `internal_page_count`/`external_page_count`/`wire_count`/`compressor_page_count` directly instead of approximating them. |
| `Collectors/MemoryPressureMonitor.swift` | **New file.** Event-driven singleton wrapping `DispatchSource.makeMemoryPressureSource` — the public API for the kernel's real pressure signal. Replaces the old percentage-threshold status logic. |
| `Collectors/ThermalCollector.swift` | Status now driven by `ProcessInfo.processInfo.thermalState` (public, no subprocess) instead of a hand-picked `CPU_Speed_Limit` percentage band. `pmset` reading kept as a secondary finer-grained number. |
| `MonitorEngine.swift` | Warms up `MemoryPressureMonitor.shared` at init; default snapshot updated for the new `MemorySnapshot` shape. |
| `History/RingBuffer.swift` | Graphs `availablePercent` instead of the old mis-defined `freePercent`. |
| `Dashboard/DashboardView.swift` | RAM card renamed **"Memory Pressure"**, shows the pressure label plus available%/used/wired/compressed/cached breakdown. Graph renamed "Memory Available %." |
| `StatusBarController.swift` | Menu-bar glance, tooltip, and dropdown all show `availablePercent` + the real pressure level, plus a wired/compressed/cached breakdown line. |

`HealthEngine.swift` needed **no logic changes** — it already consumed `mem.status` as an opaque three-tier signal and reasoned about it in combination with swap/CPU/thermal, which is the right design. It was getting fed a wrong `status` upstream; now it isn't.

---

## 3. Per-metric validation — how to independently confirm each number

| Metric | Confirm with | Notes |
|---|---|---|
| `availableBytes` / `availablePercent` | `vm_stat` → `(Pages free − Pages speculative) + Pages purgeable*`… actually compare directly against Activity Monitor's Memory tab "Memory Used" bar (should match within rounding) | *Apple's own `vm_stat.c` formula uses `external_page_count`, printed by `vm_stat` as "File-backed pages" |
| `usedBytes` | `totalBytes − availableBytes`; cross-check against Activity Monitor's "Memory Used" | |
| `wiredBytes` | `vm_stat` → "Pages wired down" × page size | |
| `compressedBytes` | `vm_stat` → "Pages occupied by compressor" × page size | |
| `cachedFilesBytes` | `vm_stat` → "File-backed pages" × page size | |
| `appMemoryBytes` | `vm_stat` → "Anonymous pages" × page size (approximation of Activity Monitor's per-process-summed App Memory) | Not bit-identical to Activity Monitor by design — see §4 |
| `pressureLevel` | `sysctl kern.memorystatus_vm_pressure_level` while forcing pressure with `sudo memory_pressure -S -l warn` (then `-l critical`) and watching the value/color change live; also cross-check against Activity Monitor's Memory Pressure graph color | |
| Thermal `status` | `pmset -g therm`, and force a comparison point by running something CPU-heavy until `CPU_Speed_Limit` drops | `ProcessInfo.thermalState` has no CLI equivalent to diff against directly — trust Apple's own documented semantics here |
| Swap `usedGB` | `sysctl vm.swapusage` | unchanged, already correct — see §4 |
| CPU `usedPercent` | `top -l 1` aggregate CPU line | unchanged, already correct — see §4 |

Drift and update cadence: `availablePercent`/`pressureLevel` can legitimately swing by several points tick-to-tick under real memory churn — that's expected kernel behavior, not sampling noise, and is exactly why `HealthEngine`'s "is it climbing" logic (not a single-sample threshold) is the right way to react to it. No additional smoothing/averaging is needed on top of the existing 10s sampling interval; smoothing a pressure signal would just delay a real status change.

---

## 4. Audit of every other subsystem

### Swap — `Collectors/SwapCollector.swift` — **correct, no change**
Reads `vm.swapusage` via `sysctlbyname`, which is exactly what `sysctl vm.swapusage` and Activity Monitor's Swap Used figure report. `HealthEngine` correctly treats swap as "used, but only concerning if it's climbing" rather than flagging any nonzero historical swap — this matches the requirement to not classify healthy historical swap as an active problem. No changes needed.

### Compressor — correctly separated from "unavailable"
`compressor_page_count` is surfaced as its own field (`compressedBytes`), never folded into "used-and-gone" memory in the UI. Compressed memory is CPU-cheap to decompress and is not equivalent to unavailable RAM — the dashboard now shows it as its own labeled bucket rather than implying it's lost capacity.

### CPU — `Collectors/CPUCollector.swift` — **correct, one scope gap noted**
`host_statistics(HOST_CPU_LOAD_INFO)` ticks, delta'd between samples, is the same native call `top`/Activity Monitor use for aggregate CPU. The math (user+system+nice over total ticks) is right, and diffing rather than reading instantaneous values is required — ticks are cumulative counters, not correct to read as a rate. **Gap, not a bug:** this only reports aggregate CPU. Per-core and P-core/E-core breakdown would need `host_processor_info(PROCESSOR_CPU_LOAD_INFO)` iterating `hostProcessorCount`, which the app doesn't currently do. Worth adding if per-core detail becomes a product requirement; not implemented in this pass since it's an additive feature, not a correctness fix.

### Thermal — `Collectors/ThermalCollector.swift` — **fixed, see §2**
Now driven by `ProcessInfo.thermalState`, matching your preferred-API list. `pmset -g therm`'s `CPU_Speed_Limit` has no public API equivalent, so it remains a (rate-limited, ~10-20s cadence) subprocess call, kept only as a supplementary finer-grained number.

### GPU — `Collectors/GPUCollector.swift` — **correct given the constraint, no change**
There is no public, non-root API for system GPU utilization on Apple Silicon — Activity Monitor's own GPU History tab uses private frameworks. `powermetrics` (root-gated, already `sudo -n` with silent failure and a 3s timeout) is the only real option, and the app already does the right defensive things: never sampled while Ollama is idle, honestly reports "Unavailable" rather than fabricating a number when the sudoers rule isn't configured. No fabricated numbers are displayed anywhere in this path — leave as-is.

### Battery health — `Collectors/BatteryHealthCollector.swift` — **correct, no change**
Reads `CycleCount`/`MaxCapacity` from the `AppleSmartBattery` IORegistry entry — the same source `system_profiler SPPowerDataType` and third-party tools use. Correctly handles the Apple-Silicon-normalized 0–100 `MaxCapacity` case vs. the older raw-mAh fallback. Threshold bands (80%/90% capacity, 800/1000 cycles) are tied to Apple's own published "Service Recommended" guidance, not arbitrary numbers.

### Storage — `Collectors/StorageCollector.swift` — **correct, no change**
`statfs("/")`'s `f_bavail` already accounts for reserved/purgeable space the same way Finder's "Available" figure does — this is the right field (not `f_bfree`, which would include root-reserved blocks a normal process can't actually use).

### Self-monitoring, uptime, Ollama collectors — **correct, no change**
`task_info(TASK_VM_INFO)`'s `phys_footprint` for the app's own memory matches what Activity Monitor shows for any process (this is literally the same field AM reads per-process). `sysctl kern.boottime` for uptime is a single syscall, read once — correctly not re-polled. Ollama detection via `pgrep`/`ollama ps` is appropriately rate-limited and only escalates to the expensive GPU read when confirmed running.

### Architecture / performance — **sound, no change needed**
Per-collector independent intervals (not one tight loop), battery-aware interval doubling, Live Monitoring as a user-initiated and self-reverting speed-up, bounded `RingBuffer`s that overwrite in place rather than grow, and running the whole tick off the main thread are all the right calls for a menu-bar tool with a stated <2% CPU / <60MB budget. `SelfMonitorCollector` watching the app's own footprint against that stated budget is a good pattern — keep it as the regression signal it's designed to be.

---

## 5. Apple Silicon (M1–M5) compatibility

Nothing in the corrected memory path makes Intel-era assumptions: `host_statistics64`, `vm_kernel_page_size`, `hw.memsize`, and `DispatchSource.makeMemoryPressureSource` are all architecture-neutral Mach/BSD/Dispatch APIs, unaffected by unified memory or P/E core topology. `vm_kernel_page_size` correctly reads the *running* page size (16KB on current Apple Silicon vs. 4KB historically) rather than hardcoding a constant — this was already correct in the original code and remains so.

---

## 6. Suggested manual validation pass on your machine

1. Build in Xcode, run, open the dashboard.
2. In a separate Terminal: `vm_stat` — confirm `(Pages free − Pages speculative) + File-backed pages` roughly matches the app's `availableBytes`/`availablePercent`.
3. `sysctl vm.swapusage` — should match the Swap card exactly (unchanged).
4. Compare the Memory Pressure card's color against Activity Monitor → CPU tab (bottom strip shows the same pressure graph) under normal load.
5. `sudo memory_pressure -S -l warn` (then `-S -l critical`) in a separate terminal to force a transition, and confirm the dashboard's pressure label and color update within a tick or two.
6. Load a large model in Ollama and watch `compressedGB`/`wiredGB` climb while `availablePercent` drops — confirm the AI Workload Summary's swap-climbing logic in `HealthEngine` still reads correctly (it wasn't changed, so this is really a regression check on the new upstream data, not new logic).
