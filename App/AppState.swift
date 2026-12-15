import AppKit
import Foundation
import KeyboardShortcuts
import Observation
import os
import TreadmillCore

/// What the belt is doing, as far as the app can tell, for the screens.
enum BeltState: Equatable, Sendable {
    /// No walk is in progress.
    case idle
    /// A walk is in progress and the latest reading since the treadmill connected shows the belt moving.
    case moving
    /// A walk is in progress, but the belt is stopped, is slowing after a pause,
    /// or the app hasn't heard from it since it connected.
    case paused
    /// The owner pressed Resume while the belt was still slowing down after a pause, or just after it
    /// stopped, and the treadmill isn't ready to start yet. Or, during a walk, the treadmill has accepted
    /// a start and is counting down before the belt moves.
    case waitingToResume
}

extension BeltState {
    /// What the panel's main button and the pause or resume shortcut ask for: a pause while the belt
    /// moves, which also cancels a resume that is waiting or counting down, and otherwise a start or resume.
    var primaryPress: BeltController.Press {
        switch self {
        case .moving, .waitingToResume: .pause
        case .idle, .paused: .resume
        }
    }
}

/// The app's live state and the owner's commands. The menu bar panel, the main window and the
/// keyboard shortcuts all read from and call into this.
///
/// Commands go to the treadmill only because of `speedUp()`, `speedDown()`, `primaryAction()`,
/// `pauseOrResume()` and `startWalk()`. The keyboard shortcuts call only those, once `connectShortcuts()`
/// has run. `BeltController` decides which commands a press sends. The one that can go out after the press
/// itself is a start for a resume the owner pressed for while the treadmill wasn't ready yet.
///
/// Seeing a device never chooses it. Only `choose(_:)` does.
@Observable @MainActor final class AppState {
    static let startFailedMessage = "Couldn't start the belt from the Mac. Use the treadmill's own buttons."
    static let waitingForTheBeltText = "Resuming once the belt stops…"
    static let waitingForTheTreadmillText = "Resuming once the treadmill is ready…"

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
        if belt.waitingToResume != nil { return .waitingToResume }
        guard tracker.isActive else { return .idle }
        if belt.isStarting { return .waitingToResume }
        return belt.isBeltMoving ? .moving : .paused
    }

    /// What a resume the owner pressed for is waiting for, in words, or nil when nothing is waiting.
    var beltNotice: String? {
        switch belt.waitingToResume {
        case .untilTheBeltStops: Self.waitingForTheBeltText
        case .untilTheTreadmillIsReady: Self.waitingForTheTreadmillText
        case nil: nil
        }
    }

    private var tracker: WalkTracker
    private var belt = BeltController()

    @ObservationIgnored private let link: DeviceLink
    @ObservationIgnored private let recorder: WalkRecorder
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let now: () -> Date

    /// The most recent command, which the next one waits for.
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
    ///
    /// Choosing a different treadmill ends any walk in progress, with its totals so far, before the new
    /// treadmill connects. Otherwise the new treadmill would look like the old one reconnecting, and its
    /// session could be added to the old walk. "Different" means different from the treadmill the walk is
    /// on, not the one in settings, so forgetting a treadmill and choosing it again keeps its walk going.
    func choose(_ row: FindRow) {
        guard let kind = finding else { return }
        let status = FindRow.status(of: row.id, chosenID: settings[device: kind]?.id, otherKindID: settings[device: kind.other]?.id)
        if status == .available {
            if kind == .treadmill, row.id != tracker.treadmillID {
                record(tracker.treadmillChanged(at: now()))
                updateStrapConnection()
            }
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
        await inTurn { [self] in await apply(.pressed(.speedUp(settings.units))) }.value
    }

    /// Lowers the speed one step (0.1 mph or 0.1 km/h). Does nothing unless the belt is moving.
    func speedDown() async {
        await inTurn { [self] in await apply(.pressed(.speedDown(settings.units))) }.value
    }

    /// The panel's main button: Start when idle, Pause while moving, Resume while paused,
    /// and while waiting to resume, a press that cancels the resume.
    ///
    /// Like `pauseOrResume()` and `startWalk()`, it decides what to do from the belt's state when pressed,
    /// not after earlier presses finish, so pressing Pause twice sends two pauses rather than a pause and a resume.
    func primaryAction() async {
        await press(beltState.primaryPress)
    }

    /// Pauses a moving belt or resumes a paused one, or cancels a resume that is waiting. Does nothing when
    /// no walk is in progress, so a stray key press can't start the belt while nobody is on it.
    func pauseOrResume() async {
        await press(beltState == .idle ? nil : beltState.primaryPress)
    }

    /// Starts the belt. Does nothing if it was moving when pressed, or if a resume is already on its way.
    func startWalk() async {
        await press(beltState == .moving || beltState == .waitingToResume ? nil : .resume)
    }

    /// Hands a press to the belt controller once the commands before it are done. Does nothing for nil.
    private func press(_ press: BeltController.Press?) async {
        guard let press else { return }
        await inTurn { [self] in await apply(.pressed(press)) }.value
    }

    /// Runs commands one at a time, in the order asked for, so each one sees what the previous one did.
    ///
    /// The turn is taken straight away, not when the returned task starts, so nothing can jump the queue.
    /// Tests use it to hold the queue, as a command waiting for the treadmill's answer would.
    @discardableResult
    func inTurn(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = commandInProgress
        let current = Task {
            await previous?.value
            await work()
        }
        commandInProgress = current
        return current
    }

    /// Waits until every command asked for so far has been answered. Tests use it.
    func commandsFinished() async {
        await commandInProgress?.value
    }

    /// Gives one event to the belt controller, then carries out what it asks for.
    private func apply(_ event: BeltController.Event) async {
        await perform(belt.handle(event, at: now()))
    }

    /// Carries out the belt controller's actions in order, feeding each command's answer back in.
    private func perform(_ actions: [BeltController.Action]) async {
        for action in actions {
            switch action {
            case .send(let command):
                let accepted = await send(command)
                await apply(accepted ? .commandSucceeded(command) : .commandFailed(command))
            case .reportStartFailed:
                message = Self.startFailedMessage
            }
        }
    }

    /// Gives an event from the treadmill, the clock or the Mac to the belt controller. Any command it asks
    /// for (only ever a start for a resume the owner pressed for) waits its turn behind the owner's commands.
    ///
    /// The start is decided now but sent later, so it goes out only if the same resume is still waiting
    /// by then. Otherwise a Cancel Resume pressed just before could be overtaken by it.
    private func feedBelt(_ event: BeltController.Event) {
        let actions = belt.handle(event, at: now())
        guard !actions.isEmpty, let resume = belt.waitingResumeID else { return }
        inTurn { [self] in
            guard belt.waitingResumeID == resume else { return }
            await perform(actions)
        }
    }

    /// Sends one command, returning whether the treadmill accepted it.
    private func send(_ command: ControlCommand) async -> Bool {
        message = nil
        Self.log.notice("Sending \(String(describing: command), privacy: .public)")
        do {
            try await link.send(command)
            return true
        } catch {
            Self.log.notice("Command \(String(describing: command), privacy: .public) failed: \(String(describing: error), privacy: .public)")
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
            feedBelt(.disconnected)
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
            feedBelt(.reading(speedHundredthsKmh: reading.speedHundredthsKmh))
            let beltWasMoving = tracker.isBeltMoving
            record(tracker.ingest(reading, at: time))
            if !beltWasMoving, tracker.isBeltMoving { strapRule.beltStartedMoving() }
        case .treadmillStopped:
            feedBelt(.treadmillStopped)
            record(tracker.treadmillStopped(at: time))
        case .targetSpeed(let speed):
            feedBelt(.targetAnnounced(hundredthsKmh: speed))
        case .treadmillStoppedBySafetyKey:
            // The walk carries on, as after a pause. It ends as usual if the counters start again from zero.
            feedBelt(.treadmillStopped)
        case .treadmillPaused:
            feedBelt(.treadmillPaused)
        case .treadmillStarted:
            feedBelt(.treadmillStarted)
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

    /// Moves the walk's timeout clock, the strap's skin contact clock and any waiting resume on.
    /// The 1 s timer calls this; tests call it directly.
    func tick() {
        let time = now()
        feedBelt(.tick)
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

    /// Ends any waiting resume, so the belt can't start out of the blue when the Mac wakes, and tells
    /// the walk tracker. The app calls it when the Mac is about to sleep; tests call it directly.
    func macWillSleep() {
        feedBelt(.macWillSleep)
        tracker.macWillSleep(at: now())
        record([])
    }

    /// Tells the walk tracker the Mac woke. The app calls it when the Mac wakes; tests call it directly.
    func macDidWake() {
        tracker.macDidWake(at: now())
        record([])
    }
}
