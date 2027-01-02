import AVFoundation
import MobileCoreServices
import Photos
import UIKit
import ImageIO
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

// MARK: Settings
extension MainViewController {
    func presentSettings() {
        if editingLayout { return }
        let vc = SettingsViewController { [weak self] in self?.settingsSections() ?? [] }
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .formSheet
        present(nav, animated: true)
    }

    func combinedBatteryText() -> String {
        let cam: String
        if let pct = latestTelemetry?.batteryPercent { cam = "CAM \(pct)%" }
        else if let txt = latestTelemetry?.batteryLevelText, !txt.isEmpty { cam = "CAM \(txt)" }
        else { cam = "CAM --" }
        let lvl = UIDevice.current.batteryLevel
        let phn = lvl >= 0 ? "iPhone \(Int(lvl * 100))%" : "iPhone --"
        return "\(cam) · \(phn)"
    }

    func liveViewDiagnosticText() -> String {
        guard let telemetry = latestTelemetry,
              let rate = telemetry.uniqueLiveViewFPS ?? telemetry.liveViewFPS else { return "--" }
        var parts = [String(format: "%.1f fps", rate)]
        if let ms = telemetry.transferMilliseconds { parts.append("USB \(Int(ms.rounded())) ms") }
        if let phoneMS = lastPhoneProcessingMilliseconds { parts.append("APP \(Int(phoneMS.rounded())) ms") }
        return parts.joined(separator: " · ")
    }

