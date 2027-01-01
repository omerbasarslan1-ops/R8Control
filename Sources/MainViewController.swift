import AVFoundation
import MobileCoreServices
import Photos
import UIKit
import ImageIO
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

final class MainViewController: UIViewController, CameraDelegate, UIDocumentPickerDelegate, UIGestureRecognizerDelegate {
    var camera: Camera?
    private var ptpipFallbackAttempted = false
    let pro = ProState()
    private var assists = Assists()
    private let recorder = PreviewRecorder()
    private let work = DispatchQueue(label: "frames", qos: .userInteractive)
    private var processing = false

    let stage = UIView()
    let picture = UIImageView()
    private let overlay = OverlayView(frame: .zero)
    private let personOverlay = PersonOverlayView(frame: .zero)
    private let personDetector = PersonAutoCapture()
    let haptic = UIImpactFeedbackGenerator(style: .medium)
    private let focusReticle = FocusReticleView(frame: .zero)
    private let histogram = HistogramView(frame: .zero)
    private let waveform = UIImageView()
    private let vectorscopeView = UIImageView()
    private let audioVU = AudioVUMeterView(frame: .zero)
    private var audioVUEnabled = false
    private var audioRecorder: AVAudioRecorder?
    private var audioTimer: Timer?
    private var latestTelemetry: CameraTelemetry?
    private var trackAFWithPerson = false
    private var lastPersonAFTime: TimeInterval = 0
    let status = UILabel()
    private let recPill = RecordingPillView(frame: .zero)
    private var warnedCameraBattery = false
    private var warnedPhoneBattery = false
    private let timeLabel = UILabel()
    private let hudToggleButton = ActionButton("HUD") {}
    private let doneEditButton = ActionButton("DONE") {}
    // The original interface is the default; live-feed controls and Clean Feed are optional.
    private enum HUDMode: Int { case normal, sidePanels, cleanFeed }
    private var hudMode: HUDMode = .normal
    private let hud = HUDControls(frame: .zero)
    private let connectView = ConnectView(frame: .zero)
    private let toast = UILabel()
    private let lutSplitLine = UIView()
    private let hapticDial = HapticDialOverlay(frame: .zero)
    private var lutSplitEnabled = false
    private var videoSystem: VideoSystem = .ntsc
    private var camZoom = 1
    private var lastStills = false
    private let cleanTopBar = CleanFeedTelemetryView(frame: .zero)
    private let cleanBottomBar = CleanFeedTelemetryView(frame: .zero)
    private var editingLayout = false
    private let focusPullBar = FocusPullBar(frame: .zero)
    private var pictureLayoutRect = CGRect.zero

    private let tools = ButtonStrip()
    private let actions = ButtonStrip()
    private let settingsBar = ButtonStrip()
    private let picker = ButtonStrip()

    var states: [Setting: SettingState] = [:]
    private var openSetting: Setting?
    private var recording = false
    private var recordStart: Date?
    private var recordButton: ActionButton!
    private var lutButton: ActionButton!
    private var autoButton: ActionButton!
    private var audioVUButton: ActionButton!
    private var sysToolButton: ActionButton!
    private var timelapseButton: ActionButton!
    private var peakingToolButton: ActionButton!
    private var falseColorToolButton: ActionButton!
    private var monoToolButton: ActionButton!
    private var histogramToolButton: ActionButton!
    private var waveformToolButton: ActionButton!
    private var vectorscopeToolButton: ActionButton!
    private var zebraToolButton: ActionButton!
    private var crosshairToolButton: ActionButton!
    private var guideToolButton: ActionButton!
    private var gridToolButton: ActionButton!
    private var desqzToolButton: ActionButton!
    private var showFocusPull = false
    private var hidden = false
    private var squeeze: CGFloat = 1
    private var guideRatio: CGFloat = 0
    private var zoom: CGFloat = 1
    private var pan = CGPoint.zero
    private var flipped = false
    private var imageSize = CGSize(width: 3, height: 2)
    var lastImage: CGImage?
    private var interval: Timer?
    private var intervalRunning = false
    private var intervalShotInterval: TimeInterval = 5
    private var intervalShotsRemaining: Int?
    private var intervalShotsTaken = 0
    private var clock: Timer?
    private var frames = 0
    private var fps = 0

    // Focus pull A/B state
    private var focusPos = 0
    private var focusPointA: Int?
    private var focusPointB: Int?
    private var focusSpeedIndex = 1 // 0 slow, 1 med, 2 fast
    private var focusPullTimer: Timer?

    override var prefersStatusBarHidden: Bool { return true }
    override var prefersHomeIndicatorAutoHidden: Bool { return hudMode != .normal }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { return [.bottom, .top] }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        stage.clipsToBounds = true
        stage.backgroundColor = .black
        stage.layer.cornerRadius = 12
        stage.layer.borderColor = R8Theme.tallyRed.withAlphaComponent(0.95).cgColor
        stage.layer.borderWidth = 0
        if #available(iOS 13.0, *) { stage.layer.cornerCurve = .continuous }
        view.addSubview(stage)
        stage.addSubview(picture)
        picture.addSubview(personOverlay)
        stage.addSubview(overlay)
        stage.addSubview(focusReticle)

        waveform.contentMode = .scaleToFill
        waveform.layer.cornerRadius = 8
        waveform.clipsToBounds = true
        if #available(iOS 13.0, *) { waveform.layer.cornerCurve = .continuous }
        vectorscopeView.contentMode = .scaleAspectFit
        vectorscopeView.layer.cornerRadius = 8
        vectorscopeView.clipsToBounds = true
        if #available(iOS 13.0, *) { vectorscopeView.layer.cornerCurve = .continuous }
        [histogram, waveform, vectorscopeView, audioVU].forEach {
            $0.isHidden = true
            $0.alpha = 0
            view.addSubview($0)
        }

