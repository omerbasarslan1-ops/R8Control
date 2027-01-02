import UIKit

final class ProState {
    var lastAFBox: CGRect?
    let afBox = CAShapeLayer()
    var meterTimer: Timer?
    let meterLabel = UILabel()
    var shootTimer: Timer?
    var recStop: DispatchWorkItem?
}

extension MainViewController {
    func presentToolbox() {
        let items: [ToolItem] = [
            ToolItem(title: "AF test & calibrate", subtitle: "Finds where the camera really puts its AF box") { [weak self] in self?.runAFTest() },
            ToolItem(title: "Reset AF calibration", subtitle: "Back to raw tap positions") { [weak self] in
                AFCalibration.reset()
                self?.status.text = "AF calibration cleared"
            },
            ToolItem(title: "Touch lock", subtitle: "Ignore touches until you hold the screen") { [weak self] in
                guard let self = self else { return }
                self.view.addSubview(TouchLockView(frame: self.view.bounds))
            },
            ToolItem(title: "Exposure meter", subtitle: "Average, centre and clipping of the preview") { [weak self] in self?.toggleMeter() },
            ToolItem(title: "4K / FHD / FPS / IS", subtitle: "Switch resolution, frame rate, IS & 180° shutter") { [weak self] in
                self?.presentVideoFormatSheet()
            },
            ToolItem(title: "IS / 4K / FPS Auto-Map", subtitle: "Live 0xD1xx USB/PTP-IP opcode discovery") { [weak self] in
                self?.presentPropInspector()
            },
            ToolItem(title: "180° shutter", subtitle: "Pick your frame rate, sets the matching shutter") { [weak self] in
                self?.choose("Frame rate", [("24 fps", 24.0), ("25 fps", 25.0), ("30 fps", 30.0), ("50 fps", 50.0), ("60 fps", 60.0), ("100 fps", 100.0), ("120 fps", 120.0)]) { fpsVal in
                    let shutters = self?.states[.shutter]?.options ?? []
                    if let target = VideoFormatHelper.shutter180Option(for: fpsVal, available: shutters) {
                        self?.camera?.set(.shutter, to: target)
                        self?.status.text = "180° shutter → \(target)"
                    }
                }
            },
            ToolItem(title: "Exposure bracket", subtitle: "Three photos: darker, normal, brighter (EV)") { [weak self] in self?.bracket() },
            ToolItem(title: "Intervalometer", subtitle: "A set number of photos, evenly spaced") { [weak self] in
                self?.choose("Plan", [("10 photos, 3s apart", (10, 3.0)), ("30 photos, 5s apart", (30, 5.0)),
                                      ("120 photos, 5s apart", (120, 5.0)), ("300 photos, 10s apart", (300, 10.0))]) { plan in
                    self?.intervalShoot(count: plan.0, every: plan.1)
                }
            },
            ToolItem(title: "Countdown photo", subtitle: "Big on-screen countdown") { [weak self] in
                self?.choose("Delay", [("3 seconds", 3), ("5 seconds", 5), ("10 seconds", 10)]) { self?.countdown($0) }
            },
            ToolItem(title: "Timed recording", subtitle: "Starts recording and stops by itself") { [weak self] in
                self?.choose("Length", [("10 seconds", 10.0), ("30 seconds", 30.0), ("1 minute", 60.0), ("5 minutes", 300.0)]) { self?.timedRecord($0) }
            },
            ToolItem(title: "Stop timers", subtitle: "Cancels intervalometer and timed recording") { [weak self] in
                self?.pro.shootTimer?.invalidate()
                self?.pro.recStop?.cancel()
                self?.status.text = "Timers stopped"
            },
            ToolItem(title: "Max brightness", subtitle: "Toggle full screen brightness for outdoors") { [weak self] in
                UIScreen.main.brightness = UIScreen.main.brightness > 0.95 ? 0.5 : 1.0
                self?.status.text = "Brightness changed"
            },
            ToolItem(title: "Send report", subtitle: "Share the log when something fails") { [weak self] in self?.shareReport() },
            ToolItem(title: "Check for update", subtitle: "Build \(UpdateChecker.build)") { [weak self] in
                if let s = self { UpdateChecker.check(from: s, silent: false) }
            }
        ]
        let nav = UINavigationController(rootViewController: ToolboxViewController(items: items))
        nav.navigationBar.barStyle = .black
        nav.modalPresentationStyle = .formSheet
        present(nav, animated: true)
    }

