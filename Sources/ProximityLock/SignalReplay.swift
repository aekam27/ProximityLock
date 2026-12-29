import Foundation

/// Offline exercise. No app model, Bluetooth manager, user defaults or lock action.
struct SignalReplay {
    let firstFiltered: Int?
    let waiting: Bool
    let requestTimes: [Int]

    var passed: Bool { firstFiltered == -90 && waiting && requestTimes == [104] }

    var summary: String {
        """
        Proximity Lock · offline replay
        0s    Previous signal: -50 dBm
        45s   First new signal: -90 dBm, filtered: \(firstFiltered.map(String.init) ?? "missing") dBm
        74s   Still waiting for a nearby device: \(waiting ? "yes" : "no")
        75s   Nearby device: -60 dBm
        84s   First missing reading. Confirmation time: 20 seconds
        Simulated lock requests (seconds): \(requestTimes)
        \(passed ? "PASS" : "FAIL") · No Bluetooth scan or lock shortcut
        """
    }

    static func run() -> SignalReplay {
        var filter = RobustRSSIFilter()
        var engine = MonitoringEngine()
        let origin = Date(timeIntervalSince1970: 0)
        var requests: [Int] = []

        func step(_ second: Int, signal: Int? = nil) -> MonitorPhase {
            let now = origin.addingTimeInterval(Double(second))
            if let signal { filter.addAdvertisement(signal, at: now) }
            let decision = engine.evaluate(
                armed: true, reading: filter.advertisementReading(at: now),
                at: now, threshold: -78, graceSeconds: 20
            )
            if decision.shouldLock {
                requests.append(second)
                engine.markLockSucceeded()
            }
            return decision.phase
        }

        filter.addAdvertisement(-50, at: origin)
        _ = step(45, signal: -90)
        let first = filter.estimate?.filtered
        _ = step(54)
        let waiting = step(74) == .waitingForDevice
        _ = step(75, signal: -60)
        for second in 76...110 { _ = step(second) }
        return SignalReplay(firstFiltered: first, waiting: waiting, requestTimes: requests)
    }
}
