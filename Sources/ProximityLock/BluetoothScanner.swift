import CoreBluetooth
import Foundation
import IOBluetooth

protocol DeviceScanning: AnyObject {
    var onDevicesChanged: (() -> Void)? { get set }
    var onBluetoothStateChanged: (() -> Void)? { get set }
    var onScanStateChanged: (() -> Void)? { get set }
    var bluetoothStateText: String { get }
    var isPoweredOn: Bool { get }
    var isScanning: Bool { get }
    func setTrackedDevice(_ device: TrackedDevice?)
    func setSessionActive(_ active: Bool)
    func setMonitoringEnabled(_ enabled: Bool)
    func discardReadings()
    func refresh()
    func availableDevices(selectedDevice: TrackedDevice?) -> [TrackedDevice]
    func reading(for device: TrackedDevice) -> SignalReading
}

final class BluetoothScanner: NSObject, CBCentralManagerDelegate, DeviceScanning {
    struct BLEObservation {
        var device: TrackedDevice
        var lastSeen: Date
        var filter: RobustRSSIFilter
        var transmitPower: Int?
    }

    var onDevicesChanged: (() -> Void)?
    var onBluetoothStateChanged: (() -> Void)?
    var onScanStateChanged: (() -> Void)?

    private var central: CBCentralManager!
    private var observations: [UUID: BLEObservation] = [:]
    private var classicFilters: [String: RobustRSSIFilter] = [:]
    private var trackedDevice: TrackedDevice?
    private var stopScanWorkItem: DispatchWorkItem?
    private var scanAllowsDuplicates = false
    private var sessionIsActive = true
    private var monitoringEnabled = false

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: nil)
    }

    var bluetoothStateText: String {
        guard central != nil else { return "Starting…" }
        switch central.state {
        case .poweredOn: return "Bluetooth on"
        case .poweredOff: return "Bluetooth is off"
        case .unauthorized: return "Bluetooth permission denied"
        case .unsupported: return "Bluetooth unavailable"
        case .resetting: return "Bluetooth resetting…"
        case .unknown: return "Checking Bluetooth…"
        @unknown default: return "Bluetooth state unknown"
        }
    }

    var isPoweredOn: Bool {
        central?.state == .poweredOn
    }

    var isScanning: Bool {
        central?.isScanning == true
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn {
            updateScanningMode()
        } else {
            discardReadings()
            stopScanWorkItem?.cancel()
            stopScanning()
        }
        onBluetoothStateChanged?()
        onDevicesChanged?()
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        // Core Bluetooth uses 127 when no meaningful RSSI is available.
        guard sessionIsActive, isPoweredOn, RobustRSSIFilter.isValid(RSSI.intValue) else { return }

        let advertisedName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let suffix = peripheral.identifier.uuidString.suffix(4)
        let displayName = advertisedName ?? peripheral.name ?? "Unnamed BLE device \(suffix)"
        let descriptor = TrackedDevice(
            id: "ble:\(peripheral.identifier.uuidString)",
            name: displayName,
            kind: .nearbyBLE
        )
        let transmitPower = (advertisementData[CBAdvertisementDataTxPowerLevelKey] as? NSNumber)?.intValue
        let now = Date()
        let isNewOrRenamed = observations[peripheral.identifier]?.device != descriptor

        if var existing = observations[peripheral.identifier] {
            existing.lastSeen = now
            existing.device = descriptor
            existing.transmitPower = transmitPower ?? existing.transmitPower
            existing.filter.addAdvertisement(RSSI.intValue, at: now)
            observations[peripheral.identifier] = existing
        } else {
            var filter = RobustRSSIFilter()
            filter.addAdvertisement(RSSI.intValue, at: now)
            observations[peripheral.identifier] = BLEObservation(
                device: descriptor,
                lastSeen: now,
                filter: filter,
                transmitPower: transmitPower
            )
        }

        // Signal readings are consumed by the adaptive monitor timer. Rebuild
        // the picker only for an actual list/name change.
        if isNewOrRenamed {
            onDevicesChanged?()
        }
    }

    func setTrackedDevice(_ device: TrackedDevice?) {
        if trackedDevice?.id != device?.id {
            if let oldID = trackedDevice?.id {
                classicFilters[oldID] = nil
            }
        }
        trackedDevice = device
        updateScanningMode()
    }

    func discardReadings() {
        classicFilters.removeAll()
        // Retain names for the picker, but a discovery snapshot cannot arm a new session.
        for key in Array(observations.keys) {
            observations[key]?.filter.reset()
        }
    }

    func setSessionActive(_ active: Bool) {
        sessionIsActive = active
        updateScanningMode()
    }

    func setMonitoringEnabled(_ enabled: Bool) {
        monitoringEnabled = enabled
        updateScanningMode()
    }

    func refresh() {
        observations = observations.filter { Date().timeIntervalSince($0.value.lastSeen) < 60 }
        updateScanningMode()
        onDevicesChanged?()
    }

    func availableDevices(selectedDevice: TrackedDevice?) -> [TrackedDevice] {
        let paired = (IOBluetoothDevice.pairedDevices() ?? []).compactMap { value -> TrackedDevice? in
            guard let bluetoothDevice = value as? IOBluetoothDevice,
                  let address = bluetoothDevice.addressString else { return nil }
            return TrackedDevice(
                id: "classic:\(address)",
                name: bluetoothDevice.nameOrAddress ?? address,
                kind: .pairedBluetooth
            )
        }

        let cutoff = Date().addingTimeInterval(-45)
        var nearby = observations.values
            .filter { $0.lastSeen >= cutoff }
            .map(\.device)

        if let selectedDevice,
           !paired.contains(where: { $0.id == selectedDevice.id }),
           !nearby.contains(where: { $0.id == selectedDevice.id }) {
            nearby.append(selectedDevice)
        }

        return (paired + nearby).sorted {
            if $0.kind != $1.kind { return $0.kind.rawValue < $1.kind.rawValue }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    func reading(for device: TrackedDevice) -> SignalReading {
        guard sessionIsActive, isPoweredOn else { return .missing() }

        switch device.kind {
        case .pairedBluetooth:
            return classicReading(for: device)
        case .nearbyBLE:
            return bleReading(for: device)
        }
    }

    private func classicReading(for device: TrackedDevice) -> SignalReading {
        let address = String(device.id.dropFirst("classic:".count))
        guard let bluetoothDevice = IOBluetoothDevice(addressString: address),
              bluetoothDevice.isConnected() else {
            classicFilters[device.id] = nil
            return .missing()
        }

        let rawValue = Int(bluetoothDevice.rawRSSI())
        guard RobustRSSIFilter.isValid(rawValue) else {
            return .present(
                rssi: nil,
                confidence: 1,
                sampleCount: classicFilters[device.id]?.totalSampleCount ?? 0
            )
        }

        var filter = classicFilters[device.id] ?? RobustRSSIFilter()
        let estimate = filter.add(rawValue)
        classicFilters[device.id] = filter
        return .present(
            rssi: estimate?.filtered ?? rawValue,
            rawRSSI: rawValue,
            confidence: estimate?.confidence ?? 0.2,
            sampleCount: estimate?.totalSampleCount ?? 1,
            expectedInterval: estimate?.expectedInterval
        )
    }

    private func bleReading(for device: TrackedDevice) -> SignalReading {
        let idText = String(device.id.dropFirst("ble:".count))
        guard let uuid = UUID(uuidString: idText),
              let observation = observations[uuid] else { return .missing() }
        return observation.filter.advertisementReading(at: Date())
    }

    private func updateScanningMode() {
        guard central?.state == .poweredOn, sessionIsActive else {
            stopScanWorkItem?.cancel()
            stopScanning()
            return
        }
        stopScanWorkItem?.cancel()

        if trackedDevice?.kind == .nearbyBLE, monitoringEnabled {
            startScanning(allowDuplicates: true)
        } else {
            startDiscoveryWindow()
        }
    }

    private func startScanning(allowDuplicates: Bool) {
        guard central.state == .poweredOn, sessionIsActive else { return }
        if central.isScanning, scanAllowsDuplicates == allowDuplicates { return }
        if central.isScanning { central.stopScan() }
        scanAllowsDuplicates = allowDuplicates
        central.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: allowDuplicates]
        )
        onScanStateChanged?()
    }

    private func stopScanning() {
        guard central?.isScanning == true else { return }
        central.stopScan()
        onScanStateChanged?()
    }

    private func startDiscoveryWindow() {
        guard central?.state == .poweredOn, sessionIsActive else { return }
        stopScanWorkItem?.cancel()
        startScanning(allowDuplicates: false)

        let workItem = DispatchWorkItem { [weak self] in
            guard let self,
                  !(self.trackedDevice?.kind == .nearbyBLE && self.monitoringEnabled) else { return }
            self.stopScanning()
        }
        stopScanWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: workItem)
    }
}
