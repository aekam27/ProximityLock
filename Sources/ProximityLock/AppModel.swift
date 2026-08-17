import AppKit
import Foundation

@MainActor
final class AppModel: ObservableObject {
    private enum DefaultsKey {
        static let selectedDevice = "selectedDevice"
        static let threshold = "threshold"
        static let graceSeconds = "graceSeconds"
        static let isArmed = "isArmed"
        static let deviceProfiles = "deviceProfiles.v2"
    }

    @Published private(set) var devices: [TrackedDevice] = []
    @Published private(set) var phase: MonitorPhase = .disarmed
    @Published private(set) var bluetoothStateText = "Checking Bluetooth…"
    @Published private(set) var hasAccessibilityPermission = false
    @Published private(set) var launchAtLogin = false
    @Published private(set) var isScanning = false
    @Published private(set) var isSessionActive = true
    @Published private(set) var currentSignal = SignalReading.missing()
    @Published var errorMessage: String?

    @Published var selectedDevice: TrackedDevice? {
        didSet {
            persistSelectedDevice()
            scanner.setTrackedDevice(selectedDevice)
            scanner.setMonitoringEnabled(isArmed || isCalibrationPresented)
            applyProfileForSelectedDevice()
            engine.reset()
            currentSignal = .missing()
            lastLockAttempt = nil
            scheduleNextTick(after: 0.05)
        }
    }

    @Published var threshold: Double {
        didSet { persistCurrentProfile() }
    }

    @Published var graceSeconds: Double {
        didSet { persistCurrentProfile() }
    }

    @Published private(set) var isArmed: Bool {
        didSet { defaults.set(isArmed, forKey: DefaultsKey.isArmed) }
    }

    @Published var isCalibrationPresented = false
    @Published private(set) var calibrationStage: CalibrationStage = .introduction
    @Published private(set) var calibrationProgress = 0.0
    @Published private(set) var calibrationLiveRSSI: Int?
    @Published private(set) var calibrationRecommendation: CalibrationRecommendation?

    private let defaults: UserDefaults
    private let scanner: BluetoothScanner
    private var profiles: [String: DeviceProfile]
    private var isApplyingProfile = false
    private var engine = MonitoringEngine()
    private var timer: Timer?
    private var lastLockAttempt: Date?
    private var workspaceObservers: [NSObjectProtocol] = []

    private var nearCalibrationSamples: [Int] = []
    private var boundaryCalibrationSamples: [Int] = []
    private var calibrationEndsAt: Date?
    private var lastCalibrationSampleCount = -1
    private var nearCalibrationRSSI: Int?

    init(defaults: UserDefaults = .standard, scanner: BluetoothScanner = BluetoothScanner()) {
        self.defaults = defaults
        self.scanner = scanner
        let decodedProfiles = (defaults.data(forKey: DefaultsKey.deviceProfiles)
            .flatMap { try? JSONDecoder().decode([String: DeviceProfile].self, from: $0) }) ?? [:]
        profiles = decodedProfiles

        let initialDevice: TrackedDevice?
        if let data = defaults.data(forKey: DefaultsKey.selectedDevice),
           let decoded = try? JSONDecoder().decode(TrackedDevice.self, from: data) {
            initialDevice = decoded
        } else {
            initialDevice = nil
        }
        selectedDevice = initialDevice

        let legacyProfile = DeviceProfile(
            threshold: defaults.object(forKey: DefaultsKey.threshold) == nil
                ? DeviceProfile.standard.threshold
                : defaults.double(forKey: DefaultsKey.threshold),
            graceSeconds: defaults.object(forKey: DefaultsKey.graceSeconds) == nil
                ? DeviceProfile.standard.graceSeconds
                : defaults.double(forKey: DefaultsKey.graceSeconds),
            nearRSSI: nil,
            boundaryRSSI: nil,
            calibratedAt: nil
        )
        let initialProfile = initialDevice.flatMap { decodedProfiles[$0.id] } ?? legacyProfile
        threshold = initialProfile.threshold
        graceSeconds = initialProfile.graceSeconds
        isArmed = defaults.bool(forKey: DefaultsKey.isArmed)

        scanner.onDevicesChanged = { [weak self] in
            self?.refreshDevices()
        }
        scanner.onBluetoothStateChanged = { [weak self] in
            self?.refreshBluetoothState()
        }
        scanner.onScanStateChanged = { [weak self] in
            self?.refreshScanState()
        }
        scanner.setTrackedDevice(selectedDevice)

        refreshDevices()
        refreshBluetoothState()
        refreshPermissions()
        if isArmed && !hasAccessibilityPermission {
            isArmed = false
        }
        scanner.setMonitoringEnabled(isArmed)
        registerWorkspaceObservers()
        scheduleNextTick(after: 0.1)
    }

