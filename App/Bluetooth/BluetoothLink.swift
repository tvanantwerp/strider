import CoreBluetooth
import os
import TreadmillCore

/// The real connection to the chosen treadmill and heart rate monitor over CoreBluetooth.
///
/// Connecting, reconnecting and subscribing never write to the treadmill's control point.
/// The only write is in `send(_:)`, which only owner actions call. Nothing in this class calls it.
///
/// On connecting, it first finds the services Strider uses and switches on their messages. Only once
/// every one of those has answered does it list the device's other services and, for the treadmill,
/// read its speed range and features once. That extra work is only for Copy Device Info, so it
/// never holds up connecting.
@MainActor final class BluetoothLink: NSObject, DeviceLink {
    /// The Bluetooth identifiers this link uses.
    @MainActor private enum UUIDs {
        static let fitnessMachine = CBUUID(string: "1826")
        static let heartRateService = CBUUID(string: "180D")
        static let runningSpeedAndCadence = CBUUID(string: "1814")
        static let treadmillData = CBUUID(string: "2ACD")
        static let controlPoint = CBUUID(string: "2AD9")
        static let machineStatus = CBUUID(string: "2ADA")
        static let machineFeature = CBUUID(string: "2ACC")
        static let supportedSpeedRange = CBUUID(string: "2AD4")
        static let heartRate = CBUUID(string: "2A37")
        static let cadence = CBUUID(string: "2A53")

        /// The characteristics whose messages Strider switches on, by the standard service they must be in,
        /// for each kind of device. The same IDs repeated in a maker's own service are left alone.
        static func subscriptions(_ kind: DeviceKind) -> [CBUUID: Set<CBUUID>] {
            switch kind {
            case .treadmill: [fitnessMachine: [treadmillData, controlPoint, machineStatus]]
            case .heartRateMonitor: [heartRateService: [heartRate], runningSpeedAndCadence: [cadence]]
            }
        }

        /// What the treadmill says about itself in the Fitness Machine service, read once on connecting,
        /// only for Copy Device Info.
        static let selfDescription: Set<CBUUID> = [machineFeature, supportedSpeedRange]

        /// Whether `characteristic` is one of the treadmill's self-description values in the Fitness Machine service.
        static func isSelfDescription(_ characteristic: CBCharacteristic) -> Bool {
            characteristic.service?.uuid == fitnessMachine && selfDescription.contains(characteristic.uuid)
        }
    }

    /// What a connection still waits for before Strider learns the rest of the device for Copy Device Info.
    private struct Setup {
        /// The services Strider uses whose characteristics haven't been found yet.
        var servicesLeft: Set<CBUUID>
        /// The characteristics whose messages Strider asked to switch on, and that haven't answered yet.
        var subscriptionsLeft: Set<CBUUID> = []
        /// True once the rest has been asked for, so it is only asked for once per connection.
        var isDone = false
    }

    private static let replyTimeout: Duration = .seconds(3)
    private static let connectRetryDelay: Duration = .seconds(2)
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Strider", category: "strap")
    private static let commandLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Strider", category: "commands")

    /// A control-point write that is waiting for the treadmill's indication.
    private struct PendingReply {
        let id: Int
        let opcode: UInt8
        let continuation: CheckedContinuation<Result<ControlResult, LinkError>, Never>
    }

    var onEvent: ((LinkEvent) -> Void)?

    private var central: CBCentralManager?
    /// The treadmill to connect to. Changed only by `useDevice` and `forgetDevice`.
    private var treadmillID: UUID?
    /// The heart rate monitor to connect to while the strap is wanted. Changed only by `useDevice` and `forgetDevice`.
    private var heartRateMonitorID: UUID?
    /// The kind of device being found, or nil when not finding.
    private var findingKind: DeviceKind?
    /// The devices reported while finding, so a chosen one can be connected without waiting to see it again.
    private var seenPeripherals: [UUID: CBPeripheral] = [:]
    /// Whether the current scan reports every advertisement rather than one per device.
    private var scanReportsEverySighting = false
    private var treadmill: CBPeripheral?
    private var strap: CBPeripheral?
    /// True once the treadmill is connected and its readings are switched on, until it drops.
    ///
    /// `.treadmillConnected` is sent only then, not when Bluetooth first connects. Until the
    /// readings are on, the app counts the treadmill as disconnected, so a connection whose
    /// readings never start still ends the walk after 2 minutes.
    private var treadmillIsConnected = false
    private var strapIsConnected = false
    /// Whether the app wants the strap connected. While false, the strap is neither connected nor looked for.
    private var strapWanted = false
    /// Whether the current strap connection has logged if the strap reports skin contact.
    private var hasLoggedSensorContactSupport = false
    /// Counts treadmill connection drops, so a `send` can tell its connection is gone even after a quick reconnect.
    private var treadmillDrops = 0
    /// The control point, set only once its indications are on, so every command's reply can reach us.
    private var controlPoint: CBCharacteristic?
    private var session = ControlSession()
    /// What has been learned about each chosen device, for Copy Device Info.
    private var details: [DeviceKind: DeviceDetails] = [:]
    /// How far each connected device has got in switching on the messages Strider uses.
    private var setup: [DeviceKind: Setup] = [:]