    func choose<T>(_ title: String, _ options: [(String, T)], _ pick: @escaping (T) -> Void) {
        let a = UIAlertController(title: title, message: nil, preferredStyle: .alert)
        for option in options {
            a.addAction(UIAlertAction(title: option.0, style: .default) { _ in pick(option.1) })
        }
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        present(a, animated: true)
    }

    func countdown(_ seconds: Int) {
        guard seconds > 0 else { camera?.takePhoto(); return }
        let l = UILabel(frame: view.bounds)
        l.text = "\(seconds)"
        l.textAlignment = .center
        l.textColor = .white
        l.font = UIFont.monospacedDigitSystemFont(ofSize: 140, weight: .heavy)
        view.addSubview(l)
        haptic.impactOccurred()
        l.transform = CGAffineTransform(scaleX: 1.6, y: 1.6)
        UIView.animate(withDuration: 0.95, animations: {
            l.transform = CGAffineTransform(scaleX: 0.7, y: 0.7)
            l.alpha = 0
        })
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            l.removeFromSuperview()
            self?.countdown(seconds - 1)
        }
    }

    func intervalShoot(count: Int, every: TimeInterval) {
        pro.shootTimer?.invalidate()
        var done = 0
        let shoot: (Timer) -> Void = { [weak self] timer in
            done += 1
            self?.camera?.takePhoto()
            self?.status.text = "Intervalometer \(done)/\(count)"
            if done >= count { timer.invalidate() }
        }
        pro.shootTimer = Timer.scheduledTimer(withTimeInterval: every, repeats: true, block: shoot)
        pro.shootTimer?.fire()
    }

    func timedRecord(_ seconds: TimeInterval) {
        pro.recStop?.cancel()
        camera?.setRecording(true)
        let stop = DispatchWorkItem { [weak self] in self?.camera?.setRecording(false) }
        pro.recStop = stop
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: stop)
    }

    func bracket() {
        guard let ev = states[.ev], let i = ev.options.firstIndex(of: ev.current), ev.options.count > 6 else {
            status.text = "Bracket needs EV control (use P, Av or Tv)"
            return
        }
        let original = ev.current
        let values = [max(0, i - 3), i, min(ev.options.count - 1, i + 3)].map { ev.options[$0] }
        for (n, value) in values.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(n) * 2) { [weak self] in
                self?.camera?.set(.ev, to: value)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self?.camera?.takePhoto() }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6.5) { [weak self] in self?.camera?.set(.ev, to: original) }
    }

    func toggleMeter() {
        if pro.meterTimer != nil {
            pro.meterTimer?.invalidate()
            pro.meterTimer = nil
            pro.meterLabel.removeFromSuperview()
            return
        }
        let l = pro.meterLabel
        l.textColor = .white
        l.font = UIFont.monospacedDigitSystemFont(ofSize: 13, weight: .bold)
        l.textAlignment = .center
        l.backgroundColor = UIColor(white: 0, alpha: 0.6)
        l.frame = CGRect(x: 0, y: 0, width: 250, height: 24)
        stage.addSubview(l)
        pro.meterTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            guard let self = self, let image = self.lastImage else { return }
            let w = 48, h = 32
            var px = [UInt8](repeating: 0, count: w * h)
            px.withUnsafeMutableBytes { raw in
                let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
                ctx?.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            }
            var total = 0, centre = 0, centreCount = 0, clipped = 0
            for y in 0..<h {
                for x in 0..<w {
                    let v = Int(px[y * w + x])
                    total += v
                    if v >= 250 { clipped += 1 }
                    if abs(x - w / 2) < 6 && abs(y - h / 2) < 4 { centre += v; centreCount += 1 }
                }
            }
            l.text = "AVG \(total * 100 / (w * h * 255))%  CTR \(centre * 100 / (max(1, centreCount) * 255))%  CLIP \(clipped * 100 / (w * h))%"
            l.center = CGPoint(x: self.stage.bounds.midX, y: self.stage.bounds.maxY - 18)
        }
    }

    func shareReport() {
        let device = UIDevice.current
        let text = "R8 Control build \(UpdateChecker.build), \(device.model), iOS \(device.systemVersion)\nStatus: \(status.text ?? "")\n\n" + DebugLog.shared.allText()
        let share = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        share.popoverPresentationController?.sourceView = view
        share.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        present(share, animated: true)
    }
}
