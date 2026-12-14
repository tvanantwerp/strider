import SwiftUI
import TreadmillCore

/// The Now tab: the live speed and numbers, and a chart of the walk in progress.
struct NowView: View {
    let state: AppState
    let units: UnitSystem
    let zones: HeartRateZones

    var body: some View {
        let totals = state.totals
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(units.formatSpeed(hundredthsKmh: state.latest?.speedHundredthsKmh ?? 0))
                        .font(.system(size: 34, weight: .semibold))
                        .tracking(-0.5)
                        .monospacedDigit()
                    Text(units.speedLabel)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                Grid(alignment: .leading, horizontalSpacing: 14) {
                    GridRow {
                        StatCell("Time", WalkFormat.clock(seconds: totals?.movingSeconds ?? 0))
                        StatCell("Distance", "\(units.formatDistance(meters: totals?.distanceMeters ?? 0)) \(units.distanceLabel)")
                        if let steps = state.liveSteps {
                            StatCell(name: "Steps") {
                                HStack(spacing: 4) {
                                    Text(WalkFormat.steps(steps))
                                    if totals?.steps.showsWarning == true {
                                        Text("⚠︎").foregroundStyle(.orange)
                                    }
                                }
                            }
                        }
                        StatCell(name: "Heart rate") { HeartRateText(bpm: state.heartRate) }
                    }
                }
                Divider()
                if state.beltState == .idle {
                    Text("No walk in progress. The chart starts when the belt does.")
                        .foregroundStyle(.secondary)
                } else {
                    WalkChart(points: WalkChartPoint.points(from: state.liveSamples, units: units), units: units, zones: zones)
                }
            }
            .padding(20)
        }
        .navigationTitle("Now")
    }
}