    func settingsSections() -> [SettingsSection] {
        let forced45 = (camera as? USBCamera)?.requires45 ?? false
        func camRow(_ s: Setting, _ name: String, _ hint: String) -> SettingsRow {
            let state = states[s]
            let options = state?.options ?? []
            return SettingsRow(title: name, hint: hint, value: state?.current ?? "Not reported",
                               locked: options.isEmpty ? "Camera is not connected or has locked this" : nil) { [weak self] host, cell in
                let sheet = UIAlertController(title: name, message: nil, preferredStyle: .actionSheet)
                options.forEach { option in
                    sheet.addAction(UIAlertAction(title: option, style: .default) { _ in self?.camera?.set(s, to: option) })
                }
                sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
                sheet.popoverPresentationController?.sourceView = cell
                sheet.popoverPresentationController?.sourceRect = cell.bounds
                host.present(sheet, animated: true)
            }
        }
        // Reuses the HUD button so its highlight stays in step with the setting.
        func toolRow(_ id: String, _ name: String, _ hint: String, _ value: String) -> SettingsRow {
            return SettingsRow(title: name, hint: hint, value: value, locked: nil) { [weak self] _, _ in
                self?.tools.buttons.first(where: { $0.currentTitle?.hasPrefix(id) == true })?.onTap?()
            }
        }
        func open(_ name: String, _ hint: String, _ action: @escaping (MainViewController) -> Void) -> SettingsRow {
            return SettingsRow(title: name, hint: hint, value: "›", locked: nil) { [weak self] host, _ in
                host.dismiss(animated: true) { if let s = self { action(s) } }
            }
        }
        func monitorRow(_ name: String, _ hint: String, _ value: String,
                        _ action: @escaping (MainViewController) -> Void) -> SettingsRow {
            return SettingsRow(title: name, hint: hint, value: value, locked: nil) { [weak self] _, _ in
                guard let s = self else { return }
                action(s)
            }
        }
        let onOff: (Bool) -> String = { $0 ? "On" : "Off" }
        let extendedSettings: [(Setting, String, String)] = [
            (.colorSpace, "Color Space", "sRGB or Adobe RGB"),
            (.wbAdjustA, "White Balance Shift A", "Blue / amber axis"),
            (.wbAdjustB, "White Balance Shift B", "Magenta / green axis"),
            (.autoPowerOff, "Auto Power Off", "Camera inactivity timer"),
            (.highISONR, "High ISO Noise Reduction", "Off, Low, Normal, High or Multi-Shot"),
            (.autoLightingOptimization, "Auto Lighting Optimization", "In-camera highlight/shadow optimization"),
            (.aspectRatio, "Photo Aspect Ratio", "3:2, 1:1, 4:3, 16:9 or 1.6x"),
            (.aeb, "Auto Exposure Bracketing", "Exposure bracket range")
        ]
        let extendedRows = extendedSettings.compactMap { item -> SettingsRow? in
            let (setting, title, hint) = item
            guard let state = states[setting], !state.options.isEmpty else { return nil }
            return camRow(setting, title, hint)
        }
        let discoveryRow = SettingsRow(
            title: "Discover More Canon EOS Controls",
            hint: "Request documented R8 descriptors. A setting appears only when the camera returns choices.",
            value: "Scan",
            locked: camera is USBCamera ? nil : "USB / PTP-IP connection required"
        ) { [weak self] _, _ in
            (self?.camera as? USBCamera)?.discoverExtendedEOSSettings()
        }
        let extendedEOSSection = SettingsSection(
            title: "Additional Canon EOS Controls",
            rows: extendedRows + [discoveryRow]
        )
        var focusRows: [SettingsRow] = [
            camRow(.afOperation, "AF Operation", "One-Shot, AI Servo or AI Focus")
        ]
        for item in [
            (Setting.afMethod, "AF Area / Method", "Camera-reported AF area choices"),
            (.continuousAF, "Continuous AF", "Continuous autofocus in live view"),
            (.movieServoAF, "Movie Servo AF", "Camera-reported continuous movie AF")
        ] as [(Setting, String, String)] {
            if let state = states[item.0], !state.options.isEmpty {
                focusRows.append(camRow(item.0, item.1, item.2))
            }
        }
        focusRows.append(SettingsRow(
            title: "Person Tracking AF (iPhone Vision)",
            hint: "Phone-side human detection sends AF points while Auto Capture is armed; this is not Canon Eye Detection.",
            value: onOff(trackAFWithPerson), locked: nil
        ) { [weak self] _, _ in
            guard let self = self else { return }
            self.trackAFWithPerson.toggle()
            self.status.text = self.trackAFWithPerson ? "Phone Vision person AF: ON" : "Phone Vision person AF: OFF"
        })
        focusRows.append(toolRow("PEAKING", "Focus Peaking", "Highlights sharp edges", onOff(assists.peaking)))
        focusRows.append(SettingsRow(
            title: "Focus Bracketing",
            hint: "The R8 has an in-camera focus-bracketing mode, but Build 65 did not validate a remote PTP control.",
            value: "Camera menu", locked: "Not available through validated remote control", action: nil
        ))
        return [
            SettingsSection(title: "Exposure & Image", rows: [
                camRow(.shutter, "Shutter Speed", "Exposure time. May be locked by HF Anti-Flicker"),
                camRow(.aperture, "Aperture", "Iris opening"),
                camRow(.iso, "ISO", "Sensor sensitivity"),
                camRow(.wb, "White Balance", "Colour of the light"),
                camRow(.meteringMode, "Metering", "How exposure is measured"),
                camRow(.driveMode, "Drive", "Single, continuous or timer"),
                camRow(.ev, "Exposure Compensation", "In-camera exposure compensation"),
                camRow(.pictureStyle, "Picture Style", "In-camera look"),
                SettingsRow(title: "Image Quality (RAW / cRAW / JPEG)",
                            hint: "Remote changes are disabled. Canon D120 is a packed 16-bit RAW/JPEG pair; the old app sent it as a 32-bit ordinal and could trigger ERR70. Change this setting on the camera for now.",
                            value: "Camera menu", locked: "Remote write disabled for safety", action: nil),
                SettingsRow(title: "Bulb Timer",
                            hint: "Remote held-shutter timing was not validated in Build 65; use the R8's own Bulb Timer menu.",
                            value: "Camera menu", locked: "Not yet remotely controllable", action: nil)]),
                SettingsSection(title: "Focus & Zoom", rows: focusRows),
            SettingsSection(title: "Video & Monitor", rows: [
                open("Video Format / FPS / IS", "Select 4K or FHD, frame rate, Movie Digital IS and 180° shutter") { $0.presentVideoFormatSheet() },
                SettingsRow(title: "Live View Poll Rate", hint: "45 Hz by default, 30 Hz on low-memory hardware. 50p and faster always use 45 Hz.",
                            value: forced45 || USBCamera.prefers45 ? "45 Hz" : "30 Hz",
                            locked: forced45 ? "Locked to 45 Hz for 50p and faster" : nil) { _, _ in
                    USBCamera.prefers45.toggle()
                    DebugLog.shared.add("Live view poll \(USBCamera.prefers45 ? 45 : 30) Hz")
                },
                SettingsRow(title: "Self Test", hint: "Stop recording first. Takes about 3 minutes",
                            value: "Run", locked: camera is ModeSwitching ? nil : "Needs a USB or Wi-Fi connection") { [weak self] host, _ in
                    (self?.camera as? ModeSwitching)?.runSelfTest()
                    host.dismiss(animated: true)
                },
                SettingsRow(title: "Movie / Stills", hint: "Switches the camera over USB or Wi-Fi", value: "›",
                            locked: camera is ModeSwitching ? nil : "Needs a USB or Wi-Fi connection") { [weak self] host, cell in
                    let sheet = UIAlertController(title: "Movie / Stills", message: nil, preferredStyle: .actionSheet)
                    for (title, on) in [("Movie", true), ("Stills", false)] {
                        sheet.addAction(UIAlertAction(title: title, style: .default) { _ in (self?.camera as? ModeSwitching)?.setMovieMode(on) })
                    }
                    sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
                    sheet.popoverPresentationController?.sourceView = cell
                    sheet.popoverPresentationController?.sourceRect = cell.bounds
                    host.present(sheet, animated: true)
                },
                SettingsRow(title: "Shooting Mode", hint: "P, Tv, Av, Manual",
                            value: (camera as? ModeSwitching)?.shootingMode ?? "Not reported",
                            locked: ((camera as? ModeSwitching)?.shootingModes.isEmpty ?? true) ? "Use the camera's mode dial" : nil) { [weak self] host, cell in
                    guard let usb = self?.camera as? ModeSwitching else { return }
                    let sheet = UIAlertController(title: "Shooting Mode", message: nil, preferredStyle: .actionSheet)
                    for raw in usb.shootingModes {
                        sheet.addAction(UIAlertAction(title: usb.modeName(raw), style: .default) { _ in usb.setShootingMode(raw) })
                    }
                    sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
                    sheet.popoverPresentationController?.sourceView = cell
                    sheet.popoverPresentationController?.sourceRect = cell.bounds
                    host.present(sheet, animated: true)
                },
                open("LUT", "Preview look on this device") { $0.presentLUTMenu() },
                toolRow("FALSE", "False Color", "Exposure shown as colours", onOff(assists.falseColor)),
                monitorRow("Monochrome Preview", "Black-and-white monitoring preview", onOff(assists.mono)) { s in
                    s.assists.mono.toggle()
                },
                monitorRow("Digital Preview Zoom", "Magnify the iPhone preview", "\(Int(zoom))x") { s in
                    let steps: [CGFloat] = [1, 2, 4]
                    let index = steps.firstIndex(of: s.zoom) ?? 0
                    s.zoom = steps[(index + 1) % steps.count]
                    s.pan = .zero
                    UIView.animate(withDuration: 0.26, delay: 0, usingSpringWithDamping: 0.82,
                                   initialSpringVelocity: 0.5, options: [.allowUserInteraction], animations: {
                        s.layoutPicture()
                    }, completion: nil)
                },
                monitorRow("Crosshair", "Centre framing crosshair", onOff(overlay.cross)) { s in
                    s.overlay.cross.toggle()
                },
                monitorRow("Grid", "Composition grid", overlay.grid == 0 ? "Off" : (overlay.grid == 1 ? "3x3" : "4x4")) { s in
                    s.overlay.grid = (s.overlay.grid + 1) % 3
                },
                monitorRow("Frame Guides", "Aspect-ratio overlays", guideRatio == 0 ? "Off" : String(format: "%.2f:1", Double(guideRatio))) { s in
                    let ratios: [CGFloat] = [0, 2.39, 2.0, 16.0 / 9.0, 4.0 / 3.0, 1.0, 9.0 / 16.0]
                    let index = ratios.firstIndex(where: { abs($0 - s.guideRatio) < 0.001 }) ?? 0
                    s.guideRatio = ratios[(index + 1) % ratios.count]
                    s.overlay.ratio = s.guideRatio
                },
                monitorRow("Vectorscope", "Colour distribution monitor", onOff(assists.vectorscope)) { s in
                    s.assists.vectorscope.toggle()
                    s.setAnimatedVisibility(s.vectorscopeView, visible: s.assists.vectorscope)
                },
                monitorRow("Histogram", "Luminance distribution monitor", onOff(assists.histogram)) { s in
                    s.assists.histogram.toggle()
                    s.setAnimatedVisibility(s.histogram, visible: s.assists.histogram)
                },
                monitorRow("Waveform", "Luma or RGB-parade monitor", onOff(assists.waveform)) { s in
                    let next: WaveformMode
                    switch s.assists.waveformMode {
                    case .off: next = .luma
                    case .luma: next = .rgbParade
                    case .rgbParade: next = .off
                    }
                    s.assists.waveformMode = next
                    s.assists.waveform = next != .off
                    s.setAnimatedVisibility(s.waveform, visible: s.assists.waveform)
                },
                monitorRow("Anamorphic De-squeeze", "Preview anamorphic footage", String(format: "%.2gx", Double(squeeze))) { s in
                    let steps: [CGFloat] = [1, 1.33, 1.5, 1.6, 1.8, 2]
                    let index = steps.firstIndex(where: { abs($0 - s.squeeze) < 0.001 }) ?? 0
                    s.squeeze = steps[(index + 1) % steps.count]
                    s.view.setNeedsLayout()
                    UIView.animate(withDuration: 0.25, delay: 0, usingSpringWithDamping: 0.85,
                                   initialSpringVelocity: 0.4, options: [.allowUserInteraction], animations: {
                        s.layoutPicture()
                    }, completion: nil)
                },
                SettingsRow(title: "Audio Meter (iPhone Mic)", hint: "Uses the iPhone microphone, not camera audio",
                            value: audioVUEnabled ? "On" : "Off", locked: nil) { [weak self] _, _ in
                    _ = self?.toggleAudioVU()
                },
                SettingsRow(title: "Camera Audio Input",
                            hint: "Build 65 did not return a validated remote option list for the R8 recording level, wind filter or audio noise reduction.",
                            value: "Camera menu", locked: "No verified remote PTP controls", action: nil),
                open("Presets", "Save and apply favourite HUD/camera setups") { $0.presentPresets() },
                SettingsRow(title: "FX3-Inspired REC Sound",
                            hint: "Synthesized rising start tone and descending stop tone",
                            value: (UserDefaults.standard.object(forKey: "r8.recordingCue") as? Bool ?? true) ? "On" : "Off",
                            locked: nil) { _, _ in
                    let enabled = UserDefaults.standard.object(forKey: "r8.recordingCue") as? Bool ?? true
                    UserDefaults.standard.set(!enabled, forKey: "r8.recordingCue")
                },
                SettingsRow(title: "Video System", hint: "Experimental. Set each system once on the camera first",
                            value: (camera as? ModeSwitching)?.currentSystem?.rawValue ?? "--",
                            locked: camera is ModeSwitching ? nil : "Needs a USB or Wi-Fi connection") { [weak self] _, _ in
                    guard let usb = self?.camera as? ModeSwitching else { return }
                    usb.switchVideoSystem(to: usb.currentSystem == .pal ? .ntsc : .pal)
                }]),
            SettingsSection(title: "Gyro & Pro Tools", rows: [
                SettingsRow(
                    title: "Gyroflow Auto Log (.gcsv)",
                    hint: "Saves to Files → On My iPhone → R8 Control → GyroLogs while recording.",
                    value: onOff(R8FeatureHub.shared.gyroLogger.isEnabled),
                    locked: nil
                ) { _, _ in
                    R8FeatureHub.shared.setGyroEnabled(!R8FeatureHub.shared.gyroLogger.isEnabled)
                },
                SettingsRow(
                    title: "Gyro Mount Orientation",
                    hint: "Axis preset written to .gcsv header for Gyroflow.",
                    value: R8FeatureHub.shared.gyroLogger.orientation.rawValue,
                    locked: nil
                ) { host, cell in
                    let sheet = UIAlertController(title: "Gyro Mount Orientation", message: nil, preferredStyle: .actionSheet)
                    for o in GyroMountOrientation.allCases {
                        sheet.addAction(UIAlertAction(title: o.rawValue, style: .default) { _ in
                            R8FeatureHub.shared.setGyroOrientation(o)
                        })
                    }
                    sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
                    sheet.popoverPresentationController?.sourceView = cell
                    sheet.popoverPresentationController?.sourceRect = cell.bounds
                    host.present(sheet, animated: true)
                },
                SettingsRow(
                    title: "Gyro Log: Share / 2s Test",
                    hint: "Saved count: \(R8FeatureHub.shared.listGyroLogURLs().count). Tap to share latest or record a 2s test log.",
                    value: R8FeatureHub.shared.latestGyroLogURL() == nil ? "Test" : "Share",
                    locked: nil
                ) { host, cell in
                    let sheet = UIAlertController(title: "Gyroflow Logs", message: "Folder: Files → R8 Control → GyroLogs", preferredStyle: .actionSheet)
                    if let latest = R8FeatureHub.shared.latestGyroLogURL() {
                        sheet.addAction(UIAlertAction(title: "Share \(latest.lastPathComponent)", style: .default) { _ in
                            let vc = UIActivityViewController(activityItems: [latest], applicationActivities: nil)
                            vc.popoverPresentationController?.sourceView = cell
                            vc.popoverPresentationController?.sourceRect = cell.bounds
                            host.present(vc, animated: true)
                        })
                    }
                    sheet.addAction(UIAlertAction(title: "Record 2s Test .gcsv", style: .default) { _ in
                        R8FeatureHub.shared.runQuickTestGyroLog(duration: 2.0) { url in
                            guard let url = url else {
                                let alert = UIAlertController(title: "Gyro Log", message: "No gyro samples captured on this device.", preferredStyle: .alert)
                                alert.addAction(UIAlertAction(title: "OK", style: .default))
                                host.present(alert, animated: true)
                                return
                            }
                            let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                            vc.popoverPresentationController?.sourceView = cell
                            vc.popoverPresentationController?.sourceRect = cell.bounds
                            host.present(vc, animated: true)
                        }
                    })
                    sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
                    sheet.popoverPresentationController?.sourceView = cell
                    sheet.popoverPresentationController?.sourceRect = cell.bounds
                    host.present(sheet, animated: true)
                },
                SettingsRow(
                    title: "REC Sound Profile",
                    hint: "Choose fx3, shortBeep or silent start/stop cues.",
                    value: RecordingCue.shared.profile.rawValue,
                    locked: nil
                ) { host, cell in
                    let sheet = UIAlertController(title: "REC Sound Profile", message: nil, preferredStyle: .actionSheet)
                    for p in RecordingCueProfile.allCases {
                        sheet.addAction(UIAlertAction(title: p.rawValue, style: .default) { _ in
                            RecordingCue.shared.profile = p
                        })
                    }
                    sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
                    sheet.popoverPresentationController?.sourceView = cell
                    sheet.popoverPresentationController?.sourceRect = cell.bounds
                    host.present(sheet, animated: true)
                },
                SettingsRow(
                    title: "Force Speaker for REC Sound",
                    hint: "Attempt speaker output even when headphones/Bluetooth are connected.",
                    value: onOff(RecordingCue.shared.forceSpeakerWhenExternalConnected),
                    locked: nil
                ) { _, _ in
                    RecordingCue.shared.forceSpeakerWhenExternalConnected.toggle()
                },
                SettingsRow(
                    title: "Test REC Start / Stop Sound",
                    hint: "Plays start cue now and stop cue 0.9s later.",
                    value: "Play",
                    locked: nil
                ) { _, _ in
                    RecordingCue.shared.play(started: true)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                        RecordingCue.shared.play(started: false)
                    }
                },
                SettingsRow(
                    title: "Focus Pull Easing",
                    hint: "Curve used for A ↔ B focus pulls.",
                    value: R8FeatureHub.shared.focusPullCurve.easing.rawValue,
                    locked: nil
                ) { host, cell in
                    let sheet = UIAlertController(title: "Focus Pull Easing", message: nil, preferredStyle: .actionSheet)
                    for e in FocusPullEasing.allCases {
                        sheet.addAction(UIAlertAction(title: e.rawValue, style: .default) { _ in
                            R8FeatureHub.shared.setFocusEasing(e)
                        })
                    }
                    sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
                    sheet.popoverPresentationController?.sourceView = cell
                    sheet.popoverPresentationController?.sourceRect = cell.bounds
                    host.present(sheet, animated: true)
                },
                SettingsRow(
                    title: "Interval Power Saver",
                    hint: "Dims screen during long interval shoots.",
                    value: onOff(R8FeatureHub.shared.intervalPowerSaver.isEnabled),
                    locked: nil
                ) { _, _ in
                    R8FeatureHub.shared.setIntervalPowerSaverEnabled(!R8FeatureHub.shared.intervalPowerSaver.isEnabled)
                },
                SettingsRow(
                    title: "External Monitor Clean Feed",
                    hint: "Hide HUD chrome on external display.",
                    value: onOff(R8FeatureHub.shared.externalMonitorConfig.cleanFeedEnabled),
                    locked: nil
                ) { _, _ in
                    R8FeatureHub.shared.setExternalCleanFeed(!R8FeatureHub.shared.externalMonitorConfig.cleanFeedEnabled)
                },
                SettingsRow(
                    title: "External Recording Tally",
                    hint: "Show red border tally while recording.",
                    value: onOff(R8FeatureHub.shared.externalMonitorConfig.showRecordingTally),
                    locked: nil
                ) { _, _ in
                    R8FeatureHub.shared.setExternalTally(!R8FeatureHub.shared.externalMonitorConfig.showRecordingTally)
                },
                SettingsRow(
                    title: "Director Web Monitor (Safari)",
                    hint: WebMonitorServer.shared.urlString ?? "Stream live feed + REC tally to iPad/Mac Safari (no app needed).",
                    value: WebMonitorServer.shared.isRunning ? "On" : "Off",
                    locked: nil
                ) { _, _ in
                    if WebMonitorServer.shared.isRunning {
                        WebMonitorServer.shared.stop()
                    } else {
                        _ = WebMonitorServer.shared.start()
                    }
                },
                SettingsRow(
                    title: "Shot Log / Slate (CSV)",
                    hint: "Recorded takes: \(R8FeatureHub.shared.shotLogStore.takes.count). Tap to share CSV.",
                    value: "Export",
                    locked: nil
                ) { host, cell in
                    let csv = R8FeatureHub.shared.shotLogStore.exportCSV()
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent("r8_shot_log.csv")
                    try? csv.data(using: .utf8)?.write(to: url, options: .atomic)
                    let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                    vc.popoverPresentationController?.sourceView = cell
                    vc.popoverPresentationController?.sourceRect = cell.bounds
                    host.present(vc, animated: true)
                },
                SettingsRow(
                    title: "Circle Last Take",
                    hint: R8FeatureHub.shared.shotLogStore.takes.last.map { "Latest: \($0.id)" } ?? "No takes recorded yet.",
                    value: (R8FeatureHub.shared.shotLogStore.takes.last?.isCircleTake ?? false) ? "Circled" : "Mark",
                    locked: R8FeatureHub.shared.shotLogStore.takes.isEmpty ? "Record a take first" : nil
                ) { _, _ in
                    if let last = R8FeatureHub.shared.shotLogStore.takes.last {
                        _ = R8FeatureHub.shared.shotLogStore.toggleCircleTake(id: last.id)
                    }
                },
                SettingsRow(
                    title: "ERR70 Black-Box Report",
                    hint: "Buffered events: \(R8FeatureHub.shared.err70LogBuffer.count). Tap to share diagnostic report.",
                    value: "Share",
                    locked: nil
                ) { host, cell in
                    let report = R8FeatureHub.shared.buildERR70Report(trigger: "Manual")
                    let vc = UIActivityViewController(activityItems: [report], applicationActivities: nil)
                    vc.popoverPresentationController?.sourceView = cell
                    vc.popoverPresentationController?.sourceRect = cell.bounds
                    host.present(vc, animated: true)
                },
                SettingsRow(
                    title: "Adaptive Live View Optimizer",
                    hint: "Current frame budget profile (45 / 30 / 10 fps).",
                    value: R8FeatureHub.shared.liveViewStatusSummary(),
                    locked: "Read only, active profile",
                    action: nil
                ),
                SettingsRow(
                    title: "0xD120 Safety Gate",
                    hint: "Packed UINT16 codec loaded; remote write stays locked until EOS R8 descriptor dump is verified.",
                    value: "Locked",
                    locked: "Safety lock active",
                    action: nil
                )
            ]),
            extendedEOSSection,
            SettingsSection(title: "Connection", rows: [
                open("Connect Camera", "USB, Wi-Fi (Same network / AP), Bluetooth or demo") { $0.chooseConnection() },
                SettingsRow(title: "Battery Status", hint: "Camera battery and iPhone battery side by side",
                            value: self.combinedBatteryText(), locked: "Read only, live status", action: nil)]),
            SettingsSection(title: "Card & Info", rows: [
                SettingsRow(title: "Show Hints", hint: "Short explanation under each setting",
                            value: SettingsViewController.showHints ? "On" : "Off", locked: nil) { _, _ in
                    UserDefaults.standard.set(!SettingsViewController.showHints, forKey: "r8.hints")
                },
                SettingsRow(title: "Lens", hint: "Reported by the camera",
                            value: latestTelemetry?.lens ?? "--", locked: "Read only, reported by the camera", action: nil),
                SettingsRow(title: "Remaining Shots", hint: "Camera-reported estimate of still photos remaining",
                            value: latestTelemetry?.remainingShots.map { "\($0)" } ?? "--", locked: "Read only, reported by the camera", action: nil),
                SettingsRow(title: "Live View Performance", hint: "Measured camera/cable frame rate and transfer time; poll rate is not the delivered frame rate.",
                            value: liveViewDiagnosticText(), locked: "Read only, measured over the last 5 seconds", action: nil),
                open("Customize HUD", "Reorder the home-screen control strips and tap Done") { $0.setEditingLayout(true) },
                open("Card Browser", "Photos and videos on the SD card") { $0.presentCardBrowser() },
                open("Live Debug Log", "Diagnostics, error filter and share") { s in
                    let vc = DebugLogViewController()
                    vc.modalPresentationStyle = .fullScreen
                    s.present(vc, animated: true)
                }])
        ]
    }
}

extension MainViewController {
    /// Short banner that shows in every HUD mode.
    func showWarning(_ text: String) {
        let label = UILabel()
        label.text = "⚠️ " + text
        label.font = UIFont.systemFont(ofSize: 14, weight: .bold)
        label.textColor = .black
        label.textAlignment = .center
        label.backgroundColor = R8Theme.amber.withAlphaComponent(0.96)
        label.layer.cornerRadius = 16
        label.clipsToBounds = true
        let maxW = max(180, view.bounds.width - 32)
        let neededW = min(maxW, max(220, ceil(label.intrinsicContentSize.width) + 28))
        label.frame = CGRect(x: view.bounds.midX - neededW / 2, y: view.safeAreaInsets.top + 44, width: neededW, height: 32)
        view.addSubview(label)
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        UIView.animate(withDuration: 0.3, delay: 4, options: [], animations: { label.alpha = 0 }) { _ in label.removeFromSuperview() }
    }
}
