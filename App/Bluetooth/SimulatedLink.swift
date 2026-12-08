import Foundation
import TreadmillCore

/// A pretend treadmill and strap, used when the app is launched with `-simulate YES`.
///
/// It copies how the real WalkingPad MC11 behaves (see docs/hardware-notes.md): the belt changes
/// speed gradually, a pause stops the readings a few seconds after the belt stops, and a resume
/// counts down and restarts at 1.6 km/h with the counters carrying on.
///
/// `-simulateOffAfter <seconds>` also turns the pretend treadmill and strap off that many seconds
/// after launch, so the walk ends 2 minutes later, as when the real treadmill is switched off.
///
/// The pretend strap connects only while the app wants it, and reports skin contact.
/// `-simulateStrapOffAfter <seconds>` makes it report no skin contact from that many seconds
/// after launch, as if the owner took it off.
@MainActor final class SimulatedLink: DeviceLink {
    /// What the pretend belt is doing.
    private enum Phase: Equatable {
        case moving
        case slowingDown
        /// The belt has stopped; readings carry on for this many more seconds.
        case stopped(readingsLeft: Int)
        case paused
        case countingDown(secondsLeft: Int)
    }

    /// How fast the belt changes speed while walking, in 0.01 km/h per second.
    private static let rampPerSecond = 30
    /// How fast the belt slows after a pause. The real belt stops from 4.0 km/h in about 5 seconds.
    private static let pauseRampPerSecond = 80
    private static let resumeSpeed = 160
    private static let readingsAfterStop = 3
    private static let countdownSeconds = 3

    /// True when the app was launched with `-simulate YES`.
    static var isRequested: Bool { UserDefaults.standard.bool(forKey: "simulate") }

    /// The seconds given with `-simulateOffAfter`, or nil when it wasn't given.
    static var requestedOffAfterSeconds: Int? {
        let seconds = UserDefaults.standard.integer(forKey: "simulateOffAfter")
        return seconds > 0 ? seconds : nil
    }

    /// The seconds given with `-simulateStrapOffAfter`, or nil when it wasn't given.
    static var requestedStrapOffAfterSeconds: Int? {
        let seconds = UserDefaults.standard.integer(forKey: "simulateStrapOffAfter")
        return seconds > 0 ? seconds : nil
    }

    var onEvent: ((LinkEvent) -> Void)?

    private let tickInterval: Duration?
    private let commandDelay: Duration
    private let offAfterSeconds: Int?
    private let strapOffAfterSeconds: Int?
    private var isStarted = false
    private var strapIsConnected = false
    /// True once the pretend devices have turned off. Nothing more happens after that.
    private var isOff = false
    private var secondsSinceStart = 0

    private var phase = Phase.moving
    private var speed = 400
    private var targetSpeed = 400
    private var exactMeters = 0.0
    private var exactSteps = 0.0
    private var exactKilocalories = 0.0
    private var elapsedSeconds = 0
    private var heartRate = 100

    /// - Parameters:
    ///   - tickInterval: How often the pretend devices report. Tests pass nil and call `advance()` themselves.
    ///   - commandDelay: How long a command takes to be accepted, like the real round trip.
    ///   - offAfterSeconds: When set, the pretend treadmill and strap disconnect for good after this many seconds.
    ///   - strapOffAfterSeconds: When set, the pretend strap reports no skin contact after this many seconds.
    init(
        tickInterval: Duration? = .seconds(1),
        commandDelay: Duration = .milliseconds(200),
        offAfterSeconds: Int? = nil,
        strapOffAfterSeconds: Int? = nil
    ) {
        self.tickInterval = tickInterval
        self.commandDelay = commandDelay
        self.offAfterSeconds = offAfterSeconds
        self.strapOffAfterSeconds = strapOffAfterSeconds
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        onEvent?(.treadmillConnected)
        guard let tickInterval else { return }
        Task { [weak self] in
            while true {
                try? await Task.sleep(for: tickInterval)
                guard let self else { return }
                self.advance()
            }
        }
    }

