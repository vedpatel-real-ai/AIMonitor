import SwiftUI
import Charts

/// Renders one RingBuffer's contents as a smooth line. Reads `.points`
/// fresh on every SwiftUI re-render rather than caching — cheap, since the
/// buffer is already bounded and this is only rendered while the
/// dashboard window is actually visible (see DashboardWindowController).
struct MetricGraphView: View {
    let title: String
    let buffer: RingBuffer
    let unit: String
    var color: Color = .accentColor
    var yDomain: ClosedRange<Double>? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            let points = buffer.points
            if points.isEmpty {
                Text("Gathering data…")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .frame(height: 90)
            } else {
                Chart(points, id: \.timestamp) { point in
                    LineMark(
                        x: .value("Time", point.timestamp),
                        y: .value(unit, point.value)
                    )
                    .foregroundStyle(color)
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))

                    AreaMark(
                        x: .value("Time", point.timestamp),
                        y: .value(unit, point.value)
                    )
                    .foregroundStyle(color.opacity(0.08))
                    .interpolationMethod(.monotone)
                }
                .frame(height: 90)
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3))
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.hour().minute())
                    }
                }
                .if(yDomain != nil) { view in
                    view.chartYScale(domain: yDomain!)
                }
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private extension View {
    /// Small conditional-modifier helper so optional Y-axis clamping (e.g.
    /// 0-100 for percentage metrics) doesn't need a second view branch.
    @ViewBuilder
    func `if`<Content: View>(_ condition: Bool, transform: (Self) -> Content) -> some View {
        if condition {
            transform(self)
        } else {
            self
        }
    }
}
