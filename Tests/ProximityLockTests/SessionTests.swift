import AppKit
import SwiftUI
import XCTest
@testable import ProximityLock

private final class TestScanner: DeviceScanning {
    var onDevicesChanged: (() -> Void)?
    var onBluetoothStateChanged: (() -> Void)?
    var onScanStateChanged: (() -> Void)?
    var isPoweredOn = true
    var bluetoothStateText: String { isPoweredOn ? "Bluetooth on" : "Bluetooth is off" }
    var isScanning = true
    var current: SignalReading = .missing()
    var active = true
    var monitoring = false
    let devices = [
        TrackedDevice(id: "ble:demo", name: "Desk beacon", kind: .nearbyBLE),
        TrackedDevice(id: "classic:demo", name: "Demo headset", kind: .pairedBluetooth)
    ]

    func setTrackedDevice(_ device: TrackedDevice?) {}
    func setSessionActive(_ active: Bool) { self.active = active }
    func setMonitoringEnabled(_ enabled: Bool) { monitoring = enabled }
    func discardReadings() { current = .missing() }
    func refresh() { onDevicesChanged?() }
    func availableDevices(selectedDevice: TrackedDevice?) -> [TrackedDevice] { devices }
    func reading(for device: TrackedDevice) -> SignalReading { current }
}

@MainActor
private final class Session {
    let store: UserDefaults
    let scanner = TestScanner()
    var sends = 0
    var allowed = false
    var succeeds = true
    let id = "test." + UUID().uuidString
    lazy var model = makeModel()
    init() { store = UserDefaults(suiteName: id)! }
    deinit { store.removePersistentDomain(forName: id) }

    func makeModel() -> AppModel {
        AppModel(defaults: store, scanner: scanner, automaticUpdates: false, canSendLock: { [unowned self] in
            self.allowed
        }, sendLock: { [unowned self] in
            self.sends += 1
            return self.succeeds
        })
    }

    func prepare(armed: Bool = false) {
        allowed = armed
        model.selectDevice(id: scanner.devices[0].id)
        model.graceSeconds = 5
        if armed { model.setArmed(true) }
        else { model.setPractice(true) }
    }

    func sample(_ second: Int, _ value: Int?, count: Int = 1) {
        scanner.current = value.map { .present(rssi: $0, rawRSSI: $0, sampleCount: count) } ?? .missing()
        model.evaluateNow(at: Date(timeIntervalSince1970: Double(second)))
    }

    func calibrate(boundary: Int) {
        model.selectDevice(id: scanner.devices[0].id)
        sample(0, -52)
        model.beginCalibration()
        model.startNearCalibration(at: Date(timeIntervalSince1970: 0))
        for i in 1...8 { sample(i, -52, count: i + 1) }
        model.startBoundaryCalibration(at: Date(timeIntervalSince1970: 9))
        for i in 10...19 { sample(i, boundary, count: i + 1) }
    }
}

final class SessionTests: XCTestCase {
    @MainActor func testPracticeNeverSendsALockAndDoesNotPersist() async {
        let s = Session()
        s.prepare()
        XCTAssertTrue(s.model.isPracticing)
        XCTAssertTrue(s.scanner.monitoring)
        XCTAssertFalse(s.model.isArmed)
        s.model.setArmed(true)
        s.model.testLock()
        s.sample(0, -58)
        s.sample(1, nil)
        s.sample(5, nil)
        XCTAssertEqual(s.model.phase, .warning(rssi: nil, remainingSeconds: 1))
        s.sample(6, nil)
        s.sample(16, nil)
        XCTAssertEqual(s.model.practiceCount, 1)
        XCTAssertEqual(s.model.statusTitle, "Practice · Would lock now")
        s.sample(17, -60)
        s.sample(18, nil)
        s.sample(23, nil)
        XCTAssertEqual(s.model.practiceCount, 2)
        XCTAssertEqual(s.sends, 0)
        s.model.setPractice(false)
        XCTAssertEqual(s.model.phase, .disarmed)
        XCTAssertFalse(s.scanner.monitoring)
        let reopened = s.makeModel()
        XCTAssertFalse(reopened.isPracticing)
        XCTAssertFalse(reopened.isArmed)
    }

