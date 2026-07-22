import SwiftUI

struct DashboardView: View {
    @ObservedObject var viewModel: DashboardViewModel

    private var snapshot: SystemSnapshot { viewModel.snapshot }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                workloadSummary
                metricsGrid
                graphs
                ollamaSection
                selfMonitorSection
            }
            .padding(20)
        }
        .frame(minWidth: 560, idealWidth: 640, minHeight: 640)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Header

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("AI Monitor")
                    .font(.title2.weight(.bold))
                Text("Overall: \(snapshot.overallStatus.label)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle(isOn: Binding(
                get: { viewModel.isLiveMonitoring },
                set: { viewModel.setLiveMonitoring($0) }
            )) {
                Text("Live Monitoring")
                    .font(.subheadline)
            }
            .toggleStyle(.switch)

            Button("Refresh Now") {
                viewModel.refreshNow()
            }
            .buttonStyle(.bordered)
        }
    }

    // MARK: - AI Workload Summary

    private var workloadSummary: some View {
        let analysis = snapshot.analysis
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("AI Workload Summary")
                    .font(.headline)
                Spacer()
                Text(analysis.workload.label)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(workloadColor(analysis.workload).opacity(0.15), in: Capsule())
                    .foregroundStyle(workloadColor(analysis.workload))
            }
            Text(analysis.headline)
                .font(.title3.weight(.semibold))
            Text(analysis.explanation)
                .font(.callout)
                .foregroundStyle(.secondary)
            if let rootCause = analysis.rootCause {
                Label(rootCause, systemImage: "magnifyingglass")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            if let recommendation = analysis.recommendation {
                Label(recommendation, systemImage: "lightbulb")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.blue)
            }
            if !analysis.canContinueCurrentModel {
                Label("Not recommended to continue the current model without changes.", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.red)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func workloadColor(_ workload: WorkloadHealth) -> Color {
        switch workload {
        case .excellent: return .green
        case .healthy: return .green
        case .moderate: return .yellow
        case .heavyLoad: return .orange
        case .critical: return .red
        }
    }

    // MARK: - Metrics grid

    private let columns = [GridItem(.adaptive(minimum: 220), spacing: 12)]

    private var metricsGrid: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("System Health")
                .font(.headline)
            LazyVGrid(columns: columns, spacing: 12) {
                MetricCardView(
                    title: "Memory Available",
                    value: String(format: "%.1f GB", snapshot.memory.availableGB),
                    status: snapshot.memory.status,
                    explanation: String(
                        format: "of %.1f GB total (%.0f%%) · Pressure: %@ · %.1f GB wired · %.1f GB compressed · %.1f GB cached files",
                        snapshot.memory.totalGB,
                        snapshot.memory.availablePercent,
                        snapshot.memory.pressureLevel.label,
                        snapshot.memory.wiredGB,
                        snapshot.memory.compressedGB,
                        snapshot.memory.cachedFilesGB
                    )
                )
                MetricCardView(
                    title: "Swap",
                    value: String(format: "%.1f GB", snapshot.swap.usedGB),
                    status: snapshot.swap.status,
                    explanation: "Disk-backed memory in use. Should stay near zero."
                )
                MetricCardView(
                    title: "CPU",
                    value: String(format: "%.0f%%", snapshot.cpu.usedPercent),
                    status: snapshot.cpu.status,
                    explanation: perCoreExplanation
                )
                MetricCardView(
                    title: "Load Average",
                    value: String(format: "%.2f", snapshot.loadAverage.oneMinute),
                    status: snapshot.loadAverage.status,
                    explanation: String(
                        format: "1m/5m/15m: %.2f, %.2f, %.2f — normalized against %d cores",
                        snapshot.loadAverage.oneMinute,
                        snapshot.loadAverage.fiveMinute,
                        snapshot.loadAverage.fifteenMinute,
                        max(snapshot.perCoreCPU.coreLoads.count, 1)
                    )
                )
                MetricCardView(
                    title: "Thermal",
                    value: "\(snapshot.thermal.speedLimit)% speed",
                    status: snapshot.thermal.status,
                    explanation: "CPU speed limit — below 100% means throttling."
                )
                if let busy = snapshot.gpu.busyPercent {
                    MetricCardView(
                        title: "GPU",
                        value: String(format: "%.0f%% busy", busy),
                        status: snapshot.gpu.status,
                        explanation: "GPU active residency during inference."
                    )
                } else {
                    MetricCardView(
                        title: "GPU",
                        value: snapshot.ollama.isRunning ? "Unavailable" : "Idle",
                        status: .green,
                        explanation: snapshot.ollama.isRunning
                            ? "GPU sampling needs passwordless sudo — see README."
                            : "Only sampled while Ollama is running."
                    )
                }
                MetricCardView(
                    title: "Battery",
                    value: "\(Int(snapshot.batteryHealth.maxCapacityPercent))% capacity",
                    status: snapshot.batteryHealth.status,
                    explanation: "\(snapshot.batteryHealth.cycleCount) charge cycles · \(snapshot.battery.onACPower ? "on AC power" : "on battery")"
                )
                MetricCardView(
                    title: "Storage",
                    value: String(format: "%.0f GB free", snapshot.storage.freeGB),
                    status: snapshot.storage.status,
                    explanation: String(format: "of %.0f GB total on the boot volume.", snapshot.storage.totalGB)
                )
                MetricCardView(
                    title: "Uptime",
                    value: DashboardView.uptimeString(since: snapshot.uptime.bootDate),
                    status: .green,
                    explanation: "Since last boot."
                )
            }
        }
    }

    /// Per-core breakdown folded into the CPU card's caption rather than a
    /// separate card — see PerCoreCPUCollector's doc comment for why cores
    /// are numbered, not labeled P/E.
    private var perCoreExplanation: String {
        let cores = snapshot.perCoreCPU.coreLoads
        guard !cores.isEmpty else { return "Aggregate CPU usage across all cores." }
        let breakdown = cores.enumerated()
            .map { i, load in "C\(i) \(Int(load))%" }
            .joined(separator: " · ")
        return "Aggregate across \(cores.count) cores. \(breakdown)"
    }

    // MARK: - Graphs

    private var graphs: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("History")
                .font(.headline)
            LazyVGrid(columns: columns, spacing: 12) {
                MetricGraphView(title: "Memory Available %", buffer: viewModel.history.memory, unit: "% available", color: .blue, yDomain: 0...100)
                MetricGraphView(title: "Swap (GB)", buffer: viewModel.history.swap, unit: "GB", color: .purple)
                MetricGraphView(title: "CPU %", buffer: viewModel.history.cpu, unit: "% used", color: .orange, yDomain: 0...100)
                MetricGraphView(title: "Load Average (1m)", buffer: viewModel.history.loadAverage, unit: "load", color: .mint)
                MetricGraphView(title: "Thermal Speed Limit %", buffer: viewModel.history.thermal, unit: "% speed", color: .red, yDomain: 0...100)
                if !viewModel.history.gpu.isEmpty {
                    MetricGraphView(title: "GPU Busy %", buffer: viewModel.history.gpu, unit: "% busy", color: .green, yDomain: 0...100)
                }
            }
        }
    }

    // MARK: - Ollama / inference

    private var ollamaSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Ollama Status")
                .font(.headline)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Circle()
                        .fill(snapshot.ollama.isRunning ? Color.green : Color.secondary)
                        .frame(width: 8, height: 8)
                    Text(snapshot.ollama.isRunning ? "Running" : "Idle")
                        .font(.subheadline.weight(.medium))
                }
                if snapshot.ollama.isRunning {
                    Text("Loaded model\(snapshot.ollama.loadedModels.count == 1 ? "" : "s"): \(snapshot.ollama.loadedModels.joined(separator: ", "))")
                        .font(.callout)
                    Text(snapshot.ollama.sizeUnknown
                        ? "Model memory usage: unknown (couldn't read Ollama's size column)"
                        : String(format: "Model memory usage: %.1f GB", snapshot.ollama.modelMemoryGB))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    // Tokens/sec needs Ollama's per-request streaming stats,
                    // which this app doesn't intercept (it only polls `ollama
                    // ps`, it doesn't sit in the inference request path) — so
                    // this is honestly labeled unavailable rather than faked.
                    Text("Tokens/sec: not available (would require hooking Ollama's request stream)")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                } else {
                    Text("No model currently loaded.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    // MARK: - Self monitoring

    private var selfMonitorSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("AI Monitor (Self)")
                .font(.headline)
            HStack(spacing: 16) {
                statLine("CPU", String(format: "%.1f%%", snapshot.selfMonitor.cpuPercent))
                statLine("RAM", String(format: "%.0f MB", snapshot.selfMonitor.memoryMB))
                statLine("Collectors this tick", "\(snapshot.selfMonitor.activeCollectors)")
                statLine("Tick time", String(format: "%.1f ms", snapshot.selfMonitor.lastTickDurationMs))
                Spacer()
                StatusPill(status: snapshot.selfMonitor.status)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func statLine(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.subheadline.weight(.semibold))
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private static func uptimeString(since bootDate: Date) -> String {
        let seconds = Int(Date().timeIntervalSince(bootDate))
        let days = seconds / 86400
        let hours = (seconds % 86400) / 3600
        let minutes = (seconds % 3600) / 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(minutes)m" }
        return "\(minutes)m"
    }
}
