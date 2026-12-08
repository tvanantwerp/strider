import Foundation

/// Decides when the app should stay connected to the heart rate strap.
///
/// The strap is only wanted while a walk is in progress and the treadmill is connected,
/// because heart rate and cadence only count toward a walk alongside treadmill readings.
///
/// It is also let go once the strap has said for 30 seconds that it isn't touching skin,
/// since the owner has most likely taken it off. It is wanted again when the belt next starts
/// moving after a stop, or a new walk begins, in case the owner put it back on.
public struct StrapConnectionRule: Sendable {
    /// How long the strap may report no skin contact before it is let go.
    public static let contactLossLimit: TimeInterval = 30

    /// When the strap started reporting no skin contact, or nil while it has contact or doesn't say.
    private var contactLostSince: Date?
    /// True once the strap has gone without skin contact for `contactLossLimit`.
    private var isTakenOff = false

    public init() {}

    /// Whether the app should be connected to the strap right now.
    public func wantsStrap(walkIsActive: Bool, treadmillIsConnected: Bool) -> Bool {
        walkIsActive && treadmillIsConnected && !isTakenOff
    }

    /// Records the strap's report of whether it is touching skin.
    public mutating func sensorContact(_ isTouching: Bool, at now: Date) {
        if isTouching {
            contactLostSince = nil
        } else {
            if contactLostSince == nil { contactLostSince = now }
            tick(now: now)
        }
    }

    /// Stops counting toward the limit, since a disconnected strap reports nothing.
    public mutating func strapDisconnected() {
        contactLostSince = nil
    }

    /// Marks the strap as taken off once it has gone without skin contact for `contactLossLimit`.
    public mutating func tick(now: Date) {
        guard let since = contactLostSince, now.timeIntervalSince(since) >= Self.contactLossLimit else { return }
        isTakenOff = true
        contactLostSince = nil
    }

    /// The belt started moving after a stop, or a walk began, so the owner may be wearing the strap again.
    public mutating func beltStartedMoving() {
        isTakenOff = false
        contactLostSince = nil
    }
}