    deinit {
        timer?.invalidate()
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach(center.removeObserver)
    }

    var selectedDeviceID: String {
        selectedDevice?.id ?? ""
    }

    var menuBarSymbol: String {
        phase.symbol
    }

    var signalQuality: SignalQuality {
        SignalQuality.from(currentSignal)
    }

    var currentRSSI: Int? {
        currentSignal.rssi
    }

    var currentProfileIsCalibrated: Bool {
        guard let selectedDevice else { return false }
        return profiles[selectedDevice.id]?.isCalibrated == true
    }

    var canStartProtection: Bool {
        selectedDevice != nil && scanner.isPoweredOn && hasAccessibilityPermission
    }

    var statusDetail: String {
        switch phase {
        case .disarmed:
            if selectedDevice == nil { return "Choose a device to begin" }
            if !hasAccessibilityPermission { return "Grant lock permission to finish setup" }
            return "Ready to start"
        case .paused:
            return "Radio monitoring resumes safely after you unlock"
        case .waitingForDevice:
            return "Bring \(selectedDevice?.name ?? "the device") nearby to activate protection"
        case .safe(let rssi):
            return rssi.map { "Filtered signal \($0) dBm • \(signalQuality.rawValue)" }
                ?? "Connected • distance signal unavailable"
        case .warning(let rssi, let remaining):
            let signal = rssi.map { "Signal \($0) dBm. " } ?? "Device not detected. "
            return "\(signal)Locking in \(remaining)s"
        case .lockedUntilReturn:
            return "This absence has been handled; protection resets after return"
        }
    }

    var calibrationDeviceName: String {
        selectedDevice?.name ?? "your device"
    }

    func selectDevice(id: String) {
        if isArmed {
            isArmed = false
            scanner.setMonitoringEnabled(isCalibrationPresented)
        }
        selectedDevice = devices.first(where: { $0.id == id })
    }

    func refreshDevices() {
        devices = scanner.availableDevices(selectedDevice: selectedDevice)
        refreshScanState()
    }

    func manualRefresh() {
        scanner.refresh()
        refreshDevices()
        scheduleNextTick(after: 0.05)
    }

