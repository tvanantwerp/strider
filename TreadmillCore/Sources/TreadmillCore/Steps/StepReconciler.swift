import Foundation

/// The step count to show, plus what each source said.
///
/// Many treadmills and straps don't count steps, so any of the counts can be missing.
/// Screens and exports leave steps out wherever a count is nil, rather than showing `0`.
public struct StepSummary: Equatable, Sendable {
    /// The number the app displays, or nil when neither the treadmill nor the strap counted steps.
    public var shown: Int?
    /// The treadmill's own total, or nil when the treadmill doesn't send a step count.
    public var treadmill: Int?
    /// The strap's count, or nil if the strap has no steps to give.
    ///
    /// When the treadmill counts steps too, this covers only the stretch both were counting.
    public var strap: Int?
    /// True when the strap and treadmill differ by more than the allowed tolerance.
    public var disagreed: Bool

    public init(shown: Int?, treadmill: Int?, strap: Int?, disagreed: Bool) {
        self.shown = shown
        self.treadmill = treadmill
        self.strap = strap
        self.disagreed = disagreed
    }

    /// Rebuilds the step summary of a saved walk.
    ///
    /// Saved walks keep `0` where a count is missing, plus whether the treadmill counted steps.
    /// Walks saved before that was noted have nil for `treadmillCounted`. Those count as
    /// having treadmill steps when the treadmill's count is above zero.
    public init(savedShown: Int, treadmill: Int, treadmillCounted: Bool?, strap: Int?, disagreed: Bool) {
        let treadmillCount = (treadmillCounted ?? (treadmill > 0)) ? treadmill : nil
        self.init(
            shown: treadmillCount == nil && strap == nil ? nil : savedShown,
            treadmill: treadmillCount,
            strap: strap,
            disagreed: disagreed
        )
    }

    /// Whether to show the ⚠︎ mark next to the steps.
    ///
    /// Only when both the treadmill and the strap have a count and the two disagreed.
    /// With one count or none there's nothing to compare.
    public var showsWarning: Bool {
        disagreed && treadmill != nil && strap != nil
    }

    /// The step count for the live screens (the menu bar panel and the Now tab), or nil to leave steps out.
    ///
    /// During a walk, it's the walk's own count. With no walk in progress it's `0`, unless the
    /// latest treadmill reading came without a step count, which means this treadmill doesn't count steps.
    public static func liveShown(walk: StepSummary?, latestReading: TreadmillReading?) -> Int? {
        if let walk { return walk.shown }
        if let latestReading, latestReading.steps == nil { return nil }
        return 0
    }
}

/// Chooses between the strap's step count and the treadmill's.
public enum StepReconciler {
    /// How far apart the two counts may be (as a fraction) before they disagree.
    public static let defaultTolerance = 0.10

    /// Works out the steps to show from whichever sources counted them.
    ///
    /// With only one source, its count is shown. With both, they are compared over the stretch
    /// where both were counting. If they agree, the strap's count is used for that stretch and the
    /// treadmill's for the rest. If not, the treadmill's total is shown and flagged.
    ///
    /// - Parameters:
    ///   - treadmillTotal: The treadmill's step total, or nil when it doesn't send a step count.
    ///   - overlapTreadmill: Treadmill steps counted while the strap was also counting.
    ///   - strapSteps: Steps the strap counted while the belt was moving, or nil when the strap never sent a cadence.
    public static func reconcile(
        treadmillTotal: Int?,
        overlapTreadmill: Int,
        strapSteps: Double?,
        tolerance: Double = defaultTolerance
    ) -> StepSummary {
        guard let treadmillTotal else {
            let strap = strapSteps.map { Int($0.rounded()) }
            return StepSummary(shown: strap, treadmill: nil, strap: strap, disagreed: false)
        }
        guard let strapSteps, overlapTreadmill > 0 else {
            return StepSummary(shown: treadmillTotal, treadmill: treadmillTotal, strap: nil, disagreed: false)
        }
        let strap = Int(strapSteps.rounded())
        let disagreed = abs(strapSteps - Double(overlapTreadmill)) / Double(overlapTreadmill) > tolerance
        let shown = disagreed ? treadmillTotal : treadmillTotal - overlapTreadmill + strap
        return StepSummary(shown: shown, treadmill: treadmillTotal, strap: strap, disagreed: disagreed)
    }
}