    func send(_ command: ControlCommand) async throws(LinkError) {
        try command.checkSpeed()
        guard isStarted, !isOff else { throw .notConnected }
        try? await Task.sleep(for: commandDelay)
        switch command {
        case .requestControl:
            break
        case .setSpeed(let hundredthsKmh):
            guard phase == .moving else { return }
            targetSpeed = hundredthsKmh
            onEvent?(.targetSpeed(hundredthsKmh))
        case .pause:
            guard phase == .moving else { return }
            phase = .slowingDown
        case .startOrResume:
            switch phase {
            case .slowingDown, .stopped, .paused:
                phase = .countingDown(secondsLeft: Self.countdownSeconds)
            case .moving, .countingDown:
                break
            }
        }
    }

    func setStrapWanted(_ wanted: Bool) {
        guard isStarted, !isOff, wanted != strapIsConnected else { return }
        strapIsConnected = wanted
        onEvent?(wanted ? .strapConnected : .strapDisconnected)
    }

    func forgetDevices() {
        guard !isOff else { return }
        onEvent?(.treadmillDisconnected)
        if strapIsConnected { onEvent?(.strapDisconnected) }
        onEvent?(.treadmillConnected)
        if strapIsConnected { onEvent?(.strapConnected) }
    }

    /// Moves the pretend world forward by one second and sends that second's events.
    func advance() {
        guard !isOff else { return }
        secondsSinceStart += 1
        if let offAfterSeconds, secondsSinceStart > offAfterSeconds {
            isOff = true
            onEvent?(.treadmillDisconnected)
            if strapIsConnected {
                strapIsConnected = false
                onEvent?(.strapDisconnected)
            }
            return
        }
        switch phase {
        case .moving:
            speed = Self.step(speed, toward: targetSpeed, by: Self.rampPerSecond)
            elapsedSeconds += 1
            walkOneSecond()
            sendReading()
        case .slowingDown:
            // Elapsed time freezes as soon as a pause is accepted, while the belt is still slowing.
            speed = Self.step(speed, toward: 0, by: Self.pauseRampPerSecond)
            walkOneSecond()
            sendReading()
            if speed == 0 { phase = .stopped(readingsLeft: Self.readingsAfterStop) }
        case .stopped(let readingsLeft):
            sendReading()
            phase = readingsLeft > 1 ? .stopped(readingsLeft: readingsLeft - 1) : .paused
        case .paused:
            break
        case .countingDown(let secondsLeft):
            if secondsLeft > 1 {
                phase = .countingDown(secondsLeft: secondsLeft - 1)
            } else {
                phase = .moving
                speed = Self.resumeSpeed
                targetSpeed = Self.resumeSpeed
                elapsedSeconds += 1
                walkOneSecond()
                sendReading()
            }
        }
        heartRate = min(110, max(90, heartRate + Int.random(in: -2...2)))
        sendStrapValues()
    }

    /// Sends the pretend strap's values for this second, if it is connected.
    private func sendStrapValues() {
        guard strapIsConnected else { return }
        let isWorn = strapOffAfterSeconds.map { secondsSinceStart <= $0 } ?? true
        onEvent?(.sensorContact(isWorn))
        if isWorn { onEvent?(.heartRate(heartRate)) }
        onEvent?(.cadence(isWorn && speed > 0 ? 49 : 0))
    }

    /// Adds one second of walking at the current speed to the counters.
    private func walkOneSecond() {
        let kmh = Double(speed) / 100
        exactMeters += kmh * 1000 / 3600
        // About 100 steps a minute and 0.08 kcal a second at 4.0 km/h, scaled by speed.
        exactSteps += 100.0 / 60.0 * kmh / 4
        exactKilocalories += 0.08 * kmh / 4
    }

    /// Sends the counters the way the treadmill reports them: distance in 10 m jumps.
    private func sendReading() {
        onEvent?(.reading(TreadmillReading(
            speedHundredthsKmh: speed,
            distanceMeters: Int(exactMeters) / 10 * 10,
            kilocalories: Int(exactKilocalories),
            elapsedSeconds: elapsedSeconds,
            steps: Int(exactSteps)
        )))
    }

    private static func step(_ value: Int, toward target: Int, by amount: Int) -> Int {
        value < target ? min(value + amount, target) : max(value - amount, target)
    }
}
