import Foundation

/// The step count to show, plus what each source said.
public struct StepSummary: Equatable, Sendable {
    /// The number the app displays.
    public var shown: Int
    /// The treadmill's own total.
    public var treadmill: Int
    /// The strap's count over the stretch both were counting, or nil if the strap has no data.
    public var strap: Int?
    /// True when the strap and treadmill differ by more than the allowed tolerance.
    public var disagreed: Bool

    public init(shown: Int, treadmill: Int, strap: Int?, disagreed: Bool) {
        self.shown = shown
        self.treadmill = treadmill
        self.strap = strap
        self.disagreed = disagreed
    }
}

/// Chooses between the strap's step count and the treadmill's.
public enum StepReconciler {
    /// How far apart the two counts may be (as a fraction) before they disagree.
    public static let defaultTolerance = 0.10

    /// Compares both counts over the stretch where both were counting.
    /// If they agree, the strap's count is used for that stretch and the
    /// treadmill's for the rest. If not, the treadmill's total is shown and flagged.
    public static func reconcile(
        treadmillTotal: Int,
        overlapTreadmill: Int,
        overlapStrap: Double,
        tolerance: Double = defaultTolerance
    ) -> StepSummary {
        guard overlapTreadmill > 0 else {
            return StepSummary(shown: treadmillTotal, treadmill: treadmillTotal, strap: nil, disagreed: false)
        }
        let strapSteps = Int(overlapStrap.rounded())
        let disagreed = abs(overlapStrap - Double(overlapTreadmill)) / Double(overlapTreadmill) > tolerance
        let shown = disagreed ? treadmillTotal : treadmillTotal - overlapTreadmill + strapSteps
        return StepSummary(shown: shown, treadmill: treadmillTotal, strap: strapSteps, disagreed: disagreed)
    }
}