    private var pendingReply: PendingReply?
    private var nextReplyID = 0
    private var isSending = false
    private var sendQueue: [CheckedContinuation<Void, Never>] = []

    /// - Parameters:
    ///   - treadmillID: The chosen treadmill, or nil when none is chosen.
    ///   - heartRateMonitorID: The chosen heart rate monitor, or nil when none is chosen.
    init(treadmillID: UUID?, heartRateMonitorID: UUID?) {
        self.treadmillID = treadmillID
        self.heartRateMonitorID = heartRateMonitorID
        super.init()
    }

    // MARK: DeviceLink

    func start() {
        guard central == nil else { return }
        central = CBCentralManager(delegate: self, queue: .main)
    }

    /// Connects to the chosen strap, or looks for it, when wanted. When not wanted, cancels the
    /// connection and forgets the peripheral, keeping its ID, so nothing reconnects to it until it is wanted again.
    ///
    /// Cancelling only ends the Mac's connection. A watch connected to the same strap keeps its own.
    func setStrapWanted(_ wanted: Bool) {
        guard wanted != strapWanted else { return }
        strapWanted = wanted
        if wanted {
            if central?.state == .poweredOn { connectRememberedDevices() }
        } else {
            dropStrap()
            updateScan()
        }
    }

    func send(_ command: ControlCommand) async throws(LinkError) {
        try command.checkSpeed()
        await waitForSendTurn()
        defer { finishSendTurn() }

        let dropsAtStart = treadmillDrops
        do throws(LinkError) {
            for step in session.commands(for: command) {
                // Checked before every step: if the link dropped after "ask for control",
                // the command itself must not go to a stale characteristic or a new connection.
                guard treadmillDrops == dropsAtStart, let treadmill, let controlPoint else { throw .notConnected }
                let result = try await write(step, to: controlPoint, on: treadmill)
                guard result == .success else { throw .rejected(result) }
            }
        } catch {
            // After any failure we can't be sure we still hold control, so the next press asks again.
            // Asking again is harmless: the treadmill accepts it while already in control.
            session.connectionLost()
            throw error
        }
    }

    func startFinding(_ kind: DeviceKind) {
        findingKind = kind
        seenPeripherals = [:]
        updateScan()
    }

    func stopFinding() {
        findingKind = nil
        updateScan()
    }

    func useDevice(_ kind: DeviceKind, id: UUID) {
        switch kind {
        case .treadmill:
            dropTreadmill()
            session = ControlSession()
            treadmillID = id
            connectToChosen(.treadmill, id: id)
        case .heartRateMonitor:
            dropStrap()
            heartRateMonitorID = id
            if strapWanted { connectToChosen(.heartRateMonitor, id: id) }
        }
        details[kind] = nil
        updateScan()
    }

    func forgetDevice(_ kind: DeviceKind) {
        switch kind {
        case .treadmill:
            dropTreadmill()
            session = ControlSession()
            treadmillID = nil
        case .heartRateMonitor:
            dropStrap()
            heartRateMonitorID = nil
        }
        details[kind] = nil
        updateScan()
    }

    func details(of kind: DeviceKind) -> DeviceDetails? {
        details[kind]
    }

    // MARK: Sending

    /// Waits until no other `send` is in progress, so two presses never interleave their writes.
    private func waitForSendTurn() async {
        guard isSending else {
            isSending = true
            return
        }
        await withCheckedContinuation { sendQueue.append($0) }
    }

