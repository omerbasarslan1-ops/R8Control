import AVFoundation
import MobileCoreServices
import Photos
import UIKit
import ImageIO
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

extension MainViewController {
    // MARK: HUD format keys
    /// "4K 29.97p" -> ("4K", "29.97p")
    func formatParts(_ name: String) -> (size: String, rate: String) {
        let base = name.components(separatedBy: " (option")[0]
        guard base != "Not reported" else { return ("--", "--") }
        guard let cut = base.range(of: " ", options: .backwards) else { return ("--", "--") }
        return (String(base[..<cut.lowerBound]), String(base[cut.upperBound...]))
    }

    func pickFormat(resolution: Bool, from key: UIView) {
        guard let usb = camera as? ModeSwitching, !usb.videoFormats.isEmpty else {
            status.text = "Connect by USB in movie mode to list formats"
            return
        }
        let all = usb.videoFormats.map { formatParts($0) }
        let now = formatParts(usb.videoFormat)
        let sheet = UIAlertController(title: resolution ? "Resolution" : "Frame rate", message: nil, preferredStyle: .actionSheet)
        var shown: [String] = []
        for part in all {
            let value = resolution ? part.size : part.rate
            if shown.contains(value) || (!resolution && part.size != now.size) { continue }
            shown.append(value)
            // Keep the other half of the format when the camera offers that pair.
            let pair = all.contains(where: { $0.size == value && $0.rate == now.rate })
            let size = resolution ? value : now.size
            let rate = resolution ? (pair ? now.rate : part.rate) : value
            let mark = value == (resolution ? now.size : now.rate) ? "✓ " : ""
            sheet.addAction(UIAlertAction(title: mark + value, style: .default) { _ in
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                usb.setVideoFormat(size: size, rate: rate)
            })
        }
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        sheet.popoverPresentationController?.sourceView = key
        sheet.popoverPresentationController?.sourceRect = key.bounds
        present(sheet, animated: true)
    }
    func cameraFrame(_ jpeg: Data) {
        if CameraRelayServer.shared.hasClients { CameraRelayServer.shared.broadcastFrame(jpeg) }
        // Keep the newest frame that arrives while one is being drawn instead of dropping it.
        if processing { waitingFrame = jpeg; return }
        processing = true
        let a = assists
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let width = a.needsPixels ? (isPad ? 640 : 720) : 960
        let legacy = isLegacyLowMemoryDevice
        let began = Date()
        work.async {
            // Full decode (build 39, 30 fps). Only low-memory devices decode straight to a smaller size.
            let source: CGImage?
            if legacy {
                let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                kCGImageSourceThumbnailMaxPixelSize: 640,
                                                kCGImageSourceShouldCacheImmediately: true]
                source = CGImageSourceCreateWithData(jpeg as CFData, nil)
                    .flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options as CFDictionary) }
            } else {
                source = UIImage(data: jpeg)?.cgImage
            }
            let result = source.map { Imaging.process($0, a, maxWidth: width) }
            DispatchQueue.main.async {
                self.processing = false
                let ms = 1000 * Date().timeIntervalSince(began)
                self.lastPhoneProcessingMilliseconds = ms
                if ms > 33, Date().timeIntervalSince(self.slowLoggedAt) > 5 {
                    self.slowLoggedAt = Date()
                    DebugLog.shared.add(String(format: "LV phone processing %.0f ms per frame (over 33 ms)", ms))
                }
                defer {
                    if let next = self.waitingFrame { self.waitingFrame = nil; self.cameraFrame(next) }
                }
                guard let original = source, let r = result else { return }
                if !self.connectView.isHidden && self.connectView.alpha == 1 {
                    self.connectView.setShown(false)
                    Haptics.success()
                }
                self.frames += 1
                self.lastImage = original
                self.recorder.append(original)
                self.personDetector.process(cgImage: original)
                if self.lutSplitEnabled && self.assists.hasLUT,
                   let splitImg = self.makeSplitImage(raw: original, graded: r.image) {
                    self.picture.image = splitImg
                } else {
                    self.picture.image = UIImage(cgImage: r.image)
                }
                if let bins = r.histogram { self.histogram.bins = bins }
                if let wave = r.waveform { self.waveform.image = UIImage(cgImage: wave) }
                if let vec = r.vectorscope { self.vectorscopeView.image = UIImage(cgImage: vec) }
                if ExternalMonitor.shared.isConnected {
                    ExternalMonitor.shared.updateFrame(UIImage(cgImage: r.image), squeeze: self.squeeze, flipped: self.flipped)
                }
                if WebMonitorServer.shared.isRunning && WebMonitorServer.shared.hasConnectedClients {
                    WebMonitorServer.shared.updateFrame(cgImage: r.image)
                }
                let size = CGSize(width: original.width, height: original.height)
                if size != self.imageSize { self.imageSize = size; self.view.setNeedsLayout(); self.layoutPicture() }
            }
        }
    }

    // MARK: Side-Panel HUD Rails & LUT Split
    func wireHUD() {
        hud.isHidden = true
        hud.alpha = 0
        hud.onSettings = { [weak self] in self?.presentSettings() }
        hud.onMain = { [weak self] in
            guard let self = self else { return }
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            if self.recording || !self.lastStills { self.camera?.setRecording(!self.recording) }
            else { self.flashShutter(); self.camera?.takePhoto() }
        }
        hud.onKey = { [weak self] key, view in
            guard let self = self else { return }
            let usb = self.camera as? ModeSwitching
            switch key {
            case .resolution: self.pickFormat(resolution: true, from: view)
            case .rate: self.pickFormat(resolution: false, from: view)
            case .quality: usb?.cycleQuality()
            case .system: usb?.switchVideoSystem(to: usb?.currentSystem == .pal ? .ntsc : .pal)
            case .shutter: self.openSettingAndPrompt(.shutter)
            case .iris: self.openSettingAndPrompt(.aperture)
            case .iso: self.openSettingAndPrompt(.iso)
            case .wb: self.openSettingAndPrompt(.wb)
            case .kelvin: self.openSettingAndPrompt(.kelvin)
            case .drive: self.openSettingAndPrompt(.driveMode)
            case .shutterType: usb?.toggleShutterType()
            case .zoom:
                self.camZoom = self.camZoom == 1 ? 5 : (self.camZoom == 5 ? 10 : 1)
                self.camera?.setCameraZoom(level: self.camZoom)
                self.refreshHUDRailLabels()
            case .lut: self.presentLUTMenu()
            case .liveRate:
                if (self.camera as? USBCamera)?.requires45 == true {
                    self.showToast("45 Hz is locked on for 50p and faster")
                    return
                }
                USBCamera.prefers45.toggle()
                DebugLog.shared.add("Live view \(USBCamera.prefers45 ? 45 : 30) Hz")
                self.refreshHUDRailLabels()
            }
        }
    }

    func refreshHUDRailLabels() {
        syncVideoFormatSetting()
        let usb = camera as? ModeSwitching
        let stills = usb?.isStills ?? false
        if stills != lastStills {
            lastStills = stills
            if intervalRunning && !stills {
                stopIntervalCapture(message: "Interval stopped — camera switched to Movie mode")
            }
            camZoom = 1
            hapticDial.dismissSelf()
            view.setNeedsLayout()
        }
        let elapsed = recordStart.map { max(0, Int(Date().timeIntervalSince($0))) } ?? 0
        hud.update(stills: stills, recording: recording,
                   showKelvin: states[.wb]?.current == "Kelvin", elapsed: elapsed)

        let format = formatParts(usb?.videoFormat ?? "")
        hud.setValue(.resolution, format.size)
        hud.setValue(.rate, format.rate)
        hud.setValue(.quality, usb?.qualityLabel ?? "--")
        hud.setValue(.system, usb?.currentSystem?.rawValue ?? "--")
        hud.setValue(.shutterType, usb?.shutterType ?? "--")
        let settings: [(HUDControls.Key, Setting)] = [(.shutter, .shutter), (.iris, .aperture), (.iso, .iso),
                                                      (.wb, .wb), (.kelvin, .kelvin), (.drive, .driveMode)]
        for (key, setting) in settings { hud.setValue(key, states[setting]?.current ?? "--") }
        hud.setValue(.zoom, "\(camZoom)x", on: camZoom > 1)
        let forced = (camera as? USBCamera)?.requires45 ?? false
        hud.setValue(.liveRate, forced || USBCamera.prefers45 ? "45" : "30", on: forced)
        let lut = assists.lutName.count > 6 ? String(assists.lutName.prefix(6)) : assists.lutName
        hud.setValue(.lut, lut, on: assists.hasLUT)
    }

    @objc func orientationFlipped() { view.setNeedsLayout() }

    var isLegacyLowMemoryDevice: Bool {
        let info = ProcessInfo.processInfo
        if info.physicalMemory <= 2_200_000_000 { return true }
        return UIDevice.current.userInterfaceIdiom == .pad && UIScreen.main.scale <= 2.0 && info.processorCount <= 2
    }

    func switchToPTPIP(host: String) {
        DebugLog.shared.add("Auto-switching from CCAPI to PTP/IP on \(host):15740")
        camera?.disconnect()
        let transport = PTPIPTransport(host: host)
            let usbCam = USBCamera(transport: transport)
            usbCam.delegate = self
            camera = usbCam
            usbCam.connect()
    }

    func isUSBOrPTPIPConnection() -> Bool {
        return camera is USBCamera
    }

    func presentVideoFormatSheet() {
        syncVideoFormatSetting()
        let vc = VideoFormatSheetViewController(
            isUSBOrPTPIP: isUSBOrPTPIPConnection(),
            currentFramerate: { [weak self] in
                guard let self = self else { return nil }
                self.syncVideoFormatSetting()
                return self.states[.framerate]
            },
            currentIS: { [weak self] in self?.states[.stabilization] },
            currentShutters: { [weak self] in self?.states[.shutter]?.options ?? [] },
            onSelectFramerate: { [weak self] opt in self?.setVideoFormatOption(opt) },
            onSelectIS: { [weak self] in self?.camera?.set(.stabilization, to: $0) },
            onSelectShutter: { [weak self] opt in self?.camera?.set(.shutter, to: opt) },
            onOpenMapper: { [weak self] in self?.presentPropInspector() }
        )
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .formSheet
        present(nav, animated: true)
    }

    func presentPropInspector() {
        let vc = PropInspectorViewController()
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .formSheet
        present(nav, animated: true)
    }

    func openSettingAndPrompt(_ s: Setting) {
        let options = states[s]?.options ?? []
        guard !options.isEmpty else {
            status.text = "\(s.title) locked or not reported by camera over USB"
            haptic.impactOccurred()
            return
        }
        let current = states[s]?.current ?? options[0]
        hapticDial.present(title: s.title, current: current, options: options) { [weak self] picked in
            self?.camera?.set(s, to: picked)
            self?.refreshHUDRailLabels()
        }
    }

    func makeSplitImage(raw: CGImage, graded: CGImage) -> UIImage? {
        let w = graded.width, h = graded.height
        guard w > 4, h > 4 else { return nil }
        let half = w / 2
        UIGraphicsBeginImageContextWithOptions(CGSize(width: w, height: h), true, 1)
        defer { UIGraphicsEndImageContext() }
        if let leftCrop = raw.cropping(to: CGRect(x: 0, y: 0, width: raw.width / 2, height: raw.height)) {
            UIImage(cgImage: leftCrop).draw(in: CGRect(x: 0, y: 0, width: half, height: h))
        }
        if let rightCrop = graded.cropping(to: CGRect(x: half, y: 0, width: w - half, height: h)) {
            UIImage(cgImage: rightCrop).draw(in: CGRect(x: half, y: 0, width: w - half, height: h))
        }
        return UIGraphicsGetImageFromCurrentImageContext()
    }
}
