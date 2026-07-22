# AI Monitor — Second Pass: Stability, Accuracy, New Signals

Scope of this pass: menu-bar RAM display (GB, not just %), a stability fix
that mattered specifically because of the "must survive 24/7" requirement,
one accuracy fix in Ollama parsing, two new monitored factors, an adaptive
self-throttle, and closing the "README doesn't exist" gap the first audit
left open.

Same disclaimer as `AUDIT_REPORT.md`: reviewed and reasoned through, **not
build-verified** — no macOS/Xcode toolchain in this environment. Build in
Xcode and sanity-check before relying on it.

---

## 1. Menu bar now shows GB, not just %

**Files:** `StatusBarController.swift`

The always-visible glance was `" 62%"`. It's now `" 9.4/16GB"` — available
GB over total GB, so the number is self-contained without opening the
dropdown. The dropdown's memory line and the tooltip were reworded the
same way (available GB leads, % follows in parentheses).

No new math — this reads the same `MemorySnapshot.availableGB`/`totalGB`
that were already computed correctly (per `AUDIT_REPORT.md`'s formula
derivation), just formatted differently. The accuracy of the underlying
number was already correct; this pass didn't need to touch
`MemoryCollector.swift` at all.

## 2. Tick-overlap race — fixed

**Files:** `MonitorEngine.swift`

This is the one that mattered most for "must be safe to run 24/7." Every
tick ran as an independent `DispatchQueue.global` work item with no guard
against a second tick starting before the first finished. At the 1-second
Live Monitoring heartbeat, if a subprocess-backed collector (GPU's 3s
`powermetrics` timeout, in particular) ran long, a second tick could start
concurrently and both would mutate `self.latest`, `history`, and static
per-collector delta state (`CPUCollector.previous`, now also
`PerCoreCPUCollector.previous`, `SelfMonitorCollector.previousCPUTime`) at
the same time — a data race that could produce a bogus CPU spike at
exactly the moment you're watching the dashboard during a real model run.

Fixed with a simple reentrancy guard (`isTicking`), checked/set
synchronously on the main thread before dispatching, reset in the
`DispatchQueue.main.async` completion block. A skipped beat under load is
strictly safer than an overlapping one.

## 3. Ollama model-size parsing — made robust, not just "worked so far"

**Files:** `OllamaCollector.swift`, `Models.swift` (new `sizeUnknown` field)

Old approach: scan every column of every `ollama ps` row for the first
token that looked like `<number>` followed by `GB`/`MB`, anywhere in the
row. New approach: read the header row once, find the actual index of the
`SIZE` column, then read that specific column index on every data row.

Why this matters for "absolutely correct data": the old method could in
principle match the wrong column if a future Ollama version reordered
fields or a model name happened to contain a number, and a parse failure
was indistinguishable from a genuine "0.0 GB" in the UI. The new method
only trusts the column Ollama itself labeled `SIZE`, and a parse failure
now surfaces as **"size unknown"** in both the dropdown and the dashboard
instead of a fabricated zero.

## 4. Two new monitored factors

**Files:** `Collectors/LoadAverageCollector.swift` (new),
`Collectors/PerCoreCPUCollector.swift` (new), wired into `Models.swift`,
`MonitorEngine.swift`, `StatusBarController.swift`, `DashboardView.swift`,
`RingBuffer.swift`

- **Load average (1m/5m/15m)** via `getloadavg(3)` — one cheap libc call.
  Complements instantaneous CPU% with a trend: CPU% tells you "right now,"
  load average tells you "has work been queuing for minutes." Status is
  normalized against core count (`ProcessInfo.activeProcessorCount`), not
  a fixed number, since load-average-of-8 means something different on a
  4-core vs. 12-core Mac.
- **Per-core CPU busy%** via `host_processor_info(PROCESSOR_CPU_LOAD_INFO)`
  — same native call Activity Monitor's per-core view uses. Surfaces a
  single core pegged at 100% (a single-threaded bottleneck) which the
  aggregate CPU% alone can hide inside an otherwise-moderate average.
  **Important honesty note, called out in the code and the README:** the
  order `host_processor_info` returns cores in is not documented by Apple
  to map to a fixed P-core/E-core layout, so this deliberately labels
  cores as `C0`, `C1`, etc. — not "Performance"/"Efficiency." Don't trust
  index order for that distinction without empirically confirming it
  against `sysctl hw.perflevel0.logicalcpu` / `hw.perflevel1.logicalcpu`
  on your own machine first.

