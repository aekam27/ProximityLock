import XCTest
@testable import ProximityLock

final class SignalProcessingTests: XCTestCase {
    func testSingleRadioSpikeDoesNotMoveFilteredSignal() {
        var filter = RobustRSSIFilter()
        let start = Date(timeIntervalSince1970: 2_000)
        for (index, value) in [-61, -60, -62, -60, -61].enumerated() {
            _ = filter.add(value, at: start.addingTimeInterval(Double(index)))
        }

        let before = filter.estimate?.filtered
        _ = filter.add(-105, at: start.addingTimeInterval(6))
        let after = filter.estimate?.filtered

        XCTAssertNotNil(before)
        XCTAssertNotNil(after)
        XCTAssertLessThanOrEqual(abs((after ?? 0) - (before ?? 0)), 2)
    }

    func testSustainedMovementAwayIsFollowedQuickly() {
        var filter = RobustRSSIFilter()
        let start = Date(timeIntervalSince1970: 2_000)
        for (index, value) in [-58, -59, -58, -60, -59, -76, -80, -84, -87].enumerated() {
            _ = filter.add(value, at: start.addingTimeInterval(Double(index)))
        }

        XCTAssertLessThanOrEqual(filter.estimate?.filtered ?? 0, -75)
    }

    func testAdvertisingIntervalUsesMedianAndIgnoresLargeJitter() {
        var filter = RobustRSSIFilter()
        let start = Date(timeIntervalSince1970: 2_000)
        [0.0, 1.0, 2.1, 3.0, 12.0].forEach { offset in
            _ = filter.add(-65, at: start.addingTimeInterval(offset))
        }

        XCTAssertEqual(filter.estimate?.expectedInterval ?? 0, 1.05, accuracy: 0.15)
    }

    func testCalibrationBuildsBoundaryWithSafetyMargin() {
        let result = CalibrationAnalyzer.analyze(
            nearSamples: [-54, -55, -53, -54, -80],
            boundarySamples: [-76, -75, -77, -76, -51]
        )

        XCTAssertEqual(result?.nearRSSI, -54)
        XCTAssertEqual(result?.boundaryRSSI, -76)
        XCTAssertEqual(result?.recommendedThreshold, -79)
        XCTAssertEqual(result?.quality, .excellent)
    }

    func testCalibrationRejectsInsufficientData() {
        XCTAssertNil(CalibrationAnalyzer.analyze(nearSamples: [-50, -51], boundarySamples: [-80, -81, -79]))
    }

    func testLongRunningFilterKeepsConstantMemoryWindow() {
        var filter = RobustRSSIFilter()
        let start = Date(timeIntervalSince1970: 2_000)
        for index in 0 ..< 100_000 {
            _ = filter.add(-60 - (index % 20), at: start.addingTimeInterval(Double(index) * 0.25))
        }

        XCTAssertEqual(filter.estimate?.totalSampleCount, 100_000)
        XCTAssertLessThanOrEqual(filter.bufferedSampleCount, 9)
    }
}
