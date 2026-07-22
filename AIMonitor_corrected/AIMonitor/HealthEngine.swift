import Foundation

/// Turns a raw `SystemSnapshot` into the plain-English verdict the AI
/// Workload Summary shows. Deliberately NOT "if metric X > threshold, say
/// Y" — every rule here looks at *combinations*, because that's what
/// actually distinguishes "this Mac is fine" from "this Mac is fine but
/// about to not be":
///
///   - High memory pressure alone, with zero swap, is often just macOS
///     using RAM it can reclaim instantly — not a problem.
///   - The same memory pressure WITH active swapping means it couldn't
///     reclaim fast enough and is now paying disk I/O latency for it.
///   - High CPU with no thermal pressure is just work happening.
///   - High CPU WITH thermal throttling means the chip itself is now the
///     bottleneck, not just "busy."
///
/// `analyze` is a pure function of the snapshot plus a little recent
/// history (for "is swap climbing or flat") — no state of its own, so it's
/// trivial to call every tick without worrying about drift.
enum HealthEngine {
    static func analyze(_ snapshot: SystemSnapshot, swapHistory: [HistoryPoint]) -> HealthAnalysis {
        let mem = snapshot.memory
        let swap = snapshot.swap
        let cpu = snapshot.cpu
        let thermal = snapshot.thermal
        let gpu = snapshot.gpu
        let ollama = snapshot.ollama

        let isSwapping = swap.usedGB > 0.5
        let swapClimbing = isClimbing(swapHistory)
        let isThrottling = thermal.speedLimit < 95
        let severeThrottling = thermal.speedLimit < 80
        let memoryTight = mem.status >= .yellow
        let memoryCritical = mem.status == .red
        let cpuSaturated = cpu.status >= .yellow
        let cpuPegged = cpu.status == .red
        let gpuSaturated = (gpu.busyPercent ?? 0) > 95
        let onLowBattery = !snapshot.battery.onACPower

        // --- Root cause correlation, most specific / most severe first ---

        if memoryCritical && isSwapping && swapClimbing {
            return HealthAnalysis(
                workload: .critical,
                headline: "Memory exhausted, swap climbing",
                explanation: "Available memory is critically low and swap usage is actively increasing — the system doesn't have enough RAM to hold the current workload and is paying disk I/O latency to compensate.",
                rootCause: ollama.isRunning
                    ? "The loaded model (\(ollama.loadedModels.first ?? "current model"), ~\(String(format: "%.1f", ollama.modelMemoryGB)) GB) is likely too large for the memory currently available."
                    : "Another process, not the AI workload, is consuming the available memory.",
                recommendation: ollama.isRunning
                    ? "Switch to a smaller or more quantized model, or close other memory-heavy apps before continuing."
                    : "Close memory-heavy background apps before starting an inference workload.",
                canContinueCurrentModel: false
            )
        }

        if isSwapping && swapClimbing && !memoryCritical {
            return HealthAnalysis(
                workload: .heavyLoad,
                headline: "Swap is climbing",
                explanation: "The system has started swapping and usage is trending upward, even though free memory isn't critical yet — this usually means memory pressure is building faster than macOS can reclaim it.",
                rootCause: "Sustained memory demand, most likely from the active model plus normal system overhead, is outpacing available RAM.",
                recommendation: "Worth watching. If it keeps climbing, consider a smaller model or freeing up RAM.",
                canContinueCurrentModel: true
            )
        }

        if severeThrottling && cpuSaturated {
            return HealthAnalysis(
                workload: .critical,
                headline: "Thermal throttling is limiting the CPU",
                explanation: "The chip has reduced its own speed limit due to sustained heat, and CPU usage is high — inference performance right now is capped by thermals, not by the model or the workload itself.",
                rootCause: "Prolonged inference (or another sustained CPU load) has pushed the chip into thermal throttling.",
                recommendation: "Let the Mac cool — pause inference for a few minutes, improve airflow, or reduce workload intensity.",
                canContinueCurrentModel: true
            )
        }

        if isThrottling {
            return HealthAnalysis(
                workload: .heavyLoad,
                headline: "Mild thermal pressure",
                explanation: "The CPU speed limit has backed off slightly from sustained heat. Not severe yet, but worth watching if it's mid-inference.",
                rootCause: "Sustained load — likely inference — is generating more heat than the chassis is dissipating.",
                recommendation: "No action needed yet; if this deepens, consider shorter inference bursts.",
                canContinueCurrentModel: true
            )
        }

        if cpuPegged && !gpuSaturated && ollama.isRunning {
            return HealthAnalysis(
                workload: .heavyLoad,
                headline: "CPU is the bottleneck, not the GPU",
                explanation: "CPU usage is pegged while GPU activity is comparatively low during inference — the workload is CPU-bound rather than being accelerated efficiently.",
                rootCause: "The current model or backend configuration may not be using the GPU/Metal path effectively.",
                recommendation: "Check that Ollama is using GPU acceleration for this model; a CPU-bound model will be noticeably slower than expected for its size.",
                canContinueCurrentModel: true
            )
        }

        if memoryTight && !isSwapping {
            return HealthAnalysis(
                workload: .moderate,
                headline: "Memory pressure, but no swapping yet",
                explanation: "Free memory is below the comfortable range, but the system hasn't needed to swap — this is often macOS holding onto reclaimable memory rather than an actual shortage.",
                rootCause: nil,
                recommendation: "No action needed unless swap starts climbing.",
                canContinueCurrentModel: true
            )
        }

        if onLowBattery && (cpuSaturated || ollama.isRunning) {
            return HealthAnalysis(
                workload: .moderate,
                headline: "Running AI workload on battery",
                explanation: "Inference is active or CPU load is elevated while unplugged — expect faster battery drain and slightly more conservative thermal behavior than on AC power.",
                rootCause: nil,
                recommendation: "Plug in for sustained or larger inference runs.",
                canContinueCurrentModel: true
            )
        }

        if ollama.loadedModels.count > 1 {
            return HealthAnalysis(
                workload: .moderate,
                headline: "Multiple models loaded simultaneously",
                explanation: "More than one model is loaded in Ollama at once, which usually means requests aren't being serialized and memory is being spent holding multiple models in RAM at the same time.",
                rootCause: "Overlapping requests to different models, or a model that didn't unload after its keep-alive window.",
                recommendation: "Unload unused models with `ollama stop <model>` to free memory for the one you're actively using.",
                canContinueCurrentModel: true
            )
        }

        if ollama.isRunning && memoryTight {
            return HealthAnalysis(
                workload: .moderate,
                headline: "Model is sized close to available memory",
                explanation: "Ollama is running and memory is in the moderate range — the current model is using a meaningful share of what's available.",
                rootCause: nil,
                recommendation: "Fine for now; if you plan to load a larger model, check available RAM first.",
                canContinueCurrentModel: true
            )
        }

        if !ollama.isRunning {
            return HealthAnalysis(
                workload: .excellent,
                headline: "Idle, no AI workload running",
                explanation: "Ollama isn't running and system resources are otherwise unremarkable.",
                rootCause: nil,
                recommendation: nil,
                canContinueCurrentModel: true
            )
        }

        return HealthAnalysis(
            workload: .healthy,
            headline: "Running well",
            explanation: "Memory, swap, CPU, and thermal metrics are all within comfortable ranges for the current workload.",
            rootCause: nil,
            recommendation: nil,
            canContinueCurrentModel: true
        )
    }

    /// Simple slope check over the tail of recent history — climbing means
    /// the last third of samples averages meaningfully higher than the
    /// first third. This is intentionally crude (no regression, no
    /// smoothing) because it only needs to answer "trending up or not,"
    /// not produce a precise rate.
    private static func isClimbing(_ history: [HistoryPoint]) -> Bool {
        guard history.count >= 6 else { return false }
        let third = history.count / 3
        let early = history.prefix(third).map(\.value)
        let recent = history.suffix(third).map(\.value)
        guard !early.isEmpty, !recent.isEmpty else { return false }
        let earlyAvg = early.reduce(0, +) / Double(early.count)
        let recentAvg = recent.reduce(0, +) / Double(recent.count)
        return recentAvg > earlyAvg + 0.3
    }
}
