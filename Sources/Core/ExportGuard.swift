import Foundation

public enum ExportGuardState: Equatable {
    case idle
    case recording(activeClipName: String?)
    case exporting(clipName: String, pollingHz: Int)
    case awaitingExportCompletion(clipName: String, pollingHz: Int)
    case restoringLiveView
}

public enum ExportGuardError: Error, Equatable {
    case cameraRecordingInProgress
    case activeClipUnfinished(String)
    case exportAlreadyInProgress(String)
    case invalidStateTransition(from: ExportGuardState, event: String)
}

public struct ExportGuardPollConfig: Equatable {
    public let pollingHz: Int

    public var interval: TimeInterval {
        return pollingHz > 0 ? (1.0 / Double(pollingHz)) : 0.0
    }
}

/// Ana kuyrukta (main queue) kullanilacak eszamanli kayit + export durum makinesi.
public struct ExportGuard {
    public static let exportPollingHz: Int = 8

    public private(set) var state: ExportGuardState = .idle
    public private(set) var isLiveViewSuspended: Bool = false

    public init() {}

    public var currentPollingConfig: ExportGuardPollConfig {
        switch state {
        case .exporting(_, let hz), .awaitingExportCompletion(_, let hz):
            return ExportGuardPollConfig(pollingHz: hz)
        case .idle, .recording, .restoringLiveView:
            return ExportGuardPollConfig(pollingHz: 0)
        }
    }

    public mutating func recordingStarted(activeClipName: String? = nil) {
        state = .recording(activeClipName: activeClipName)
        isLiveViewSuspended = false
    }

    public mutating func recordingStopped() {
        if case .recording = state {
            state = .idle
        }
    }

    public func canExport(clipName: String, isFileFinalized: Bool = true) -> Result<Void, ExportGuardError> {
        guard isFileFinalized else {
            return .failure(.activeClipUnfinished(clipName))
        }
        switch state {
        case .recording(let activeClip):
            if let active = activeClip, active == clipName {
                return .failure(.activeClipUnfinished(clipName))
            }
            return .failure(.cameraRecordingInProgress)
        case .exporting(let current, _), .awaitingExportCompletion(let current, _):
            return .failure(.exportAlreadyInProgress(current))
        case .restoringLiveView:
            return .failure(.invalidStateTransition(from: state, event: "canExport"))
        case .idle:
            return .success(())
        }
    }

    public mutating func beginExport(
        clipName: String,
        isFileFinalized: Bool = true
    ) -> Result<ExportGuardPollConfig, ExportGuardError> {
        switch canExport(clipName: clipName, isFileFinalized: isFileFinalized) {
        case .failure(let error):
            return .failure(error)
        case .success:
            state = .exporting(clipName: clipName, pollingHz: ExportGuard.exportPollingHz)
            isLiveViewSuspended = true
            return .success(currentPollingConfig)
        }
    }

    public mutating func markAwaitingCompletion() -> Result<ExportGuardPollConfig, ExportGuardError> {
        guard case .exporting(let clipName, let hz) = state else {
            return .failure(.invalidStateTransition(from: state, event: "markAwaitingCompletion"))
        }
        state = .awaitingExportCompletion(clipName: clipName, pollingHz: hz)
        isLiveViewSuspended = true
        return .success(currentPollingConfig)
    }

    public mutating func finishExport() -> Result<Void, ExportGuardError> {
        switch state {
        case .exporting, .awaitingExportCompletion:
            state = .restoringLiveView
            isLiveViewSuspended = true
            return .success(())
        case .idle, .recording, .restoringLiveView:
            return .failure(.invalidStateTransition(from: state, event: "finishExport"))
        }
    }

    public mutating func cancelOrFailExport() {
        switch state {
        case .exporting, .awaitingExportCompletion:
            state = .restoringLiveView
            isLiveViewSuspended = true
        case .idle, .recording, .restoringLiveView:
            break
        }
    }

    public mutating func liveViewResumed() -> Result<Void, ExportGuardError> {
        guard case .restoringLiveView = state else {
            return .failure(.invalidStateTransition(from: state, event: "liveViewResumed"))
        }
        state = .idle
        isLiveViewSuspended = false
        return .success(())
    }
}
