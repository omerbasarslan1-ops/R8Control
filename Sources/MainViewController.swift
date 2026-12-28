import MobileCoreServices
import Photos
import UIKit
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

final class MainViewController: UIViewController, CameraDelegate, UIDocumentPickerDelegate, UIGestureRecognizerDelegate {
    private var camera: Camera?
    private var assists = Assists()
    private let recorder = PreviewRecorder()
    private let work = DispatchQueue(label: "frames", qos: .userInteractive)
    private var processing = false

    private let stage = UIView()
    private let picture = UIImageView()
    private let overlay = OverlayView(frame: .zero)
    private let personOverlay = PersonOverlayView(frame: .zero)
    private let personDetector = PersonAutoCapture()
    private let haptic = UIImpactFeedbackGenerator(style: .medium)
    private let focusReticle = FocusReticleView(frame: .zero)
    private let histogram = HistogramView(frame: .zero)
    private let waveform = UIImageView()
    private let status = UILabel()
    private let recPill = RecordingPillView(frame: .zero)
    private let timeLabel = UILabel()
    private let hudToggleButton = ActionButton("HUD") {}
    private let focusPullBar = FocusPullBar(frame: .zero)

    private let tools = ButtonStrip()
    private let actions = ButtonStrip()
    private let settingsBar = ButtonStrip()
    private let picker = ButtonStrip()

