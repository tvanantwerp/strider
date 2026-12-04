/// Remembers whether we have already asked the treadmill for control on this connection.
public struct ControlSession: Sendable {
    private var hasControl = false

    public init() {}

    /// The commands to send for `command`: ask for control first if we haven't yet.
    public mutating func commands(for command: ControlCommand) -> [ControlCommand] {
        if command == .requestControl {
            hasControl = true
            return [.requestControl]
        }
        if hasControl { return [command] }
        hasControl = true
        return [.requestControl, command]
    }

    /// Call when the Bluetooth connection drops, so control is asked for again next time.
    public mutating func connectionLost() {
        hasControl = false
    }
}
