import Foundation

/// powermetrics needs root, and is genuinely expensive — this is the
/// collector the checklist warns about. It is NEVER sampled while Ollama
/// is idle. `sudo -n` fails silently instead of prompting for a password
/// if passwordless sudo isn't configured (see README) — no hang, no dialog.
enum GPUCollector {
    static func sample(ollamaRunning: Bool) -> GPUSnapshot {
        guard ollamaRunning else {
            return GPUSnapshot(available: true, busyPercent: nil, status: .green)
        }

        guard let output = ProcessRunner.runWithTimeout(
            "/usr/bin/sudo",
            args: ["-n", "/usr/bin/powermetrics", "--samplers", "gpu_power", "-i", "1000", "-n", "1"],
            timeout: 3.0
        ) else {
            return GPUSnapshot(available: false, busyPercent: nil, status: .green)
        }

        var busy: Double?
        for line in output.split(separator: "\n") {
            if line.contains("GPU HW active residency") {
                let digits = line.filter { $0.isNumber || $0 == "." }
                busy = Double(digits)
                break
            }
        }

        guard let busyPercent = busy else {
            return GPUSnapshot(available: false, busyPercent: nil, status: .green)
        }

        // Sustained near-100% for minutes is the checklist's red flag; a
        // single high sample during active generation is expected/normal.
        let status: HealthStatus = busyPercent > 95 ? .yellow : .green
        return GPUSnapshot(available: true, busyPercent: busyPercent, status: status)
    }
}
