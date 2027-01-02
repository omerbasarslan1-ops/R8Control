import Foundation

public struct ExternalMonitorConfig: Equatable {
    public var cleanFeedEnabled: Bool
    public var showRecordingTally: Bool
    public var tallyBorderWidth: Double
    public var showSafeGuides: Bool

    public init(
        cleanFeedEnabled: Bool = true,
        showRecordingTally: Bool = true,
        tallyBorderWidth: Double = 6.0,
        showSafeGuides: Bool = false
    ) {
        self.cleanFeedEnabled = cleanFeedEnabled
        self.showRecordingTally = showRecordingTally
        self.tallyBorderWidth = max(2.0, min(16.0, tallyBorderWidth))
        self.showSafeGuides = showSafeGuides
    }

    public var isHUDChromeVisible: Bool {
        return !cleanFeedEnabled
    }

    public func shouldRenderTallyOverlay(isRecording: Bool) -> Bool {
        return isRecording && showRecordingTally
    }
}
