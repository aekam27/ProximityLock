import Foundation

struct TrackedDevice: Codable, Identifiable, Hashable {
    enum Kind: String, Codable {
        case pairedBluetooth
        case nearbyBLE

        var label: String {
            switch self {
            case .pairedBluetooth: return "Paired Bluetooth"
            case .nearbyBLE: return "Nearby BLE"
            }
        }

        var symbol: String {
            switch self {
            case .pairedBluetooth: return "link"
            case .nearbyBLE: return "antenna.radiowaves.left.and.right"
            }
        }
    }

    let id: String
    let name: String
    let kind: Kind

    var detail: String {
        switch kind {
        case .pairedBluetooth:
            return String(id.dropFirst("classic:".count))
        case .nearbyBLE:
            return "BLE advertiser"
        }
    }
}

struct SignalReading: Equatable {
    enum Presence: Equatable {
        case present
        case missing
    }

    let presence: Presence
    let rssi: Int?
    let rawRSSI: Int?
    let confidence: Double
    let sampleCount: Int
    let lastSeenAge: TimeInterval?
    let expectedInterval: TimeInterval?

    static func present(
        rssi: Int?,
        rawRSSI: Int? = nil,
        confidence: Double = 1,
        sampleCount: Int = 1,
        lastSeenAge: TimeInterval = 0,
        expectedInterval: TimeInterval? = nil
    ) -> SignalReading {
        SignalReading(
            presence: .present,
            rssi: rssi,
            rawRSSI: rawRSSI,
            confidence: confidence,
            sampleCount: sampleCount,
            lastSeenAge: lastSeenAge,
            expectedInterval: expectedInterval
        )
    }

    static func missing(
        lastSeenAge: TimeInterval? = nil,
        expectedInterval: TimeInterval? = nil,
        sampleCount: Int = 0
    ) -> SignalReading {
        SignalReading(
            presence: .missing,
            rssi: nil,
            rawRSSI: nil,
            confidence: 0,
            sampleCount: sampleCount,
            lastSeenAge: lastSeenAge,
            expectedInterval: expectedInterval
        )
    }
}

enum SignalQuality: String, Equatable {
    case learning = "Learning signal"
    case excellent = "Excellent"
    case good = "Good"
    case fair = "Fair"
    case poor = "Noisy"
    case connectionOnly = "Connection only"
    case unavailable = "Not detected"

    static func from(_ reading: SignalReading) -> SignalQuality {
        guard reading.presence == .present else { return .unavailable }
        guard reading.rssi != nil else { return .connectionOnly }
        guard reading.sampleCount >= 4 else { return .learning }
        switch reading.confidence {
        case 0.82...: return .excellent
        case 0.62...: return .good
        case 0.40...: return .fair
        default: return .poor
        }
    }
}

struct DeviceProfile: Codable, Equatable {
    var threshold: Double
    var graceSeconds: Double
    var nearRSSI: Int?
    var boundaryRSSI: Int?
    var calibratedAt: Date?

    static let standard = DeviceProfile(
        threshold: -78,
        graceSeconds: 20,
        nearRSSI: nil,
        boundaryRSSI: nil,
        calibratedAt: nil
    )

    var isCalibrated: Bool {
        calibratedAt != nil
    }
}

enum MonitorPhase: Equatable {
    case disarmed
    case paused
    case waitingForDevice
    case safe(rssi: Int?)
    case warning(rssi: Int?, remainingSeconds: Int)
    case lockedUntilReturn

    var shortTitle: String {
        switch self {
        case .disarmed: return "Protection off"
        case .paused: return "Paused while Mac is locked"
        case .waitingForDevice: return "Waiting for device"
        case .safe: return "Protected"
        case .warning: return "Device moving away"
        case .lockedUntilReturn: return "Mac locked"
        }
    }

    var symbol: String {
        switch self {
        case .disarmed: return "lock.open"
        case .paused: return "pause.circle"
        case .waitingForDevice: return "hourglass"
        case .safe: return "checkmark.shield.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .lockedUntilReturn: return "lock.fill"
        }
    }
}

enum CalibrationStage: Equatable {
    case introduction
    case measuringNear
    case moveToBoundary
    case measuringBoundary
    case result
    case failed(String)
}
