import Foundation

public enum FocusPullEasing: String, CaseIterable, Equatable {
    case linear
    case easeIn
    case easeOut
    case easeInOut

    public func value(at normalizedTime: Double) -> Double {
        let t = max(0.0, min(1.0, normalizedTime))
        switch self {
        case .linear:
            return t
        case .easeIn:
            return t * t
        case .easeOut:
            let inv = 1.0 - t
            return 1.0 - (inv * inv)
        case .easeInOut:
            if t < 0.5 {
                return 4.0 * t * t * t
            }
            let u = (-2.0 * t) + 2.0
            return 1.0 - ((u * u * u) / 2.0)
        }
    }

    /// Analitik turev f'(t): hiz carpanini verir.
    public func velocityMultiplier(at normalizedTime: Double) -> Double {
        let t = max(0.0, min(1.0, normalizedTime))
        switch self {
        case .linear:
            return 1.0
        case .easeIn:
            return 2.0 * t
        case .easeOut:
            return 2.0 * (1.0 - t)
        case .easeInOut:
            if t < 0.5 {
                return 12.0 * t * t
            }
            let u = (-2.0 * t) + 2.0
            return 3.0 * u * u
        }
    }
}

public struct FocusPullPoint: Equatable, Codable {
    public let stepPosition: Int
    public let label: String

    public init(stepPosition: Int, label: String) {
        self.stepPosition = stepPosition
        self.label = label
    }
}

public struct FocusPullSample: Equatable {
    public let progress: Double
    public let easedProgress: Double
    public let targetStepPosition: Int
    public let velocityMultiplier: Double
}

public struct FocusPullCurve {
    public private(set) var pointA: FocusPullPoint?
    public private(set) var pointB: FocusPullPoint?
    public var easing: FocusPullEasing
    public var durationSeconds: TimeInterval {
        didSet {
            durationSeconds = max(0.2, durationSeconds)
        }
    }

    public init(easing: FocusPullEasing = .easeInOut, durationSeconds: TimeInterval = 2.0) {
        self.easing = easing
        self.durationSeconds = max(0.2, durationSeconds)
    }

    public var isConfigured: Bool {
        return pointA != nil && pointB != nil
    }

    public mutating func setPointA(_ stepPosition: Int) {
        pointA = FocusPullPoint(stepPosition: stepPosition, label: "A")
    }

    public mutating func setPointB(_ stepPosition: Int) {
        pointB = FocusPullPoint(stepPosition: stepPosition, label: "B")
    }

    public mutating func swapPoints() {
        guard let a = pointA, let b = pointB else {
            return
        }
        pointA = FocusPullPoint(stepPosition: b.stepPosition, label: "A")
        pointB = FocusPullPoint(stepPosition: a.stepPosition, label: "B")
    }

    public mutating func clear() {
        pointA = nil
        pointB = nil
    }

    public func sample(elapsed: TimeInterval) -> FocusPullSample? {
        guard let a = pointA, let b = pointB else {
            return nil
        }
        let t = max(0.0, min(1.0, elapsed / durationSeconds))
        let eased = easing.value(at: t)
        let span = Double(b.stepPosition - a.stepPosition)
        let target = a.stepPosition + Int((span * eased).rounded())
        return FocusPullSample(
            progress: t,
            easedProgress: eased,
            targetStepPosition: target,
            velocityMultiplier: easing.velocityMultiplier(at: t)
        )
    }

    /// Toplami kesin olarak (B - A) degerine esit olan kare/tick basina integer step farklari.
    public func stepDeltas(totalTicks: Int) -> [Int] {
        guard let a = pointA, let b = pointB, totalTicks > 0 else {
            return []
        }
        let span = Double(b.stepPosition - a.stepPosition)
        var previousPos = a.stepPosition
        var deltas: [Int] = []
        deltas.reserveCapacity(totalTicks)

        for tick in 1...totalTicks {
            let t = Double(tick) / Double(totalTicks)
            let eased = easing.value(at: t)
            let currentPos = a.stepPosition + Int((span * eased).rounded())
            deltas.append(currentPos - previousPos)
            previousPos = currentPos
        }
        return deltas
    }
}