    func openBluetoothSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") else { return }
        NSWorkspace.shared.open(url)
    }

    func setArmed(_ armed: Bool) {
        if armed {
            guard selectedDevice != nil else {
                errorMessage = "Choose a Bluetooth device before starting protection."
                return
            }
            guard scanner.isPoweredOn else {
                errorMessage = "Turn on Bluetooth and allow Bluetooth access before starting protection."
                return
            }
            guard hasAccessibilityPermission else {
                _ = LockController.requestAccessibilityPermission()
                refreshPermissions()
                errorMessage = "Allow Proximity Lock in System Settings → Privacy & Security → Accessibility, then start protection."
                return
            }
        }

        isArmed = armed
        scanner.setMonitoringEnabled(armed || isCalibrationPresented)
        engine.reset()
        lastLockAttempt = nil
        errorMessage = nil
        evaluateNow()
        scheduleNextTick(after: armed ? 0.25 : nil)
    }

    func requestAccessibilityPermission() {
        _ = LockController.requestAccessibilityPermission()
        refreshPermissions()
        scheduleNextTick(after: 0.5)
    }

    func openAccessibilitySettings() {
        LockController.openAccessibilitySettings()
    }

    func testLock() {
        if LockController.lockScreen() {
            errorMessage = nil
        } else {
            errorMessage = "Allow Proximity Lock in System Settings → Privacy & Security → Accessibility, then try again."
        }
        refreshPermissions()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLoginController.setEnabled(enabled)
            launchAtLogin = LaunchAtLoginController.isEnabled
            errorMessage = nil
        } catch {
            launchAtLogin = LaunchAtLoginController.isEnabled
            errorMessage = "Could not update Launch at Login: \(error.localizedDescription)"
        }
    }

    // MARK: - Guided calibration

    func beginCalibration() {
        guard selectedDevice != nil else {
            errorMessage = "Choose a device before calibrating."
            return
        }
        if isArmed { setArmed(false) }
        calibrationStage = .introduction
        calibrationProgress = 0
        calibrationLiveRSSI = currentSignal.rssi
        calibrationRecommendation = nil
        nearCalibrationSamples.removeAll(keepingCapacity: true)
        boundaryCalibrationSamples.removeAll(keepingCapacity: true)
        nearCalibrationRSSI = nil
        isCalibrationPresented = true
        scanner.setMonitoringEnabled(true)
        scheduleNextTick(after: 0.1)
    }

    func startNearCalibration() {
        guard currentSignal.rssi != nil else {
            calibrationStage = .failed("No live distance signal is available. Make sure the device is connected or actively advertising BLE.")
            return
        }
        nearCalibrationSamples.removeAll(keepingCapacity: true)
        calibrationEndsAt = Date().addingTimeInterval(8)
        lastCalibrationSampleCount = currentSignal.sampleCount
        calibrationProgress = 0
        calibrationStage = .measuringNear
        scheduleNextTick(after: 0.1)
    }

    func startBoundaryCalibration() {
        guard nearCalibrationRSSI != nil else {
            calibrationStage = .failed("The nearby measurement was not completed. Please start again.")
            return
        }
        boundaryCalibrationSamples.removeAll(keepingCapacity: true)
        calibrationEndsAt = Date().addingTimeInterval(10)
        lastCalibrationSampleCount = currentSignal.sampleCount
        calibrationProgress = 0
        calibrationStage = .measuringBoundary
        scheduleNextTick(after: 0.1)
    }

    func applyCalibration() {
        guard let recommendation = calibrationRecommendation,
              let selectedDevice else { return }
        isApplyingProfile = true
        threshold = Double(recommendation.recommendedThreshold)
        isApplyingProfile = false

        var profile = profiles[selectedDevice.id] ?? .standard
        profile.threshold = threshold
        profile.graceSeconds = graceSeconds
        profile.nearRSSI = recommendation.nearRSSI
        profile.boundaryRSSI = recommendation.boundaryRSSI
        profile.calibratedAt = Date()
        profiles[selectedDevice.id] = profile
        persistProfiles()
        isCalibrationPresented = false
        scanner.setMonitoringEnabled(isArmed)
        scheduleNextTick(after: 0.1)
    }

    func retryCalibration() {
        calibrationStage = .introduction
        calibrationProgress = 0
        calibrationRecommendation = nil
        nearCalibrationSamples.removeAll(keepingCapacity: true)
        boundaryCalibrationSamples.removeAll(keepingCapacity: true)
        nearCalibrationRSSI = nil
    }

    func cancelCalibration() {
        isCalibrationPresented = false
        scanner.setMonitoringEnabled(isArmed)
        calibrationStage = .introduction
        calibrationProgress = 0
        scheduleNextTick()
    }

    // MARK: - Monitoring

    private func tick() {
        refreshPermissions()
        refreshBluetoothState()
        evaluateNow()
        scheduleNextTick()
    }

    private func evaluateNow() {
        guard isSessionActive else {
            phase = isArmed ? .paused : .disarmed
            return
        }
        guard let selectedDevice else {
            currentSignal = .missing()
            phase = .disarmed
            return
        }

        let reading = scanner.reading(for: selectedDevice)
        currentSignal = reading
        advanceCalibration(with: reading)

        let decision = engine.evaluate(
            armed: isArmed,
            reading: reading,
            at: Date(),
            threshold: Int(threshold.rounded()),
            graceSeconds: graceSeconds
        )
        phase = decision.phase

        if decision.shouldLock {
            attemptAutomaticLock()
        }
    }

    private func attemptAutomaticLock() {
        if let lastLockAttempt, Date().timeIntervalSince(lastLockAttempt) < 10 {
            return
        }
        lastLockAttempt = Date()

        if LockController.lockScreen() {
            engine.markLockSucceeded()
            phase = .lockedUntilReturn
            errorMessage = nil
        } else {
            errorMessage = "Lock permission is missing. Allow Proximity Lock in Accessibility settings."
        }
    }

    private func advanceCalibration(with reading: SignalReading) {
        calibrationLiveRSSI = reading.rssi
        guard isCalibrationPresented,
              let calibrationEndsAt else { return }

        let duration: TimeInterval
        switch calibrationStage {
        case .measuringNear: duration = 8
        case .measuringBoundary: duration = 10
        default: return
        }

        if let rssi = reading.rssi,
           reading.sampleCount != lastCalibrationSampleCount {
            lastCalibrationSampleCount = reading.sampleCount
            if calibrationStage == .measuringNear {
                nearCalibrationSamples.append(rssi)
            } else {
                boundaryCalibrationSamples.append(rssi)
            }
        }

        let remaining = max(0, calibrationEndsAt.timeIntervalSinceNow)
        calibrationProgress = min(1, max(0, 1 - remaining / duration))
        guard remaining <= 0 else { return }

        if calibrationStage == .measuringNear {
            guard nearCalibrationSamples.count >= 3 else {
                calibrationStage = .failed("Not enough signal updates arrived. Keep the device connected, then retry.")
                return
            }
            nearCalibrationRSSI = Int(RobustRSSIFilter.median(nearCalibrationSamples.map(Double.init)).rounded())
            calibrationStage = .moveToBoundary
        } else {
            guard let result = CalibrationAnalyzer.analyze(
                nearSamples: nearCalibrationSamples,
                boundarySamples: boundaryCalibrationSamples
            ) else {
                calibrationStage = .failed("Not enough boundary signal updates arrived. Keep the device visible and retry.")
                return
            }
            calibrationRecommendation = result
            calibrationStage = .result
        }
        self.calibrationEndsAt = nil
    }

    private func scheduleNextTick(after override: TimeInterval? = nil) {
        timer?.invalidate()
        let interval = override ?? preferredTickInterval
        let newTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.tick()
            }
        }
        newTimer.tolerance = min(0.35, interval * 0.15)
        timer = newTimer
    }

    private var preferredTickInterval: TimeInterval {
        guard isSessionActive else { return 8 }
        if calibrationStage == .measuringNear || calibrationStage == .measuringBoundary { return 0.5 }
        if isArmed { return 1 }
        if isCalibrationPresented { return 1 }
        return selectedDevice == nil ? 6 : 2
    }

    // MARK: - Session and persistence

    private func registerWorkspaceObservers() {
        let center = NSWorkspace.shared.notificationCenter
        let pauseNames: [Notification.Name] = [
            NSWorkspace.sessionDidResignActiveNotification,
            NSWorkspace.willSleepNotification
        ]
        let resumeNames: [Notification.Name] = [
            NSWorkspace.sessionDidBecomeActiveNotification,
            NSWorkspace.didWakeNotification
        ]

        for name in pauseNames {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.pauseForInactiveSession() }
            })
        }
        for name in resumeNames {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.resumeActiveSession() }
            })
        }
    }

    private func pauseForInactiveSession() {
        isSessionActive = false
        scanner.setSessionActive(false)
        engine.reset()
        phase = isArmed ? .paused : .disarmed
        scheduleNextTick()
    }

    private func resumeActiveSession() {
        isSessionActive = true
        scanner.setSessionActive(true)
        scanner.setTrackedDevice(selectedDevice)
        scanner.setMonitoringEnabled(isArmed || isCalibrationPresented)
        engine.reset()
        lastLockAttempt = nil
        currentSignal = .missing()
        scheduleNextTick(after: 1)
    }

    private func applyProfileForSelectedDevice() {
        isApplyingProfile = true
        let profile = selectedDevice.flatMap { profiles[$0.id] } ?? .standard
        threshold = profile.threshold
        graceSeconds = profile.graceSeconds
        isApplyingProfile = false
    }

    private func persistCurrentProfile() {
        guard !isApplyingProfile, let selectedDevice else { return }
        var profile = profiles[selectedDevice.id] ?? .standard
        profile.threshold = threshold
        profile.graceSeconds = graceSeconds
        profiles[selectedDevice.id] = profile
        persistProfiles()
        defaults.set(threshold, forKey: DefaultsKey.threshold)
        defaults.set(graceSeconds, forKey: DefaultsKey.graceSeconds)
    }

    private func persistProfiles() {
        guard let data = try? JSONEncoder().encode(profiles) else { return }
        defaults.set(data, forKey: DefaultsKey.deviceProfiles)
    }

    private func persistSelectedDevice() {
        guard let selectedDevice,
              let data = try? JSONEncoder().encode(selectedDevice) else {
            defaults.removeObject(forKey: DefaultsKey.selectedDevice)
            return
        }
        defaults.set(data, forKey: DefaultsKey.selectedDevice)
    }

    private func refreshPermissions() {
        hasAccessibilityPermission = LockController.hasAccessibilityPermission
        launchAtLogin = LaunchAtLoginController.isEnabled
    }

    private func refreshBluetoothState() {
        bluetoothStateText = scanner.bluetoothStateText
        refreshScanState()
    }

    private func refreshScanState() {
        isScanning = scanner.isScanning
    }
}
