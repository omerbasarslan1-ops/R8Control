import Foundation

public struct IntervalPowerSaverState: Equatable {
    public let targetBrightness: Double
    public let isDimmed: Bool
    public let keepAwake: Bool
}

public final class IntervalPowerSaver {
    public var isEnabled: Bool
    public var dimAfterSeconds: TimeInterval
    public var dimmedBrightness: Double

    private var savedBrightness: Double = 1.0
    private var isActive: Bool = false
    private var startedAt: TimeInterval = 0.0

    public init(
        isEnabled: Bool = true,
        dimAfterSeconds: TimeInterval = 15.0,
        dimmedBrightness: Double = 0.05
    ) {
        self.isEnabled = isEnabled
        self.dimAfterSeconds = max(3.0, dimAfterSeconds)
        self.dimmedBrightness = max(0.01, min(0.3, dimmedBrightness))
    }

    public func begin(currentBrightness: Double, now: TimeInterval) -> IntervalPowerSaverState {
        savedBrightness = max(0.01, min(1.0, currentBrightness))
        startedAt = now
        isActive = true
        return IntervalPowerSaverState(targetBrightness: savedBrightness, isDimmed: false, keepAwake: true)
    }

    public func evaluate(now: TimeInterval) -> IntervalPowerSaverState {
        guard isActive else {
            return IntervalPowerSaverState(targetBrightness: savedBrightness, isDimmed: false, keepAwake: false)
        }
        guard isEnabled, (now - startedAt) >= dimAfterSeconds else {
            return IntervalPowerSaverState(targetBrightness: savedBrightness, isDimmed: false, keepAwake: true)
        }
        return IntervalPowerSaverState(targetBrightness: dimmedBrightness, isDimmed: true, keepAwake: true)
    }

    public func registerUserTouch(now: TimeInterval) -> IntervalPowerSaverState {
        startedAt = now
        return evaluate(now: now)
    }

    public func end() -> IntervalPowerSaverState {
        isActive = false
        return IntervalPowerSaverState(targetBrightness: savedBrightness, isDimmed: false, keepAwake: false)
    }
}
