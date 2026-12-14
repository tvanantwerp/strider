import Foundation

/// Text for the History list and the walk details. Like the live numbers, it looks the same
/// whatever the Mac's language settings.
extension WalkFormat {
    /// How long a walk lasted, to the minute, such as `1 h 58 min`, `45 min` or `2 h`.
    public static func duration(seconds: Int) -> String {
        let minutes = max(seconds, 0) / 60
        let hours = minutes / 60
        switch (hours, minutes % 60) {
        case (0, let minutes): return "\(minutes) min"
        case (let hours, 0): return "\(hours) h"
        case (let hours, let minutes): return "\(hours) h \(minutes) min"
        }
    }

    /// The time on a 12-hour clock, such as `1:14 PM`.
    public static func timeOfDay(_ date: Date, timeZone: TimeZone) -> String {
        let style = Date.VerbatimFormatStyle(
            format: "\(hour: .defaultDigits(clock: .twelveHour, hourCycle: .oneBased)):\(minute: .twoDigits) \(dayPeriod: .standard(.abbreviated))",
            locale: locale, timeZone: timeZone, calendar: Calendar(identifier: .gregorian)
        )
        return date.formatted(style)
    }

    /// "Today", "Yesterday", or a date such as `Dec 1, 2026`.
    ///
    /// - Parameters:
    ///   - day: Any moment on the day to name.
    ///   - now: The current moment, which decides what counts as today.
    public static func dayName(_ day: Date, now: Date, calendar: Calendar) -> String {
        let today = calendar.startOfDay(for: now)
        let start = calendar.startOfDay(for: day)
        if start == today { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: today), start == yesterday { return "Yesterday" }
        let style = Date.VerbatimFormatStyle(
            format: "\(month: .abbreviated) \(day: .defaultDigits), \(year: .defaultDigits)",
            locale: locale, timeZone: calendar.timeZone, calendar: calendar
        )
        return day.formatted(style)
    }

    /// A History day heading with that day's total, such as `Yesterday · 4.77 mi total`.
    public static func dayHeading(_ section: DaySection, now: Date, calendar: Calendar, units: UnitSystem) -> String {
        let total = units.formatDistance(meters: section.totalDistanceMeters)
        return "\(dayName(section.day, now: now, calendar: calendar)) · \(total) \(units.distanceLabel) total"
    }

    /// When a walk started, for the top of its details, such as `Today · 1:14 PM`.
    public static func walkStart(_ date: Date, now: Date, calendar: Calendar) -> String {
        "\(dayName(date, now: now, calendar: calendar)) · \(timeOfDay(date, timeZone: calendar.timeZone))"
    }

    /// The small line on a History card, such as `1:14 PM · 1 h 58 min · 11,760 steps · ♥ 96`.
    ///
    /// The steps get a ⚠︎ when the strap and treadmill disagreed. Steps are left out when nothing counted
    /// them, and the heart rate is left out when there is none.
    public static func walkSummary(_ walk: WalkRow, timeZone: TimeZone) -> String {
        var parts = [
            timeOfDay(walk.startedAt, timeZone: timeZone),
            duration(seconds: walk.movingSeconds),
        ]
        if let shown = walk.steps.shown {
            parts.append("\(steps(shown)) steps" + (walk.steps.showsWarning ? " ⚠︎" : ""))
        }
        if let heartRate = walk.averageHeartRate {
            parts.append("♥ \(heartRate)")
        }
        return parts.joined(separator: " · ")
    }

    /// The walk's distance divided by the time the belt was moving, such as `2.5 mph`, or `—` with no moving time.
    public static func averageSpeed(distanceMeters: Int, movingSeconds: Int, units: UnitSystem) -> String {
        guard movingSeconds > 0 else { return "—" }
        let hundredthsKmh = Double(distanceMeters) / Double(movingSeconds) * 360
        let value = units.speedValue(hundredthsKmh: hundredthsKmh)
        return String(format: "%.1f", value) + " \(units.speedLabel)"
    }

    /// What Copy puts on the clipboard: just the distance number in the current units, such as `4.89`.
    public static func copyText(distanceMeters: Int, units: UnitSystem) -> String {
        units.formatDistance(meters: distanceMeters)
    }
}
