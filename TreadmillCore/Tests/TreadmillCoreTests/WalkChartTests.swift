import Foundation
import Testing
@testable import TreadmillCore

private let t0 = Date(timeIntervalSince1970: 1_000_000)

private func samples(_ count: Int) -> [WalkSample] {
    (0..<count).map { i in
        WalkSample(at: t0 + Double(i), speedHundredthsKmh: 400, distanceMeters: i, treadmillSteps: i,
                   heartRate: i.isMultiple(of: 2) ? 100 : nil, cadence: nil)
    }
}

@Test func chartPointsConvertSpeedToTheChosenUnits() {
    let points = WalkChartPoint.points(from: samples(2), units: .imperial)
    #expect(points.count == 2)
    #expect(points[0].at == t0)
    #expect(abs(points[0].speed - 2.485) < 0.001)
    #expect(points[0].heartRate == 100)
    #expect(points[1].heartRate == nil)
    #expect(WalkChartPoint.points(from: samples(1), units: .metric)[0].speed == 4.0)
}

@Test func chartPointsThinLongWalksButKeepTheEnds() {
    let points = WalkChartPoint.points(from: samples(7200), units: .metric, maxPoints: 600)
    #expect(points.count <= 600)
    #expect(points.count > 500)
    #expect(points.first?.at == t0)
    #expect(points.last?.at == t0 + 7199)
}

@Test func chartPointsKeepShortWalksWhole() {
    #expect(WalkChartPoint.points(from: samples(120), units: .metric, maxPoints: 600).count == 120)
    #expect(WalkChartPoint.points(from: [], units: .metric).isEmpty)
}