        [status, timeLabel].forEach {
            $0.textColor = .white
            $0.font = UIFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold)
            view.addSubview($0)
        }
        timeLabel.textAlignment = .right
        view.addSubview(recPill)

        hudToggleButton.onTap = { [weak self] in self?.toggleHUD() }
        hudToggleButton.titleLabel?.font = UIFont.systemFont(ofSize: 10.5, weight: .bold)
        view.addSubview(hudToggleButton)

        doneEditButton.onTap = { [weak self] in self?.setEditingLayout(false) }
        doneEditButton.backgroundColor = R8Theme.amber.withAlphaComponent(0.95)
        doneEditButton.setTitleColor(.black, for: .normal)
        doneEditButton.isHidden = true
        doneEditButton.alpha = 0
        view.addSubview(doneEditButton)

        cleanTopBar.alpha = 0
        cleanBottomBar.alpha = 0
        cleanTopBar.isHidden = true
        cleanBottomBar.isHidden = true
        view.addSubview(cleanTopBar)
        view.addSubview(cleanBottomBar)
        lutSplitLine.backgroundColor = R8Theme.amber.withAlphaComponent(0.9)
        lutSplitLine.isHidden = true
        lutSplitLine.isUserInteractionEnabled = false
        stage.addSubview(lutSplitLine)
        connectView.isHidden = true
        connectView.alpha = 0
        connectView.onOther = { [weak self] in self?.chooseConnection() }
        connectView.onDemo = { [weak self] in self?.use(DemoCamera()) }
        stage.addSubview(connectView)
        wireHUD()
        view.addSubview(hud)
        toast.font = UIFont.systemFont(ofSize: 12, weight: .bold)
        toast.textColor = .white
        toast.textAlignment = .center
        toast.adjustsFontSizeToFitWidth = true
        toast.backgroundColor = UIColor(white: 0, alpha: 0.65)
        toast.layer.cornerRadius = 13
        toast.clipsToBounds = true
        toast.alpha = 0
        view.addSubview(toast)
        // A 180° turn keeps the same size, so ask for layout to move the HUD to the other side.
        NotificationCenter.default.addObserver(self, selector: #selector(orientationFlipped),
                                               name: UIApplication.didChangeStatusBarOrientationNotification, object: nil)
        view.addSubview(hapticDial)

        tools.vertical = true
        actions.vertical = true
        [tools, actions, settingsBar, picker].forEach { view.addSubview($0) }
        wireReorderableStrips()
        picker.isHidden = true
        picker.alpha = 0
        buildButtons()

        // Single tap on picture = Touch AF; Double tap = toggle fullscreen HUD.
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(toggleHUD))
        doubleTap.numberOfTapsRequired = 2
        let singleTap = UITapGestureRecognizer(target: self, action: #selector(tappedPicture(_:)))
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)
        stage.addGestureRecognizer(doubleTap)
        stage.addGestureRecognizer(singleTap)
        stage.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragged(_:))))
        stage.addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:))))
        wirePersonAutoCapture()

        ExternalMonitor.shared.onConnectionChanged = { [weak self] connected in
            self?.status.text = connected ? "External clean feed connected" : "External display disconnected"
        }
        ExternalMonitor.shared.start()

        clock = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        // Go straight to USB; iOS older than 15.2 has no PTP access, so it starts in Demo.
        if #available(iOS 15.2, *) { use(USBCamera()) } else { use(DemoCamera()) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            if let s = self { UpdateChecker.check(from: s, silent: true) }
        }
    }

    // MARK: Buttons
    private func toggle(_ title: String, _ change: @escaping () -> Bool) -> ActionButton {
        let b = ActionButton(title) {}
        b.onTap = { [weak b] in b?.isOn = change() }
        return b
    }

    private func cycle<T>(_ name: String, _ values: [(String, T)], _ apply: @escaping (T) -> Void) -> ActionButton {
        var index = 0
        let b = ActionButton("\(name)\n\(values[0].0)") {}
        b.onTap = { [weak b] in
            index = (index + 1) % values.count
            b?.setTitle("\(name)\n\(values[index].0)", for: .normal)
            b?.isOn = index != 0
            apply(values[index].1)
        }
        return b
    }

    private func buildButtons() {
        lutButton = ActionButton("LUT\nOFF") { [weak self] in self?.presentLUTMenu() }
        autoButton = ActionButton("AUTO\nOFF") { [weak self] in self?.cycleAutoCaptureMode() }
        let intervalButton = ActionButton("INTERVAL\nCAPTURE") { [weak self] in self?.handleIntervalCaptureTap() }
        timelapseButton = intervalButton

        let defaultToolButtons: [ActionButton] = [
            ActionButton("CONNECT") { [weak self] in self?.chooseConnection() },
            ActionButton("★ TOOLS") { [weak self] in self?.presentToolbox() },
            lutButton,
            ActionButton("PRESETS") { [weak self] in self?.presentPresets() },
            ActionButton("CARD") { [weak self] in self?.presentCardBrowser() },
            autoButton,
            ActionButton("AUTO\nSET") { [weak self] in self?.presentAutoCaptureSettings() },
            cycle("ZEBRA", [("OFF", 0), ("70%", 70), ("95%", 95), ("100%", 100)]) { [weak self] in self?.assists.zebra = $0 },
            toggle("PEAKING") { [weak self] in self?.assists.peaking.toggle(); return self?.assists.peaking ?? false },
            cycle("PEAK\nCLR", [("RED", PeakingColor.red), ("GRN", .green), ("YEL", .yellow), ("CYN", .cyan)]) { [weak self] (c: PeakingColor) in
                self?.assists.peakingColor = c
            },
            toggle("FALSE\nCOLOR") { [weak self] in self?.assists.falseColor.toggle(); return self?.assists.falseColor ?? false },
            toggle("AUDIO\nVU") { [weak self] in
                return self?.toggleAudioVU() ?? false
            },
            cycle("CAM\nZOOM", [("1x", 1), ("5x", 5), ("10x", 10)]) { [weak self] (lvl: Int) in
                self?.camera?.setCameraZoom(level: lvl)
            },
            cycle("SYS", [("NTSC", VideoSystem.ntsc), ("PAL", VideoSystem.pal)]) { [weak self] (sys: VideoSystem) in
                self?.videoSystem = sys
                self?.camera?.setVideoSystem(sys)
                self?.refreshHUDRailLabels()
            },
            toggle("MIRROR") { [weak self] in
                guard let self = self else { return false }
                self.flipped.toggle()
                UIView.animate(withDuration: 0.22, animations: { self.layoutPicture() })
                return self.flipped
            },
            ActionButton("⚙ SETTINGS") { [weak self] in self?.presentSettings() }
        ]
        assignDefaultIDs(defaultToolButtons, prefix: "tool")
        tools.buttons = applySavedOrder(defaultToolButtons, key: "r8.order.tools")

        recordButton = ActionButton("● REC") { [weak self] in
            guard let s = self else { return }
            s.haptic.impactOccurred()
            s.camera?.setRecording(!s.recording)
        }
        recordButton.isTally = true

        let defaultActionButtons: [ActionButton] = [
            recordButton,
            ActionButton("PHOTO") { [weak self] in
                self?.haptic.impactOccurred()
                self?.flashShutter()
                self?.camera?.takePhoto()
            },
            ActionButton("VIDEO\nFORMAT") { [weak self] in self?.presentVideoFormatSheet() },
            ActionButton("AF") { [weak self] in
                self?.camera?.autofocus()
                if let s = self { s.focusReticle.show(at: CGPoint(x: s.stage.bounds.midX, y: s.stage.bounds.midY)) }
            },
            toggle("PHONE\nREC") { [weak self] in self?.togglePhoneRecording() ?? false },
            ActionButton("FRAME\nGRAB") { [weak self] in self?.grab() },
            intervalButton,
            ActionButton("10s\nTIMER") { [weak self] in
                self?.status.text = "Photo in 10 seconds"
                DispatchQueue.main.asyncAfter(deadline: .now() + 10) { self?.camera?.takePhoto() }
            }
        ]
        assignDefaultIDs(defaultActionButtons, prefix: "action")
        actions.buttons = applySavedOrder(defaultActionButtons, key: "r8.order.actions")
        rebuildSettings()
    }

    private func setAnimatedVisibility(_ target: UIView, visible: Bool) {
        if visible {
            target.isHidden = false
            target.transform = CGAffineTransform(translationX: 0, y: 6)
            UIView.animate(withDuration: 0.22, delay: 0, usingSpringWithDamping: 0.82, initialSpringVelocity: 0.5,
                           options: [.allowUserInteraction, .beginFromCurrentState], animations: {
                target.alpha = 1
                target.transform = .identity
            }, completion: nil)
        } else {
            UIView.animate(withDuration: 0.16, animations: {
                target.alpha = 0
                target.transform = CGAffineTransform(translationX: 0, y: 6)
            }) { _ in
                if target.alpha == 0 {
                    target.isHidden = true
                    target.transform = .identity
                }
            }
        }
    }

    private func rebuildSettings() {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        settingsBar.itemSize = CGSize(width: isPad ? 104 : 86, height: isPad ? 54 : 46)
        let ordered = orderedSettings()
        settingsBar.buttons = ordered.map { s in
            let b = ActionButton("\(s.title)\n\(states[s]?.current ?? "--")", id: s.rawValue) { [weak self] in
                guard let me = self else { return }
                me.openSetting = me.openSetting == s ? nil : s
                me.rebuildSettings()
                me.rebuildPicker()
            }
            b.isOn = openSetting == s
            return b
        }
    }

    private func rebuildPicker() {
        guard let s = openSetting, let state = states[s], !state.options.isEmpty else {
            setAnimatedVisibility(picker, visible: false)
            return
        }
        picker.itemSize = CGSize(width: 78, height: 38)
        picker.buttons = state.options.map { option in
            let b = ActionButton(option) { [weak self] in
                guard let self = self else { return }
                if s == .framerate {
                    self.setVideoFormatOption(option)
                } else {
                    self.camera?.set(s, to: option)
                }
            }
            b.isOn = option == state.current
            return b
        }
        setAnimatedVisibility(picker, visible: !hidden)
    }

    // MARK: Focus Pull A <-> B
    private func wireFocusPullBar() {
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

    private func stepFocus(_ step: Int) {
        focusPos += step
        camera?.focus(step: step)
        focusPullBar.update(current: focusPos, pointA: focusPointA, pointB: focusPointB, moving: focusPullTimer != nil)
    }

    private func startFocusPull(to target: Int) {
        stopFocusPull()
        guard target != focusPos else { status.text = "Already at target focus point"; return }
        let stepSize: Int
        let delay: TimeInterval
        switch focusSpeedIndex {
        case 0: stepSize = 1; delay = 0.24 // slow cinema pull
        case 2: stepSize = 3; delay = 0.12 // fast rack
        default: stepSize = 2; delay = 0.17 // medium
        }
        focusPullTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            let diff = target - self.focusPos
            if diff == 0 {
                self.stopFocusPull()
                self.status.text = "Focus pull complete (\(self.focusPos))"
                return
            }
            let mag = min(abs(diff), stepSize)
            let s = diff > 0 ? mag : -mag
            self.stepFocus(s)
        }
        focusPullBar.update(current: focusPos, pointA: focusPointA, pointB: focusPointB, moving: true)
    }

    private func stopFocusPull() {
        focusPullTimer?.invalidate()
        focusPullTimer = nil
        focusPullBar.update(current: focusPos, pointA: focusPointA, pointB: focusPointB, moving: false)
    }

    // MARK: LUT Loading
    private func presentLUTMenu() {
        let vc = LUTStudioViewController(
            selected: assists.lutName,
            intensity: assists.lutIntensity,
            splitEnabled: lutSplitEnabled,
            sampleImage: lastImage
        )
        vc.onSelect = { [weak self] name in
            self?.selectLUT(name)
            self?.refreshHUDRailLabels()
        }
        vc.onIntensityChange = { [weak self] val in
            self?.assists.lutIntensity = val
        }
        vc.onSplitToggle = { [weak self] on in
            self?.lutSplitEnabled = on
            self?.lutSplitLine.isHidden = !on
        }
        vc.onImportTap = { [weak self] in self?.openLUTPicker() }
        vc.onDeleteTap = { [weak self] name in
            LUTManager.shared.deleteCustomLUT(named: name)
            self?.selectLUT(LUTManager.offName)
        }
        if #available(iOS 13.0, *) { vc.modalPresentationStyle = .pageSheet }
        present(vc, animated: true)
    }

    private func presentLegacyLUTMenu() {
        LUTManager.shared.reloadList()
        let sheet = UIAlertController(title: "C-Log3 / Preview LUT", message: "Active: \(assists.lutName) (\(Int(assists.lutIntensity * 100))%)", preferredStyle: .actionSheet)
        for name in LUTManager.shared.availableLUTs {
            let prefix = name == assists.lutName ? "✓ " : ""
            sheet.addAction(UIAlertAction(title: "\(prefix)\(name)", style: .default) { [weak self] _ in
                self?.selectLUT(name)
            })
        }
        sheet.addAction(UIAlertAction(title: "Import .cube LUT…", style: .default) { [weak self] _ in
            self?.openLUTPicker()
        })
        sheet.addAction(UIAlertAction(title: "LUT Intensity (\(Int(assists.lutIntensity * 100))%)…", style: .default) { [weak self] _ in
            self?.promptLUTIntensity()
        })
        if LUTManager.shared.isCustomLUT(assists.lutName) {
            sheet.addAction(UIAlertAction(title: "Delete '\(assists.lutName)'", style: .destructive) { [weak self] _ in
                guard let self = self else { return }
                LUTManager.shared.deleteCustomLUT(named: self.assists.lutName)
                self.selectLUT(LUTManager.offName)
            })
        }
        sheet.addAction(UIAlertAction(title: "Reset Button Layout", style: .destructive) { [weak self] _ in self?.resetButtonOrders() })
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = lutButton
            pop.sourceRect = lutButton.bounds
        }
        present(sheet, animated: true)
    }

    private func selectLUT(_ name: String) {
        assists.lutName = name
        let short = name.count > 8 ? String(name.prefix(8)) : name
        lutButton.setTitle("LUT\n\(short)", for: .normal)
        lutButton.isOn = name != LUTManager.offName
        status.text = name == LUTManager.offName ? "LUT off" : "LUT: \(name)"
    }

    private func promptLUTIntensity() {
        let alert = UIAlertController(title: "LUT Intensity", message: "Choose strength", preferredStyle: .alert)
        for pct in [25, 50, 75, 100] {
            alert.addAction(UIAlertAction(title: "\(pct)%", style: .default) { [weak self] _ in
                self?.assists.lutIntensity = Float(pct) / 100.0
                self?.status.text = "LUT intensity: \(pct)%"
            })
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        present(alert, animated: true)
    }

    private func openLUTPicker() {
        let pickerVC: UIDocumentPickerViewController
        if #available(iOS 14.0, *) {
            var types: [UTType] = [.data]
            if let cubeType = UTType(filenameExtension: "cube") { types.insert(cubeType, at: 0) }
            pickerVC = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        } else {
            pickerVC = UIDocumentPickerViewController(documentTypes: [String(kUTTypeData), String(kUTTypeText)], in: .import)
        }
        pickerVC.delegate = self
        present(pickerVC, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        switch LUTManager.shared.importCube(from: url) {
        case .success(let name):
            selectLUT(name)
            status.text = "Imported LUT: \(name)"
        case .failure(let error):
            let a = UIAlertController(title: "LUT Import Failed", message: error.localizedDescription, preferredStyle: .alert)
            a.addAction(UIAlertAction(title: "OK", style: .default))
            present(a, animated: true)
        }
    }

    // MARK: Card Browser & Presets
    private func presentCardBrowser() {
        guard let cam = camera else { return }
        if intervalRunning { stopIntervalCapture(message: "Interval stopped — opening card browser") }
        let vc = CardBrowserViewController(camera: cam)
        vc.isRecordingProvider = { [weak self] in self?.recording ?? false }
        vc.modalPresentationStyle = .fullScreen
        present(vc, animated: true)
    }

    private func presentPresets() {
        let vc = PresetsViewController()
        vc.onApply = { [weak self] preset in self?.applyPreset(preset) }
        vc.onSaveCurrent = { [weak self] name, category in self?.saveCurrentPreset(name: name, category: category) }
        if #available(iOS 13.0, *) {
            vc.modalPresentationStyle = .pageSheet
        }
        present(vc, animated: true)
    }

    private func saveCurrentPreset(name: String, category: PresetCategory) {
        var camSettings: [String: String] = [:]
        for s in Setting.allCases {
            if let val = states[s]?.current, val != "--" { camSettings[s.rawValue] = val }
        }
        let preset = CameraPreset(
            id: UUID().uuidString,
            name: name,
            category: category,
            isBuiltIn: false,
            cameraSettings: camSettings,
            squeeze: Double(squeeze),
            guideRatio: Double(guideRatio),
            grid: overlay.grid,
            crosshair: overlay.cross,
            zebra: assists.zebra,
            peaking: assists.peaking,
            falseColor: assists.falseColor,
            mono: assists.mono,
            histogram: assists.histogram,
            waveform: assists.waveform,
            lutName: assists.lutName,
            lutIntensity: assists.lutIntensity
        )
        PresetStore.shared.save(preset)
        status.text = "Saved preset: \(name)"
    }

    private func applyPreset(_ preset: CameraPreset) {
        squeeze = CGFloat(preset.squeeze)
        view.setNeedsLayout()
        guideRatio = CGFloat(preset.guideRatio)
        overlay.ratio = guideRatio
        overlay.grid = preset.grid
        overlay.cross = preset.crosshair
        assists.zebra = preset.zebra
        assists.peaking = preset.peaking
        assists.falseColor = preset.falseColor
        assists.mono = preset.mono
        assists.histogram = preset.histogram
        assists.waveform = preset.waveform
        assists.waveformMode = preset.waveform ? .luma : .off
        assists.lutIntensity = preset.lutIntensity
        selectLUT(preset.lutName)
        setAnimatedVisibility(histogram, visible: assists.histogram)
        setAnimatedVisibility(waveform, visible: assists.activeWaveform != .off)

        for (rawKey, val) in preset.cameraSettings {
            if let setting = Setting(rawValue: rawKey) {
                camera?.set(setting, to: val)
            }
        }
        UIView.animate(withDuration: 0.28, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0.4, options: [.allowUserInteraction], animations: {
            self.layoutPicture()
        }, completion: nil)
        status.text = "Applied: \(preset.name)"
    }

    // MARK: Connection
    private func use(_ next: Camera) {
        stopFocusPull()
        personDetector.resetState()
        camera?.disconnect()
        pro.afBox.path = nil
        states = [:]
        openSetting = nil
        cameraRecording(false)
        rebuildSettings()
        rebuildPicker()
        camera = next
        next.delegate = self
        picture.image = nil
        connectView.detail = "Switch it on and use the USB cable. Connecting is automatic."
        connectView.setShown(next is USBCamera)
        next.connect()
        camZoom = 1
        refreshHUDRailLabels()
    }

    private func chooseConnection() {
        let vc = SettingsViewController(title: "Connect", searchable: false) { [weak self] in self?.connectionSections() ?? [] }
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .formSheet
        present(nav, animated: true)
    }

    private func connectionSections() -> [SettingsSection] {
        func row(_ name: String, _ hint: String, _ action: @escaping (MainViewController) -> Void) -> SettingsRow {
            return SettingsRow(title: name, hint: hint, value: "›", locked: nil) { [weak self] host, _ in
                host.dismiss(animated: true) { if let s = self { action(s) } }
            }
        }
        return [
            SettingsSection(title: "Cable", rows: [
                row("USB (PTP)", "Plug in the camera and switch it on. Full control and card access") { s in
                    if #available(iOS 15.2, *) { s.use(USBCamera()) }
                    else { s.status.text = "USB needs iOS 15.2 or later. Use Wi-Fi." }
                }]),
            SettingsSection(title: "Wi-Fi", rows: [
                row("Same network", "Camera and phone on one router, then enter the camera's IP") { $0.askPTPIPAddress() },
                row("Camera access point", "Join the camera's Wi-Fi in iOS Settings first, then enter its IP") { $0.askPTPIPAddress() },
                row("CCAPI", "Only for cameras with CCAPI switched on") { $0.askAddress() }]),
            SettingsSection(title: "Other", rows: [
                row("Bluetooth remote", "Start remote pairing on the camera. No picture") { $0.use(BluetoothCamera()) },
                row("Demo", "Try the app without a camera") { $0.use(DemoCamera()) },
                row("Live Debug Log", "Connection steps and errors") { s in
                    let vc = DebugLogViewController()
                    vc.modalPresentationStyle = .fullScreen
                    s.present(vc, animated: true)
                }])
        ]
    }

    private func askPTPIPAddress() {
        let alert = UIAlertController(title: "Camera IP address",
                                      message: "Join the same Wi-Fi as the camera, or the camera's own access point, then enter the IP shown on the camera.",
                                      preferredStyle: .alert)
        alert.addTextField {
            $0.text = UserDefaults.standard.string(forKey: "ptpip.ip") ?? "192.168.1.2"
            $0.keyboardType = .numbersAndPunctuation
        }
        alert.addAction(UIAlertAction(title: "Connect", style: .default) { [weak self, weak alert] _ in
            let ip = (alert?.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespaces)
            UserDefaults.standard.set(ip, forKey: "ptpip.ip")
            self?.use(USBCamera(transport: PTPIPTransport(host: ip)))
        })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        present(alert, animated: true)
    }

    private func askAddress() {
        let alert = UIAlertController(title: "Camera IP address", message: "Shown on the camera's CCAPI screen", preferredStyle: .alert)
        alert.addTextField {
            $0.text = UserDefaults.standard.string(forKey: "ip") ?? "192.168.1.2"
            $0.keyboardType = .numbersAndPunctuation
        }
        alert.addAction(UIAlertAction(title: "Connect", style: .default) { [weak self, weak alert] _ in
            let ip = (alert?.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespaces)
            UserDefaults.standard.set(ip, forKey: "ip")
            self?.use(WiFiCamera(address: ip))
        })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        present(alert, animated: true)
    }

    // MARK: CameraDelegate
    func cameraLinkLost() {
        Haptics.warning()
        waitingFrame = nil
        picture.image = nil
        connectView.setShown(true)
    }

    func cameraStatus(_ text: String) {
        if !connectView.isHidden { connectView.detail = text }
        status.text = text
        if hudMode == .sidePanels { showToast(text) }
    }

    func cameraModeChanged() {
        syncVideoFormatSetting()
        refreshHUDRailLabels()
    }

    private func syncVideoFormatSetting() {
        guard let usb = camera as? ModeSwitching else { return }
        let options = usb.videoFormats
        guard !options.isEmpty else { return }

        let active = formatParts(usb.videoFormat)
        let variants = options.filter {
            let candidate = formatParts($0)
            return candidate.size == active.size && candidate.rate == active.rate
        }
        let qualityText = usb.qualityLabel.split(separator: "/").first.map(String.init) ?? "1"
        let qualityIndex = Int(qualityText) ?? 1
        let current = variants.indices.contains(qualityIndex - 1)
            ? variants[qualityIndex - 1]
            : (variants.first ?? usb.videoFormat)
        let next = SettingState(current: current, options: options)

        guard states[.framerate]?.current != next.current ||
              states[.framerate]?.options != next.options else { return }
        states[.framerate] = next
        rebuildSettings()
        if openSetting == .framerate { rebuildPicker() }
    }

    private func setVideoFormatOption(_ option: String) {
        guard let usb = camera as? ModeSwitching,
              let index = usb.videoFormats.firstIndex(of: option) else {
            camera?.set(.framerate, to: option)
            return
        }
        usb.setVideoFormat(index)
    }

    private func flashShutter() {
        let flash = UIView(frame: stage.bounds)
        flash.backgroundColor = .white
        flash.isUserInteractionEnabled = false
        stage.addSubview(flash)
        UIView.animate(withDuration: 0.25, animations: { flash.alpha = 0 }) { _ in flash.removeFromSuperview() }
    }

    private func showToast(_ text: String) {
        toast.text = text
        let w = min(stage.frame.width - 24, ceil(toast.intrinsicContentSize.width) + 28)
        toast.frame = CGRect(x: stage.frame.midX - w / 2, y: view.bounds.height - max(14, view.safeAreaInsets.bottom) - 30, width: w, height: 26)
        view.bringSubviewToFront(toast)
        toast.layer.removeAllAnimations()
        toast.alpha = 1
        UIView.animate(withDuration: 0.3, delay: 2.5, options: [.allowUserInteraction], animations: { self.toast.alpha = 0 }, completion: nil)
    }

    func cameraTelemetry(_ telemetry: CameraTelemetry) {
        latestTelemetry = telemetry
        let low = telemetry.batteryLevelText == "LOW"
        if low && !warnedCameraBattery { showWarning("Camera battery LOW") }
        warnedCameraBattery = low
        let elapsed = recordStart.map { max(0, Int(Date().timeIntervalSince($0))) } ?? 0
        updateCleanFeedTelemetry(elapsed: elapsed)
    }

    func cameraSetting(_ setting: Setting, _ state: SettingState) {
        // The observed 0xD20D format table is authoritative for active movie size and frame rate.
        if setting == .framerate,
           let usb = camera as? ModeSwitching,
           !usb.videoFormats.isEmpty {
            syncVideoFormatSetting()
            return
        }
        let old = states[setting]
        if old?.current == state.current && old?.options == state.options { return }
        states[setting] = state
        rebuildSettings()
        if openSetting == setting { rebuildPicker() }
        let elapsed = recordStart.map { max(0, Int(Date().timeIntervalSince($0))) } ?? 0
        updateCleanFeedTelemetry(elapsed: elapsed)
        refreshHUDRailLabels()
    }

    func cameraRecording(_ on: Bool) {
        guard on != recording else { return }
        if on && intervalRunning {
            stopIntervalCapture(message: "Interval stopped — recording started")
        }
        recording = on
        RecordingCue.shared.play(started: on)
        personDetector.notifyExternalRecordingState(on)
        recordStart = on ? Date() : nil
        recordButton.setTitle(on ? "■ STOP" : "● REC", for: .normal)
        recordButton.isOn = on
        refreshHUDRailLabels()
        // Sleek rounded stage tally border (never a boxy full-screen border around the iPhone 13 notch).
        let borderWidth: CGFloat = (on && hudMode == .normal) ? 2.5 : 0
        let borderAnim = CABasicAnimation(keyPath: "borderWidth")
        borderAnim.fromValue = stage.layer.borderWidth
        borderAnim.toValue = borderWidth
        borderAnim.duration = 0.22
        stage.layer.add(borderAnim, forKey: "borderWidth")
        stage.layer.borderWidth = borderWidth
        tick()
    }

    private var waitingFrame: Data?

    // MARK: HUD format keys
    /// "4K 29.97p" -> ("4K", "29.97p")
    private func formatParts(_ name: String) -> (size: String, rate: String) {
        let base = name.components(separatedBy: " (option")[0]
        guard let cut = base.range(of: " ", options: .backwards) else { return ("--", "--") }
        return (String(base[..<cut.lowerBound]), String(base[cut.upperBound...]))
    }

    private func pickFormat(resolution: Bool, from key: UIView) {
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
    private var slowLoggedAt = Date.distantPast
    private var lastPhoneProcessingMilliseconds: Double?
    func cameraFrame(_ jpeg: Data) {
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
                let size = CGSize(width: original.width, height: original.height)
                if size != self.imageSize { self.imageSize = size; self.view.setNeedsLayout(); self.layoutPicture() }
            }
        }
    }

    // MARK: Phone recording and stills
    private func togglePhoneRecording() -> Bool {
        if recorder.isRecording {
            recorder.finish { [weak self] message in self?.status.text = message }
            return false
        }
        PHPhotoLibrary.requestAuthorization { _ in }
        recorder.begin()
        status.text = "Recording preview on this device"
        return true
    }

    private func grab() {
        guard let image = lastImage else { return }
        PHPhotoLibrary.shared().performChanges({
            _ = PHAssetChangeRequest.creationRequestForAsset(from: UIImage(cgImage: image))
        }) { [weak self] ok, _ in
            DispatchQueue.main.async { self?.status.text = ok ? "Frame saved to Photos" : "Allow Photos access" }
        }
    }

    private func tick() {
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

    // MARK: Layout (Adaptive for iPhone, iPad, Portrait & Landscape)
    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in self?.view.setNeedsLayout() }
        coordinator.animate(alongsideTransition: { _ in
            self.view.setNeedsLayout()
            self.view.layoutIfNeeded()
        }, completion: nil)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let area = view.bounds.inset(by: view.safeAreaInsets)
        let landscape = area.width > area.height
        let side: CGFloat = isPad ? 96 : 72
        let topBarH: CGFloat = isPad ? 32 : 24
        let settingsH: CGFloat = isPad ? 54 : 46
        let toolH: CGFloat = isPad ? 50 : 44
        let actionH: CGFloat = isPad ? 56 : 50

        hudToggleButton.frame = CGRect(x: area.maxX - (isPad ? 58 : 48), y: area.minY + 1, width: isPad ? 52 : 42, height: topBarH - 2)
        doneEditButton.frame = CGRect(x: hudToggleButton.frame.minX - (isPad ? 68 : 58), y: area.minY + 1, width: isPad ? 62 : 52, height: topBarH - 2)
        let rightAnchorX = editingLayout ? doneEditButton.frame.minX - 6 : hudToggleButton.frame.minX - 6
        let timeW: CGFloat = isPad ? 240 : 188
        timeLabel.frame = CGRect(x: rightAnchorX - timeW, y: area.minY + 2, width: timeW, height: topBarH - 4)
        recPill.frame = CGRect(x: timeLabel.frame.minX - (isPad ? 142 : 134), y: area.minY + 1, width: isPad ? 136 : 128, height: topBarH - 2)
        let statusRight = recording ? recPill.frame.minX : timeLabel.frame.minX
        let statusMaxW = max(80, statusRight - area.minX - 12)
        status.frame = CGRect(x: area.minX + 8, y: area.minY + 2, width: statusMaxW, height: topBarH - 4)

        tools.vertical = landscape
        actions.vertical = landscape
        tools.itemSize = CGSize(width: isPad ? 90 : 70, height: isPad ? 48 : 42)
        actions.itemSize = CGSize(width: isPad ? 90 : 70, height: isPad ? 52 : 46)

        let orientation: UIInterfaceOrientation
        if #available(iOS 13.0, *), let sceneOrient = view.window?.windowScene?.interfaceOrientation {
            orientation = sceneOrient
        } else {
            orientation = UIApplication.shared.statusBarOrientation
        }
        // landscapeRight has the notch on the left. Without a notch the main key goes on the right.
        let notchLeft = !isPad && orientation == .landscapeRight
        hud.frame = view.bounds

        let video: CGRect
        var movieUsesNaturalGutters = false
        let notchHUD = hudMode == .sidePanels && landscape && !isPad
        if notchHUD {
            // Same size as Clean Feed (aspect-fit in the whole screen), pushed against the notch
            // so all the spare width ends up on the opposite side for the controls.
            let inset = notchLeft ? view.safeAreaInsets.left : view.safeAreaInsets.right
            let strip = inset >= 44 ? inset : 52
            let aspect = max(1.0, imageSize.width * squeeze / max(1, imageSize.height))
            let width = min(view.bounds.width - strip, view.bounds.height * aspect)
            let height = width / aspect
            video = CGRect(x: notchLeft ? strip : view.bounds.width - strip - width,
                           y: (view.bounds.height - height) / 2, width: width, height: height)
            movieUsesNaturalGutters = true
        } else if hudMode == .sidePanels {
            // Use the camera's actual source aspect. Photo/Stills keeps its prior
            // reserved-rail and portrait tray geometry.
            let aspect = max(1.0, imageSize.width * squeeze / max(1, imageSize.height))
            if landscape {
                let mainOnLeft = isPad || notchLeft
                let mainWidth: CGFloat = lastStills ? hud.mainSideWidth : (isPad ? 108 : 52)
                let controlsWidth: CGFloat = (lastStills || isPad) ? hud.controlSideWidth : 116
                let leftReserve = mainOnLeft ? mainWidth : controlsWidth
                let rightReserve = mainOnLeft ? controlsWidth : mainWidth
                let region = CGRect(x: area.minX + leftReserve, y: area.minY,
                                    width: max(120, area.width - leftReserve - rightReserve),
                                    height: area.height)
                if lastStills {
                    let stillAspect = max(1.0, imageSize.width * squeeze / max(1, imageSize.height))
                    let width = min(region.width, region.height * stillAspect)
                    let height = width / stillAspect
                    video = CGRect(x: region.midX - width / 2, y: region.midY - height / 2,
                                   width: width, height: height)
                } else {
                    // Use natural side gutters for a full-height 3:2 / 4:3 live view.
                    let naturalImageWidth = min(area.width, area.height * aspect)
                    let naturalGutter = max(0, (area.width - naturalImageWidth) / 2)
                    if naturalGutter >= 58 && !isPad {
                        video = area
                        movieUsesNaturalGutters = true
                    } else {
                        // Wider live-view formats reserve rails to keep controls off the image.
                        video = region
                    }
                }
            } else if lastStills {
                let topControls: CGFloat = 50
                let bottomControls = min(96, max(78, area.height * 0.13))
                let region = CGRect(x: area.minX, y: area.minY + topControls,
                                    width: area.width,
                                    height: max(100, area.height - topControls - bottomControls))
                let width = min(region.width, region.height * aspect)
                let height = width / aspect
                video = CGRect(x: region.midX - width / 2, y: region.midY - height / 2,
                               width: width, height: height)
            } else {
                // In portrait the complete image is centred in the safe-area canvas.
                // HUDControls uses the natural top/bottom letterbox bands for its keys.
                video = area
                movieUsesNaturalGutters = true
            }
        } else if landscape {
            tools.frame = CGRect(x: area.minX + 4, y: area.minY + topBarH + 4, width: side, height: area.height - topBarH - 8)
            actions.frame = CGRect(x: area.maxX - side - 4, y: area.minY + topBarH + 4, width: side, height: area.height - topBarH - 8)
            settingsBar.frame = CGRect(x: area.minX + side + 12, y: area.maxY - settingsH - 4, width: area.width - 2 * side - 24, height: settingsH)
            video = hidden ? view.bounds
                : CGRect(x: area.minX + side + 12, y: area.minY + topBarH + 4, width: area.width - 2 * side - 24, height: area.height - topBarH - settingsH - 14)
        } else {
            let maxHFactor: CGFloat = isPad ? 0.58 : 0.50
            let wFactor: CGFloat = isPad ? 0.72 : 0.72
            let h = min(area.width * wFactor, area.height * maxHFactor)
            video = hidden ? view.bounds : CGRect(x: area.minX + 6, y: area.minY + topBarH + 6, width: area.width - 12, height: h)
            let bottomSpace = area.maxY - video.maxY
            let rowGap: CGFloat = bottomSpace > 210 ? 10 : 6
            let controlsTotal = settingsH + toolH + actionH + rowGap * 2
            let ySettings = min(area.maxY - controlsTotal - 6, video.maxY + max(10, bottomSpace - controlsTotal - 10))
            settingsBar.frame = CGRect(x: area.minX + 6, y: ySettings, width: area.width - 12, height: settingsH)
            tools.frame = CGRect(x: area.minX + 6, y: settingsBar.frame.maxY + rowGap, width: area.width - 12, height: toolH)
            actions.frame = CGRect(x: area.minX + 6, y: tools.frame.maxY + rowGap, width: area.width - 12, height: actionH)
        }

        picker.frame = CGRect(x: settingsBar.frame.minX, y: settingsBar.frame.minY - (isPad ? 50 : 44),
                              width: settingsBar.frame.width, height: isPad ? 44 : 38)
        let edgeToEdgeMovieHUD = hudMode == .sidePanels && (!lastStills || notchHUD)
        // Use the native screen bounds (iPhone 13 is approximately 19.5:9), including
        // the notch. Keep the actual camera image in its own safe, aspect-fit rectangle.
        stage.frame = edgeToEdgeMovieHUD ? view.bounds : video
        pictureLayoutRect = edgeToEdgeMovieHUD ? view.convert(video, to: stage) : stage.bounds
        let previewRect = pictureLayoutRect
        lutSplitLine.frame = CGRect(x: previewRect.midX - 1, y: previewRect.minY,
                                    width: 2, height: previewRect.height)
        stage.layer.cornerRadius = (hidden || edgeToEdgeMovieHUD) ? 0 : (isPad ? 16 : 12)
        stage.layer.borderWidth = (recording && hudMode == .normal) ? 2.5 : 0
        let histW: CGFloat = isPad ? 176 : 128
        let histH: CGFloat = isPad ? 88 : 64
        let waveW: CGFloat = isPad ? 240 : 180
        let waveH: CGFloat = isPad ? 120 : 90
        let vecSize: CGFloat = isPad ? 132 : 96
        let vuW: CGFloat = isPad ? 22 : 18
        let vuH: CGFloat = isPad ? 140 : 104
        histogram.frame = CGRect(x: video.minX + 8, y: video.minY + 8, width: histW, height: histH)
        waveform.frame = CGRect(x: video.maxX - waveW - 8, y: video.minY + 8, width: waveW, height: waveH)
        vectorscopeView.frame = CGRect(x: video.maxX - vecSize - 8, y: max(video.minY + 8, video.maxY - vecSize - 8), width: vecSize, height: vecSize)
        audioVU.frame = CGRect(x: video.minX + 8, y: max(video.minY + 8, video.maxY - vuH - 8), width: vuW, height: vuH)
        connectView.frame = pictureLayoutRect
        layoutPicture()
        // In Live Feed mode the preview frame is flush against the notch-side REC/SET
        // rail and the opposite 2x6 controls rail; no controls are placed over the image.
        let hudPreviewFrame = movieUsesNaturalGutters
            ? picture.convert(picture.bounds, to: view)
            : video
        hud.arrange(notchLeft: isPad || notchLeft, videoFrame: hudPreviewFrame, safeInsets: view.safeAreaInsets)
        hud.layoutIfNeeded()
        layoutCleanFeedBars(area: area)
        hapticDial.frame = view.bounds
        view.bringSubviewToFront(hapticDial)
    }

    /// The preview always shows the complete camera frame. Any unused area remains black
    /// inside the stage instead of trimming the left/right edges to fill a 16:9 rectangle.
    private func visibleSourceRect() -> CGRect {
        return CGRect(x: 0, y: 0, width: 1, height: 1)
    }

    private func sourcePoint(fromDisplayPoint point: CGPoint) -> CGPoint {
        let crop = visibleSourceRect()
        return CGPoint(
            x: crop.minX + point.x * crop.width,
            y: crop.minY + point.y * crop.height
        )
    }

    private func displayPoint(fromSourcePoint point: CGPoint) -> CGPoint {
        let crop = visibleSourceRect()
        return CGPoint(
            x: (point.x - crop.minX) / max(0.001, crop.width),
            y: (point.y - crop.minY) / max(0.001, crop.height)
        )
    }

    private func displayRect(fromSourceRect rect: CGRect) -> CGRect {
        let crop = visibleSourceRect()
        let transformed = CGRect(
            x: (rect.minX - crop.minX) / max(0.001, crop.width),
            y: (rect.minY - crop.minY) / max(0.001, crop.height),
            width: rect.width / max(0.001, crop.width),
            height: rect.height / max(0.001, crop.height)
        )
        return transformed.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    private func layoutPicture() {
        let box = pictureLayoutRect.isEmpty ? stage.bounds : pictureLayoutRect
        guard box.width > 0, box.height > 0, imageSize.height > 0 else { return }
        let sourceAspect = imageSize.width * squeeze / imageSize.height
        let aspect = sourceAspect
        var size = CGSize(width: box.width, height: box.width / aspect)
        if size.height > box.height { size = CGSize(width: box.height * aspect, height: box.height) }
        picture.transform = .identity
        picture.bounds = CGRect(origin: .zero, size: size)
        picture.contentMode = .scaleToFill
        picture.clipsToBounds = false
        personOverlay.frame = picture.bounds
        let limitX = size.width * (zoom - 1) / 2, limitY = size.height * (zoom - 1) / 2
        pan.x = min(max(pan.x, -limitX), limitX)
        pan.y = min(max(pan.y, -limitY), limitY)
        picture.center = CGPoint(x: box.midX + pan.x, y: box.midY + pan.y)
        picture.transform = CGAffineTransform(scaleX: flipped ? -zoom : zoom, y: zoom)
        overlay.bounds = CGRect(origin: .zero, size: size)
        overlay.center = CGPoint(x: box.midX, y: box.midY)
    }

    // MARK: Gestures (Tap to Focus, Double-tap HUD, Pan zoom)
    @objc private func tappedPicture(_ g: UITapGestureRecognizer) {
        let ptInStage = g.location(in: stage)
        let ptInPicture = stage.convert(ptInStage, to: picture)
        let bounds = picture.bounds
        guard bounds.width > 0, bounds.height > 0, bounds.contains(ptInPicture) else { return }
        let nx = ptInPicture.x / bounds.width
        let ny = ptInPicture.y / bounds.height
        let displayPoint = CGPoint(x: max(0, min(1, nx)), y: max(0, min(1, ny)))
        let sensorPoint = sourcePoint(fromDisplayPoint: displayPoint)
        DebugLog.shared.add(String(format: "TAP stage=(%.1f,%.1f) pic=(%.1f,%.1f)/%.0fx%.0f -> display=(%.3f,%.3f) sensor=(%.3f,%.3f)",
                                   ptInStage.x, ptInStage.y, ptInPicture.x, ptInPicture.y,
                                   bounds.width, bounds.height, displayPoint.x, displayPoint.y,
                                   sensorPoint.x, sensorPoint.y))
        focusReticle.show(at: ptInStage)
        Haptics.tap()
        camera?.autofocus(at: sensorPoint)
    }

    @objc private func toggleHUD() {
        if editingLayout { setEditingLayout(false) }
        let nextRaw = (hudMode.rawValue + 1) % 3
        hudMode = HUDMode(rawValue: nextRaw) ?? .normal
        hidden = (hudMode != .normal)
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        let showNormal = hudMode == .normal
        let showHUD = hudMode == .sidePanels
        let showRails = hudMode == .sidePanels
        let showClean = hudMode == .cleanFeed
        let legacyViews: [UIView] = [tools, actions, settingsBar, status, timeLabel, hudToggleButton]

        // The original controls remain visible in the default mode. Dedicated HUD
        // layouts replace them only while the user has explicitly selected a HUD.
        if showNormal { legacyViews.forEach { $0.isHidden = false } }
        recPill.isHidden = !showNormal
        hud.isHidden = !showHUD
        if showHUD { refreshHUDRailLabels() }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        UIView.animate(withDuration: 0.24, delay: 0, usingSpringWithDamping: 0.88, initialSpringVelocity: 0.3,
                       options: [.allowUserInteraction], animations: {
            legacyViews.forEach { $0.alpha = showNormal ? 1 : 0 }
            self.hud.alpha = showHUD ? 1 : 0
            self.cleanTopBar.alpha = showClean ? 1 : 0
            self.cleanBottomBar.alpha = showClean ? 1 : 0
            self.view.setNeedsLayout()
            self.view.layoutIfNeeded()
        }) { _ in
            if !showNormal { legacyViews.forEach { $0.isHidden = true } }
            if !showHUD { self.hud.isHidden = true; self.toast.alpha = 0 }
            self.cleanTopBar.isHidden = !showClean
            self.cleanBottomBar.isHidden = !showClean
            self.rebuildPicker()
        }
        if showHUD { hud.layoutIfNeeded(); hud.animateIn() }
        if showRails { status.text = "Live Feed — REC/SET left, camera controls right" }
    }

    @objc private func dragged(_ g: UIPanGestureRecognizer) {
        guard zoom > 1.01 else { return }
        let t = g.translation(in: stage)
        pan.x += t.x
        pan.y += t.y
        g.setTranslation(.zero, in: stage)
        layoutPicture()
    }

    // MARK: Experimental Auto-Capture (Person Detection)
    private func wirePersonAutoCapture() {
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

    private func cycleAutoCaptureMode() {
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

    private func presentAutoCaptureSettings() {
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

    @objc private func pinched(_ g: UIPinchGestureRecognizer) {
        if g.state == .changed || g.state == .began {
            let nextZoom = max(1.0, min(4.0, zoom * g.scale))
            g.scale = 1.0
            zoom = nextZoom
            if zoom <= 1.02 { pan = .zero }
            layoutPicture()
        }
    }

    // MARK: Jiggle Reorder Mode & Persistence
    private func wireReorderableStrips() {
        settingsBar.reorderEnabled = true
        tools.reorderEnabled = true
        actions.reorderEnabled = true

        settingsBar.onEnterEditMode = { [weak self] in self?.setEditingLayout(true) }
        tools.onEnterEditMode = { [weak self] in self?.setEditingLayout(true) }
        actions.onEnterEditMode = { [weak self] in self?.setEditingLayout(true) }

        settingsBar.onOrderChanged = { ids in UserDefaults.standard.set(ids, forKey: "r8.order.settings") }
        tools.onOrderChanged = { ids in UserDefaults.standard.set(ids, forKey: "r8.order.tools") }
        actions.onOrderChanged = { ids in UserDefaults.standard.set(ids, forKey: "r8.order.actions") }
    }

    private func setEditingLayout(_ on: Bool) {
        guard on != editingLayout else { return }
        editingLayout = on
        settingsBar.isEditingOrder = on
        tools.isEditingOrder = on
        actions.isEditingOrder = on
        doneEditButton.layer.removeAllAnimations()
        if on && !hidden {
            doneEditButton.transform = .identity
            doneEditButton.alpha = 1
            doneEditButton.isHidden = false
            haptic.impactOccurred()
            status.text = "Drag buttons anywhere • Tap DONE when finished"
        } else {
            doneEditButton.alpha = 0
            doneEditButton.isHidden = true
            doneEditButton.transform = .identity
            status.text = "Layout saved"
        }
        view.setNeedsLayout()
    }

    private func orderedSettings() -> [Setting] {
        guard let saved = UserDefaults.standard.stringArray(forKey: "r8.order.settings"), !saved.isEmpty else {
            return Setting.quickAccessCases
        }
        var result: [Setting] = []
        for raw in saved {
            if let s = Setting(rawValue: raw), !result.contains(s) { result.append(s) }
        }
        for s in Setting.quickAccessCases where !result.contains(s) { result.append(s) }
        return result
    }

    private func assignDefaultIDs(_ buttons: [ActionButton], prefix: String) {
        for (i, b) in buttons.enumerated() {
            let label = (b.currentTitle ?? "\(i)").replacingOccurrences(of: "\n", with: "_")
            b.itemID = "\(prefix)_\(label)"
        }
    }

    private func applySavedOrder(_ buttons: [ActionButton], key: String) -> [ActionButton] {
        guard let saved = UserDefaults.standard.stringArray(forKey: key), !saved.isEmpty else {
            return buttons
        }
        var byId: [String: ActionButton] = [:]
        for b in buttons { byId[b.itemID] = b }
        var ordered: [ActionButton] = []
        for id in saved {
            if let b = byId.removeValue(forKey: id) { ordered.append(b) }
        }
        for b in buttons where byId[b.itemID] != nil { ordered.append(b) }
        return ordered
    }

    private func resetButtonOrders() {
        UserDefaults.standard.removeObject(forKey: "r8.order.settings")
        UserDefaults.standard.removeObject(forKey: "r8.order.tools")
        UserDefaults.standard.removeObject(forKey: "r8.order.actions")
        setEditingLayout(false)
        buildButtons()
        status.text = "Button layout reset to default"
    }

    // MARK: Clean Feed Black-Bar Telemetry
    private func layoutCleanFeedBars(area: CGRect) {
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

    private func updateCleanFeedTelemetry(elapsed: Int, topInside: Bool? = nil, bottomInside: Bool? = nil) {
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
    private func toggleAudioVU() -> Bool {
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

    private func startAudioRecorderMetering() {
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

    private func stopAudioVU() {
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

    private func handleIntervalCaptureTap() {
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

    private func startIntervalCapture(delay: TimeInterval, every: TimeInterval, shots: Int?) {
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

    private func scheduleIntervalShot(after delay: TimeInterval) {
        guard intervalRunning else { return }
        interval?.invalidate()
        interval = Timer.scheduledTimer(withTimeInterval: max(0.1, delay), repeats: false) { [weak self] _ in
            self?.fireIntervalShot()
        }
    }

    private func fireIntervalShot() {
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

    private func stopIntervalCapture(message: String?) {
        interval?.invalidate()
        interval = nil
        intervalRunning = false
        intervalShotsRemaining = nil
        timelapseButton?.setTitle("INTERVAL\nCAPTURE", for: .normal)
        timelapseButton?.isOn = false
        if let message = message { status.text = message }
    }

    // MARK: Side-Panel HUD Rails & LUT Split
    private func wireHUD() {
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

    private func refreshHUDRailLabels() {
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

    @objc private func orientationFlipped() { view.setNeedsLayout() }

    private var isLegacyLowMemoryDevice: Bool {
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

    private func isUSBOrPTPIPConnection() -> Bool {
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

    private func openSettingAndPrompt(_ s: Setting) {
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

    private func makeSplitImage(raw: CGImage, graded: CGImage) -> UIImage? {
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

    deinit {
        audioTimer?.invalidate()
        audioRecorder?.stop()
        NotificationCenter.default.removeObserver(self)
        clock?.invalidate()
        interval?.invalidate()
        focusPullTimer?.invalidate()
        ExternalMonitor.shared.stop()
    }
}

// MARK: Settings
extension MainViewController {
    func presentSettings() {
        if editingLayout { return }
        let vc = SettingsViewController { [weak self] in self?.settingsSections() ?? [] }
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .formSheet
        present(nav, animated: true)
    }

    private func combinedBatteryText() -> String {
        let cam: String
        if let pct = latestTelemetry?.batteryPercent { cam = "CAM \(pct)%" }
        else if let txt = latestTelemetry?.batteryLevelText, !txt.isEmpty { cam = "CAM \(txt)" }
        else { cam = "CAM --" }
        let lvl = UIDevice.current.batteryLevel
        let phn = lvl >= 0 ? "iPhone \(Int(lvl * 100))%" : "iPhone --"
        return "\(cam) · \(phn)"
    }

    private func liveViewDiagnosticText() -> String {
        guard let telemetry = latestTelemetry,
              let rate = telemetry.uniqueLiveViewFPS ?? telemetry.liveViewFPS else { return "--" }
        var parts = [String(format: "%.1f fps", rate)]
        if let ms = telemetry.transferMilliseconds { parts.append("USB \(Int(ms.rounded())) ms") }
        if let phoneMS = lastPhoneProcessingMilliseconds { parts.append("APP \(Int(phoneMS.rounded())) ms") }
        return parts.joined(separator: " · ")
    }

    private func settingsSections() -> [SettingsSection] {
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
                            value: USBCamera.prefers45 ? "45 Hz" : "30 Hz", locked: nil) { _, _ in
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
    fileprivate func showWarning(_ text: String) {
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
