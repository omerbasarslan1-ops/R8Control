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
    var ptpipFallbackAttempted = false
    let pro = ProState()
    var assists = Assists()
    let recorder = PreviewRecorder()
    let work = DispatchQueue(label: "frames", qos: .userInteractive)
    var processing = false

    let stage = UIView()
    let picture = UIImageView()
    let overlay = OverlayView(frame: .zero)
    let personOverlay = PersonOverlayView(frame: .zero)
    let personDetector = PersonAutoCapture()
    let haptic = UIImpactFeedbackGenerator(style: .medium)
    let focusReticle = FocusReticleView(frame: .zero)
    let histogram = HistogramView(frame: .zero)
    let waveform = UIImageView()
    let vectorscopeView = UIImageView()
    let audioVU = AudioVUMeterView(frame: .zero)
    var audioVUEnabled = false
    var audioRecorder: AVAudioRecorder?
    var audioTimer: Timer?
    var latestTelemetry: CameraTelemetry?
    var trackAFWithPerson = false
    var lastPersonAFTime: TimeInterval = 0
    let status = UILabel()
    let recPill = RecordingPillView(frame: .zero)
    var warnedCameraBattery = false
    var warnedPhoneBattery = false
    let timeLabel = UILabel()
    let hudToggleButton = ActionButton("HUD") {}
    let doneEditButton = ActionButton("DONE") {}
    // The original interface is the default; live-feed controls and Clean Feed are optional.
    enum HUDMode: Int { case normal, sidePanels, cleanFeed }
    var hudMode: HUDMode = .normal
    let hud = HUDControls(frame: .zero)
    let connectView = ConnectView(frame: .zero)
    let toast = UILabel()
    let lutSplitLine = UIView()
    let hapticDial = HapticDialOverlay(frame: .zero)
    var lutSplitEnabled = false
    var videoSystem: VideoSystem = .ntsc
    var camZoom = 1
    var lastStills = false
    let cleanTopBar = CleanFeedTelemetryView(frame: .zero)
    let cleanBottomBar = CleanFeedTelemetryView(frame: .zero)
    var editingLayout = false
    let focusPullBar = FocusPullBar(frame: .zero)
    var pictureLayoutRect = CGRect.zero

    let tools = ButtonStrip()
    let actions = ButtonStrip()
    let settingsBar = ButtonStrip()
    let picker = ButtonStrip()

    var states: [Setting: SettingState] = [:]
    var openSetting: Setting?
    var recording = false
    var recordStart: Date?
    var recordButton: ActionButton!
    var lutButton: ActionButton!
    var autoButton: ActionButton!
    var audioVUButton: ActionButton!
    var sysToolButton: ActionButton!
    var timelapseButton: ActionButton!
    var peakingToolButton: ActionButton!
    var falseColorToolButton: ActionButton!
    var monoToolButton: ActionButton!
    var histogramToolButton: ActionButton!
    var waveformToolButton: ActionButton!
    var vectorscopeToolButton: ActionButton!
    var zebraToolButton: ActionButton!
    var crosshairToolButton: ActionButton!
    var guideToolButton: ActionButton!
    var gridToolButton: ActionButton!
    var desqzToolButton: ActionButton!
    var showFocusPull = false
    var hidden = false
    var squeeze: CGFloat = 1
    var guideRatio: CGFloat = 0
    var zoom: CGFloat = 1
    var pan = CGPoint.zero
    var flipped = false
    var imageSize = CGSize(width: 3, height: 2)
    var lastImage: CGImage?
    var interval: Timer?
    var intervalRunning = false
    var intervalShotInterval: TimeInterval = 5
    var intervalShotsRemaining: Int?
    var intervalShotsTaken = 0
    var clock: Timer?
    var frames = 0
    var fps = 0

    // Focus pull A/B state
    var focusPos = 0
    var focusPointA: Int?
    var focusPointB: Int?
    var focusSpeedIndex = 1 // 0 slow, 1 med, 2 fast
    var focusPullTimer: Timer?

    override var prefersStatusBarHidden: Bool { return true }
    #if targetEnvironment(simulator)
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        return UserDefaults.standard.bool(forKey: "r8.uiDemo") ? .landscapeRight : .allButUpsideDown
    }
    #endif
    override var prefersHomeIndicatorAutoHidden: Bool { return hudMode != .normal }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { return [.bottom, .top] }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        R8FeatureHub.shared.prepareGyroLogsDirectory()
        R8FeatureHub.shared.gyroLogger.onWarningChanged = { [weak self] warning in
            guard let warning = warning else { return }
            DispatchQueue.main.async { self?.showWarning(warning) }
        }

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
        restorePersistedLUT()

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
        var demoShot = false  // set only in simulator builds
        #if targetEnvironment(simulator)
        // CI screenshots (.github/workflows/ui-shots.yml): demo picture, chosen HUD.
        demoShot = UserDefaults.standard.bool(forKey: "r8.uiDemo")
        if demoShot {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                for _ in 0..<UserDefaults.standard.integer(forKey: "r8.uiHUD") { self?.toggleHUD() }
            }
        }
        #endif
        if #available(iOS 15.2, *), !demoShot { use(USBCamera()) } else { use(DemoCamera()) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            if let s = self, !demoShot { UpdateChecker.check(from: s, silent: true) }
        }
    }

    // MARK: Buttons
    func toggle(_ title: String, _ change: @escaping () -> Bool) -> ActionButton {
        let b = ActionButton(title) {}
        b.onTap = { [weak b] in b?.isOn = change() }
        return b
    }

    func cycle<T>(_ name: String, _ values: [(String, T)], _ apply: @escaping (T) -> Void) -> ActionButton {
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

    func buildButtons() {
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

    func setAnimatedVisibility(_ target: UIView, visible: Bool) {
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

    func rebuildSettings() {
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

    func rebuildPicker() {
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

    // MARK: CameraDelegate
    func cameraLinkLost() {
        Haptics.warning()
        waitingFrame = nil
        picture.image = nil
        connectView.setShown(true)
    }

    func cameraStatus(_ text: String) {
        CameraRelayServer.shared.broadcastStatus(text)
        if !connectView.isHidden { connectView.detail = text }
        status.text = text
        if hudMode == .sidePanels { showToast(text) }
    }

    func cameraModeChanged() {
        CameraRelayServer.shared.broadcastModeChanged()
        syncVideoFormatSetting()
        refreshHUDRailLabels()
    }

    func syncVideoFormatSetting() {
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

    func setVideoFormatOption(_ option: String) {
        guard let usb = camera as? ModeSwitching,
              let index = usb.videoFormats.firstIndex(of: option) else {
            camera?.set(.framerate, to: option)
            return
        }
        usb.setVideoFormat(index)
    }

    func flashShutter() {
        let flash = UIView(frame: stage.bounds)
        flash.backgroundColor = .white
        flash.isUserInteractionEnabled = false
        stage.addSubview(flash)
        UIView.animate(withDuration: 0.25, animations: { flash.alpha = 0 }) { _ in flash.removeFromSuperview() }
    }

    func showToast(_ text: String) {
        toast.text = text
        let w = min(stage.frame.width - 24, ceil(toast.intrinsicContentSize.width) + 28)
        toast.frame = CGRect(x: stage.frame.midX - w / 2, y: view.bounds.height - max(14, view.safeAreaInsets.bottom) - 30, width: w, height: 26)
        view.bringSubviewToFront(toast)
        toast.layer.removeAllAnimations()
        toast.alpha = 1
        UIView.animate(withDuration: 0.3, delay: 2.5, options: [.allowUserInteraction], animations: { self.toast.alpha = 0 }, completion: nil)
    }

    func cameraTelemetry(_ telemetry: CameraTelemetry) {
        CameraRelayServer.shared.broadcastTelemetry(telemetry)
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
        CameraRelayServer.shared.broadcastSetting(setting, state)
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
        R8FeatureHub.shared.handleRecordingState(isRecording: on)
        CameraRelayServer.shared.broadcastRecording(on)
        personDetector.notifyExternalRecordingState(on)
        recordStart = on ? Date() : nil
        recordButton.setTitle(on ? "■ STOP" : "● REC", for: .normal)
        recordButton.isOn = on
        refreshHUDRailLabels()
        // Sleek rounded stage tally border (never a boxy full-screen border around the iPhone 13 notch).
        let borderWidth: CGFloat = (R8FeatureHub.shared.externalMonitorConfig.shouldRenderTallyOverlay(isRecording: on) && hudMode == .normal) ? 2.5 : 0
        let borderAnim = CABasicAnimation(keyPath: "borderWidth")
        borderAnim.fromValue = stage.layer.borderWidth
        borderAnim.toValue = borderWidth
        borderAnim.duration = 0.22
        stage.layer.add(borderAnim, forKey: "borderWidth")
        stage.layer.borderWidth = borderWidth
        tick()
    }

    var waitingFrame: Data?

    var slowLoggedAt = Date.distantPast
    var lastPhoneProcessingMilliseconds: Double?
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
        let notchHUD = hudMode == .sidePanels && landscape && !isPad && !lastStills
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
        let edgeToEdgeMovieHUD = hudMode == .sidePanels && !lastStills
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
    func visibleSourceRect() -> CGRect {
        return CGRect(x: 0, y: 0, width: 1, height: 1)
    }

    func sourcePoint(fromDisplayPoint point: CGPoint) -> CGPoint {
        let crop = visibleSourceRect()
        return CGPoint(
            x: crop.minX + point.x * crop.width,
            y: crop.minY + point.y * crop.height
        )
    }

    func displayPoint(fromSourcePoint point: CGPoint) -> CGPoint {
        let crop = visibleSourceRect()
        return CGPoint(
            x: (point.x - crop.minX) / max(0.001, crop.width),
            y: (point.y - crop.minY) / max(0.001, crop.height)
        )
    }

    func displayRect(fromSourceRect rect: CGRect) -> CGRect {
        let crop = visibleSourceRect()
        let transformed = CGRect(
            x: (rect.minX - crop.minX) / max(0.001, crop.width),
            y: (rect.minY - crop.minY) / max(0.001, crop.height),
            width: rect.width / max(0.001, crop.width),
            height: rect.height / max(0.001, crop.height)
        )
        return transformed.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    func layoutPicture() {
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
    @objc func tappedPicture(_ g: UITapGestureRecognizer) {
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

    @objc func toggleHUD() {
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

    @objc func dragged(_ g: UIPanGestureRecognizer) {
        guard zoom > 1.01 else { return }
        let t = g.translation(in: stage)
        pan.x += t.x
        pan.y += t.y
        g.setTranslation(.zero, in: stage)
        layoutPicture()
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