    /// Hands the turn to the next waiting `send`, if any.
    private func finishSendTurn() {
        if sendQueue.isEmpty {
            isSending = false
        } else {
            sendQueue.removeFirst().resume()
        }
    }

    /// Writes one command and waits for the reply to that opcode, or 3 seconds, or a disconnect.
    private func write(
        _ command: ControlCommand, to characteristic: CBCharacteristic, on peripheral: CBPeripheral
    ) async throws(LinkError) -> ControlResult {
        let bytes = command.bytes
        nextReplyID += 1
        let id = nextReplyID
        let result = await withCheckedContinuation { continuation in
            pendingReply = PendingReply(id: id, opcode: bytes[bytes.startIndex], continuation: continuation)
            details[.treadmill]?.noteSent(bytes, to: characteristic.uuid.uuidString)
            peripheral.writeValue(bytes, for: characteristic, type: .withResponse)
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: Self.replyTimeout)
                self?.finishPendingReply(id: id, with: .failure(.timeout))
            }
        }
        return try result.get()
    }

    /// Resumes the waiting write if it is still the one with `id`.
    private func finishPendingReply(id: Int, with result: Result<ControlResult, LinkError>) {
        guard let pending = pendingReply, pending.id == id else { return }
        pendingReply = nil
        pending.continuation.resume(returning: result)
    }

    private func failPendingReply(with error: LinkError) {
        guard let pending = pendingReply else { return }
        finishPendingReply(id: pending.id, with: .failure(error))
    }

    // MARK: Finding and connecting

    /// Connects to the chosen devices, then scans for whichever is still missing.
    /// The strap is left alone unless it is wanted.
    private func connectRememberedDevices() {
        if treadmill == nil, let treadmillID { connectToChosen(.treadmill, id: treadmillID) }
        if strapWanted, strap == nil, let heartRateMonitorID { connectToChosen(.heartRateMonitor, id: heartRateMonitorID) }
        updateScan()
    }

    /// Scans while finding, or while a chosen device is still missing, and stops otherwise.
    ///
    /// Scans with no service filter, because the treadmill may not advertise its service, so finding also matches
    /// it by name. Chosen devices are recognised by ID.
    /// While finding, every advertisement is reported, not just the first from each device, so signal strength
    /// keeps updating.
    private func updateScan() {
        guard let central, central.state == .poweredOn else { return }
        let wantsScan = findingKind != nil
            || (treadmillID != nil && treadmill == nil)
            || (strapWanted && heartRateMonitorID != nil && strap == nil)
        guard wantsScan else {
            if central.isScanning { central.stopScan() }
            return
        }
        let wantsEverySighting = findingKind != nil
        if central.isScanning {
            guard wantsEverySighting != scanReportsEverySighting else { return }
            central.stopScan()
        }
        central.scanForPeripherals(
            withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: wantsEverySighting]
        )
        scanReportsEverySighting = wantsEverySighting
    }

    /// Connects to the chosen device with `id` as `kind`, if Bluetooth is on and the Mac can find it without scanning:
    /// either it was seen while finding, or the Mac already knows it. Otherwise the scan finds it later.
    private func connectToChosen(_ kind: DeviceKind, id: UUID) {
        guard let central, central.state == .poweredOn,
              let peripheral = seenPeripherals[id] ?? central.retrievePeripherals(withIdentifiers: [id]).first
        else { return }
        adopt(peripheral, as: kind)
    }

    /// Makes `peripheral` the current device of `kind` and connects to it.
    private func adopt(_ peripheral: CBPeripheral, as kind: DeviceKind) {
        switch kind {
        case .treadmill: treadmill = peripheral
        case .heartRateMonitor: strap = peripheral
        }
        peripheral.delegate = self
        central?.connect(peripheral)
    }

    /// Cancels both connections without reconnecting, and reports the ones that were up as dropped.
    private func dropBothDevices() {
        dropTreadmill()
        dropStrap()
    }

    /// Cancels the treadmill's connection, or its wait to connect, without reconnecting, and reports it dropped if it was up.
    private func dropTreadmill() {
        cancelConnection(to: treadmill)
        treadmill = nil
        markTreadmillDisconnected()
    }

    /// Cancels the strap's connection, or its wait to connect, without reconnecting, and reports it dropped if it was up.
    ///
    /// The drop is reported straight away rather than when CoreBluetooth confirms it. By then
    /// `strap` is nil, so the confirmation is ignored and doesn't reconnect.
    private func dropStrap() {
        cancelConnection(to: strap)
        strap = nil
        markStrapDisconnected()
    }

    /// Stops listening to `peripheral` and cancels its connection, or its wait to connect.
    private func cancelConnection(to peripheral: CBPeripheral?) {
        guard let peripheral else { return }
        peripheral.delegate = nil
        if central?.state == .poweredOn { central?.cancelPeripheralConnection(peripheral) }
    }

    /// Reports the strap's drop if it was connected.
    private func markStrapDisconnected() {
        details[.heartRateMonitor]?.isBluetoothConnected = false
        setup[.heartRateMonitor] = nil
        guard strapIsConnected else { return }
        strapIsConnected = false
        onEvent?(.strapDisconnected)
    }

    /// Clears everything tied to the treadmill connection, and reports the drop if it was connected.
    private func markTreadmillDisconnected() {
        details[.treadmill]?.isBluetoothConnected = false
        setup[.treadmill] = nil
        treadmillDrops += 1
        controlPoint = nil
        session.connectionLost()
        failPendingReply(with: .notConnected)
        if treadmillIsConnected {
            treadmillIsConnected = false
            onEvent?(.treadmillDisconnected)
        }
    }

    /// Handles a dropped connection and asks CoreBluetooth to reconnect. It waits as long as it takes.
    private func handleDisconnect(_ peripheral: CBPeripheral) {
        if peripheral.identifier == treadmill?.identifier {
            markTreadmillDisconnected()
            central?.connect(peripheral)
        } else if peripheral.identifier == strap?.identifier {
            markStrapDisconnected()
            central?.connect(peripheral)
        }
    }

    /// Whether `peripheral` is the chosen treadmill or heart rate monitor, or nil if it is neither.
    private func kind(of peripheral: CBPeripheral) -> DeviceKind? {
        if peripheral.identifier == treadmill?.identifier { return .treadmill }
        if peripheral.identifier == strap?.identifier { return .heartRateMonitor }
        return nil
    }

    /// Starts or carries on the device's details for Copy Device Info, and asks for every service it has.
    ///
    /// Every service and characteristic is listed for the report, but only the ones Strider uses
    /// are switched on. Messages from before a reconnect are kept.
    private func startDetails(of peripheral: CBPeripheral, as kind: DeviceKind) {
        var known = details[kind] ?? DeviceDetails()
        if let name = peripheral.name, !name.isEmpty { known.name = name }
        known.isBluetoothConnected = true
        details[kind] = known
        setup[kind] = nil
        peripheral.discoverServices(nil)
    }

    /// Once the services Strider uses have been found and every message it asked for has answered,
    /// reads the treadmill's self-description and lists the characteristics of the other services.
    ///
    /// Waiting keeps the extra requests, which are only for Copy Device Info, from queueing ahead of
    /// the ones that make the device count as connected.
    private func learnTheRestIfReady(of peripheral: CBPeripheral, as kind: DeviceKind) {
        guard let progress = setup[kind], !progress.isDone,
              progress.servicesLeft.isEmpty, progress.subscriptionsLeft.isEmpty
        else { return }
        setup[kind]?.isDone = true
        let services = peripheral.services ?? []
        if kind == .treadmill {
            let fitnessMachine = services.first { $0.uuid == UUIDs.fitnessMachine }
            for characteristic in fitnessMachine?.characteristics ?? []
            where UUIDs.isSelfDescription(characteristic) && characteristic.properties.contains(.read) {
                peripheral.readValue(for: characteristic)
            }
        }
        let used = UUIDs.subscriptions(kind)
        for service in services where used[service.uuid] == nil {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    /// Reports the device's name, if it has one, so the app can remember it.
    private func sendName(of peripheral: CBPeripheral, as kind: DeviceKind) {
        guard let name = peripheral.name, !name.isEmpty else { return }
        onEvent?(.deviceNamed(kind, id: peripheral.identifier, name: name))
    }

    /// Connects again to the remembered device with `id`, if it is still ours and still disconnected.
    private func retryConnect(to id: UUID) {
        guard let central, central.state == .poweredOn,
              let peripheral = [treadmill, strap].compactMap(\.self).first(where: { $0.identifier == id }),
              peripheral.state == .disconnected
        else { return }
        central.connect(peripheral)
    }

    // MARK: Incoming data

    private func handleValue(_ data: Data, from uuid: CBUUID) {
        switch uuid {
        case UUIDs.treadmillData:
            if let reading = try? TreadmillDataParser.parse(data) { onEvent?(.reading(reading)) }
        case UUIDs.machineStatus:
            if let status = try? MachineStatus.parse(data), let event = LinkEvent(status) {
                onEvent?(event)
            }
        case UUIDs.controlPoint:
            // The raw bytes, because an unusual result code is read as "failed", and the code tells
            // which reason the treadmill gave for refusing.
            let bytes = data.map { String(format: "%02x", $0) }.joined(separator: " ")
            Self.commandLog.notice("The treadmill answered \(bytes, privacy: .public)")
            guard let reply = try? ControlReply.parse(data),
                  let pending = pendingReply, pending.opcode == reply.requestOpcode else { return }
            finishPendingReply(id: pending.id, with: .success(reply.result))
        case UUIDs.heartRate:
            if let measurement = try? StrapParser.heartRateMeasurement(data) { handleHeartRate(measurement) }
        case UUIDs.cadence:
            if let cadence = try? StrapParser.cadence(data) { onEvent?(.cadence(cadence.cadencePerMinute)) }
        default:
            break
        }
    }

    /// Passes on the strap's skin contact, if it reports it, and its heart rate unless it says it isn't touching skin.
    ///
    /// Logs once per connection whether the strap reports skin contact at all, so the owner can check in Console.
    private func handleHeartRate(_ measurement: HeartRateMeasurement) {
        if !hasLoggedSensorContactSupport {
            hasLoggedSensorContactSupport = true
            let support = measurement.sensorContact == nil ? "doesn't report" : "reports"
            Self.log.info("The strap \(support, privacy: .public) skin contact.")
        }
        if let isTouching = measurement.sensorContact { onEvent?(.sensorContact(isTouching)) }
        if measurement.sensorContact != false { onEvent?(.heartRate(measurement.beatsPerMinute)) }
    }
}

// MARK: - Delegates

// Both delegate conformances are main-actor isolated (a Swift 6.2 "isolated conformance").
// The central manager runs on the main queue, so CoreBluetooth calls these on the main thread,
// and Swift checks that at run time.

extension BluetoothLink: @MainActor CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let availability: BluetoothAvailability = switch central.state {
        case .poweredOn: .on
        case .poweredOff: .off
        case .unauthorized: .notAllowed
        case .unsupported: .unsupported
        default: .starting
        }
        onEvent?(.bluetooth(availability))
        if availability == .on {
            connectRememberedDevices()
        } else {
            // Bluetooth going away ends every connection. When it comes back,
            // the chosen IDs are used to find the devices again. Devices seen before the drop
            // can't be connected to any more, so they are forgotten too.
            dropBothDevices()
            seenPeripherals = [:]
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? ""
        let services = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []).map(\.uuidString)
        let id = peripheral.identifier
        if let findingKind, findingKind.matches(name: name, advertisedServices: services) {
            seenPeripherals[id] = peripheral
            onEvent?(.deviceSeen(findingKind, id: id, name: name.isEmpty ? nil : name, rssi: RSSI.intValue))
        }
        // Only a device the owner chose is ever connected. Seeing one, even by a treadmill's name, never chooses it.
        if treadmill == nil, id == treadmillID {
            adopt(peripheral, as: .treadmill)
        } else if strapWanted, strap == nil, id == heartRateMonitorID {
            adopt(peripheral, as: .heartRateMonitor)
        }
        updateScan()
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        if peripheral.identifier == treadmill?.identifier {
            sendName(of: peripheral, as: .treadmill)
            startDetails(of: peripheral, as: .treadmill)
        } else if peripheral.identifier == strap?.identifier {
            strapIsConnected = true
            hasLoggedSensorContactSupport = false
            onEvent?(.strapConnected)
            sendName(of: peripheral, as: .heartRateMonitor)
            startDetails(of: peripheral, as: .heartRateMonitor)
        }
    }

    func centralManager(
        _ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: (any Error)?
    ) {
        handleDisconnect(peripheral)
    }

    func centralManager(
        _ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: (any Error)?
    ) {
        let id = peripheral.identifier
        guard id == treadmill?.identifier || id == strap?.identifier else { return }
        // A connect that fails straight away would otherwise retry in a tight loop and drain the battery.
        Task { [weak self] in
            try? await Task.sleep(for: Self.connectRetryDelay)
            self?.retryConnect(to: id)
        }
    }
}

