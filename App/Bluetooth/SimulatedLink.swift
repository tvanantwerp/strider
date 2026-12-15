import Foundation
import TreadmillCore

/// A pretend treadmill and strap, used when the app is launched with `-simulate YES`.
///
/// It copies how the real WalkingPad MC11 behaves (see docs/hardware-notes.md): the belt changes
/// speed gradually, a pause stops the readings a few seconds after the belt stops, and a resume
/// counts down and restarts at 1.6 km/h with the counters carrying on. It says when it was paused
/// and when the belt started. Like the MC11, it refuses to start while the belt slows down after
/// a pause, and for 2 seconds after the belt stops.
///
/// `-simulateOffAfter <seconds>` also turns the pretend treadmill and strap off that many seconds
/// after launch, so the walk ends 2 minutes later, as when the real treadmill is switched off.
///
/// `-simulateStopAfter <seconds>` instead makes the pretend treadmill act like one that stays on:
/// that many seconds after launch it says it was stopped by the user, the belt slows to a stop,
/// and it stays connected, sending readings at 0 every second. Starting it again clears its counters.
///
/// The pretend strap connects only while the app wants it, and reports skin contact.
/// `-simulateStrapOffAfter <seconds>` makes it report no skin contact from that many seconds
/// after launch, as if the owner took it off.
///
/// Like the MC11 and the Garmin HRM-Pro+, both pretend devices count steps. Most treadmills and
/// straps don't. `-simulateTreadmillSteps NO` makes the pretend treadmill send no step counts, and
/// `-simulateStrapSteps NO` makes the pretend strap send heart rate only, with no cadence.
///
/// It connects only to the chosen treadmill and heart rate monitor, given when it is made and
/// changed by `useDevice` and `forgetDevice`. With no treadmill chosen, nothing connects, no
/// readings arrive and commands fail. Finding reports a short, fixed list of pretend devices
/// of one kind (see `pretendDevices(_:)`) straight away and then every second, and never
/// connects to any of them.
///
/// For Copy Device Info, the pretend devices list services like the MC11's and the HRM-Pro+'s,
/// and keep their last few messages, built from the pretend readings in the real format.
@MainActor final class SimulatedLink: DeviceLink {
    /// A nearby device the simulated link pretends to see while finding.
    struct PretendDevice: Equatable {
        let id: UUID
        let name: String?
        let rssi: Int
    }

    /// The pretend devices of `kind`, in the order they are reported.
    static func pretendDevices(_ kind: DeviceKind) -> [PretendDevice] {
        switch kind {
        case .treadmill:
            [
                PretendDevice(id: UUID(uuidString: "5CD1D151-08EE-4E17-B5C8-F16B94E5E814")!, name: "KS-AP-MC11", rssi: -55),
                PretendDevice(id: UUID(uuidString: "4BB93413-5642-4E20-9C2B-D0A4906B653B")!, name: "Office Treadmill", rssi: -82),
            ]
        case .heartRateMonitor:
            [
                PretendDevice(id: UUID(uuidString: "52966D57-2570-449C-9944-25364DD2B1FC")!, name: "HRMPro+:123456", rssi: -58),
                PretendDevice(id: UUID(uuidString: "46D2CD2D-CD5C-46D4-9BF7-0031BA8359F0")!, name: "Chest Strap", rssi: -71),
                PretendDevice(id: UUID(uuidString: "273B6093-0D0E-483C-AC2E-CD2D9E77FB07")!, name: nil, rssi: -88),
            ]
        }
    }

    /// What the pretend belt is doing.
    private enum Phase: Equatable {
        case moving
        case slowingDown
        /// The belt has stopped; readings carry on for this many more seconds.
        case stopped(readingsLeft: Int)
        case paused
        case countingDown(secondsLeft: Int)
        /// Stopped by the user, with the belt still slowing down.
        case stopping
        /// Stopped by the user. Readings at 0 carry on every second.
        case stoppedByUser
    }

    /// How fast the belt changes speed while walking, in 0.01 km/h per second.
    private static let rampPerSecond = 30
    /// How fast the belt slows after a pause. The real belt stops from 4.0 km/h in about 5 seconds.
    private static let pauseRampPerSecond = 80
    private static let resumeSpeed = 160
    private static let readingsAfterStop = 3
    /// How long after the belt stops a start is still refused.
    private static let notReadyAfterStopSeconds = 2
    private static let countdownSeconds = 3

