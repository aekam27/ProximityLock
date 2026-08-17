import XCTest
@testable import ProximityLock

final class MonitoringEngineTests: XCTestCase {
    func testNeverLocksBeforeDeviceIsConfirmedNear() {
        var engine = MonitoringEngine()
        let start = Date(timeIntervalSince1970: 1_000)

        let decision = engine.evaluate(
            armed: true,
            reading: .missing(),
            at: start.addingTimeInterval(120),
            threshold: -78,
            graceSeconds: 20
        )

        XCTAssertEqual(decision, MonitoringDecision(phase: .waitingForDevice, shouldLock: false))
    }

    func testLocksOnlyAfterFullGracePeriod() {
        var engine = MonitoringEngine()
        let start = Date(timeIntervalSince1970: 1_000)

        _ = engine.evaluate(
            armed: true,
            reading: .present(rssi: -60),
            at: start,
            threshold: -78,
            graceSeconds: 20
        )

        let warning = engine.evaluate(
            armed: true,
            reading: .missing(),
            at: start.addingTimeInterval(1),
            threshold: -78,
            graceSeconds: 20
        )
        XCTAssertEqual(warning, MonitoringDecision(phase: .warning(rssi: nil, remainingSeconds: 20), shouldLock: false))

        let almost = engine.evaluate(
            armed: true,
            reading: .missing(),
            at: start.addingTimeInterval(20),
            threshold: -78,
            graceSeconds: 20
        )
        XCTAssertFalse(almost.shouldLock)

        let due = engine.evaluate(
            armed: true,
            reading: .missing(),
            at: start.addingTimeInterval(21),
            threshold: -78,
            graceSeconds: 20
        )
        XCTAssertTrue(due.shouldLock)
    }

    func testRecoveryCancelsPendingLock() {
        var engine = MonitoringEngine()
        let start = Date(timeIntervalSince1970: 1_000)

        _ = engine.evaluate(armed: true, reading: .present(rssi: -60), at: start, threshold: -78, graceSeconds: 20)
        _ = engine.evaluate(armed: true, reading: .present(rssi: -90), at: start.addingTimeInterval(1), threshold: -78, graceSeconds: 20)
        let recovered = engine.evaluate(armed: true, reading: .present(rssi: -70), at: start.addingTimeInterval(15), threshold: -78, graceSeconds: 20)

        XCTAssertEqual(recovered, MonitoringDecision(phase: .safe(rssi: -70), shouldLock: false))
    }

    func testHysteresisRequiresClearRecovery() {
        var engine = MonitoringEngine()
        let start = Date(timeIntervalSince1970: 1_000)

        _ = engine.evaluate(armed: true, reading: .present(rssi: -60), at: start, threshold: -78, graceSeconds: 20)
        _ = engine.evaluate(armed: true, reading: .present(rssi: -80), at: start.addingTimeInterval(1), threshold: -78, graceSeconds: 20)
        let stillWarning = engine.evaluate(armed: true, reading: .present(rssi: -76), at: start.addingTimeInterval(2), threshold: -78, graceSeconds: 20)

        XCTAssertEqual(stillWarning, MonitoringDecision(phase: .warning(rssi: -76, remainingSeconds: 19), shouldLock: false))
    }

    func testDoesNotRelockUntilDeviceReturns() {
        var engine = MonitoringEngine()
        let start = Date(timeIntervalSince1970: 1_000)

        _ = engine.evaluate(armed: true, reading: .present(rssi: -60), at: start, threshold: -78, graceSeconds: 5)
        _ = engine.evaluate(armed: true, reading: .missing(), at: start.addingTimeInterval(1), threshold: -78, graceSeconds: 5)
        let due = engine.evaluate(armed: true, reading: .missing(), at: start.addingTimeInterval(6), threshold: -78, graceSeconds: 5)
        XCTAssertTrue(due.shouldLock)

        engine.markLockSucceeded()
        let latched = engine.evaluate(armed: true, reading: .missing(), at: start.addingTimeInterval(60), threshold: -78, graceSeconds: 5)
        XCTAssertEqual(latched, MonitoringDecision(phase: .lockedUntilReturn, shouldLock: false))

        let returned = engine.evaluate(armed: true, reading: .present(rssi: -60), at: start.addingTimeInterval(61), threshold: -78, graceSeconds: 5)
        XCTAssertEqual(returned, MonitoringDecision(phase: .safe(rssi: -60), shouldLock: false))
    }

    func testConnectedDeviceWithoutRSSIIsTreatedAsPresent() {
        var engine = MonitoringEngine()
        let start = Date(timeIntervalSince1970: 1_000)

        let decision = engine.evaluate(
            armed: true,
            reading: .present(rssi: nil),
            at: start,
            threshold: -78,
            graceSeconds: 20
        )

        XCTAssertEqual(decision, MonitoringDecision(phase: .safe(rssi: nil), shouldLock: false))
    }
}
