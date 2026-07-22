# 🖥️ AIMonitor

**A menu-bar-only macOS app that watches your system's vitals while you run local AI models.**

No Dock icon, no clutter — AIMonitor lives quietly in your menu bar and tells you the truth about your Mac's memory, CPU, GPU, thermals, and battery while Ollama is doing the heavy lifting. Click through for a full dashboard with live graphs when you want the detail.

> Built on one rule: **never fabricate a number.** If something can't be measured honestly, the UI says so — it never shows a plausible-looking guess.

---

## ✨ What it tracks

| Metric | Source | Notes |
|---|---|---|
| Memory available (GB / %) | `host_statistics64` + `hw.memsize` | Activity-Monitor-equivalent formula: `(free - speculative) + external`. Full derivation in `AUDIT_REPORT.md`. |
| Memory pressure | Kernel `DispatchSource.makeMemoryPressureSource` | The same signal driving Activity Monitor's pressure graph and jetsam behavior. |
| Swap | `sysctl vm.swapusage` | Watch the trend, not the raw number — see `HealthEngine`. |
| CPU (aggregate) | `host_statistics(HOST_CPU_LOAD_INFO)` | Delta between samples. |
| **Load average** 🆕 | `getloadavg(3)` | Classic 1/5/15-min Unix load average, normalized against core count. |
| **Per-core CPU** 🆕 | `host_processor_info(PROCESSOR_CPU_LOAD_INFO)` | Per-logical-core busy%. Core index does **not** map to a documented P-core/E-core layout — see `PerCoreCPUCollector.swift`. |
| Thermal | `ProcessInfo.thermalState` + `pmset -g therm` | Finer-grained % where available. |
| GPU | `sudo powermetrics --samplers gpu_power` | Root-gated, only sampled while Ollama is running — see setup below. |
| Ollama status/models | `pgrep` + `ollama ps` | Model memory parsed by locating the `SIZE` header column, so a format change fails visibly instead of silently returning a wrong number. |
| Battery health | `AppleSmartBattery` IORegistry | Cycle count + max capacity. |
| Storage | `statfs("/")` | |

## 🚀 Install (one command, permanent)

```bash
cd AIMonitor
chmod +x install.sh
./install.sh
```

This builds the app, ad-hoc signs it, installs it to `/Applications`, registers it with `launchd`, and launches it — all in one run. After it finishes:

- ✅ AIMonitor is running now (check your menu bar)
- ✅ It starts automatically every future login
- ✅ If it ever crashes, `launchd` restarts it (capped to once per 10s)

Re-run `./install.sh` any time after pulling code changes — it's safe, and stops the old instance first.

To remove it completely:

```bash
./uninstall.sh
```

> If macOS asks for your password during install, that's `sudo` being used only as a fallback if `/Applications` isn't directly writable by your account — normal on some setups.

### Manual build (no install/launchd, just testing)

```bash
cd AIMonitor
./build_app.sh
```

Produces `AIMonitor.app` in the current folder without installing or registering anything.

## 🎮 GPU monitoring setup (optional but recommended)

GPU busy% during inference needs `powermetrics`, which is root-gated. AIMonitor calls it via `sudo -n` (non-interactive) — if passwordless sudo isn't configured, GPU sampling silently reports "Unavailable" rather than prompting or hanging. To enable it:

```bash
sudo visudo -f /etc/sudoers.d/aimonitor
```

Add this line (replace `yourusername` — check with `whoami`):

```
yourusername ALL=(root) NOPASSWD: /usr/bin/powermetrics
```

This grants passwordless `sudo` for **only** `powermetrics`, not a blanket grant. Restart AIMonitor (or click "Refresh Now") and the GPU card starts reporting on the next Ollama run.

**Security note:** this widens what your account can run without a password prompt. If you'd rather not do it system-wide, enable it only while actively profiling a run, and remove the sudoers file afterward.

## 🧠 Design principles

- **Never fabricate a number.** If a value can't be read, the UI says so explicitly.
- **The monitor must not become the workload.** Every collector's polling interval is sized to how fast that metric actually changes. `SelfMonitorCollector` watches the app's own CPU/RAM against a stated budget (<3% CPU, <60MB RSS steady state); if it sustains over budget, `MonitorEngine` automatically widens polling intervals until it recovers.
- **History is bounded, not accumulating.** `RingBuffer` overwrites in place — the app can't leak memory just by running longer.

## 🔭 Known limitations / good next steps

- No session/event log — history resets on relaunch.
- Ollama-only — llama.cpp / LM Studio / MLX run outside Ollama aren't detected.
- No automated tests yet (`HealthEngine.analyze()`'s branching rules are the highest-value target).
- Reviewed and reasoned through, but **not build-verified** in this environment (no macOS/Xcode toolchain available here) — build in Xcode and sanity-check against Activity Monitor / `vm_stat` / `sysctl` before relying on it (see `AUDIT_REPORT.md` §6 for exact validation commands).

## 🔒 License

All rights reserved — no license is granted for reuse, modification, or redistribution without permission.
