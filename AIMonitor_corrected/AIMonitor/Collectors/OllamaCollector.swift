import Foundation

/// `pgrep` is a cheap, near-instant call — fine to run every ~8s. `ollama ps`
/// only ever runs when the process is already confirmed alive, so idle time
/// (browsing, no local model work) costs almost nothing.
enum OllamaCollector {
    private static func isRunning() -> Bool {
        guard let output = ProcessRunner.run("/usr/bin/pgrep", args: ["-x", "ollama"]) else {
            return false
        }
        return !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// `ollama ps` already reports per-model memory footprint in its SIZE
    /// column (e.g. "4.1 GB") — no separate memory accounting needed,
    /// just parse the column we're already reading for model names.
    ///
    /// Parses by locating the "SIZE" header token's column index in the
    /// header row, then reading that same column index on every data row —
    /// not by scanning every row for the first number-then-unit pattern.
    /// The previous approach silently misattributed a match if any other
    /// column (e.g. a model name containing digits) happened to look like
    /// "<number> GB/MB"; header-indexed parsing only trusts the column
    /// Ollama itself labeled SIZE. If the header format ever changes
    /// enough that "SIZE" isn't found at all, this reports `sizeUnknown`
    /// rather than silently returning 0 — a parse failure and a genuine
    /// zero should never look identical to the user.
    private static func loadedModels() -> (names: [String], memoryGB: Double, sizeUnknown: Bool) {
        let candidatePaths = ["/usr/local/bin/ollama", "/opt/homebrew/bin/ollama"]
        for path in candidatePaths {
            guard let output = ProcessRunner.run(path, args: ["ps"]) else { continue }
            var lines = output.split(separator: "\n", omittingEmptySubsequences: true)
            guard !lines.isEmpty else { continue }

            let header = lines.removeFirst()
                .split(separator: " ", omittingEmptySubsequences: true)
                .map { $0.uppercased() }
            guard let sizeIndex = header.firstIndex(of: "SIZE") else {
                // Header exists but has no SIZE column we recognize —
                // format changed under us. Still return names (NAME is
                // always column 0), just flag memory as unknown.
                let names = lines.compactMap { line -> String? in
                    line.split(separator: " ", omittingEmptySubsequences: true).first.map(String.init)
                }
                if !names.isEmpty { return (names, 0, true) }
                continue
            }

            var names: [String] = []
            var totalGB = 0.0
            var anyUnparsed = false

            for line in lines {
                let columns = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
                guard let name = columns.first else { continue }
                names.append(name)

                // SIZE is rendered as two whitespace-separated tokens,
                // "<value> <unit>" (e.g. "4.1" "GB"), so the header's
                // column index points at the value; the unit follows
                // immediately after.
                guard sizeIndex < columns.count, let value = Double(columns[sizeIndex]) else {
                    anyUnparsed = true
                    continue
                }
                if sizeIndex + 1 < columns.count {
                    switch columns[sizeIndex + 1].uppercased() {
                    case "GB": totalGB += value
                    case "MB": totalGB += value / 1024
                    case "TB": totalGB += value * 1024
                    default: anyUnparsed = true
                    }
                } else {
                    anyUnparsed = true
                }
            }

            if !names.isEmpty { return (names, totalGB, anyUnparsed) }
        }
        return ([], 0, false)
    }

    static func sample() -> OllamaSnapshot {
        guard isRunning() else {
            return OllamaSnapshot(isRunning: false, loadedModels: [], modelMemoryGB: 0, sizeUnknown: false, status: .green)
        }

        let (models, memoryGB, sizeUnknown) = loadedModels()
        // Two models loaded at once means the request lock isn't
        // serializing correctly — that's the "red" case from the checklist.
        let status: HealthStatus = models.count > 1 ? .red : .green
        return OllamaSnapshot(
            isRunning: true,
            loadedModels: models,
            modelMemoryGB: memoryGB,
            sizeUnknown: sizeUnknown,
            status: status
        )
    }
}
