import AppKit
import Foundation
import KeyboardShortcuts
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
/// `pauseOrResume()` and `startWalk()`. Nothing else here ever sends one. The keyboard shortcuts
/// call only those, once `connectShortcuts()` has run.
///
/// Seeing a device never chooses it. Only `choose(_:)` does.
@Observable @MainActor final class AppState {
    /// How long a speed the Mac sent stays the basis for the next press.
    static let sentTargetLifetime: TimeInterval = 2
    /// The speed the belt restarts at after a start or resume, in 0.01 km/h, whatever it was before.
    /// The treadmill doesn't announce it. See check 4 in docs/hardware-notes.md.
    static let restartSpeed = 160
    static let startFailedMessage = "Couldn't start the belt from the Mac. Use the treadmill's own buttons."

    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Strider", category: "commands")

    /// The most recent treadmill reading.
    private(set) var latest: TreadmillReading?
    /// The strap's latest heart rate, or nil while the strap is disconnected.
    private(set) var heartRate: Int?
    private(set) var treadmillConnected = false
    private(set) var strapConnected = false
    /// Samples from the walk in progress that arrived since the app started.
    private(set) var liveSamples: [WalkSample] = []
    /// Something to tell the owner about an owner command that didn't work. Cleared when they try another command.
    private(set) var message: String?
    /// Whether Bluetooth can be used on this Mac.
    private(set) var bluetooth: BluetoothAvailability = .starting
    /// The kind of device the owner is looking for right now, or nil when not looking.
    private(set) var finding: DeviceKind?
    /// The compatible devices seen since the owner started looking.
    private(set) var foundDevices = FoundDeviceList()

    /// Why the treadmill isn't connected, or nil when it is. Bluetooth problems come first.
    var connectionNotice: String? {
        DeviceText.connectionNotice(
            bluetooth: bluetooth, treadmillChosen: settings.treadmill != nil, treadmillConnected: treadmillConnected)
    }

    /// Totals for the walk in progress, or nil when there is none.
    var totals: WalkTotals? { tracker.totals }

    /// The step count for the panel and the Now tab, or nil to leave steps out. See `StepSummary.liveShown`.
    var liveSteps: Int? { StepSummary.liveShown(walk: totals?.steps, latestReading: latest) }

    var beltState: BeltState {
        guard tracker.isActive else { return .idle }
        if pauseHold != nil { return .paused }
        return tracker.isBeltMoving ? .moving : .paused
    }

    private var tracker: WalkTracker
    /// Set from when the treadmill accepts a pause from the Mac until the belt stops, a resume is
    /// accepted, the treadmill disconnects, or the belt speeds up again (someone resumed it from the panel).
    ///
    /// The belt takes about 5 seconds to slow down after a pause, and its readings show a speed above 0
    /// all that time. Without this, the speed buttons would stay live and could speed the paused belt back up.
    private var pauseHold: PauseHold?

    /// What the pause hold remembers.
    private struct PauseHold {
        /// The speed in the last reading since the pause, or nil if none has arrived yet.
        var lastSpeed: Int?
    }

    @ObservationIgnored private let link: DeviceLink
    @ObservationIgnored private let recorder: WalkRecorder
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let now: () -> Date

    /// The last speed the treadmill accepted from the Mac, and when. Dropped when a newer target is announced.
    @ObservationIgnored private var lastSentTarget: (speed: Int, at: Date)?
    /// The latest known target: the last one the treadmill announced (from its panel buttons)
    /// or the last one the Mac set, whichever came later.
    @ObservationIgnored private var announcedTarget: Int?
    /// `restartSpeed` after a start or resume, until a newer target is known or the belt reaches it.
    @ObservationIgnored private var restartTarget: Int?
    /// The owner's most recent command, which the next one waits for.
    @ObservationIgnored private var commandInProgress: Task<Void, Never>?
    @ObservationIgnored private var tickTimer: Task<Void, Never>?
    @ObservationIgnored private var sleepObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var shortcutsConnected = false
    @ObservationIgnored private var strapRule = StrapConnectionRule()
    /// What the link was last told about the strap. The link starts with it unwanted.
    @ObservationIgnored private var strapWanted = false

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

    // MARK: Shortcuts and settings

    /// Hooks one shortcut up to one owner command. Tests pass their own so no real global keys are taken.
    typealias ShortcutRegistrar = @MainActor (KeyboardShortcuts.Name, @escaping @MainActor @Sendable () async -> Void) -> Void

    /// Registers a real global hotkey that runs the command when the keys are released.
    static let globalHotkeys: ShortcutRegistrar = { name, command in
        KeyboardShortcuts.onKeyUp(for: name) { Task { await command() } }
    }

