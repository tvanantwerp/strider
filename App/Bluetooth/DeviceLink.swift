import TreadmillCore

/// Something that happened on the treadmill or strap connection.
enum LinkEvent: Equatable, Sendable {
    case treadmillConnected
    case treadmillDisconnected
    case strapConnected
    case strapDisconnected
    /// A Treadmill Data packet: the belt's current speed and the session counters.
    case reading(TreadmillReading)
    /// The speed the belt is heading for, in 0.01 km/h, announced as soon as it is set.
    case targetSpeed(Int)
    case heartRate(Int)
    /// Strap cadence for one foot, in steps per minute.
    case cadence(Int)
    /// Bluetooth can't be used. The text explains why, in words for the owner.
    case bluetoothUnavailable(String)
}

/// Why a command to the treadmill didn't go through.
enum LinkError: Error, Equatable {
    /// The treadmill isn't connected, or the connection dropped while waiting for its answer.
    case notConnected
    /// The treadmill didn't answer within 3 seconds.
    case timeout
    /// The treadmill answered with something other than success.
    case rejected(ControlResult)
}

/// A connection to the treadmill and strap: the real Bluetooth one, a simulated one, or a fake in tests.
///
/// Commands only go out through `send(_:)`, and only the owner's button presses and shortcuts call it.
@MainActor protocol DeviceLink: AnyObject {
    /// Called on the main actor for every event.
    var onEvent: ((LinkEvent) -> Void)? { get set }
    /// Starts finding and connecting to the devices. Never sends a command.
    func start()
    /// Sends one owner-requested command and waits for the treadmill to accept it.
    func send(_ command: ControlCommand) async throws(LinkError)
    /// Forgets the remembered devices, disconnects, and looks for them again.
    func forgetDevices()
}