    /// True when the app was launched with `-simulate YES`.
    static var isRequested: Bool { UserDefaults.standard.bool(forKey: "simulate") }

    /// The version given with `-simulateUpdate`, like "1.2", or nil when it wasn't given.
    /// A simulated run shows the new-version reminder for it, so its look can be checked without a real update.
    static var requestedUpdateVersion: String? {
        UserDefaults.standard.string(forKey: "simulateUpdate").flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The seconds given with `-simulateOffAfter`, or nil when it wasn't given.
    static var requestedOffAfterSeconds: Int? {
        let seconds = UserDefaults.standard.integer(forKey: "simulateOffAfter")
        return seconds > 0 ? seconds : nil
    }

    /// The seconds given with `-simulateStopAfter`, or nil when it wasn't given.
    static var requestedStopAfterSeconds: Int? {
        let seconds = UserDefaults.standard.integer(forKey: "simulateStopAfter")
        return seconds > 0 ? seconds : nil
    }

    /// The seconds given with `-simulateStrapOffAfter`, or nil when it wasn't given.
    static var requestedStrapOffAfterSeconds: Int? {
        let seconds = UserDefaults.standard.integer(forKey: "simulateStrapOffAfter")
        return seconds > 0 ? seconds : nil
    }

    /// False when the app was launched with `-simulateTreadmillSteps NO`.
    static func requestedTreadmillSteps(_ defaults: UserDefaults = .standard) -> Bool {
        isOn("simulateTreadmillSteps", in: defaults)
    }

    /// False when the app was launched with `-simulateStrapSteps NO`.
    static func requestedStrapSteps(_ defaults: UserDefaults = .standard) -> Bool {
        isOn("simulateStrapSteps", in: defaults)
    }

    /// The setting's yes or no, or yes when it wasn't given.
    private static func isOn(_ key: String, in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: key) == nil || defaults.bool(forKey: key)
    }

    var onEvent: ((LinkEvent) -> Void)?

    private let tickInterval: Duration?
    private let commandDelay: Duration
    private let offAfterSeconds: Int?
    private let stopAfterSeconds: Int?
    private let strapOffAfterSeconds: Int?
    private let treadmillSendsSteps: Bool
    private let strapSendsSteps: Bool
    private var isStarted = false
    /// The treadmill to connect to. Nil means none has been chosen.
    private var treadmillID: UUID?
    /// The heart rate monitor to connect to while the strap is wanted. Nil means none has been chosen.
    private var heartRateMonitorID: UUID?
    private var treadmillIsConnected = false
    private var strapIsConnected = false
    /// Whether the app wants the strap, remembered even when no heart rate monitor is chosen yet.
    private var strapWanted = false
    /// The kind of device being found, or nil when not finding.
    private var findingKind: DeviceKind?
    /// True once the pretend devices have turned off. Nothing more happens after that.
    private var isOff = false
    /// True once the pretend treadmill has stopped itself because of `stopAfterSeconds`.
    private var hasStoppedItself = false
    private var secondsSinceStart = 0

    private var phase = Phase.moving
    private var speed = 400
    private var targetSpeed = 400
    private var exactMeters = 0.0
    private var exactSteps = 0.0
    private var exactKilocalories = 0.0
    private var elapsedSeconds = 0
    private var heartRate = 100
    /// What Copy Device Info shows for each pretend device, made when it first connects.
    private var details: [DeviceKind: DeviceDetails] = [:]

