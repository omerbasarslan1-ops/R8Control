import UIKit
import Photos

final class MainViewController: UIViewController, CameraDelegate {
    private var camera: Camera?
    private var assists = Assists()
    private let recorder = PreviewRecorder()
    private let work = DispatchQueue(label: "frames", qos: .userInteractive)
    private var processing = false

    private let stage = UIView()
    private let picture = UIImageView()
    private let overlay = OverlayView(frame: .zero)
    private let histogram = HistogramView(frame: .zero)
    private let waveform = UIImageView()
    private let status = UILabel()
    private let timeLabel = UILabel()

    private let tools = ButtonStrip()
    private let actions = ButtonStrip()
    private let settingsBar = ButtonStrip()
    private let picker = ButtonStrip()

    private var states: [Setting: SettingState] = [:]
    private var openSetting: Setting?
    private var recording = false
    private var recordStart: Date?
    private var recordButton: ActionButton!
    private var hidden = false
    private var squeeze: CGFloat = 1
    private var zoom: CGFloat = 1
    private var pan = CGPoint.zero
    private var flipped = false
    private var imageSize = CGSize(width: 3, height: 2)
    private var lastImage: CGImage?
    private var interval: Timer?
    private var clock: Timer?
    private var frames = 0
    private var fps = 0

