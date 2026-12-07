import AppKit
import Foundation
import Observation
import os
import TreadmillCore

/// What the belt is doing, as far as the app can tell.
enum BeltState: Equatable, Sendable {
    /// No walk is in progress.
    case idle
    /// A walk is in progress and the latest reading since the treadmill connected shows the belt moving.
    case moving
    /// A walk is in progress, but the belt is stopped, is slowing after the Mac paused it,
    /// or the app hasn't heard from it since it connected.
    case paused
}

/// The app's live state and the owner's commands. The menu bar panel, the main window and the
/// keyboard shortcuts all read from and call into this.
///
/// Commands go to the treadmill only from `speedUp()`, `speedDown()`, `primaryAction()`,
/// `pauseOrResume()` and `startWalk()`. Nothing else here ever sends one.
@Observable @MainActor final class AppState {
    /// How long a speed the Mac sent stays the basis for the next press.
    static let sentTargetLifetime: TimeInterval = 2
    static let startFailedMessage = "Couldn't start the belt from the Mac. Use the treadmill's own buttons."

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "TreadmillController", category: "commands")

    /// The most recent treadmill reading.
    private(set) var latest: TreadmillReading?
    /// The strap's latest heart rate, or nil while the strap is disconnected.
    private(set) var heartRate: Int?
    private(set) var treadmillConnected = false
    private(set) var strapConnected = false
    /// Samples from the walk in progress that arrived since the app started.
    private(set) var liveSamples: [WalkSample] = []
    /// Something to tell the owner, such as a command that didn't work. Cleared when they try another command.
    private(set) var message: String?

    /// Totals for the walk in progress, or nil when there is none.
    var totals: WalkTotals? { tracker.totals }

    var beltState: BeltState {
        guard tracker.isActive else { return .idle }
        if pausedByMac { return .paused }
        return tracker.isBeltMoving ? .moving : .paused
    }

    private var tracker: WalkTracker
    /// True from when the treadmill accepts a pause from the Mac until the belt stops, a resume is
    /// accepted, or the treadmill disconnects.
    ///
    /// The belt takes about 5 seconds to slow down after a pause, and its readings show a speed above 0
    /// all that time. Without this, the speed buttons would stay live and could speed the paused belt back up.
    private var pausedByMac = false

    @ObservationIgnored private let link: DeviceLink
    @ObservationIgnored private let recorder: WalkRecorder
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let now: () -> Date

    /// The last speed the treadmill accepted from the Mac, and when.
    @ObservationIgnored private var lastSentTarget: (speed: Int, at: Date)?
    /// The last target speed the treadmill announced, from the Mac or its own panel buttons.
    @ObservationIgnored private var announcedTarget: Int?
    /// The owner's most recent command, which the next one waits for.
    @ObservationIgnored private var commandInProgress: Task<Void, Never>?
    @ObservationIgnored private var tickTimer: Task<Void, Never>?
    @ObservationIgnored private var sleepObservers: [NSObjectProtocol] = []

    /// Restores any walk in progress, starts the link and the 1 s clock tick, and listens for the Mac sleeping and waking.
    ///
    /// - Parameter now: The clock. Tests replace it.
    init(link: DeviceLink, recorder: WalkRecorder, settings: AppSettings, now: @escaping () -> Date = Date.init) {
        self.link = link
        self.recorder = recorder
        self.settings = settings
        self.now = now
        tracker = recorder.restoreTracker()

        link.onEvent = { [weak self] event in self?.handle(event) }
        observeSleepAndWake()
        tickTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.tick()
            }
        }
        link.start()
    }

    isolated deinit {
        tickTimer?.cancel()
        sleepObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
    }

    // MARK: Owner commands

    /// Raises the speed one step (0.1 mph or 0.1 km/h). Does nothing unless the belt is moving.
    func speedUp() async {
        await inTurn { [self] in await changeSpeed(up: true) }
    }

    /// Lowers the speed one step (0.1 mph or 0.1 km/h). Does nothing unless the belt is moving.
    func speedDown() async {
        await inTurn { [self] in await changeSpeed(up: false) }
    }

    /// The panel's main button: Start when idle, Pause while moving, Resume while paused.
    func primaryAction() async {
        await inTurn { [self] in
            switch beltState {
            case .idle: await startOrResume()
            case .moving: await pause()
            case .paused: await startOrResume()
            }
        }
    }

    /// Pauses a moving belt or resumes a paused one. Does nothing when no walk is in progress,
    /// so a stray key press can't start the belt while nobody is on it.
    func pauseOrResume() async {
        await inTurn { [self] in
            switch beltState {
            case .idle: return
            case .moving: await pause()
            case .paused: await startOrResume()
            }
        }
    }

    /// Starts the belt. Does nothing while it is already moving.
    func startWalk() async {
        await inTurn { [self] in
            guard beltState != .moving else { return }
            await startOrResume()
        }
    }

    /// Runs owner commands one at a time, in the order pressed, so each one sees what the previous one did.
    private func inTurn(_ command: @escaping @MainActor () async -> Void) async {
        let previous = commandInProgress
        let current = Task {
            await previous?.value
            await command()
        }
        commandInProgress = current
        await current.value
    }

    private func changeSpeed(up: Bool) async {
        guard beltState == .moving, let basis = speedBasis() else { return }
        let target = SpeedStepper.next(from: basis, up: up, units: settings.units)
        guard target != basis else { return }
        if await send(.setSpeed(hundredthsKmh: target)) {
            lastSentTarget = (target, now())
        }
    }

    /// The speed to step from.
    ///
    /// The belt takes several seconds to reach a new target, so the reported speed lags behind.
    /// Stepping from it mid-change could slow the belt when the owner pressed +. So this prefers a
    /// target the Mac just sent, then the target the treadmill last announced, and only then the reading.
    private func speedBasis() -> Int? {
        if let lastSentTarget, now().timeIntervalSince(lastSentTarget.at) < Self.sentTargetLifetime {
            return lastSentTarget.speed
        }
        return announcedTarget ?? latest?.speedHundredthsKmh
    }

    private func pause() async {
        if await send(.pause) {
            pausedByMac = true
        }
    }

    private func startOrResume() async {
        if await send(.startOrResume) {
            pausedByMac = false
        } else {
            message = Self.startFailedMessage
        }
    }

    /// Sends one command, returning whether the treadmill accepted it.
    private func send(_ command: ControlCommand) async -> Bool {
        message = nil
        do {
            try await link.send(command)
            return true
        } catch {
            Self.log.error("Command \(String(describing: command)) failed: \(String(describing: error))")
            return false
        }
    }

    // MARK: Events

    private func handle(_ event: LinkEvent) {
        let time = now()
        switch event {
        case .treadmillConnected:
            treadmillConnected = true
        case .treadmillDisconnected:
            treadmillConnected = false
            announcedTarget = nil
            pausedByMac = false
            tracker.treadmillDisconnected(at: time)
            record([])
        case .strapConnected:
            strapConnected = true
        case .strapDisconnected:
            strapConnected = false
            heartRate = nil
            tracker.strapDisconnected(at: time)
            record([])
        case .reading(let reading):
            latest = reading
            if reading.speedHundredthsKmh == 0 {
                announcedTarget = nil
                pausedByMac = false
            }
            record(tracker.ingest(reading, at: time))
        case .targetSpeed(let speed):
            announcedTarget = speed > 0 ? speed : nil
        case .heartRate(let bpm):
            heartRate = bpm
            tracker.ingestHeartRate(bpm, at: time)
            record([])
        case .cadence(let perMinute):
            tracker.ingestCadence(perMinute, at: time)
            record([])
        case .bluetoothUnavailable(let reason):
            message = reason
        }
    }

    private func tick() {
        record(tracker.tick(now: now()))
    }

    /// Updates the live samples from the tracker's events and saves them.
    private func record(_ events: [WalkEvent]) {
        for event in events {
            switch event {
            case .started, .ended: liveSamples = []
            case .sample(let sample): liveSamples.append(sample)
            }
        }
        recorder.record(events, tracker: tracker)
    }

    private func observeSleepAndWake() {
        let center = NSWorkspace.shared.notificationCenter
        sleepObservers = [
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.macWillSleep() }
            },
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.macDidWake() }
            },
        ]
    }

    private func macWillSleep() {
        tracker.macWillSleep(at: now())
        record([])
    }

    private func macDidWake() {
        tracker.macDidWake(at: now())
        record([])
    }
}