    /// Makes the global keyboard shortcuts call the owner commands.
    ///
    /// The app calls this once at launch. It isn't part of `init`, because unit tests make
    /// many app states and must never take over the owner's keys. Calling it again does nothing,
    /// so a key press can never send its command twice.
    func connectShortcuts(using register: ShortcutRegistrar = AppState.globalHotkeys) {
        guard !shortcutsConnected else { return }
        shortcutsConnected = true
        register(.speedUp) { [weak self] in await self?.speedUp() }
        register(.speedDown) { [weak self] in await self?.speedDown() }
        register(.pauseResume) { [weak self] in await self?.pauseOrResume() }
        register(.startWalk) { [weak self] in await self?.startWalk() }
    }

    /// Forgets the chosen device of `kind`: clears it from settings and tells the link to drop it and stop reconnecting.
    func forget(_ kind: DeviceKind) {
        settings[device: kind] = nil
        link.forgetDevice(kind)
    }

    /// Starts looking for nearby devices of `kind`, with an empty list.
    func startFinding(_ kind: DeviceKind) {
        foundDevices = FoundDeviceList()
        finding = kind
        link.startFinding(kind)
    }

    /// Stops looking for nearby devices. Does nothing if not looking.
    func stopFinding() {
        guard finding != nil else { return }
        finding = nil
        link.stopFinding()
    }

    /// The rows of the Find list, or none when not looking.
    ///
    /// The device already chosen as the kind being looked for comes first, even when it isn't seen.
    /// The device chosen as the other kind is marked so it can't be chosen. See `FoundDeviceList.rows`.
    var findRows: [FindRow] {
        guard let kind = finding else { return [] }
        let chosen = settings[device: kind]
        return foundDevices.rows(chosenID: chosen?.id, chosenName: chosen?.name, otherKindID: settings[device: kind.other]?.id)
    }

    /// Chooses a device from the list for the kind being looked for, then stops looking.
    ///
    /// Does nothing if not looking. Choosing the device that is already chosen leaves it connected as it is.
    /// A device already chosen as the other kind is refused, because one device can't be both.
    /// The Find list shows both cases, so the owner can see why before trying.
    /// The link is told before looking stops, because it still holds the seen device until then.
    func choose(_ row: FindRow) {
        guard let kind = finding else { return }
        let status = FindRow.status(of: row.id, chosenID: settings[device: kind]?.id, otherKindID: settings[device: kind.other]?.id)
        if status == .available {
            settings[device: kind] = SavedDevice(id: row.id, name: row.name)
            link.useDevice(kind, id: row.id)
        }
        stopFinding()
    }

    /// Every saved walk, for exporting.
    func allWalks() -> [Walk] {
        recorder.allWalks()
    }

