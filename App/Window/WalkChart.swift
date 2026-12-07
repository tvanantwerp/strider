import Charts
import SwiftUI
import TreadmillCore

/// A walk's speed (blue) and heart rate (pink) over time, as two charts sharing the time axis.
///
/// They're drawn apart because the two numbers live on very different scales (about 2.5 mph against about 100 bpm).
struct WalkChart: View {
    let points: [WalkChartPoint]
    let units: UnitSystem

    private var heartRatePoints: [(at: Date, bpm: Int)] {
        points.compactMap { point in point.heartRate.map { (point.at, $0) } }
    }

    private var timeDomain: ClosedRange<Date> {
        guard let first = points.first?.at, let last = points.last?.at, first < last else {
            let now = points.first?.at ?? .now
            return now...now.addingTimeInterval(60)
        }
        return first...last
    }

    var body: some View {
        if points.isEmpty {
            Text("No readings yet.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 120)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                legend("Speed (\(units.speedLabel))", color: .blue)
                Chart(points, id: \.at) { point in
                    LineMark(x: .value("Time", point.at), y: .value("Speed", point.speed))
                        .foregroundStyle(.blue)
                }
                .chartXScale(domain: timeDomain)
                .chartYAxis { fixedWidthYAxis }
                .frame(minHeight: 110)

                legend("Heart rate (bpm)", color: .pink)
                    .padding(.top, 8)
                if heartRatePoints.isEmpty {
                    Text("No heart rate from the strap.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 60)
                } else {
                    Chart(heartRatePoints, id: \.at) { point in
                        LineMark(x: .value("Time", point.at), y: .value("Heart rate", point.bpm))
                            .foregroundStyle(.pink)
                    }
                    .chartXScale(domain: timeDomain)
                    .chartYScale(domain: .automatic(includesZero: false))
                    .chartYAxis { fixedWidthYAxis }
                    .frame(minHeight: 110)
                }
            }
        }
    }

    /// Y-axis labels of one fixed width, so both charts' plot areas, and so their time axes, line up.
    private var fixedWidthYAxis: some AxisContent {
        AxisMarks { value in
            AxisGridLine()
            AxisValueLabel {
                if let number = value.as(Double.self) {
                    Text(number, format: .number.precision(.fractionLength(0...1)))
                        .frame(width: 28, alignment: .leading)
                }
            }
        }
    }

    private func legend(_ title: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title)
        }
        .font(.system(size: 11.5))
        .foregroundStyle(.secondary)
    }
}