Both run on the same cadence as the existing aggregate `CPUCollector`
(same interval gate, same battery/live/safety multipliers) — no new
timers, no new subprocess spawns, both are native syscalls.

## 5. Adaptive self-throttle — the "smart system" for 24/7 safety

**Files:** `MonitorEngine.swift`

`SelfMonitorCollector` already watched the app's own CPU/RAM against a
stated budget and reported yellow/red if exceeded — but nothing acted on
that signal. Now: if the app's own status stays yellow/red for 3
consecutive ticks (not 1, so a single momentary blip like opening the
dashboard doesn't trigger it), every collector interval gets an extra 2×
multiplier until self-status returns to green. This turns "the monitor
must not become the workload" from a design intention into an enforced
property — if a future regression makes some collector expensive, the app
backs itself off automatically instead of silently staying over budget
for the rest of its uptime.

## 6. Missing README — added

**Files:** `README.md` (new)

`GPUCollector.swift`, `DashboardView.swift`, and `StatusBarController.swift`
all said "see README" for the passwordless-sudo setup needed for GPU
sampling — the referenced file didn't exist in the zip, so GPU would have
silently stayed "Unavailable" forever with no path to fixing it. Added,
along with build instructions, the launchd LaunchAgent setup, and a table
mapping every metric to its data source.

## 7. Smaller items

- `build_app.sh` now ad-hoc code-signs the built `.app` (`codesign --sign -`)
  so repeated local rebuilds don't each trigger a fresh "unidentified
  developer" Gatekeeper prompt. This is **not** a notarized Developer ID
  signature — it only helps on the Mac that built it.
- `com.ved.aimonitor.plist` gained `ThrottleInterval: 10` — if the app
  ever crash-loops, launchd is capped to one restart attempt per 10
  seconds instead of respawning as fast as it can exit.

## Not done in this pass (flagged, not forgotten)

- **Session/event logging.** Everything is still live-only; closing the
  app loses the timeline. This is real feature work (an append-only log
  file, a UI to review it), not a quick fix — worth a dedicated pass if
  you want to review "what happened during last night's run" after the
  fact.
- **Non-Ollama runtime support** (llama.cpp, LM Studio, MLX) — the app is
  still Ollama-specific by design; `HealthEngine`'s root-cause logic will
  misattribute memory pressure if you run something else instead.
- **Disk I/O rate** — genuinely useful during model load / swap
  thrashing, but reading it reliably needs IOKit block-storage statistics,
  which is more involved than the native syscalls used everywhere else in
  this app. Deferred rather than shipped half-verified.
- **Unit tests** — `HealthEngine.analyze()`'s ~10 branching rules are the
  single most valuable and lowest-risk thing to cover, since it's a pure
  function of a snapshot.

## Validation checklist for this pass specifically

1. Menu bar: confirm the GB figure matches Activity Monitor's Memory tab
   (should agree with `%.1f` rounding).
2. Load average: `uptime` in Terminal should match the dropdown's
   "Load average" line within rounding.
3. Per-core CPU: open Activity Monitor → CPU tab → CPU History window,
   compare core count and rough busy% pattern against the dropdown's
   `C0: X%  C1: Y% ...` line.
4. Force a slow tick to confirm the reentrancy guard: with Live Monitoring
   on, watch the "Tick time" figure in the dashboard's self-monitor row —
   it should never show two overlapping in-flight ticks (no way to
   directly observe this without a debugger, but CPU%'s delta-based number
   should stop showing occasional implausible spikes/dips compared to
   before this fix).
5. Ollama size parsing: run `ollama ps` by hand and confirm the SIZE
   column header text matches what the app expects; if Ollama ever
   changes it, the dashboard should show "size unknown," not a silent
   wrong number.
