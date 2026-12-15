import Foundation
import TreadmillCore

/// Something that happened on the treadmill or strap connection.
enum LinkEvent: Equatable, Sendable {
    /// The treadmill connected and its readings are switched on. Until then it counts as disconnected.
    case treadmillConnected
    case treadmillDisconnected
    case strapConnected
    case strapDisconnected
    /// A Treadmill Data packet: the belt's current speed and the session counters.
    case reading(TreadmillReading)
    /// The speed the belt is heading for, in 0.01 km/h, announced as soon as it is set.
    case targetSpeed(Int)
    /// The treadmill said it was stopped by the user, or reset. Never sent for a pause.
    case treadmillStopped
    /// The treadmill said its safety key stopped the belt.
    case treadmillStoppedBySafetyKey
    /// The treadmill said it was paused, from the Mac or its own panel.
    case treadmillPaused
    /// The treadmill said the belt started, from the Mac or its own panel.
    case treadmillStarted
    /// A heart rate from the strap. Not sent while the strap says it isn't touching skin.
    case heartRate(Int)
    /// Whether the strap is touching skin. Only sent by straps that report it.
    case sensorContact(Bool)
    /// Strap cadence for one foot, in steps per minute.
    case cadence(Int)
    /// A device that just connected told us its name. Sent only when it has one.
    case deviceNamed(DeviceKind, id: UUID, name: String)
    /// Whether Bluetooth can be used. Sent every time the Mac's Bluetooth state changes.
    case bluetooth(BluetoothAvailability)
    /// A nearby device of `kind` was seen while finding. `rssi` is its signal strength.
    /// Sent again and again while finding, so the signal keeps updating.
    case deviceSeen(DeviceKind, id: UUID, name: String?, rssi: Int)
}

extension LinkEvent {
    /// The event for a Machine Status message, or nil for one the app doesn't use.
    init?(_ status: MachineStatus) {
        switch status {
        case .targetSpeedChanged(let speed): self = .targetSpeed(speed)
        case .stoppedByUser, .reset: self = .treadmillStopped
        case .stoppedBySafetyKey: self = .treadmillStoppedBySafetyKey
        case .pausedByUser: self = .treadmillPaused
        case .started: self = .treadmillStarted
        case .other: return nil
        }
    }
}

/// Whether this Mac's Bluetooth can be used right now.
enum BluetoothAvailability: Equatable, Sendable {
    /// The Mac hasn't said yet, or Bluetooth is resetting.
    case starting
    /// Bluetooth is on and Strider may use it.
    case on
    /// Bluetooth is switched off.
    case off
    /// The owner hasn't allowed Strider to use Bluetooth.
    case notAllowed
    /// This Mac can't do Bluetooth Low Energy.
    case unsupported
}

/// Why a command to the treadmill didn't go through.
enum LinkError: Error, Equatable {
    /// The treadmill isn't connected, or the connection dropped while waiting for its answer.
    case notConnected
    /// The treadmill didn't answer within 3 seconds.
    case timeout
    /// The treadmill answered with something other than success.
    case rejected(ControlResult)
    /// A speed outside 1.0–12.0 km/h, or not a whole 0.1 km/h. Nothing was sent.
    case invalidSpeed
}

extension ControlCommand {
    /// Throws `.invalidSpeed` if this is a speed the treadmill must never be sent.
    ///
    /// Every link calls this before acting on a command, because the bytes sent keep only the
    /// low 16 bits of a speed, so a bad number would turn into a different, real speed.
    func checkSpeed() throws(LinkError) {
        if case .setSpeed(let hundredthsKmh) = self, !SpeedRange.mc11.accepts(hundredthsKmh) {
            throw .invalidSpeed
        }
    }
}

/// A connection to the treadmill and strap: the real Bluetooth one, a simulated one, or a fake in tests.
///
/// The link connects only to the devices it was told to use. Finding nearby devices never connects to any of them.
/// The treadmill connection is kept up all the time. The strap is connected only while it is wanted.
///
/// Commands only go out through `send(_:)`, and only the owner's button presses and shortcuts call it.
@MainActor protocol DeviceLink: AnyObject {
    /// Called on the main actor for every event.
    var onEvent: ((LinkEvent) -> Void)? { get set }
    /// Starts connecting to the chosen treadmill, and to the chosen strap if it is wanted. Never sends a command.
    func start()
    /// Connects to the chosen strap when true. When false, disconnects from it and stops reconnecting.
    ///
    /// The strap starts unwanted, so the link connects to it only once this is called with true.
    func setStrapWanted(_ wanted: Bool)
    /// Sends one owner-requested command and waits for the treadmill to accept it.
    func send(_ command: ControlCommand) async throws(LinkError)
    /// Reports every nearby device of `kind` as `.deviceSeen`, again and again, until `stopFinding()`.
    /// A second call switches to the new kind. Never connects to anything and never sends a command.
    func startFinding(_ kind: DeviceKind)
    /// Stops reporting nearby devices. Never sends a command.
    func stopFinding()
    /// Drops any current device of `kind` and makes `id` the one to connect to. Never sends a command.
    ///
    /// The treadmill connects straight away. The heart rate monitor connects only while it is wanted.
    func useDevice(_ kind: DeviceKind, id: UUID)
    /// Drops the device of `kind` and stops reconnecting to it. Never sends a command.
    func forgetDevice(_ kind: DeviceKind)
    /// What the link has learned about the chosen device of `kind` since the app opened, for Copy Device Info.
    /// Nil until it first connects. Kept after it disconnects, and cleared when another device is chosen or it is forgotten.
    func details(of kind: DeviceKind) -> DeviceDetails?
}
