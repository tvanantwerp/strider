import TreadmillCore
@testable import TreadmillController

/// A link for tests: records every command sent and lets a test push events in.
@MainActor final class FakeLink: DeviceLink {
    var onEvent: ((LinkEvent) -> Void)?
    /// Every command passed to `send`, in order, including ones that were then rejected.
    var sent: [ControlCommand] = []
    /// What the next `send` reports. Anything other than `.success` makes it throw `.rejected`.
    var nextResult: ControlResult = .success
    /// How long each `send` waits before answering, like the real round trip. Nil answers at once.
    var sendDelay: Duration?

    func start() {}

    func send(_ command: ControlCommand) async throws(LinkError) {
        sent.append(command)
        if let sendDelay { try? await Task.sleep(for: sendDelay) }
        if nextResult != .success { throw .rejected(nextResult) }
    }

    /// Every value passed to `setStrapWanted`, in order.
    var strapWantedCalls: [Bool] = []
    /// The last value passed to `setStrapWanted`. The strap starts unwanted.
    var strapWanted: Bool { strapWantedCalls.last ?? false }

    func setStrapWanted(_ wanted: Bool) {
        strapWantedCalls.append(wanted)
    }

    /// How many times `forgetDevices` was called.
    var forgetCount = 0

    func forgetDevices() {
        forgetCount += 1
    }

    /// Delivers `event` as if it came from the devices.
    func emit(_ event: LinkEvent) {
        onEvent?(event)
    }
}