    @MainActor func testArmedModeRejectsPracticeAndSendsOncePerAbsence() async {
        let s = Session()
        s.prepare(armed: true)
        s.model.setPractice(true)
        XCTAssertTrue(s.model.isArmed)
        XCTAssertFalse(s.model.isPracticing)
        s.sample(0, -60)
        s.sample(1, nil)
        s.sample(6, nil)
        s.sample(30, nil)
        XCTAssertEqual(s.sends, 1)
        XCTAssertEqual(s.model.practiceCount, 0)
        s.model.setArmed(false)
        s.sample(31, -60)
        s.model.setArmed(true)
        XCTAssertEqual(s.model.phase, .waitingForDevice)
        s.sample(50, nil)
        XCTAssertEqual(s.sends, 1)
    }

    @MainActor func testRelaunchRequiresFreshReadingsAndLockPermission() async {
        let s = Session()
        s.prepare(armed: true)
        s.sample(0, -55)
        let reopened = s.makeModel()
        XCTAssertTrue(reopened.isArmed)
        XCTAssertEqual(reopened.phase, .waitingForDevice)
        reopened.evaluateNow()
        XCTAssertEqual(reopened.phase, .waitingForDevice)
        s.allowed = false
        let denied = s.makeModel()
        XCTAssertFalse(denied.isArmed)
        XCTAssertFalse(s.scanner.monitoring)
        XCTAssertEqual(s.sends, 0)
    }

    @MainActor func testWakeDuringInactiveSessionStillWaitsForFreshProximity() async {
        let s = Session()
        s.prepare(armed: true)
        s.sample(0, -56)
        s.sample(1, nil)
        s.model.setPaused(true, for: .sleeping)
        s.model.setPaused(true, for: .inactive)
        s.model.setPaused(false, for: .sleeping)
        XCTAssertFalse(s.scanner.active)
        XCTAssertEqual(s.model.phase, .paused)
        s.sample(50, -55)
        s.model.setPaused(false, for: .inactive)
        XCTAssertTrue(s.scanner.active)
        s.model.evaluateNow()
        XCTAssertEqual(s.model.phase, .waitingForDevice)
        s.sample(55, -90)
        s.sample(63, nil)
        XCTAssertEqual(s.sends, 0)
        s.sample(64, -65)
        s.sample(65, nil)
        s.sample(70, nil)
        XCTAssertEqual(s.sends, 1)
    }

    @MainActor func testDeviceSwitchStopsPracticeAndRestoresProfile() async {
        let s = Session()
        s.prepare()
        s.model.threshold = -83
        s.sample(0,-53)
        s.model.selectDevice(id: s.scanner.devices[1].id)
        XCTAssertFalse(s.model.isPracticing)
        XCTAssertEqual(s.model.phase, .disarmed)
        XCTAssertEqual(s.model.threshold, -78)
        s.model.selectDevice(id: s.scanner.devices[0].id)
        XCTAssertEqual(s.model.threshold, -83)
        XCTAssertEqual(s.model.graceSeconds, 5)
    }

    @MainActor func testConsecutiveLockFailuresAreThrottled() async {
        let s = Session()
        s.prepare(armed: true)
        s.succeeds = false
        s.sample(0, -54)
        s.sample(1, nil)
        s.sample(6, nil)
        s.sample(15, nil)
        XCTAssertEqual(s.sends, 1)
        XCTAssertNotNil(s.model.errorMessage)
        s.succeeds = true
        s.sample(16, nil)
        XCTAssertEqual(s.sends, 2)
        XCTAssertNil(s.model.errorMessage)
    }

