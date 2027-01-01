import AVFoundation
import MobileCoreServices
import Photos
import UIKit
import ImageIO
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

extension MainViewController {
    // MARK: Focus Pull A <-> B
    func wireFocusPullBar() {
        focusPullBar.onSetA = { [weak self] in
            guard let self = self else { return }
            self.focusPointA = self.focusPos
            self.status.text = "Focus Point A saved (\(self.focusPos))"
            self.focusPullBar.update(current: self.focusPos, pointA: self.focusPointA, pointB: self.focusPointB, moving: self.focusPullTimer != nil)
        }
        focusPullBar.onSetB = { [weak self] in
            guard let self = self else { return }
            self.focusPointB = self.focusPos
            self.status.text = "Focus Point B saved (\(self.focusPos))"
            self.focusPullBar.update(current: self.focusPos, pointA: self.focusPointA, pointB: self.focusPointB, moving: self.focusPullTimer != nil)
        }
        focusPullBar.onGoA = { [weak self] in
            guard let self = self, let a = self.focusPointA else { self?.status.text = "Save Point A first"; return }
            self.startFocusPull(to: a)
        }
        focusPullBar.onGoB = { [weak self] in
            guard let self = self, let b = self.focusPointB else { self?.status.text = "Save Point B first"; return }
            self.startFocusPull(to: b)
        }
        focusPullBar.onStop = { [weak self] in self?.stopFocusPull() }
        focusPullBar.onReset = { [weak self] in
            guard let self = self else { return }
            self.stopFocusPull()
            self.focusPos = 0
            self.focusPointA = nil
            self.focusPointB = nil
            self.status.text = "Focus scale reset to 0"
            self.focusPullBar.update(current: 0, pointA: nil, pointB: nil, moving: false)
        }
        focusPullBar.onSpeedChange = { [weak self] idx in self?.focusSpeedIndex = idx }
    }

    func stepFocus(_ step: Int) {
        focusPos += step
        camera?.focus(step: step)
        focusPullBar.update(current: focusPos, pointA: focusPointA, pointB: focusPointB, moving: focusPullTimer != nil)
    }

    func startFocusPull(to target: Int) {
        stopFocusPull()
        guard target != focusPos else { status.text = "Already at target focus point"; return }
        let stepSize: Int
        let delay: TimeInterval
        switch focusSpeedIndex {
        case 0: stepSize = 1; delay = 0.24 // slow cinema pull
        case 2: stepSize = 3; delay = 0.12 // fast rack
        default: stepSize = 2; delay = 0.17 // medium
        }
        let startPos = focusPos
        let totalDiff = abs(target - startPos)
        let ticks = max(1, Int(ceil(Double(totalDiff) / Double(stepSize))))
        var curve = R8FeatureHub.shared.focusPullCurve
        curve.setPointA(startPos)
        curve.setPointB(target)
        let deltas = curve.stepDeltas(totalTicks: ticks)
        var tickIndex = 0
        focusPullTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            if tickIndex >= deltas.count {
                let remaining = target - self.focusPos
                if remaining != 0 { self.stepFocus(remaining) }
                self.stopFocusPull()
                self.status.text = "Focus pull complete (\(self.focusPos)) · \(curve.easing.rawValue)"
                return
            }
            let s = deltas[tickIndex]
            tickIndex += 1
            if s != 0 { self.stepFocus(s) }
        }
        focusPullBar.update(current: focusPos, pointA: focusPointA, pointB: focusPointB, moving: true)
    }

    func stopFocusPull() {
        focusPullTimer?.invalidate()
        focusPullTimer = nil
        focusPullBar.update(current: focusPos, pointA: focusPointA, pointB: focusPointB, moving: false)
    }
}
