import AVFoundation
import MobileCoreServices
import Photos
import UIKit
import ImageIO
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

extension MainViewController {
    // MARK: Phone recording and stills
    func togglePhoneRecording() -> Bool {
        if recorder.isRecording {
            recorder.finish { [weak self] message in self?.status.text = message }
            return false
        }
        PHPhotoLibrary.requestAuthorization { _ in }
        recorder.begin()
        status.text = "Recording preview on this device"
        return true
    }

    func grab() {
        guard let image = lastImage else { return }
        PHPhotoLibrary.shared().performChanges({
            _ = PHAssetChangeRequest.creationRequestForAsset(from: UIImage(cgImage: image))
        }) { [weak self] ok, _ in
            DispatchQueue.main.async { self?.status.text = ok ? "Frame saved to Photos" : "Allow Photos access" }
        }
    }

    func tick() {
        fps = frames
        frames = 0
        refreshHUDRailLabels()
        var elapsed = 0
        if let start = recordStart {
            elapsed = max(0, Int(Date().timeIntervalSince(start)))
        }
        recPill.update(recording: recording, elapsed: elapsed)
        recPill.isHidden = hudMode != .normal

        var parts: [String] = ["\(fps)fps"]
        if let cam = latestTelemetry {
            if let pct = cam.batteryPercent {
                parts.append("📷\(pct)%")
            } else if let txt = cam.batteryLevelText, !txt.isEmpty {
                parts.append("📷\(txt)")
            }
            if let measured = cam.uniqueLiveViewFPS ?? cam.liveViewFPS {
                parts.append(String(format: "LV %.0f", measured))
            }
            if let transfer = cam.transferMilliseconds {
                parts.append(String(format: "USB %.0fms", transfer))
            }
            if cam.overheatWarning { parts.append("⚠") }
        }
        if let phoneMS = lastPhoneProcessingMilliseconds {
            parts.append(String(format: "APP %.0fms", phoneMS))
        }

        UIDevice.current.isBatteryMonitoringEnabled = true
        let level = UIDevice.current.batteryLevel
        let phoneLow = level >= 0 && level < 0.15 && UIDevice.current.batteryState != .charging
        if phoneLow && !warnedPhoneBattery { showWarning("iPhone battery below 15%") }
        warnedPhoneBattery = phoneLow
        if level >= 0 { parts.append("📱\(Int(level * 100))%") }
        timeLabel.adjustsFontSizeToFitWidth = true
        timeLabel.minimumScaleFactor = 0.62
        timeLabel.text = parts.joined(separator: " ")
        updateCleanFeedTelemetry(elapsed: elapsed)
    }
}
