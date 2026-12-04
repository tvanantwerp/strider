import Foundation

/// Turns the strap's cadence readings into a running step count.
///
/// The strap reports only cadence for one foot, so each reading counts double.
/// Codable so a walk tracker can save it and restore it after a relaunch.
public struct StrapStepAccumulator: Codable, Equatable, Sendable {
    /// Steps counted so far, as a fraction until rounded for display.
    public private(set) var steps: Double
    private var lastReading: Date?

    /// Longest stretch, in seconds, that one reading may cover.
    private static let maxGap: TimeInterval = 5

    public init() {
        steps = 0
        lastReading = nil
    }

    /// Adds a cadence reading. The first reading after creation or a
    /// disconnect only records its time. Nothing is added while the belt is
    /// stopped or when the clock went backwards.
    public mutating func add(cadencePerMinute: Int, at time: Date, beltMoving: Bool) {
        defer { lastReading = time }
        guard beltMoving, let last = lastReading else { return }
        let gap = time.timeIntervalSince(last)
        guard gap > 0 else { return }
        steps += Double(cadencePerMinute) * 2 * min(gap, Self.maxGap) / 60
    }

    /// Forgets the previous reading so the time while disconnected is not counted.
    public mutating func strapDisconnected() {
        lastReading = nil
    }
}