    override var prefersStatusBarHidden: Bool { return true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        stage.clipsToBounds = true
        view.addSubview(stage)
        stage.addSubview(picture)
        stage.addSubview(overlay)
        waveform.contentMode = .scaleToFill
        [histogram, waveform].forEach { $0.isHidden = true; view.addSubview($0) }
        [status, timeLabel].forEach {
            $0.textColor = .white
            $0.font = UIFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
            view.addSubview($0)
        }
        timeLabel.textAlignment = .right
        tools.vertical = true
        actions.vertical = true
        [tools, actions, settingsBar, picker].forEach { view.addSubview($0) }
        picker.isHidden = true
        buildButtons()

        stage.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(toggleHUD)))
        stage.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragged(_:))))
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
        tools.buttons = [
            ActionButton("CONNECT") { [weak self] in self?.chooseConnection() },
            cycle("ZEBRA", [("OFF", 0), ("70%", 70), ("95%", 95), ("100%", 100)]) { [weak self] in self?.assists.zebra = $0 },
            toggle("PEAKING") { [weak self] in self?.assists.peaking.toggle(); return self?.assists.peaking ?? false },
            toggle("FALSE\nCOLOR") { [weak self] in self?.assists.falseColor.toggle(); return self?.assists.falseColor ?? false },
            toggle("WAVE\nFORM") { [weak self] in
                guard let s = self else { return false }
                s.assists.waveform.toggle(); s.waveform.isHidden = !s.assists.waveform; return s.assists.waveform
            },
            toggle("HISTO\nGRAM") { [weak self] in
                guard let s = self else { return false }
                s.assists.histogram.toggle(); s.histogram.isHidden = !s.assists.histogram; return s.assists.histogram
            },
            cycle("DESQZ", [("OFF", 1.0), ("1.33x", 1.33), ("1.5x", 1.5), ("1.6x", 1.6), ("1.8x", 1.8), ("2x", 2.0)]) { [weak self] (v: Double) in
                self?.squeeze = CGFloat(v); self?.layoutPicture()
            },
            cycle("GUIDE", [("OFF", 0.0), ("2.39:1", 2.39), ("2:1", 2.0), ("16:9", 16.0 / 9.0), ("4:3", 4.0 / 3.0), ("1:1", 1.0), ("9:16", 9.0 / 16.0)]) { [weak self] (v: Double) in
                self?.overlay.ratio = CGFloat(v)
            },
            cycle("GRID", [("OFF", 0), ("3x3", 1), ("4x4", 2)]) { [weak self] in self?.overlay.grid = $0 },
            toggle("CROSS\nHAIR") { [weak self] in self?.overlay.cross.toggle(); return self?.overlay.cross ?? false },
            cycle("ZOOM", [("1x", 1.0), ("2x", 2.0), ("4x", 4.0)]) { [weak self] (v: Double) in
                self?.zoom = CGFloat(v); self?.pan = .zero; self?.layoutPicture()
            },
            toggle("MIRROR") { [weak self] in self?.flipped.toggle(); self?.layoutPicture(); return self?.flipped ?? false },
            toggle("MONO") { [weak self] in self?.assists.mono.toggle(); return self?.assists.mono ?? false },
            toggle("IS") { [weak self] in
                guard let me = self else { return false }
                let cur = me.states[.imageStabilization]?.current ?? "OFF"
                let next = cur == "OFF" ? "ON" : "OFF"
                me.camera?.set(.imageStabilization, to: next)
                return next == "ON"
            },
            cycle("VIDEO\nSYS", [("NTSC", "NTSC"), ("PAL", "PAL")]) { [weak self] in
                self?.camera?.set(.videoSystem, to: $0)
            },
            cycle("QUALITY", [("JPEG", "JPEG"), ("RAW", "RAW"), ("CRAW", "CRAW")]) { [weak self] in
                self?.camera?.set(.imageQuality, to: $0)
            }
        ]

        recordButton = ActionButton("● REC") { [weak self] in
            guard let s = self else { return }
            s.camera?.setRecording(!s.recording)
        }
        recordButton.setTitleColor(.red, for: .normal)
        actions.buttons = [
            recordButton,
            toggle("MOVIE\nMODE") { [weak self] in
                guard let me = self else { return false }
                let cur = me.states[.movieMode]?.current ?? "OFF"
                let next = cur == "OFF" ? "ON" : "OFF"
                me.camera?.set(.movieMode, to: next)
                return next == "ON"
            },
            ActionButton("PHOTO") { [weak self] in self?.camera?.takePhoto() },
            ActionButton("AF") { [weak self] in self?.camera?.autofocus() },
            ActionButton("◀◀ NEAR") { [weak self] in self?.camera?.focus(step: -2) },
            ActionButton("◀ NEAR") { [weak self] in self?.camera?.focus(step: -1) },
            ActionButton("FAR ▶") { [weak self] in self?.camera?.focus(step: 1) },
            ActionButton("FAR ▶▶") { [weak self] in self?.camera?.focus(step: 2) },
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
        guard let s = openSetting, let state = states[s], !state.options.isEmpty else { picker.isHidden = true; return }
        picker.itemSize = CGSize(width: 72, height: 38)
        picker.buttons = state.options.map { option in
            let b = ActionButton(option) { [weak self] in self?.camera?.set(s, to: option) }
            b.isOn = option == state.current
            return b
        }
        picker.isHidden = hidden
    }

    // MARK: Connection
    private func use(_ next: Camera) {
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
        recordStart = on ? Date() : nil
        recordButton.setTitle(on ? "■ STOP" : "● REC", for: .normal)
        view.layer.borderColor = UIColor.red.cgColor
        view.layer.borderWidth = on ? 3 : 0
        tick()
    }

    func cameraFrame(_ jpeg: Data) {
        if processing { return }   // drop frames rather than lag behind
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
        var text = "\(fps) fps"
        if let start = recordStart {
            let t = Int(Date().timeIntervalSince(start))
            text = String(format: "● %02d:%02d:%02d   ", t / 3600, t / 60 % 60, t % 60) + text
        }
        let level = UIDevice.current.batteryLevel
        UIDevice.current.isBatteryMonitoringEnabled = true
        if level >= 0 { text += "   🔋\(Int(level * 100))%" }
        timeLabel.text = text
    }

    // MARK: Layout
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let area = view.bounds.inset(by: view.safeAreaInsets)
        let landscape = area.width > area.height
        let side: CGFloat = 68
        status.frame = CGRect(x: area.minX + 8, y: area.minY + 2, width: area.width * 0.6, height: 20)
        timeLabel.frame = CGRect(x: area.maxX - area.width * 0.4 - 8, y: area.minY + 2, width: area.width * 0.4, height: 20)

        tools.vertical = landscape
        actions.vertical = landscape
        tools.itemSize = CGSize(width: 70, height: 42)
        actions.itemSize = CGSize(width: 70, height: 46)
        let video: CGRect
        if landscape {
            tools.frame = CGRect(x: area.minX + 4, y: area.minY + 24, width: side, height: area.height - 28)
            actions.frame = CGRect(x: area.maxX - side - 4, y: area.minY + 24, width: side, height: area.height - 28)
            settingsBar.frame = CGRect(x: area.minX + side + 10, y: area.maxY - 50, width: area.width - 2 * side - 20, height: 46)
            video = hidden ? view.bounds
                : CGRect(x: area.minX + side + 8, y: area.minY + 24, width: area.width - 2 * side - 16, height: area.height - 78)
        } else {
            let h = min(area.width * 0.8, area.height * 0.55)
            video = hidden ? view.bounds : CGRect(x: area.minX, y: area.minY + 24, width: area.width, height: h)
            let top = area.minY + 30 + h
            settingsBar.frame = CGRect(x: area.minX + 4, y: top + 46, width: area.width - 8, height: 46)
            tools.frame = CGRect(x: area.minX + 4, y: top + 98, width: area.width - 8, height: 44)
            actions.frame = CGRect(x: area.minX + 4, y: top + 148, width: area.width - 8, height: 52)
        }
        picker.frame = CGRect(x: settingsBar.frame.minX, y: settingsBar.frame.minY - 44,
                              width: settingsBar.frame.width, height: 38)
        stage.frame = video
        histogram.frame = CGRect(x: video.minX + 8, y: video.minY + 8, width: 128, height: 64)
        waveform.frame = CGRect(x: video.maxX - 200, y: video.minY + 8, width: 192, height: 96)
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
        let limitX = size.width * (zoom - 1) / 2, limitY = size.height * (zoom - 1) / 2
        pan.x = min(max(pan.x, -limitX), limitX)
        pan.y = min(max(pan.y, -limitY), limitY)
        picture.center = CGPoint(x: box.midX + pan.x, y: box.midY + pan.y)
        picture.transform = CGAffineTransform(scaleX: flipped ? -zoom : zoom, y: zoom)
        overlay.bounds = CGRect(origin: .zero, size: size)
        overlay.center = CGPoint(x: box.midX, y: box.midY)
    }

    @objc private func toggleHUD() {
        hidden.toggle()
        ([tools, actions, settingsBar, status, timeLabel] as [UIView]).forEach { $0.isHidden = hidden }
        rebuildPicker()
        view.setNeedsLayout()
    }

    @objc private func dragged(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: stage)
        pan.x += t.x
        pan.y += t.y
        g.setTranslation(.zero, in: stage)
        layoutPicture()
    }
}
