import Foundation
import TreadmillCore
@testable import Strider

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

    /// A device passed to `useDevice`.
    struct UsedDevice: Equatable {
        let kind: DeviceKind
        let id: UUID
    }

    /// Every kind passed to `startFinding`, in order.
    private(set) var findingKinds: [DeviceKind] = []
    /// How many times `stopFinding` was called.
    private(set) var stopFindingCount = 0
    /// Every device passed to `useDevice`, in order.
    private(set) var used: [UsedDevice] = []
    /// Every kind passed to `forgetDevice`, in order.
    private(set) var forgotten: [DeviceKind] = []

    func startFinding(_ kind: DeviceKind) {
        findingKinds.append(kind)
    }

    func stopFinding() {
        stopFindingCount += 1
    }

    func useDevice(_ kind: DeviceKind, id: UUID) {
        used.append(UsedDevice(kind: kind, id: id))
    }

    func forgetDevice(_ kind: DeviceKind) {
        forgotten.append(kind)
    }

    /// What `details(of:)` returns for each kind. Tests set it.
    var details: [DeviceKind: DeviceDetails] = [:]

    func details(of kind: DeviceKind) -> DeviceDetails? {
        details[kind]
    }

    /// Delivers `event` as if it came from the devices.
    func emit(_ event: LinkEvent) {
        onEvent?(event)
    }
}
