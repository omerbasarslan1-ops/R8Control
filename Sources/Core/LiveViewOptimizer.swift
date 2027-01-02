import Foundation

public enum LiveViewTargetFPS: Int, CaseIterable, Equatable, Comparable {
    case fallback = 10
    case balanced = 30
    case high = 45

    public var budgetMs: Double {
        return 1000.0 / Double(rawValue)
    }

    public var minFrameInterval: TimeInterval {
        return 1.0 / Double(rawValue)
    }

    public static func < (lhs: LiveViewTargetFPS, rhs: LiveViewTargetFPS) -> Bool {
        return lhs.rawValue < rhs.rawValue
    }
}

public enum LiveViewMemoryPressure: Int, Equatable, Comparable {
    case normal = 0
    case warning = 1
    case critical = 2

    public static func < (lhs: LiveViewMemoryPressure, rhs: LiveViewMemoryPressure) -> Bool {
        return lhs.rawValue < rhs.rawValue
    }
}

public enum LiveViewThermalState: Int, Equatable, Comparable {
    case nominal = 0
    case fair = 1
    case serious = 2
    case critical = 3

    public static func < (lhs: LiveViewThermalState, rhs: LiveViewThermalState) -> Bool {
        return lhs.rawValue < rhs.rawValue
    }
}

public struct LiveViewDeviceProfile: Equatable {
    public let isLowMemoryDevice: Bool
    public let maxScale: Double
    public let maxFPS: LiveViewTargetFPS

    public static let iPadMini2 = LiveViewDeviceProfile(
        isLowMemoryDevice: true,
        maxScale: 0.75,
        maxFPS: .balanced
    )
    public static let standard = LiveViewDeviceProfile(
        isLowMemoryDevice: false,
        maxScale: 1.0,
        maxFPS: .high
    )

    public static func detect(physicalMemoryBytes: UInt64) -> LiveViewDeviceProfile {
        return physicalMemoryBytes <= 1_610_612_736 ? LiveViewDeviceProfile.iPadMini2 : LiveViewDeviceProfile.standard
    }
}

public struct LiveViewDecision: Equatable {
    public let targetFPS: LiveViewTargetFPS
    public let downscaleFactor: Double
    public let frameBudgetMs: Double
    public let smoothedProcessingMs: Double

    public func maxDecodedWidth(baseWidth: Int) -> Int {
        let clampedBase = max(320, baseWidth)
        let scaled = max(320, Int((Double(clampedBase) * downscaleFactor).rounded()))
        return scaled - (scaled % 2)
    }
}

public final class LiveViewOptimizer {
    public let profile: LiveViewDeviceProfile
    public private(set) var targetFPS: LiveViewTargetFPS = .balanced
    public private(set) var downscaleFactor: Double
    public private(set) var smoothedProcessingMs: Double = 0.0

    private var hasSample: Bool = false
    private var consecutiveOverBudget: Int = 0
    private var consecutiveHeadroom: Int = 0

    private let emaAlpha: Double = 0.25
    private let downgradeThreshold: Int = 3
    private let upgradeThreshold: Int = 15

    public init(profile: LiveViewDeviceProfile) {
        self.profile = profile
        self.downscaleFactor = profile.maxScale
        self.targetFPS = min(.balanced, profile.maxFPS)
    }

    public func reset() {
        hasSample = false
        smoothedProcessingMs = 0.0
        consecutiveOverBudget = 0
        consecutiveHeadroom = 0
        downscaleFactor = profile.maxScale
        targetFPS = min(.balanced, profile.maxFPS)
    }

    public func shouldProcessNextFrame(
        now: TimeInterval,
        lastProcessedAt: TimeInterval?,
        isDecodeInFlight: Bool
    ) -> Bool {
        if isDecodeInFlight {
            return false
        }
        guard let last = lastProcessedAt else {
            return true
        }
        return (now - last) >= targetFPS.minFrameInterval
    }

    @discardableResult
    public func recordFrameProcessing(
        durationMs: Double,
        memoryPressure: LiveViewMemoryPressure = .normal,
        thermalState: LiveViewThermalState = .nominal
    ) -> LiveViewDecision {
        let safeDuration = max(0.0, durationMs.isFinite ? durationMs : 0.0)
        if !hasSample {
            smoothedProcessingMs = safeDuration
            hasSample = true
        } else {
            smoothedProcessingMs = (emaAlpha * safeDuration) + ((1.0 - emaAlpha) * smoothedProcessingMs)
        }

        if memoryPressure == .critical || thermalState == .critical {
            targetFPS = .fallback
            downscaleFactor = profile.isLowMemoryDevice ? 0.35 : 0.5
            consecutiveOverBudget = 0
            consecutiveHeadroom = 0
            return currentDecision()
        }

        let pressureCap: LiveViewTargetFPS
        let pressureScaleCap: Double
        if memoryPressure == .warning || thermalState == .serious {
            pressureCap = min(profile.maxFPS, .balanced)
            pressureScaleCap = profile.isLowMemoryDevice ? 0.5 : min(profile.maxScale, 0.75)
            if targetFPS > pressureCap {
                targetFPS = pressureCap
                consecutiveOverBudget = 0
                consecutiveHeadroom = 0
            }
        } else {
            pressureCap = profile.maxFPS
            pressureScaleCap = profile.maxScale
        }

        let desiredFPS = min(targetFPSForProcessingMs(smoothedProcessingMs), pressureCap)
        if desiredFPS < targetFPS {
            consecutiveOverBudget += 1
            consecutiveHeadroom = 0
            if consecutiveOverBudget >= downgradeThreshold {
                targetFPS = desiredFPS
                consecutiveOverBudget = 0
            }
        } else if desiredFPS > targetFPS && hasUpgradeHeadroom(for: nextTierUp(from: targetFPS)) {
            consecutiveHeadroom += 1
            consecutiveOverBudget = 0
            if consecutiveHeadroom >= upgradeThreshold {
                targetFPS = min(nextTierUp(from: targetFPS), pressureCap)
                consecutiveHeadroom = 0
            }
        } else {
            consecutiveOverBudget = 0
            consecutiveHeadroom = 0
        }

        downscaleFactor = min(scaleForFPS(targetFPS), pressureScaleCap)
        return currentDecision()
    }

    public func currentDecision() -> LiveViewDecision {
        return LiveViewDecision(
            targetFPS: targetFPS,
            downscaleFactor: downscaleFactor,
            frameBudgetMs: targetFPS.budgetMs,
            smoothedProcessingMs: smoothedProcessingMs
        )
    }

    private func targetFPSForProcessingMs(_ ms: Double) -> LiveViewTargetFPS {
        if ms > LiveViewTargetFPS.balanced.budgetMs {
            return .fallback
        }
        if ms > LiveViewTargetFPS.high.budgetMs {
            return .balanced
        }
        return .high
    }

    private func nextTierUp(from fps: LiveViewTargetFPS) -> LiveViewTargetFPS {
        switch fps {
        case .fallback:
            return .balanced
        case .balanced, .high:
            return .high
        }
    }

    private func hasUpgradeHeadroom(for candidate: LiveViewTargetFPS) -> Bool {
        return smoothedProcessingMs <= (candidate.budgetMs * 0.75)
    }

    private func scaleForFPS(_ fps: LiveViewTargetFPS) -> Double {
        switch fps {
        case .fallback:
            return 0.5
        case .balanced:
            return min(profile.maxScale, 0.75)
        case .high:
            return profile.maxScale
        }
    }
}
