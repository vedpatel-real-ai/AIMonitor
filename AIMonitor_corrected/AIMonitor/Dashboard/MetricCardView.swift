import SwiftUI

/// One tile in the dashboard grid — the same visual language repeated for
/// every metric (RAM, swap, CPU, thermal, GPU, battery, storage) so the
/// eye learns the pattern once: big number, colored status pill, one line
/// of plain English, an optional action line only when something's wrong.
struct MetricCardView: View {
    let title: String
    let value: String
    let status: HealthStatus
    let explanation: String
    var recommendation: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                StatusPill(status: status)
            }
            Text(value)
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary)
            Text(explanation)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let recommendation {
                Text(recommendation)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(color(for: status))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func color(for status: HealthStatus) -> Color {
        switch status {
        case .green: return .green
        case .yellow: return .orange
        case .red: return .red
        }
    }
}

struct StatusPill: View {
    let status: HealthStatus

    var body: some View {
        Text(status.label)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }

    private var color: Color {
        switch status {
        case .green: return .green
        case .yellow: return .orange
        case .red: return .red
        }
    }
}