    @MainActor func testPracticeRequiresADiscoverableDevice() async {
        let s = Session()
        s.model.setPractice(true)
        XCTAssertFalse(s.model.isPracticing)
        s.scanner.isPoweredOn = false
        s.prepare()
        XCTAssertFalse(s.model.isPracticing)
        XCTAssertNotNil(s.model.errorMessage)
    }

    @MainActor func testCalibrationRequiresDistinctUpdates() async {
        let s = Session()
        s.model.selectDevice(id: s.scanner.devices[0].id)
        s.sample(0,-55)
        s.model.beginCalibration()
        s.model.startNearCalibration(at: Date(timeIntervalSince1970: 0))
        for i in 1...8 { s.sample(i,-55,count: 2) }
        guard case .failed = s.model.calibrationStage else { return XCTFail("Repeated sample counted twice") }
        XCTAssertNil(s.model.calibrationRecommendation)
    }

    @MainActor func testCalibrationRejectsReversedWeakAndUnreachableBoundaries() async {
        for value in [-48, -55, -99] {
            let s = Session()
            s.calibrate(boundary: value)
            guard case .failed = s.model.calibrationStage else { return XCTFail("Accepted \(value)") }
            s.model.applyCalibration()
            XCTAssertEqual(s.model.threshold,-78)
            XCTAssertFalse(s.model.currentProfileIsCalibrated)
        }
    }

    @MainActor func testValidCalibrationPersistsOnThisDeviceOnly() async {
        let s = Session()
        s.calibrate(boundary: -72)
        XCTAssertEqual(s.model.calibrationStage, .result)
        s.model.applyCalibration()
        XCTAssertTrue(s.model.currentProfileIsCalibrated)
        XCTAssertEqual(s.model.threshold,-75)
        XCTAssertEqual(s.makeModel().threshold,-75)
        s.model.selectDevice(id:s.scanner.devices[1].id)
        XCTAssertFalse(s.model.currentProfileIsCalibrated)
    }

    @MainActor func testInterruptedCalibrationCannotApplyItsOldRecommendation() async {
        let s = Session()
        s.calibrate(boundary: -76)
        s.model.setPaused(true, for: .sleeping)
        s.model.setPaused(false, for: .sleeping)
        s.model.applyCalibration()
        XCTAssertFalse(s.model.currentProfileIsCalibrated)
        XCTAssertNil(s.model.calibrationRecommendation)
        s.model.cancelCalibration()
        XCTAssertFalse(s.scanner.monitoring)
    }
}


extension SessionTests {
    /// Set PROXIMITY_SCREENSHOTS to a directory to save synthetic views during local QA.
    @MainActor func testPracticeViewsRenderWithFictionalData() async throws {
        _ = NSApplication.shared
        let s = Session()
        s.prepare()
        s.sample(0, -54)
        s.sample(1, -88)
        s.sample(3, -89)
        XCTAssertEqual(s.model.phase, .warning(rssi: -89, remainingSeconds: 3))
        try render(SettingsView(model: s.model), size: CGSize(width: 620, height: 830), name: "practice")
        s.sample(6, -89)
        try render(MenuBarView(model: s.model), size: CGSize(width: 313, height: 240), name: "menu")
        s.model.setPractice(false)
        try render(SettingsView(model: s.model), size: CGSize(width: 580, height: 900), name: "setup")
        XCTAssertEqual(s.sends, 0)
    }

    @MainActor private func render<Content: View>(_ content: Content, size: CGSize, name: String) throws {
        let frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
        let view = NSHostingView(rootView: content.frame(width: size.width, height: size.height).background(Color(nsColor: .windowBackgroundColor)))
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.bounds.size, size)
        guard let directory = ProcessInfo.processInfo.environment["PROXIMITY_SCREENSHOTS"] else { return }
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: frame))
        view.cacheDisplay(in: frame, to: bitmap)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let path = URL(fileURLWithPath: directory).appendingPathComponent(name + ".png")
        try png.write(to: path)
    }
}
