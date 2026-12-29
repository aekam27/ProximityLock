import XCTest
@testable import ProximityLock

final class FreshSignalTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 0)

    func testOneDistantReadingAfterSilenceCannotArmProtection() throws {
        var filter = RobustRSSIFilter()
        var engine = MonitoringEngine()
        _ = filter.add(-50, at: start)
        let first = try XCTUnwrap(filter.add(-90, at: start.addingTimeInterval(45)))
        XCTAssertEqual(filter.bufferedSampleCount, 1)
        XCTAssertEqual(first.filtered, -90)
        for (time, reading) in [(45, SignalReading.present(rssi: first.filtered)), (54, .missing()), (74, .missing())] {
            let decision = engine.evaluate(
                armed: true, reading: reading, at: start.addingTimeInterval(Double(time)),
                threshold: -78, graceSeconds: 20
            )
            XCTAssertEqual(decision.phase, .waitingForDevice)
            XCTAssertFalse(decision.shouldLock)
        }
    }
}

extension FreshSignalTests {
    func testOfflineReplayHasOnePositiveControl() {
        let replay = SignalReplay.run()
        XCTAssertEqual(replay.firstFiltered, -90)
        XCTAssertTrue(replay.waiting)
        XCTAssertEqual(replay.requestTimes, [104])
        XCTAssertTrue(replay.passed)
    }

    func testTimeoutAndReturnShareTheSameDeadline() {
        var filter = RobustRSSIFilter()
        for second in 0...5 { filter.addAdvertisement(-53, at: start.addingTimeInterval(Double(second))) }
        XCTAssertEqual(filter.advertisingTimeout, 5.5, accuracy: 0.001)
        XCTAssertEqual(filter.advertisementReading(at: start.addingTimeInterval(10.5)).presence, .present)
        XCTAssertEqual(filter.advertisementReading(at: start.addingTimeInterval(10.501)).presence, .missing)
        filter.addAdvertisement(-95, at: start.addingTimeInterval(11))
        XCTAssertEqual(filter.estimate?.filtered, -95)
        XCTAssertEqual(filter.bufferedSampleCount, 1)
        XCTAssertNil(filter.expectedInterval)
        XCTAssertEqual(filter.estimate?.totalSampleCount, 7)
    }

    func testSlowAndFastAdvertisersUseBoundedTimeouts() {
        for (interval, timeout) in [(0.1, 5.0), (8.0, 20.0)] {
            var filter = RobustRSSIFilter()
            for i in 0...3 { filter.addAdvertisement(-58, at: start.addingTimeInterval(interval * Double(i))) }
            XCTAssertEqual(filter.advertisingTimeout, timeout)
        }
    }

    func testInvalidValuesDoNotRefreshTheLastSeenTime() {
        var filter = RobustRSSIFilter()
        filter.addAdvertisement(-62, at: start)
        for bad in [127, -128, 21] {
            filter.addAdvertisement(bad, at: start.addingTimeInterval(8))
        }
        let reading = filter.advertisementReading(at: start.addingTimeInterval(9))
        XCTAssertEqual(reading.presence, .missing)
        XCTAssertEqual(reading.sampleCount, 1)
        XCTAssertEqual(reading.lastSeenAge, 9)
    }

    func testClockRollbackStartsAFreshWindow() {
        var filter = RobustRSSIFilter()
        filter.addAdvertisement(-55, at: start.addingTimeInterval(2))
        XCTAssertEqual(filter.advertisementReading(at: start).presence, .missing)
        filter.addAdvertisement(-87, at: start)
        XCTAssertEqual(filter.estimate?.filtered, -87)
        XCTAssertEqual(filter.bufferedSampleCount, 1)
    }

    func testResetForgetsADiscoverySnapshotEvenIfItIsRecent() {
        var filter = RobustRSSIFilter()
        filter.addAdvertisement(-45, at: start)
        filter.reset()
        XCTAssertEqual(filter.advertisementReading(at: start.addingTimeInterval(1)), .missing())
        filter.addAdvertisement(-89, at: start.addingTimeInterval(1))
        XCTAssertEqual(filter.estimate?.filtered, -89)
        XCTAssertEqual(filter.totalSampleCount, 1)
    }

    func testNoStaleInfluenceAcrossDifferentSignalPairs() {
        for previous in stride(from: -100, through: -40, by: 5) {
            for current in stride(from: -100, through: -40, by: 5) {
                var filter = RobustRSSIFilter()
                for i in 0..<6 { filter.addAdvertisement(previous, at: start.addingTimeInterval(Double(i))) }
                filter.addAdvertisement(current, at: start.addingTimeInterval(51))
                XCTAssertEqual(filter.estimate?.filtered, current)
            }
        }
    }
}