    /// - Parameters:
    ///   - tickInterval: How often the pretend devices report. Tests pass nil and call `advance()` themselves.
    ///   - commandDelay: How long a command takes to be accepted, like the real round trip.
    ///   - offAfterSeconds: When set, the pretend treadmill and strap disconnect for good after this many seconds.
    ///   - stopAfterSeconds: When set, the pretend treadmill is stopped by the user after this many seconds, and stays connected.
    ///   - strapOffAfterSeconds: When set, the pretend strap reports no skin contact after this many seconds.
    ///   - treadmillSendsSteps: When false, the pretend treadmill's readings have no step count.
    ///   - strapSendsSteps: When false, the pretend strap sends heart rate only, with no cadence.
    ///   - treadmillID: The chosen treadmill, or nil when none is chosen.
    ///   - heartRateMonitorID: The chosen heart rate monitor, or nil when none is chosen.
    init(
        tickInterval: Duration? = .seconds(1),
        commandDelay: Duration = .milliseconds(200),
        offAfterSeconds: Int? = nil,
        stopAfterSeconds: Int? = nil,
        strapOffAfterSeconds: Int? = nil,
        treadmillSendsSteps: Bool = true,
        strapSendsSteps: Bool = true,
        treadmillID: UUID? = pretendDevices(.treadmill)[0].id,
        heartRateMonitorID: UUID? = pretendDevices(.heartRateMonitor)[0].id
    ) {
        self.tickInterval = tickInterval
        self.commandDelay = commandDelay
        self.offAfterSeconds = offAfterSeconds
        self.stopAfterSeconds = stopAfterSeconds
        self.strapOffAfterSeconds = strapOffAfterSeconds
        self.treadmillSendsSteps = treadmillSendsSteps
        self.strapSendsSteps = strapSendsSteps
        self.treadmillID = treadmillID
        self.heartRateMonitorID = heartRateMonitorID
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        setTreadmillConnected(treadmillID != nil)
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
        guard treadmillIsConnected else { throw .notConnected }
        try? await Task.sleep(for: commandDelay)
        let bytes = command.bytes
        details[.treadmill]?.noteSent(bytes, to: "2AD9")
        do throws(LinkError) {
            try carryOut(command)
            noteReply(to: bytes, result: .success)
        } catch {
            if case .rejected(let result) = error { noteReply(to: bytes, result: result) }
            throw error
        }
    }

    /// Does what the pretend treadmill does with `command`. Throws `.rejected` when it refuses.
    private func carryOut(_ command: ControlCommand) throws(LinkError) {
        switch command {
        case .requestControl:
            break
        case .setSpeed(let hundredthsKmh):
            guard phase == .moving else { return }
            targetSpeed = hundredthsKmh
            noteStatus([0x05, UInt8(hundredthsKmh & 0xFF), UInt8(hundredthsKmh >> 8)])
            onEvent?(.targetSpeed(hundredthsKmh))
        case .pause:
            guard phase == .moving else { return }
            noteStatus([0x02, 0x02])
            phase = .slowingDown
            onEvent?(.treadmillPaused)
        case .startOrResume:
            switch phase {
            case .slowingDown:
                throw .rejected(.failed)
            case .stopped(let readingsLeft) where Self.readingsAfterStop - readingsLeft < Self.notReadyAfterStopSeconds:
                throw .rejected(.failed)
            case .stopped, .paused:
                phase = .countingDown(secondsLeft: Self.countdownSeconds)
            case .stopping, .stoppedByUser:
                clearCounters()
                phase = .countingDown(secondsLeft: Self.countdownSeconds)
            case .moving, .countingDown:
                break
            }
        }
    }

    func setStrapWanted(_ wanted: Bool) {
        guard isStarted, !isOff else { return }
        strapWanted = wanted
        setStrapConnected(wanted && heartRateMonitorID != nil)
    }

    func startFinding(_ kind: DeviceKind) {
        guard !isOff else { return }
        findingKind = kind
        sendSightings()
    }

    func stopFinding() {
        findingKind = nil
    }

    func useDevice(_ kind: DeviceKind, id: UUID) {
        guard !isOff else { return }
        switch kind {
        case .treadmill:
            setTreadmillConnected(false)
            treadmillID = id
            details[.treadmill] = nil
            if isStarted { setTreadmillConnected(true) }
        case .heartRateMonitor:
            setStrapConnected(false)
            heartRateMonitorID = id
            details[.heartRateMonitor] = nil
            setStrapConnected(strapWanted)
        }
    }

    func forgetDevice(_ kind: DeviceKind) {
        guard !isOff else { return }
        switch kind {
        case .treadmill:
            setTreadmillConnected(false)
            treadmillID = nil
        case .heartRateMonitor:
            setStrapConnected(false)
            heartRateMonitorID = nil
        }
        details[kind] = nil
    }

    func details(of kind: DeviceKind) -> DeviceDetails? {
        details[kind]
    }