extension BluetoothLink: @MainActor CBPeripheralDelegate {
    /// Lists the services for the report, and asks first for the characteristics of only the ones Strider uses.
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: (any Error)?) {
        guard let kind = kind(of: peripheral) else { return }
        if let error {
            details[kind]?.noteServicesFailed(error.localizedDescription)
            return
        }
        let services = peripheral.services ?? []
        details[kind]?.setServices(services.map(\.uuid.uuidString))
        let used = services.filter { UUIDs.subscriptions(kind)[$0.uuid] != nil }
        setup[kind] = Setup(servicesLeft: Set(used.map(\.uuid)))
        for service in used {
            peripheral.discoverCharacteristics(nil, for: service)
        }
        learnTheRestIfReady(of: peripheral, as: kind)
    }

    /// Lists the characteristics for the report, and switches on the messages Strider uses from a service it uses.
    func peripheral(
        _ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: (any Error)?
    ) {
        guard let kind = kind(of: peripheral) else { return }
        if let error {
            details[kind]?.noteCharacteristicsFailed(ofService: service.uuid.uuidString, reason: error.localizedDescription)
        } else {
            let characteristics = service.characteristics ?? []
            details[kind]?.setCharacteristics(
                characteristics.map {
                    .init(uuid: $0.uuid.uuidString, properties: CharacteristicProperties(rawValue: $0.properties.rawValue))
                },
                ofService: service.uuid.uuidString
            )
        }
        guard setup[kind]?.servicesLeft.remove(service.uuid) != nil else { return }
        let wanted = UUIDs.subscriptions(kind)[service.uuid] ?? []
        for characteristic in service.characteristics ?? [] where wanted.contains(characteristic.uuid) {
            setup[kind]?.subscriptionsLeft.insert(characteristic.uuid)
            // Turns on notifications or indications. This is not a write to the control point.
            peripheral.setNotifyValue(true, for: characteristic)
        }
        learnTheRestIfReady(of: peripheral, as: kind)
    }

    /// Reports the treadmill connected once its readings are switched on, and allows commands only
    /// while the control point's indications are on. Without them no reply arrives, so a command
    /// could act on the belt and still look failed, inviting a second press.
    ///
    /// Once every message Strider asked for has answered, it learns the rest of the device for the report.
    func peripheral(
        _ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: (any Error)?
    ) {
        guard let kind = kind(of: peripheral) else { return }
        defer {
            if setup[kind]?.subscriptionsLeft.remove(characteristic.uuid) != nil {
                learnTheRestIfReady(of: peripheral, as: kind)
            }
        }
        guard kind == .treadmill, characteristic.service?.uuid == UUIDs.fitnessMachine else { return }
        if characteristic.uuid == UUIDs.treadmillData {
            if error == nil, characteristic.isNotifying, !treadmillIsConnected {
                treadmillIsConnected = true
                onEvent?(.treadmillConnected)
            }
            return
        }
        guard characteristic.uuid == UUIDs.controlPoint else { return }
        if error == nil, characteristic.isNotifying {
            controlPoint = characteristic
        } else {
            controlPoint = nil
            failPendingReply(with: .notConnected)
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: (any Error)?
    ) {
        if let error {
            if kind(of: peripheral) == .treadmill, UUIDs.isSelfDescription(characteristic) {
                details[.treadmill]?.noteReadFailed(characteristic.uuid.uuidString, reason: error.localizedDescription)
            }
            return
        }
        guard let data = characteristic.value else { return }
        if let kind = kind(of: peripheral) { details[kind]?.noteReceived(data, from: characteristic.uuid.uuidString) }
        handleValue(data, from: characteristic.uuid)
    }

    func peripheral(
        _ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: (any Error)?
    ) {
        // A failed write gets no reply, so fail the wait now instead of after the timeout.
        guard error != nil, let pending = pendingReply else { return }
        finishPendingReply(id: pending.id, with: .failure(.rejected(.failed)))
    }
}
