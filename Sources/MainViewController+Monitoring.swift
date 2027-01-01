import AVFoundation
import MobileCoreServices
import Photos
import UIKit
import ImageIO
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

extension MainViewController {
    // MARK: Clean Feed Black-Bar Telemetry
    func layoutCleanFeedBars(area: CGRect) {
        let picFrameInView = stage.convert(picture.frame, to: view)
        let topSpace = max(0, picFrameInView.minY - area.minY)
        let bottomSpace = max(0, area.maxY - picFrameInView.maxY)
        let barH: CGFloat = 24

        let topInside = topSpace >= barH
        let bottomInside = bottomSpace >= barH

        cleanTopBar.frame = topInside
            ? CGRect(x: area.minX, y: area.minY + (topSpace - barH) / 2, width: area.width, height: barH)
            : CGRect(x: area.minX, y: area.minY + 4, width: area.width, height: barH)
        cleanBottomBar.frame = bottomInside
            ? CGRect(x: area.minX, y: picFrameInView.maxY + (bottomSpace - barH) / 2, width: area.width, height: barH)
            : CGRect(x: area.minX, y: area.maxY - barH - 4, width: area.width, height: barH)

        let elapsed = recordStart.map { max(0, Int(Date().timeIntervalSince($0))) } ?? 0
        updateCleanFeedTelemetry(elapsed: elapsed, topInside: topInside, bottomInside: bottomInside)
    }

    func updateCleanFeedTelemetry(elapsed: Int, topInside: Bool? = nil, bottomInside: Bool? = nil) {
        let tc = recording
            ? String(format: "REC %02d:%02d:%02d", elapsed / 3600, elapsed / 60 % 60, elapsed % 60)
            : "STBY"
        let camFPS = states[.framerate]?.current ?? "--"
        var camBat = ""
        if let t = latestTelemetry {
            if let pct = t.batteryPercent { camBat = "   •   CAM \(pct)%" }
            else if let txt = t.batteryLevelText, !txt.isEmpty { camBat = "   •   CAM \(txt)" }
            if t.overheatWarning { camBat += " ⚠" }
        }
        UIDevice.current.isBatteryMonitoringEnabled = true
        let phnLvl = UIDevice.current.batteryLevel
        let phnBat = phnLvl >= 0 ? "   •   📱 \(Int(phnLvl * 100))%" : ""
        let topText = "\(tc)   •   \(camFPS)   •   LIVE \(fps) fps\(camBat)\(phnBat)"

        let shutter = states[.shutter]?.current ?? "--"
        let iso = states[.iso]?.current ?? "--"
        let iris = states[.aperture]?.current ?? "--"
        let wb = states[.wb]?.current ?? "--"
        let ev = states[.ev]?.current ?? "--"
        let bottomText = "SS \(shutter)   •   ISO \(iso)   •   \(iris)   •   WB \(wb)   •   EV \(ev)"

        let area = view.bounds.inset(by: view.safeAreaInsets)
        let picFrameInView = stage.convert(picture.frame, to: view)
        let ti = topInside ?? (max(0, picFrameInView.minY - area.minY) >= 24)
        let bi = bottomInside ?? (max(0, area.maxY - picFrameInView.maxY) >= 24)

        cleanTopBar.update(text: topText, showRecDot: recording, insideBlackBar: ti)
        cleanBottomBar.update(text: bottomText, showRecDot: false, insideBlackBar: bi)
    }

    // MARK: Mini Stereo Audio VU Meter
    func toggleAudioVU() -> Bool {
        if audioVUEnabled {
            stopAudioVU()
            return false
        }
        audioVUEnabled = true
        setAnimatedVisibility(audioVU, visible: true)
        AVAudioSession.sharedInstance().requestRecordPermission { [weak self] granted in
            DispatchQueue.main.async {
                guard let self = self, self.audioVUEnabled else { return }
                guard granted else {
                    self.status.text = "Allow Microphone access for Audio VU"
                    self.stopAudioVU()
                    return
                }
                self.startAudioRecorderMetering()
            }
        }
        return true
    }

