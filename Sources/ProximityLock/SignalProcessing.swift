import Foundation

struct RSSIEstimate: Equatable {
    let filtered: Int
    let raw: Int
    let confidence: Double
    let totalSampleCount: Int
    let expectedInterval: TimeInterval?
}

/// A robust, low-latency RSSI filter. A short rolling median rejects isolated
/// radio spikes, then an asymmetric EWMA follows real movement away faster than
/// brief recovery spikes. Confidence falls as median absolute deviation grows.
struct RobustRSSIFilter {
    private struct Sample {
        let value: Double
        let date: Date
    }

    private var samples: [Sample] = []
    private var filteredValue: Double?
    private(set) var totalSampleCount = 0

    mutating func reset() {
        samples.removeAll(keepingCapacity: true)
        filteredValue = nil
        totalSampleCount = 0
    }

    static func isValid(_ rawValue: Int) -> Bool {
        (-127 ... 20).contains(rawValue)
    }

    mutating func add(_ rawValue: Int, at date: Date = Date(), maxGap: TimeInterval = 30) -> RSSIEstimate? {
        guard Self.isValid(rawValue) else { return nil }
        if let previous = samples.last {
            let gap = date.timeIntervalSince(previous.date)
            if gap < 0 || gap > maxGap {
                // The smoother and the median must describe the same observation window.
                samples.removeAll(keepingCapacity: true)
                filteredValue = nil
            }
        }

        samples.append(Sample(value: Double(rawValue), date: date))
        totalSampleCount += 1
        samples.removeAll { date.timeIntervalSince($0.date) > 30 }
        if samples.count > sampleWindow {
            samples.removeFirst(samples.count - sampleWindow)
        }

        let recent = Array(samples.suffix(5)).map(\.value)
        let robustCenter = Self.median(recent)
        if let previous = filteredValue {
            let delta = robustCenter - previous
            // Follow movement away promptly; require more evidence for recovery.
            let alpha = delta < -3 ? 0.62 : (delta > 3 ? 0.32 : 0.42)
            filteredValue = previous + alpha * delta
        } else {
            filteredValue = robustCenter
        }
        return estimate
    }

    // Allow four advertising intervals and a little jitter. Use the same
    // deadline for declaring an absence and for starting the next window.
    var advertisingTimeout: TimeInterval {
        max(5, min(20, (expectedInterval ?? 1.75) * 4 + 1.5))
    }

    mutating func addAdvertisement(_ rawValue: Int, at date: Date) {
        _ = add(rawValue, at: date, maxGap: advertisingTimeout)
    }

    func advertisementReading(at date: Date) -> SignalReading {
        guard let latest = samples.last, let estimate else { return .missing() }
        let age = date.timeIntervalSince(latest.date)
        let limit = advertisingTimeout
        guard age >= 0, age <= limit else {
            return .missing(
                lastSeenAge: max(0, age), expectedInterval: estimate.expectedInterval,
                sampleCount: estimate.totalSampleCount
            )
        }
        let freshness = max(0.35, 1 - (age / limit) * 0.55)
        return .present(
            rssi: estimate.filtered, rawRSSI: estimate.raw,
            confidence: estimate.confidence * freshness, sampleCount: estimate.totalSampleCount,
            lastSeenAge: age, expectedInterval: estimate.expectedInterval
        )
    }

    var estimate: RSSIEstimate? {
        guard let latest = samples.last, let filteredValue else { return nil }
        let values = samples.map(\.value)
        let center = Self.median(values)
        let deviation = Self.median(values.map { abs($0 - center) })
        let sampleFactor = min(1, Double(samples.count) / 6)
        let noiseFactor = max(0.18, 1 - (deviation / 16))
        let confidence = min(1, sampleFactor * noiseFactor)

        return RSSIEstimate(
            filtered: Int(filteredValue.rounded()),
            raw: Int(latest.value.rounded()),
            confidence: confidence,
            totalSampleCount: totalSampleCount,
            expectedInterval: expectedInterval
        )
    }

    var expectedInterval: TimeInterval? {
        guard samples.count >= 3 else { return nil }
        let intervals = zip(samples.dropFirst(), samples).map { newer, older in
            newer.date.timeIntervalSince(older.date)
        }.filter { $0 > 0.05 && $0 < 30 }
        guard !intervals.isEmpty else { return nil }
        return Self.median(intervals)
    }

    var bufferedSampleCount: Int {
        samples.count
    }

    private let sampleWindow = 9

    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[middle - 1] + sorted[middle]) / 2
        }
        return sorted[middle]
    }
}

struct CalibrationRecommendation: Equatable {
    enum Quality: String, Equatable {
        case excellent = "Excellent separation"
        case good = "Good separation"
        case fair = "Usable separation"
        case poor = "Weak separation"
    }

    let nearRSSI: Int
    let boundaryRSSI: Int
    let recommendedThreshold: Int
    let separation: Int
    let quality: Quality

    var isUsable: Bool {
        separation >= 6 && recommendedThreshold < boundaryRSSI
    }
}

enum CalibrationAnalyzer {
    static func analyze(nearSamples: [Int], boundarySamples: [Int]) -> CalibrationRecommendation? {
        guard nearSamples.count >= 3, boundarySamples.count >= 3 else { return nil }
        let near = Int(RobustRSSIFilter.median(nearSamples.map(Double.init)).rounded())
        let boundary = Int(RobustRSSIFilter.median(boundarySamples.map(Double.init)).rounded())
        let separation = near - boundary
        let quality: CalibrationRecommendation.Quality
        switch separation {
        case 18...: quality = .excellent
        case 11...: quality = .good
        case 6...: quality = .fair
        default: quality = .poor
        }

        // A small margin beyond the chosen boundary prevents locking while the
        // device is exactly at the user's acceptable edge.
        let threshold = min(-50, max(-95, boundary - 3))
        return CalibrationRecommendation(
            nearRSSI: near,
            boundaryRSSI: boundary,
            recommendedThreshold: threshold,
            separation: separation,
            quality: quality
        )
    }
}
