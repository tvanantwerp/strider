import Foundation

/// Builds the CSV text for the walks and samples files. No field can contain a comma, so nothing is quoted.
public enum CSVExporter {
    /// One line per walk, preceded by a header. Distance uses the chosen unit.
    public static func walks(_ rows: [WalkRow], units: UnitSystem) -> String {
        var out = "start,moving_time_s,distance_\(units.distanceLabel),steps,treadmill_steps,strap_steps,avg_hr,max_hr,kcal\n"
        for r in rows {
            let fields = [
                iso(r.startedAt), String(r.movingSeconds), units.formatDistance(meters: r.distanceMeters),
                String(r.shownSteps), String(r.treadmillSteps), opt(r.strapSteps),
                opt(r.averageHeartRate), opt(r.maxHeartRate), String(r.kilocalories),
            ]
            out += fields.joined(separator: ",") + "\n"
        }
        return out
    }

    /// One line per sample, preceded by a header. Speed is in km/h with two decimals.
    public static func samples(_ samples: [(walkStart: Date, sample: WalkSample)]) -> String {
        var out = "walk_start,time,speed_kmh,distance_m,treadmill_steps,heart_rate,cadence\n"
        for (walkStart, s) in samples {
            let speed = "\(s.speedHundredthsKmh / 100).\(String(format: "%02d", s.speedHundredthsKmh % 100))"
            let fields = [
                iso(walkStart), iso(s.at), speed, String(s.distanceMeters),
                String(s.treadmillSteps), opt(s.heartRate), opt(s.cadence),
            ]
            out += fields.joined(separator: ",") + "\n"
        }
        return out
    }

    private static func iso(_ date: Date) -> String {
        date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeZone(separator: .omitted))
    }

    private static func opt(_ value: Int?) -> String {
        value.map(String.init) ?? ""
    }
}
