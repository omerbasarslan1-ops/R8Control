import UIKit
import Vision

enum AutoCaptureMode: String, CaseIterable {
    case off = "OFF"
    case photo = "PHOTO"
    case video = "VIDEO"
}

/// Experimental on-device Vision person detector driving automatic photo/video capture.
/// Uses VNDetectHumanRectanglesRequest on iOS 13+ with VNDetectFaceRectanglesRequest fallback on iOS 12.
final class PersonAutoCapture {
    var mode: AutoCaptureMode = .off {
        didSet {
            if mode != oldValue { resetState() }
        }
    }
    var minAreaFraction: CGFloat = 0.04      // Minimum bounding-box area (0.02 high, 0.04 med, 0.09 low)
    var minConfidence: Float = 0.55
    var confirmFramesNeeded: Int = 3         // ~0.5s at ~6Hz analysis
    var photoCooldown: TimeInterval = 4.0
    var videoExitGrace: TimeInterval = 4.0
    var showOverlay: Bool = true

    /// UI callbacks invoked on the main queue.
    var onDetections: (([CGRect]) -> Void)?  // Normalized rects in UIKit coordinates (origin top-left)
    var onTriggerPhoto: (() -> Void)?
    var onTriggerVideo: ((Bool) -> Void)?    // true = start REC, false = stop REC
    var onStateText: ((String?) -> Void)?

    private let queue = DispatchQueue(label: "r8.person.detect", qos: .utility)
    private var busy = false
    private var lastAnalyzed = Date.distantPast
    private let minInterval: TimeInterval = 0.16

    private var consecutiveHits = 0
    private var lastSeenDate = Date.distantPast
    private var lastPhotoDate = Date.distantPast
    private var autoRecordingActive = false

    func resetState() {
        consecutiveHits = 0
        lastSeenDate = .distantPast
        if autoRecordingActive {
            autoRecordingActive = false
            DispatchQueue.main.async { [weak self] in
                self?.onTriggerVideo?(false)
            }
        }
        DispatchQueue.main.async { [weak self] in
            self?.onDetections?([])
            self?.onStateText?(nil)
        }
    }

    func notifyExternalRecordingState(_ recording: Bool) {
        if !recording { autoRecordingActive = false }
    }

    func process(cgImage: CGImage) {
        guard mode != .off else { return }
        let now = Date()
        guard !busy, now.timeIntervalSince(lastAnalyzed) >= minInterval else { return }
        busy = true
        lastAnalyzed = now

        let minArea = minAreaFraction
        let confThreshold = minConfidence
        let showBoxes = showOverlay

        queue.async { [weak self] in
            guard let self = self else { return }
            let boxes = self.detectNormalizedUIKitBoxes(in: cgImage, minConfidence: confThreshold, minArea: minArea)
            DispatchQueue.main.async {
                self.busy = false
                guard self.mode != .off else {
                    self.onDetections?([])
                    return
                }
                self.onDetections?(showBoxes ? boxes : [])
                self.updateStateMachine(personPresent: !boxes.isEmpty, count: boxes.count)
            }
        }
    }

    private func detectNormalizedUIKitBoxes(in image: CGImage, minConfidence: Float, minArea: CGFloat) -> [CGRect] {
        var found: [CGRect] = []
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        if #available(iOS 13.0, *) {
            let req = VNDetectHumanRectanglesRequest()
            if #available(iOS 15.0, *) { req.upperBodyOnly = false }
            if (try? handler.perform([req])) != nil, let results = req.results {
                for obs in results where obs.confidence >= minConfidence {
                    let b = obs.boundingBox
                    if b.width * b.height >= minArea {
                        // Flip Y from Vision bottom-left to UIKit top-left.
                        found.append(CGRect(x: b.minX, y: 1.0 - b.maxY, width: b.width, height: b.height))
                    }
                }
            }
        } else {
            let req = VNDetectFaceRectanglesRequest()
            if (try? handler.perform([req])) != nil, let results = req.results {
                for obs in results where obs.confidence >= minConfidence {
                    let b = obs.boundingBox
                    if b.width * b.height >= max(0.008, minArea * 0.25) {
                        found.append(CGRect(x: b.minX, y: 1.0 - b.maxY, width: b.width, height: b.height))
                    }
                }
            }
        }
        return found
    }

    private func updateStateMachine(personPresent: Bool, count: Int) {
        let now = Date()
        if personPresent {
            consecutiveHits += 1
            lastSeenDate = now
        } else {
            consecutiveHits = 0
        }

        switch mode {
        case .off:
            return
        case .photo:
            if personPresent && consecutiveHits >= confirmFramesNeeded {
                if now.timeIntervalSince(lastPhotoDate) >= photoCooldown {
                    lastPhotoDate = now
                    consecutiveHits = 0
                    onStateText?("AUTO PHOTO!")
                    onTriggerPhoto?()
                } else {
                    let rem = max(1, Int(ceil(photoCooldown - now.timeIntervalSince(lastPhotoDate))))
                    onStateText?("COOLDOWN \(rem)s")
                }
            } else if personPresent {
                onStateText?("PERSON \(consecutiveHits)/\(confirmFramesNeeded)")
            } else {
                onStateText?("AUTO PHOTO ARMED")
            }

        case .video:
            if autoRecordingActive {
                if personPresent {
                    onStateText?("AUTO REC (\(count))")
                } else {
                    let away = now.timeIntervalSince(lastSeenDate)
                    if away >= videoExitGrace {
                        autoRecordingActive = false
                        onStateText?("AUTO VIDEO ARMED")
                        onTriggerVideo?(false)
                    } else {
                        let rem = max(1, Int(ceil(videoExitGrace - away)))
                        onStateText?("STOP IN \(rem)s")
                    }
                }
            } else {
                if personPresent && consecutiveHits >= confirmFramesNeeded {
                    autoRecordingActive = true
                    onStateText?("AUTO REC!")
                    onTriggerVideo?(true)
                } else if personPresent {
                    onStateText?("PERSON \(consecutiveHits)/\(confirmFramesNeeded)")
                } else {
                    onStateText?("AUTO VIDEO ARMED")
                }
            }
        }
    }
}