    func startAudioRecorderMetering() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.mixWithOthers, .defaultToSpeaker])
            try session.setActive(true)
            let url = URL(fileURLWithPath: "/dev/null")
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatAppleLossless),
                AVSampleRateKey: 44100.0,
                AVNumberOfChannelsKey: 2,
                AVEncoderAudioQualityKey: AVAudioQuality.min.rawValue
            ]
            let rec = try AVAudioRecorder(url: url, settings: settings)
            rec.isMeteringEnabled = true
            rec.record()
            audioRecorder = rec
            audioTimer?.invalidate()
            audioTimer = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] _ in
                guard let self = self, let r = self.audioRecorder else { return }
                r.updateMeters()
                let l = r.averagePower(forChannel: 0)
                let rt = r.averagePower(forChannel: min(1, max(0, (r.settings[AVNumberOfChannelsKey] as? Int ?? 1) - 1)))
                self.audioVU.update(leftDB: l, rightDB: rt)
            }
        } catch {
            status.text = "Audio VU error: \(error.localizedDescription)"
            stopAudioVU()
        }
    }

    func stopAudioVU() {
        audioVUEnabled = false
        audioTimer?.invalidate()
        audioTimer = nil
        audioRecorder?.stop()
        audioRecorder = nil
        audioVUButton?.isOn = false
        setAnimatedVisibility(audioVU, visible: false)
    }

    func cancelAllTimers() {
        pro.shootTimer?.invalidate()
        pro.shootTimer = nil
        pro.recStop?.cancel()
        pro.recStop = nil
        stopIntervalCapture(message: nil)
    }

    func handleIntervalCaptureTap() {
        if intervalRunning {
            stopIntervalCapture(message: "Interval stopped after \(intervalShotsTaken) shutter triggers")
            return
        }
        guard !recording else {
            status.text = "Stop video recording before starting interval photos"
            return
        }
        if let mode = camera as? ModeSwitching, !mode.isStills {
            status.text = "Switch the R8 to Stills mode for interval photos"
            return
        }
        let controller = IntervalCaptureViewController()
        controller.onStart = { [weak self] delay, every, shots in
            self?.startIntervalCapture(delay: delay, every: every, shots: shots)
        }
        controller.modalPresentationStyle = .formSheet
        present(controller, animated: true)
    }

    func startIntervalCapture(delay: TimeInterval, every: TimeInterval, shots: Int?) {
        guard !recording else {
            status.text = "Interval not started — video recording is active"
            return
        }
        if let mode = camera as? ModeSwitching, !mode.isStills {
            status.text = "Interval not started — switch the R8 to Stills mode"
            return
        }
        interval?.invalidate()
        intervalRunning = true
        intervalShotInterval = max(2, every)
        intervalShotsRemaining = shots
        intervalShotsTaken = 0
        timelapseButton?.setTitle("STOP\nINTERVAL", for: .normal)
        timelapseButton?.isOn = true
        let count = shots.map { "\($0) shots" } ?? "unlimited shots"
        status.text = String(format: "Interval armed — first shot in %.0fs, then every %.0fs (%@)", delay, intervalShotInterval, count)
        scheduleIntervalShot(after: delay)
    }

    func scheduleIntervalShot(after delay: TimeInterval) {
        guard intervalRunning else { return }
        interval?.invalidate()
        interval = Timer.scheduledTimer(withTimeInterval: max(0.1, delay), repeats: false) { [weak self] _ in
            self?.fireIntervalShot()
        }
    }

    func fireIntervalShot() {
        guard intervalRunning else { return }
        guard !recording else {
            stopIntervalCapture(message: "Interval stopped — video recording started")
            return
        }
        if let mode = camera as? ModeSwitching, !mode.isStills {
            stopIntervalCapture(message: "Interval stopped — camera is no longer in Stills mode")
            return
        }
        guard let cam = camera else {
            stopIntervalCapture(message: "Interval stopped — camera disconnected")
            return
        }

        cam.takePhoto()
        intervalShotsTaken += 1
        if let remaining = intervalShotsRemaining {
            intervalShotsRemaining = remaining - 1
            if remaining <= 1 {
                stopIntervalCapture(message: "Interval complete — \(intervalShotsTaken) shutter triggers sent")
                return
            }
        }
        let remainingText = intervalShotsRemaining.map { "\($0) left" } ?? "∞ left"
        status.text = "Interval photo \(intervalShotsTaken) sent · \(remainingText)"
        scheduleIntervalShot(after: intervalShotInterval)
    }

    func stopIntervalCapture(message: String?) {
        interval?.invalidate()
        interval = nil
        intervalRunning = false
        intervalShotsRemaining = nil
        timelapseButton?.setTitle("INTERVAL\nCAPTURE", for: .normal)
        timelapseButton?.isOn = false
        if let message = message { status.text = message }
    }
}
