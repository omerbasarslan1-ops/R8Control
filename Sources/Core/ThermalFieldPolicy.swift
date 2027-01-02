import Foundation

public enum FieldModeSeverity: Int, Equatable, Comparable {
    case normal = 0
    case caution = 1
    case critical = 2

    public static func < (lhs: FieldModeSeverity, rhs: FieldModeSeverity) -> Bool {
        return lhs.rawValue < rhs.rawValue
    }
}

public struct FieldModeSnapshot: Equatable {
    public let thermalState: LiveViewThermalState
    /// Battery level in 0.0...1.0, or negative when unavailable (UIDevice convention).
    public let phoneBatteryLevel: Double
    public let isLowPowerMode: Bool
    public let isRecording: Bool
    public let isTouchLocked: Bool
    public let currentBrightness: Double

    public init(
        thermalState: LiveViewThermalState,
        phoneBatteryLevel: Double,
        isLowPowerMode: Bool = false,
        isRecording: Bool = false,
        isTouchLocked: Bool = false,
        currentBrightness: Double = 0.8
    ) {
        self.thermalState = thermalState
        self.phoneBatteryLevel = phoneBatteryLevel
        self.isLowPowerMode = isLowPowerMode
        self.isRecording = isRecording
        self.isTouchLocked = isTouchLocked
        self.currentBrightness = max(0.01, min(1.0, currentBrightness))
    }
}

public struct FieldModeRecommendation: Equatable {
    public let severity: FieldModeSeverity
    /// Target brightness for the iPhone display only (Canon EOS R8 LCD brightness cannot be set over PTP).
    public let phoneScreenBrightness: Double
    public let shouldDimPhoneScreen: Bool
    public let recommendedLiveViewFPS: LiveViewTargetFPS
    public let controlsLocked: Bool
    public let warningMessage: String?
}

/// Evaluates iPhone thermal and battery state to protect long EOS R8 shoots.
public struct ThermalFieldPolicy {
    public static let cautionBatteryThreshold: Double = 0.20
    public static let criticalBatteryThreshold: Double = 0.10
    public static let dimmedBrightness: Double = 0.15

    public static func evaluate(_ snapshot: FieldModeSnapshot) -> FieldModeRecommendation {
        let knownBattery = snapshot.phoneBatteryLevel >= 0.0 && snapshot.phoneBatteryLevel <= 1.0
        let isCriticalBattery = knownBattery && snapshot.phoneBatteryLevel <= criticalBatteryThreshold
        let isLowBattery = knownBattery && snapshot.phoneBatteryLevel <= cautionBatteryThreshold

        if snapshot.thermalState == .critical || isCriticalBattery {
            let reason = snapshot.thermalState == .critical
                ? "Phone thermal critical — dimming screen and throttling live view to 10 fps"
                : "Phone battery critically low (\(Int(snapshot.phoneBatteryLevel * 100))%) — conserving power"
            return FieldModeRecommendation(
                severity: .critical,
                phoneScreenBrightness: min(snapshot.currentBrightness, dimmedBrightness),
                shouldDimPhoneScreen: true,
                recommendedLiveViewFPS: .fallback,
                controlsLocked: snapshot.isTouchLocked,
                warningMessage: reason
            )
        }

        if snapshot.thermalState == .serious || isLowBattery || snapshot.isLowPowerMode {
            let targetBrightness = min(snapshot.currentBrightness, snapshot.isRecording ? 0.25 : 0.45)
            let warning: String
            if snapshot.thermalState == .serious {
                warning = "Phone running warm — capping live view at 30 fps"
            } else if isLowBattery {
                warning = "Phone battery low (\(Int(snapshot.phoneBatteryLevel * 100))%) — power-save active"
            } else {
                warning = "Low Power Mode active — capping live view at 30 fps"
            }
            return FieldModeRecommendation(
                severity: .caution,
                phoneScreenBrightness: targetBrightness,
                shouldDimPhoneScreen: targetBrightness < snapshot.currentBrightness,
                recommendedLiveViewFPS: .balanced,
                controlsLocked: snapshot.isTouchLocked,
                warningMessage: warning
            )
        }

        return FieldModeRecommendation(
            severity: .normal,
            phoneScreenBrightness: snapshot.currentBrightness,
            shouldDimPhoneScreen: false,
            recommendedLiveViewFPS: snapshot.isRecording ? .balanced : .high,
            controlsLocked: snapshot.isTouchLocked,
            warningMessage: nil
        )
    }
}