    private var states: [Setting: SettingState] = [:]
    private var openSetting: Setting?
    private var recording = false
    private var recordStart: Date?
    private var recordButton: ActionButton!
    private var lutButton: ActionButton!
    private var focusPullButton: ActionButton!
    private var autoButton: ActionButton!
    private var showFocusPull = false
    private var hidden = false
    private var squeeze: CGFloat = 1
    private var guideRatio: CGFloat = 0
    private var zoom: CGFloat = 1
    private var pan = CGPoint.zero
    private var flipped = false
    private var imageSize = CGSize(width: 3, height: 2)
    private var lastImage: CGImage?
    private var interval: Timer?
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
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { return [.bottom, .top] }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        stage.clipsToBounds = true
        stage.layer.cornerRadius = 12
        stage.layer.borderColor = UIColor(red: 0.92, green: 0.14, blue: 0.16, alpha: 0.95).cgColor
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
        [histogram, waveform].forEach {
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

        tools.vertical = true
        actions.vertical = true
        [tools, actions, settingsBar, picker, focusPullBar].forEach { view.addSubview($0) }
        picker.isHidden = true
        picker.alpha = 0
        focusPullBar.isHidden = true
        focusPullBar.alpha = 0
        wireFocusPullBar()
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

        clock = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        use(DemoCamera())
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

        tools.buttons = [
            ActionButton("CONNECT") { [weak self] in self?.chooseConnection() },
            lutButton,
            ActionButton("PRESETS") { [weak self] in self?.presentPresets() },
            ActionButton("CARD") { [weak self] in self?.presentCardBrowser() },
            autoButton,
            ActionButton("AUTO\nSET") { [weak self] in self?.presentAutoCaptureSettings() },
            cycle("ZEBRA", [("OFF", 0), ("70%", 70), ("95%", 95), ("100%", 100)]) { [weak self] in self?.assists.zebra = $0 },
            toggle("PEAKING") { [weak self] in self?.assists.peaking.toggle(); return self?.assists.peaking ?? false },
            toggle("FALSE\nCOLOR") { [weak self] in self?.assists.falseColor.toggle(); return self?.assists.falseColor ?? false },
            toggle("WAVE\nFORM") { [weak self] in
                guard let s = self else { return false }
                s.assists.waveform.toggle()
                s.setAnimatedVisibility(s.waveform, visible: s.assists.waveform)
                return s.assists.waveform
            },
            toggle("HISTO\nGRAM") { [weak self] in
                guard let s = self else { return false }
                s.assists.histogram.toggle()
                s.setAnimatedVisibility(s.histogram, visible: s.assists.histogram)
                return s.assists.histogram
            },
            cycle("DESQZ", [("OFF", 1.0), ("1.33x", 1.33), ("1.5x", 1.5), ("1.6x", 1.6), ("1.8x", 1.8), ("2x", 2.0)]) { [weak self] (v: Double) in
                guard let self = self else { return }
                self.squeeze = CGFloat(v)
                UIView.animate(withDuration: 0.25, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0.4, options: [.allowUserInteraction], animations: {
                    self.layoutPicture()
                }, completion: nil)
            },
            cycle("GUIDE", [("OFF", 0.0), ("2.39:1", 2.39), ("2:1", 2.0), ("16:9", 16.0 / 9.0), ("4:3", 4.0 / 3.0), ("1:1", 1.0), ("9:16", 9.0 / 16.0)]) { [weak self] (v: Double) in
                self?.guideRatio = CGFloat(v)
                self?.overlay.ratio = CGFloat(v)
            },
            cycle("GRID", [("OFF", 0), ("3x3", 1), ("4x4", 2)]) { [weak self] in self?.overlay.grid = $0 },
            toggle("CROSS\nHAIR") { [weak self] in self?.overlay.cross.toggle(); return self?.overlay.cross ?? false },
            cycle("ZOOM", [("1x", 1.0), ("2x", 2.0), ("4x", 4.0)]) { [weak self] (v: Double) in
                guard let self = self else { return }
                self.zoom = CGFloat(v)
                self.pan = .zero
                UIView.animate(withDuration: 0.26, delay: 0, usingSpringWithDamping: 0.82, initialSpringVelocity: 0.5, options: [.allowUserInteraction], animations: {
                    self.layoutPicture()
                }, completion: nil)
            },
            toggle("MIRROR") { [weak self] in
                guard let self = self else { return false }
                self.flipped.toggle()
                UIView.animate(withDuration: 0.22, animations: { self.layoutPicture() })
                return self.flipped
            },
            toggle("MONO") { [weak self] in self?.assists.mono.toggle(); return self?.assists.mono ?? false }
        ]

        recordButton = ActionButton("● REC") { [weak self] in
            guard let s = self else { return }
            s.haptic.impactOccurred()
            s.camera?.setRecording(!s.recording)
        }
        recordButton.setTitleColor(UIColor(red: 1.0, green: 0.28, blue: 0.28, alpha: 1), for: .normal)

        focusPullButton = ActionButton("PULL\nA↔B") { [weak self] in
            guard let self = self else { return }
            self.showFocusPull.toggle()
            self.focusPullButton.isOn = self.showFocusPull
            self.setAnimatedVisibility(self.focusPullBar, visible: self.showFocusPull && !self.hidden)
            self.focusPullBar.update(current: self.focusPos, pointA: self.focusPointA, pointB: self.focusPointB, moving: self.focusPullTimer != nil)
        }

        actions.buttons = [
            recordButton,
            ActionButton("PHOTO") { [weak self] in
                self?.haptic.impactOccurred()
                self?.camera?.takePhoto()
            },
            ActionButton("AF") { [weak self] in
                self?.camera?.autofocus()
                if let s = self { s.focusReticle.show(at: CGPoint(x: s.stage.bounds.midX, y: s.stage.bounds.midY)) }
            },
            focusPullButton,
            ActionButton("◀◀ NEAR") { [weak self] in self?.stepFocus(-2) },
            ActionButton("◀ NEAR") { [weak self] in self?.stepFocus(-1) },
            ActionButton("FAR ▶") { [weak self] in self?.stepFocus(1) },
            ActionButton("FAR ▶▶") { [weak self] in self?.stepFocus(2) },
            toggle("PHONE\nREC") { [weak self] in self?.togglePhoneRecording() ?? false },
            ActionButton("FRAME\nGRAB") { [weak self] in self?.grab() },
            cycle("TIMELAPSE", [("OFF", 0.0), ("2s", 2.0), ("5s", 5.0), ("10s", 10.0), ("30s", 30.0)]) { [weak self] (v: Double) in
                self?.interval?.invalidate()
                if v > 0 {
                    self?.interval = Timer.scheduledTimer(withTimeInterval: v, repeats: true) { [weak self] _ in self?.camera?.takePhoto() }
                }
            },
            ActionButton("10s\nTIMER") { [weak self] in
                self?.status.text = "Photo in 10 seconds"
                DispatchQueue.main.asyncAfter(deadline: .now() + 10) { self?.camera?.takePhoto() }
            }
        ]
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
        settingsBar.itemSize = CGSize(width: 86, height: 46)
        settingsBar.buttons = Setting.allCases.map { s in
            let b = ActionButton("\(s.title)\n\(states[s]?.current ?? "--")") { [weak self] in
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
            let b = ActionButton(option) { [weak self] in self?.camera?.set(s, to: option) }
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
        let vc = CardBrowserViewController(camera: cam)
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
        assists.lutIntensity = preset.lutIntensity
        selectLUT(preset.lutName)
        setAnimatedVisibility(histogram, visible: assists.histogram)
        setAnimatedVisibility(waveform, visible: assists.waveform)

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
        states = [:]
        openSetting = nil
        cameraRecording(false)
        rebuildSettings()
        rebuildPicker()
        camera = next
        next.delegate = self
        next.connect()
    }

    private func chooseConnection() {
        let sheet = UIAlertController(title: "Connect", message: nil, preferredStyle: .alert)
        sheet.addAction(UIAlertAction(title: "USB cable", style: .default) { [weak self] _ in
            if #available(iOS 15.2, *) { self?.use(USBCamera()) }
            else { self?.status.text = "USB needs iOS 15.2 or later. Use Wi-Fi." }
        })
        sheet.addAction(UIAlertAction(title: "Wi-Fi", style: .default) { [weak self] _ in self?.askAddress() })
        sheet.addAction(UIAlertAction(title: "Bluetooth remote", style: .default) { [weak self] _ in self?.use(BluetoothCamera()) })
        sheet.addAction(UIAlertAction(title: "Demo", style: .default) { [weak self] _ in self?.use(DemoCamera()) })
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        present(sheet, animated: true)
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
    func cameraStatus(_ text: String) { status.text = text }

    func cameraSetting(_ setting: Setting, _ state: SettingState) {
        let old = states[setting]
        if old?.current == state.current && old?.options == state.options { return }
        states[setting] = state
        rebuildSettings()
        if openSetting == setting { rebuildPicker() }
    }

    func cameraRecording(_ on: Bool) {
        guard on != recording else { return }
        recording = on
        personDetector.notifyExternalRecordingState(on)
        recordStart = on ? Date() : nil
        recordButton.setTitle(on ? "■ STOP" : "● REC", for: .normal)
        recordButton.isOn = on
        // Sleek rounded stage tally border (never a boxy full-screen border around the iPhone 13 notch).
        let borderAnim = CABasicAnimation(keyPath: "borderWidth")
        borderAnim.fromValue = stage.layer.borderWidth
        borderAnim.toValue = on ? 2.5 : 0.0
        borderAnim.duration = 0.22
        stage.layer.add(borderAnim, forKey: "borderWidth")
        stage.layer.borderWidth = on ? 2.5 : 0.0
        tick()
    }

    func cameraFrame(_ jpeg: Data) {
        if processing { return }
        processing = true
        let a = assists
        let width = UIDevice.current.userInterfaceIdiom == .pad ? 640 : 960
        work.async {
            let source = UIImage(data: jpeg)?.cgImage
            let result = source.map { Imaging.process($0, a, maxWidth: width) }
            DispatchQueue.main.async {
                self.processing = false
                guard let original = source, let r = result else { return }
                self.frames += 1
                self.lastImage = original
                self.recorder.append(original)
                self.personDetector.process(cgImage: original)
                self.picture.image = UIImage(cgImage: r.image)
                if let bins = r.histogram { self.histogram.bins = bins }
                if let wave = r.waveform { self.waveform.image = UIImage(cgImage: wave) }
                let size = CGSize(width: original.width, height: original.height)
                if size != self.imageSize { self.imageSize = size; self.layoutPicture() }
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
        var elapsed = 0
        if let start = recordStart {
            elapsed = max(0, Int(Date().timeIntervalSince(start)))
        }
        recPill.update(recording: recording, elapsed: elapsed)

        var text = "\(fps) fps"
        UIDevice.current.isBatteryMonitoringEnabled = true
        let level = UIDevice.current.batteryLevel
        if level >= 0 { text += "  🔋\(Int(level * 100))%" }
        timeLabel.text = text
    }

    // MARK: Layout (iPhone 13 safe-area friendly)
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let area = view.bounds.inset(by: view.safeAreaInsets)
        let landscape = area.width > area.height
        let side: CGFloat = 72
        let topBarH: CGFloat = 24

        hudToggleButton.frame = CGRect(x: area.maxX - 48, y: area.minY + 1, width: 42, height: 22)
        timeLabel.frame = CGRect(x: area.maxX - 150, y: area.minY + 2, width: 96, height: 20)
        recPill.frame = CGRect(x: timeLabel.frame.minX - 114, y: area.minY + 1, width: 108, height: 22)
        let statusMaxW = max(100, (recording ? recPill.frame.minX : timeLabel.frame.minX) - area.minX - 12)
        status.frame = CGRect(x: area.minX + 8, y: area.minY + 2, width: statusMaxW, height: 20)

        tools.vertical = landscape
        actions.vertical = landscape
        tools.itemSize = CGSize(width: 70, height: 42)
        actions.itemSize = CGSize(width: 70, height: 46)

        let video: CGRect
        if landscape {
            tools.frame = CGRect(x: area.minX + 4, y: area.minY + topBarH + 4, width: side, height: area.height - topBarH - 8)
            actions.frame = CGRect(x: area.maxX - side - 4, y: area.minY + topBarH + 4, width: side, height: area.height - topBarH - 8)
            settingsBar.frame = CGRect(x: area.minX + side + 12, y: area.maxY - 50, width: area.width - 2 * side - 24, height: 46)
            video = hidden ? area
                : CGRect(x: area.minX + side + 12, y: area.minY + topBarH + 4, width: area.width - 2 * side - 24, height: area.height - topBarH - 60)
        } else {
            let h = min(area.width * 0.72, area.height * 0.50)
            video = hidden ? area : CGRect(x: area.minX + 6, y: area.minY + topBarH + 6, width: area.width - 12, height: h)
            let bottomSpace = area.maxY - video.maxY
            let rowGap: CGFloat = bottomSpace > 210 ? 10 : 6
            let ySettings = min(area.maxY - 156, video.maxY + max(12, bottomSpace - 164))
            settingsBar.frame = CGRect(x: area.minX + 6, y: ySettings, width: area.width - 12, height: 46)
            tools.frame = CGRect(x: area.minX + 6, y: settingsBar.frame.maxY + rowGap, width: area.width - 12, height: 44)
            actions.frame = CGRect(x: area.minX + 6, y: tools.frame.maxY + rowGap, width: area.width - 12, height: 50)
        }

        picker.frame = CGRect(x: settingsBar.frame.minX, y: settingsBar.frame.minY - 44,
                              width: settingsBar.frame.width, height: 38)
        let pullAnchorY = picker.isHidden ? settingsBar.frame.minY : picker.frame.minY
        focusPullBar.frame = CGRect(x: settingsBar.frame.minX, y: max(video.minY + 8, pullAnchorY - 70),
                                    width: settingsBar.frame.width, height: 64)

        stage.frame = video
        stage.layer.cornerRadius = hidden ? 0 : 12
        histogram.frame = CGRect(x: video.minX + 8, y: video.minY + 8, width: 128, height: 64)
        waveform.frame = CGRect(x: video.maxX - 188, y: video.minY + 8, width: 180, height: 90)
        layoutPicture()
    }

    private func layoutPicture() {
        let box = stage.bounds
        guard box.width > 0, box.height > 0, imageSize.height > 0 else { return }
        let aspect = imageSize.width * squeeze / imageSize.height
        var size = CGSize(width: box.width, height: box.width / aspect)
        if size.height > box.height { size = CGSize(width: box.height * aspect, height: box.height) }
        picture.transform = .identity
        picture.bounds = CGRect(origin: .zero, size: size)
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
        let clamped = CGPoint(x: max(0, min(1, nx)), y: max(0, min(1, ny)))
        focusReticle.show(at: ptInStage)
        camera?.autofocus(at: clamped)
    }

    @objc private func toggleHUD() {
        hidden.toggle()
        let views: [UIView] = [tools, actions, settingsBar, status, timeLabel, hudToggleButton]
        if !hidden { views.forEach { $0.isHidden = false } }
        UIView.animate(withDuration: 0.24, delay: 0, usingSpringWithDamping: 0.88, initialSpringVelocity: 0.3,
                       options: [.allowUserInteraction], animations: {
            views.forEach { $0.alpha = self.hidden ? 0 : 1 }
            self.view.setNeedsLayout()
            self.view.layoutIfNeeded()
        }) { _ in
            if self.hidden { views.forEach { $0.isHidden = true } }
            self.rebuildPicker()
            self.setAnimatedVisibility(self.focusPullBar, visible: self.showFocusPull && !self.hidden)
        }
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
            self?.personOverlay.normalizedBoxes = boxes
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
}
