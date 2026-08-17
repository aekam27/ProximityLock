import Foundation

struct MonitoringDecision: Equatable {
    let phase: MonitorPhase
    let shouldLock: Bool
}

/// A small, deterministic state machine that keeps noisy Bluetooth readings from
/// causing surprise locks. A device must be confirmed near at least once per arm
/// cycle, and it must stay weak/missing for the full grace period before locking.
struct MonitoringEngine {
    private(set) var hasConfirmedNear = false
    private var dangerStartedAt: Date?
    private var lockedForCurrentAbsence = false

    mutating func reset() {
        hasConfirmedNear = false
        dangerStartedAt = nil
        lockedForCurrentAbsence = false
    }

    mutating func markLockSucceeded() {
        lockedForCurrentAbsence = true
    }

    mutating func evaluate(
        armed: Bool,
        reading: SignalReading,
        at now: Date,
        threshold: Int,
        graceSeconds: TimeInterval,
        hysteresis: Int = 5
    ) -> MonitoringDecision {
        guard armed else {
            reset()
            return MonitoringDecision(phase: .disarmed, shouldLock: false)
        }

        let rssi: Int?
        let isDangerous: Bool

        switch reading.presence {
        case .missing:
            rssi = nil
            isDangerous = true
        case .present:
            let value = reading.rssi
            rssi = value
            if let value {
                let recoveryThreshold = threshold + hysteresis
                isDangerous = dangerStartedAt == nil
                    ? value < threshold
                    : value < recoveryThreshold
            } else {
                // A connected Classic Bluetooth device may not expose RSSI. Its
                // live connection is still a useful and safe presence signal.
                isDangerous = false
            }
        }

        if !isDangerous {
            hasConfirmedNear = true
            dangerStartedAt = nil
            lockedForCurrentAbsence = false
            return MonitoringDecision(phase: .safe(rssi: rssi), shouldLock: false)
        }

        guard hasConfirmedNear else {
            dangerStartedAt = nil
            return MonitoringDecision(phase: .waitingForDevice, shouldLock: false)
        }

        if lockedForCurrentAbsence {
            return MonitoringDecision(phase: .lockedUntilReturn, shouldLock: false)
        }

        if dangerStartedAt == nil {
            dangerStartedAt = now
        }

        let elapsed = now.timeIntervalSince(dangerStartedAt ?? now)
        let remaining = max(0, Int(ceil(graceSeconds - elapsed)))
        return MonitoringDecision(
            phase: .warning(rssi: rssi, remainingSeconds: remaining),
            shouldLock: elapsed >= graceSeconds
        )
    }
}
