import AVFoundation
import MobileCoreServices
import Photos
import UIKit
import ImageIO
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

extension MainViewController {
    // MARK: Experimental Auto-Capture (Person Detection)
    func wirePersonAutoCapture() {
        personDetector.onDetections = { [weak self] boxes in
            guard let self = self else { return }
            let visibleBoxes = boxes.map { self.displayRect(fromSourceRect: $0) }
                .filter { !$0.isNull && !$0.isEmpty }
            self.personOverlay.normalizedBoxes = visibleBoxes
            guard self.trackAFWithPerson,
                  let first = boxes.first(where: { let rect = self.displayRect(fromSourceRect: $0); return !rect.isNull && !rect.isEmpty }) else { return }
            let now = Date().timeIntervalSince1970
            guard now - self.lastPersonAFTime >= 1.2 else { return }
            self.lastPersonAFTime = now
            // Upper-center of detected person box approximates head/eyes.
            let nx = max(0.0, min(1.0, first.midX))
            let ny = max(0.0, min(1.0, first.minY + first.height * 0.22))
            let normPt = CGPoint(x: nx, y: ny)
            let displayPoint = self.displayPoint(fromSourcePoint: normPt)
            let picPt = CGPoint(x: displayPoint.x * self.picture.bounds.width,
                                y: displayPoint.y * self.picture.bounds.height)
            let stagePt = self.picture.convert(picPt, to: self.stage)
            self.focusReticle.show(at: stagePt)
            self.camera?.autofocus(at: normPt)
        }
        personDetector.onTriggerPhoto = { [weak self] in
            guard let self = self else { return }
            self.haptic.impactOccurred()
            self.camera?.takePhoto()
        }
        personDetector.onTriggerVideo = { [weak self] start in
            guard let self = self else { return }
            if start && !self.recording {
                self.haptic.impactOccurred()
                self.camera?.setRecording(true)
            } else if !start && self.recording {
                self.haptic.impactOccurred()
                self.camera?.setRecording(false)
            }
        }
        personDetector.onStateText = { [weak self] text in
            guard let self = self, self.personDetector.mode != .off, let text = text else { return }
            self.status.text = text
        }
    }

    func cycleAutoCaptureMode() {
        let next: AutoCaptureMode
        switch personDetector.mode {
        case .off: next = .photo
        case .photo: next = .video
        case .video: next = .off
        }
        personDetector.mode = next
        autoButton.setTitle("AUTO\n\(next.rawValue)", for: .normal)
        autoButton.isOn = (next != .off)
        haptic.impactOccurred()
        status.text = next == .off ? "Auto-capture off" : "Auto-capture: \(next.rawValue) (experimental)"
    }

    func presentAutoCaptureSettings() {
        let sheet = UIAlertController(
            title: "Auto-Capture Settings (Beta)",
            message: "Mode: \(personDetector.mode.rawValue) • Boxes: \(personDetector.showOverlay ? "ON" : "OFF")",
            preferredStyle: .actionSheet
        )
        sheet.addAction(UIAlertAction(title: "Sensitivity: High (small/far person)", style: .default) { [weak self] _ in
            self?.personDetector.minAreaFraction = 0.02
            self?.personDetector.minConfidence = 0.45
            self?.status.text = "Auto sensitivity: HIGH"
        })
        sheet.addAction(UIAlertAction(title: "Sensitivity: Medium (balanced)", style: .default) { [weak self] _ in
            self?.personDetector.minAreaFraction = 0.04
            self?.personDetector.minConfidence = 0.55
            self?.status.text = "Auto sensitivity: MED"
        })
        sheet.addAction(UIAlertAction(title: "Sensitivity: Low (close subject)", style: .default) { [weak self] _ in
            self?.personDetector.minAreaFraction = 0.09
            self?.personDetector.minConfidence = 0.65
            self?.status.text = "Auto sensitivity: LOW"
        })
        for sec in [2, 4, 8] {
            sheet.addAction(UIAlertAction(title: "Photo cooldown / Video grace: \(sec)s", style: .default) { [weak self] _ in
                self?.personDetector.photoCooldown = TimeInterval(sec)
                self?.personDetector.videoExitGrace = TimeInterval(sec)
                self?.status.text = "Auto timer set to \(sec)s"
            })
        }
        let trackTitle = trackAFWithPerson ? "Track AF with Person: ON" : "Track AF with Person: OFF"
        sheet.addAction(UIAlertAction(title: trackTitle, style: .default) { [weak self] _ in
            guard let self = self else { return }
            self.trackAFWithPerson.toggle()
            self.status.text = self.trackAFWithPerson ? "Person-Lock Auto AF: ON" : "Person-Lock Auto AF: OFF"
        })
        let boxTitle = personDetector.showOverlay ? "Hide Detection Boxes" : "Show Detection Boxes"
        sheet.addAction(UIAlertAction(title: boxTitle, style: .default) { [weak self] _ in
            guard let self = self else { return }
            self.personDetector.showOverlay.toggle()
            if !self.personDetector.showOverlay { self.personOverlay.normalizedBoxes = [] }
        })
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = autoButton
            pop.sourceRect = autoButton.bounds
        }
        present(sheet, animated: true)
    }

    @objc func pinched(_ g: UIPinchGestureRecognizer) {
        if g.state == .changed || g.state == .began {
            let nextZoom = max(1.0, min(4.0, zoom * g.scale))
            g.scale = 1.0
            zoom = nextZoom
            if zoom <= 1.02 { pan = .zero }
            layoutPicture()
        }
    }
}