    /// Moves the pretend world forward by one second and sends that second's events.
    func advance() {
        guard !isOff else { return }
        secondsSinceStart += 1
        if let offAfterSeconds, secondsSinceStart > offAfterSeconds {
            isOff = true
            setTreadmillConnected(false)
            setStrapConnected(false)
            return
        }
        if let stopAfterSeconds, secondsSinceStart > stopAfterSeconds, !hasStoppedItself {
            hasStoppedItself = true
            if treadmillIsConnected {
                noteStatus([0x02, 0x01])
                onEvent?(.treadmillStopped)
            }
            phase = speed > 0 ? .stopping : .stoppedByUser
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
                if treadmillIsConnected {
                    noteStatus([0x04])
                    onEvent?(.treadmillStarted)
                }
                elapsedSeconds += 1
                walkOneSecond()
                sendReading()
            }
        case .stopping:
            speed = Self.step(speed, toward: 0, by: Self.pauseRampPerSecond)
            sendReading()
            if speed == 0 { phase = .stoppedByUser }
        case .stoppedByUser:
            sendReading()
        }
        heartRate = min(110, max(90, heartRate + Int.random(in: -2...2)))
        sendStrapValues()
        sendSightings()
    }

    /// Reports the treadmill connecting or dropping, if that changes anything.
    private func setTreadmillConnected(_ connected: Bool) {
        guard connected != treadmillIsConnected else { return }
        treadmillIsConnected = connected
        if connected, details[.treadmill] == nil { details[.treadmill] = pretendTreadmillDetails() }
        details[.treadmill]?.isBluetoothConnected = connected
        onEvent?(connected ? .treadmillConnected : .treadmillDisconnected)
    }

    /// Reports the strap connecting or dropping, if that changes anything.
    private func setStrapConnected(_ connected: Bool) {
        guard connected != strapIsConnected else { return }
        strapIsConnected = connected
        if connected, details[.heartRateMonitor] == nil { details[.heartRateMonitor] = pretendStrapDetails() }
        details[.heartRateMonitor]?.isBluetoothConnected = connected
        onEvent?(connected ? .strapConnected : .strapDisconnected)
    }

    /// Reports every pretend device of the kind being found, if finding.
    private func sendSightings() {
        guard let findingKind else { return }
        for device in Self.pretendDevices(findingKind) {
            onEvent?(.deviceSeen(findingKind, id: device.id, name: device.name, rssi: device.rssi))
        }
    }

    /// Sends the pretend strap's values for this second, if it is connected.
    private func sendStrapValues() {
        guard strapIsConnected else { return }
        let isWorn = strapOffAfterSeconds.map { secondsSinceStart <= $0 } ?? true
        // Flags: the strap reports skin contact (bit 2), and has it (bit 1). Then the heart rate in 1 byte.
        details[.heartRateMonitor]?.noteReceived(Data([isWorn ? 0x06 : 0x04, UInt8(heartRate)]), from: "2A37")
        onEvent?(.sensorContact(isWorn))
        if isWorn { onEvent?(.heartRate(heartRate)) }
        if strapSendsSteps {
            let isWalking = isWorn && speed > 0
            let cadence = isWalking ? 49 : 0
            // No flags, then speed in 1/256 m/s (2 bytes) and cadence (1 byte).
            let metersPerSecond256 = isWalking ? speed * 256 / 360 : 0
            details[.heartRateMonitor]?.noteReceived(
                Data([0x00] + Self.littleEndian(metersPerSecond256, bytes: 2) + [UInt8(cadence)]), from: "2A53")
            onEvent?(.cadence(cadence))
        }
    }

    /// Sets every counter back to zero, as a treadmill does when it starts again after a stop.
    private func clearCounters() {
        exactMeters = 0
        exactSteps = 0
        exactKilocalories = 0
        elapsedSeconds = 0
    }

    /// Adds one second of walking at the current speed to the counters.
    private func walkOneSecond() {
        let kmh = Double(speed) / 100
        exactMeters += kmh * 1000 / 3600
        // About 100 steps a minute and 0.08 kcal a second at 4.0 km/h, scaled by speed.
        exactSteps += 100.0 / 60.0 * kmh / 4
        exactKilocalories += 0.08 * kmh / 4
    }

    /// Sends the counters the way the treadmill reports them, distance in 10 m jumps, if the treadmill is connected.
    private func sendReading() {
        guard treadmillIsConnected else { return }
        let reading = TreadmillReading(
            speedHundredthsKmh: speed,
            distanceMeters: Int(exactMeters) / 10 * 10,
            kilocalories: Int(exactKilocalories),
            elapsedSeconds: elapsedSeconds,
            steps: treadmillSendsSteps ? Int(exactSteps) : nil
        )
        details[.treadmill]?.noteReceived(Self.treadmillData(reading), from: "2ACD")
        onEvent?(.reading(reading))
    }

    /// Keeps the pretend control point's reply to the command in `bytes`, with its result, for Copy Device Info.
    private func noteReply(to bytes: Data, result: ControlResult) {
        details[.treadmill]?.noteReceived(Data([0x80, bytes[bytes.startIndex], result.rawValue]), from: "2AD9")
    }

    /// Keeps a pretend Fitness Machine Status message for Copy Device Info.
    private func noteStatus(_ bytes: [UInt8]) {
        details[.treadmill]?.noteReceived(Data(bytes), from: "2ADA")
    }

    /// The Treadmill Data message the MC11 would send for `reading`: speed, distance, calories,
    /// elapsed time, and KingSmith's own step count when there is one.
    private static func treadmillData(_ reading: TreadmillReading) -> Data {
        let flags = 0x0484 | (reading.steps == nil ? 0 : 0x2000)
        var bytes = littleEndian(flags, bytes: 2)
        bytes += littleEndian(reading.speedHundredthsKmh, bytes: 2)
        bytes += littleEndian(reading.distanceMeters, bytes: 3)
        bytes += littleEndian(reading.kilocalories, bytes: 2) + [0, 0, 0]  // calories per hour and per minute
        bytes += littleEndian(reading.elapsedSeconds, bytes: 2)
        if let steps = reading.steps { bytes += littleEndian(steps, bytes: 3) }
        return Data(bytes)
    }

    private static func littleEndian(_ value: Int, bytes count: Int) -> [UInt8] {
        (0..<count).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }
    }

    /// Services like the MC11's, and the speed range and features it reports (see docs/hardware-notes.md).
    private func pretendTreadmillDetails() -> DeviceDetails {
        var details = DeviceDetails(name: treadmillID.flatMap { Self.pretendName(.treadmill, id: $0) })
        details.setServices(["1800", "180A", "1826", "FFF0"])
        details.setCharacteristics([.init(uuid: "2A00", properties: .read), .init(uuid: "2A01", properties: .read)], ofService: "1800")
        details.setCharacteristics([.init(uuid: "2A24", properties: .read), .init(uuid: "2A26", properties: .read)], ofService: "180A")
        details.setCharacteristics([
            .init(uuid: "2ACC", properties: .read),
            .init(uuid: "2ACD", properties: .notify),
            .init(uuid: "2AD3", properties: [.read, .notify]),
            .init(uuid: "2AD4", properties: .read),
            .init(uuid: "2AD5", properties: .read),
            .init(uuid: "2AD7", properties: .read),
            .init(uuid: "2AD9", properties: [.write, .indicate]),
            .init(uuid: "2ADA", properties: .notify),
        ], ofService: "1826")
        details.setCharacteristics([
            .init(uuid: "FFF1", properties: .notify), .init(uuid: "FFF2", properties: .writeWithoutReply),
        ], ofService: "FFF0")
        details.noteReceived(Data([0x44, 0x12, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00]), from: "2ACC")
        details.noteReceived(Data([0x64, 0x00, 0xB0, 0x04, 0x0A, 0x00]), from: "2AD4")
        return details
    }

    /// Services like a heart rate strap's, with cadence only when the pretend strap counts steps.
    private func pretendStrapDetails() -> DeviceDetails {
        var details = DeviceDetails(name: heartRateMonitorID.flatMap { Self.pretendName(.heartRateMonitor, id: $0) })
        details.setServices(strapSendsSteps ? ["180D", "1814", "180F"] : ["180D", "180F"])
        details.setCharacteristics([.init(uuid: "2A37", properties: .notify), .init(uuid: "2A38", properties: .read)], ofService: "180D")
        details.setCharacteristics([.init(uuid: "2A53", properties: .notify), .init(uuid: "2A54", properties: .read)], ofService: "1814")
        details.setCharacteristics([.init(uuid: "2A19", properties: [.read, .notify])], ofService: "180F")
        return details
    }

    /// The name of the pretend device of `kind` with `id`, or nil if there is none.
    private static func pretendName(_ kind: DeviceKind, id: UUID) -> String? {
        pretendDevices(kind).first { $0.id == id }?.name
    }

    private static func step(_ value: Int, toward target: Int, by amount: Int) -> Int {
        value < target ? min(value + amount, target) : max(value - amount, target)
    }
}
