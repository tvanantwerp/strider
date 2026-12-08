import Charts
import SwiftUI
import TreadmillCore

/// A walk's speed (blue) and heart rate (pink) over time, as two charts sharing the time axis.
///
/// They're drawn apart because the two numbers live on very different scales (about 2.5 mph against about 100 bpm).
/// Faint stripes behind the heart rate show which of the five heart-rate zones each reading falls in.
struct WalkChart: View {
    let points: [WalkChartPoint]
    let units: UnitSystem
    let zones: HeartRateZones

    @Environment(\.colorScheme) private var colorScheme
    /// How wide the heart rate chart's axis numbers are, so the zone key can end where the plot area ends.
    @State private var yAxisWidth: CGFloat = 0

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

                HStack {
                    legend("Heart rate (bpm)", color: .pink)
                    Spacer()
                    if !heartRatePoints.isEmpty {
                        zoneKey
                            .padding(.trailing, yAxisWidth)
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 4)
                if heartRatePoints.isEmpty {
                    Text("No heart rate from the strap.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 60)
                } else {
                    let range = HeartRateZones.chartRange(for: heartRatePoints.map(\.bpm)) ?? 60...180
                    Chart {
                        ForEach(zones.bands(in: range), id: \.zone) { band in
                            RectangleMark(
                                xStart: .value("Time", timeDomain.lowerBound), xEnd: .value("Time", timeDomain.upperBound),
                                yStart: .value("Heart rate", band.lower), yEnd: .value("Heart rate", band.upper)
                            )
                            .foregroundStyle(zoneShade(band.zone))
                        }
                        ForEach(heartRatePoints, id: \.at) { point in
                            LineMark(x: .value("Time", point.at), y: .value("Heart rate", Double(point.bpm)))
                                .foregroundStyle(.pink)
                        }
                    }
                    .chartXScale(domain: timeDomain)
                    .chartYScale(domain: range)
                    .chartYAxis { fixedWidthYAxis }
                    .chartOverlay { proxy in
                        GeometryReader { geometry in
                            let width = proxy.plotFrame.map { geometry.size.width - geometry[$0].maxX } ?? 0
                            Color.clear.onChange(of: width, initial: true) { yAxisWidth = width }
                        }
                    }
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

    /// Zone colours from easy to hard: grey, blue, green, orange, red.
    private static let zoneColors: [Color] = [.gray, .blue, .green, .orange, .red]

    /// A zone's stripe colour: faint enough to sit behind the line. Dark mode needs a little more to show at all.
    private func zoneShade(_ zone: Int) -> Color {
        Self.zoneColors[zone - 1].opacity(colorScheme == .dark ? 0.16 : 0.10)
    }

    /// Small numbered swatches saying which stripe colour is which zone.
    private var zoneKey: some View {
        HStack(spacing: 6) {
            Text("Zones")
            ForEach(1...5, id: \.self) { zone in
                Text("\(zone)")
                    .frame(width: 16, height: 14)
                    .background(Self.zoneColors[zone - 1].opacity(colorScheme == .dark ? 0.32 : 0.22),
                                in: RoundedRectangle(cornerRadius: 3))
            }
        }
        .font(.system(size: 10.5))
        .foregroundStyle(.secondary)
        .help("Heart rate zones 1 to 5, from your age, max or resting heart rate in Settings.")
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