    /// The text Copy Device Info puts on the clipboard: the app and macOS versions, and what is known
    /// about the chosen devices. Never includes walk history, settings or the Mac's Bluetooth IDs for the devices.
    func deviceInfoText(
        appVersion: String = Updates.versionText(Bundle.main.infoDictionary),
        systemVersion: String = ProcessInfo.processInfo.operatingSystemVersionString
    ) -> String {
        let devices = DeviceKind.allCases.map { kind in
            DeviceReport.Device(
                kind: kind,
                chosenName: settings[device: kind]?.name,
                isChosen: settings[device: kind] != nil,
                isConnected: kind == .treadmill ? treadmillConnected : strapConnected,
                details: link.details(of: kind)
            )
        }
        return DeviceReport.text(
            appVersion: appVersion, systemVersion: systemVersion, isPretend: link is SimulatedLink, devices: devices)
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
    ///
    /// Like `pauseOrResume()` and `startWalk()`, it decides what to do from the belt's state when pressed,
    /// not after earlier presses finish, so pressing Pause twice sends two pauses rather than a pause and a resume.
    func primaryAction() async {
        let state = beltState
        await inTurn { [self] in
            switch state {
            case .idle: await startOrResume()
            case .moving: await pause()
            case .paused: await startOrResume()
            }
        }
    }

    /// Pauses a moving belt or resumes a paused one. Does nothing when no walk is in progress,
    /// so a stray key press can't start the belt while nobody is on it.
    func pauseOrResume() async {
        let state = beltState
        await inTurn { [self] in
            switch state {
            case .idle: return
            case .moving: await pause()
            case .paused: await startOrResume()
            }
        }
    }

    /// Starts the belt. Does nothing if it was moving when pressed.
    func startWalk() async {
        let state = beltState
        await inTurn { [self] in
            guard state != .moving else { return }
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
            // The MC11 doesn't seem to announce targets the Mac sets, so an older announcement
            // would otherwise outrank this once the 2 s window ends.
            announcedTarget = target
            restartTarget = nil
        }
    }

    /// The speed to step from.
    ///
    /// The belt takes several seconds to reach a new target, so the reported speed lags behind.
    /// Stepping from it mid-change could slow the belt when the owner pressed +. So this prefers the
    /// newer of a target the Mac sent under 2 s ago and the target the treadmill last announced
    /// (a new announcement drops the Mac's older target), then the restart speed after a start or
    /// resume, and only then the reading.
    private func speedBasis() -> Int? {
        if let lastSentTarget, now().timeIntervalSince(lastSentTarget.at) < Self.sentTargetLifetime {
            return lastSentTarget.speed
        }
        return announcedTarget ?? restartTarget ?? latest?.speedHundredthsKmh
    }

    /// Forgets every speed target, because a pause or a restart makes them all out of date.
    private func forgetTargets() {
        lastSentTarget = nil
        announcedTarget = nil
        restartTarget = nil
    }

    private func pause() async {
        if await send(.pause) {
            forgetTargets()
            pauseHold = PauseHold()
        }
    }

    private func startOrResume() async {
        if await send(.startOrResume) {
            forgetTargets()
            restartTarget = Self.restartSpeed
            pauseHold = nil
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
        defer { updateStrapConnection() }
        let time = now()
        switch event {
        case .treadmillConnected:
            treadmillConnected = true
            tracker.treadmillConnected(id: settings.treadmill?.id, at: time)
            record([])
        case .treadmillDisconnected:
            treadmillConnected = false
            forgetTargets()
            pauseHold = nil
            tracker.treadmillDisconnected(at: time)
            record([])
        case .strapConnected:
            strapConnected = true
        case .strapDisconnected:
            strapConnected = false
            heartRate = nil
            strapRule.strapDisconnected()
            tracker.strapDisconnected(at: time)
            record([])
        case .reading(let reading):
            latest = reading
            updateTargetsAndHold(speed: reading.speedHundredthsKmh)
            let beltWasMoving = tracker.isBeltMoving
            record(tracker.ingest(reading, at: time))
            if !beltWasMoving, tracker.isBeltMoving { strapRule.beltStartedMoving() }
        case .treadmillStopped:
            record(tracker.treadmillStopped(at: time))
        case .targetSpeed(let speed):
            if speed > 0 {
                announcedTarget = speed
                lastSentTarget = nil
                restartTarget = nil
            } else {
                announcedTarget = nil
            }
        case .heartRate(let bpm):
            heartRate = bpm
            tracker.ingestHeartRate(bpm, at: time)
            record([])
        case .sensorContact(let isTouching):
            if !isTouching { heartRate = nil }
            strapRule.sensorContact(isTouching, at: time)
        case .cadence(let perMinute):
            tracker.ingestCadence(perMinute, at: time)
            record([])
        case .deviceNamed(let kind, let id, let name):
            if let saved = settings[device: kind], saved.id == id, saved.name == nil {
                settings[device: kind] = SavedDevice(id: id, name: name)
            }
        case .bluetooth(let availability):
            bluetooth = availability
        case .deviceSeen(let kind, let id, let name, let rssi):
            guard finding == kind else { break }
            foundDevices.saw(id: id, name: name, rssi: rssi)
            saveNewName(name, of: id)
        }
    }

    /// Saves the name a chosen device announces, when it differs from the saved one, so Settings and the Find
    /// list agree after a device is renamed. A missing or empty name never replaces a saved one.
    private func saveNewName(_ name: String?, of id: UUID) {
        guard let name, !name.isEmpty else { return }
        for kind in DeviceKind.allCases {
            if let saved = settings[device: kind], saved.id == id, saved.name != name {
                settings[device: kind] = SavedDevice(id: id, name: name)
            }
        }
    }

    /// Applies what a reading's speed says about the speed targets and the pause hold.
    ///
    /// The restart target survives a reading of 0, because after a resume the readings can start at 0 and climb.
    private func updateTargetsAndHold(speed: Int) {
        if speed == 0 {
            announcedTarget = nil
            pauseHold = nil
        } else if let hold = pauseHold {
            if let lastSpeed = hold.lastSpeed, speed > lastSpeed {
                pauseHold = nil
            } else {
                pauseHold = PauseHold(lastSpeed: speed)
            }
        }
        if speed >= Self.restartSpeed {
            restartTarget = nil
        }
    }

    /// Moves the walk's timeout clock and the strap's skin contact clock on. The 1 s timer calls this; tests call it directly.
    func tick() {
        let time = now()
        record(tracker.tick(now: time))
        strapRule.tick(now: time)
        updateStrapConnection()
    }

    /// Tells the link whether to connect to the strap, when that has changed.
    ///
    /// The strap is wanted only during a walk with the treadmill connected, and not once it has
    /// been off the owner's skin for a while. See `StrapConnectionRule`.
    private func updateStrapConnection() {
        let wanted = strapRule.wantsStrap(walkIsActive: tracker.isActive, treadmillIsConnected: treadmillConnected)
        guard wanted != strapWanted else { return }
        // Set before telling the link, because the link may report the strap's disconnect straight
        // back into `handle`, which calls this again.
        strapWanted = wanted
        link.setStrapWanted(wanted)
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
