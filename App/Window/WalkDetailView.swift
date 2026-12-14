import SwiftUI
import TreadmillCore

/// Everything about one saved walk: distance with Copy, the step counts it has, heart rate, calories,
/// average speed, and a chart of speed and heart rate.
struct WalkDetailView: View {
    let walk: Walk
    let units: UnitSystem
    let zones: HeartRateZones

    private let calendar = Calendar.current

    var body: some View {
        let row = walk.row
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(WalkFormat.walkStart(row.startedAt, now: .now, calendar: calendar))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.secondary)
                        if row.isInProgress {
                            InProgressBadge()
                        }
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(units.formatDistance(meters: row.distanceMeters))
                            .font(.system(size: 34, weight: .semibold))
                            .tracking(-0.5)
                            .monospacedDigit()
                        Text(units.distanceLabel)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        CopyButton(text: WalkFormat.copyText(distanceMeters: row.distanceMeters, units: units))
                    }
                }
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                    GridRow {
                        StatCell("Time", WalkFormat.duration(seconds: row.movingSeconds))
                        StatCell("Average speed", WalkFormat.averageSpeed(
                            distanceMeters: row.distanceMeters, movingSeconds: row.movingSeconds, units: units))
                        StatCell("Calories", "\(row.kilocalories) kcal")
                    }
                    if let shown = row.steps.shown {
                        GridRow {
                            StatCell(name: "Steps") {
                                HStack(spacing: 4) {
                                    Text(WalkFormat.steps(shown))
                                    if row.steps.showsWarning {
                                        Text("⚠︎")
                                            .foregroundStyle(.orange)
                                            .help("The strap and the treadmill counted steps more than 10% apart, so this is the treadmill's count.")
                                    }
                                }
                            }
                            if let treadmill = row.steps.treadmill {
                                StatCell("Treadmill steps", WalkFormat.steps(treadmill))
                            }
                            if let strap = row.steps.strap {
                                StatCell("Strap steps", WalkFormat.steps(strap))
                            }
                        }
                    }
                    GridRow {
                        StatCell(name: "Average heart rate") { HeartRateText(bpm: row.averageHeartRate) }
                        StatCell(name: "Max heart rate") { HeartRateText(bpm: row.maxHeartRate) }
                        Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    }
                }
                Divider()
                WalkChart(points: WalkChartPoint.points(from: walk.samples.map(\.sample), units: units), units: units, zones: zones)
            }
            .padding(20)
        }
        .navigationTitle("\(units.formatDistance(meters: row.distanceMeters)) \(units.distanceLabel) walk")
    }
}
