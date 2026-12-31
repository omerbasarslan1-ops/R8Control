import UIKit

/// Landscape HUD 2: a notch-side REC/SET rail, a centred preview, and a
/// two-column control rail on the opposite side. Portrait reflows to a top
/// REC/SET row and a two-row control tray.
final class HUDControls: UIView {
    enum Key: CaseIterable {
        case resolution, rate, quality, system, shutter, iris, iso, wb, kelvin, shutterType, drive, zoom, lut

        var title: String {
            switch self {
            case .resolution: return "RES"
            case .rate: return "FPS"
            case .quality: return "QUAL"
            case .system: return "SYS"
            case .shutter: return "SS"
            case .iris: return "IRIS"
            case .iso: return "ISO"
            case .wb: return "WB"
            case .kelvin: return "KELVIN"
            case .shutterType: return "CURTAIN"
            case .drive: return "DRIVE"
            case .zoom: return "ZOOM"
            case .lut: return "LUT"
            }
        }
    }

    var onKey: ((Key, UIView) -> Void)?
    var onMain: (() -> Void)?
    var onSettings: (() -> Void)?

    private let mainButton = ActionButton("REC") {}
    private let setButton = ActionButton("SET") {}
    private let recordInfo = UILabel()
    private var keys: [Key: ActionButton] = [:]
    private var stills = false
    private var recording = false
    private var showKelvin = false
    private var elapsedSeconds = 0
    private var notchLeft = true
    private var videoFrame = CGRect.zero
    private var parentSafeInsets = UIEdgeInsets.zero
    private let isPad = UIDevice.current.userInterfaceIdiom == .pad
    private let modeHaptic = UIImpactFeedbackGenerator(style: .heavy)
    private let recHaptic = UINotificationFeedbackGenerator()
    private let recordingBar = UIView()

    var mainSideWidth: CGFloat { return isPad ? 108 : 84 }
    var controlSideWidth: CGFloat { return isPad ? 184 : 122 }

    override init(frame: CGRect) {
        super.init(frame: frame)

        mainButton.onTap = { [weak self] in self?.onMain?() }
        setButton.onTap = { [weak self] in self?.onSettings?() }

        recordInfo.textAlignment = .center
        recordInfo.numberOfLines = 2
        recordInfo.adjustsFontSizeToFitWidth = true
        recordInfo.minimumScaleFactor = 0.72
        recordInfo.font = UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .bold)
        recordInfo.textColor = R8Theme.textSecondary

        [mainButton, setButton].forEach { button in
            button.clipsToBounds = true
            button.layer.cornerRadius = 6
            button.layer.borderWidth = 1
            button.layer.borderColor = R8Theme.border.cgColor
            button.titleLabel?.font = UIFont.systemFont(ofSize: 12, weight: .bold)
        }
        mainButton.backgroundColor = R8Theme.surface
        setButton.backgroundColor = R8Theme.surfaceElevated
        mainButton.setTitleColor(R8Theme.textPrimary, for: .normal)
        setButton.setTitleColor(R8Theme.textPrimary, for: .normal)

        addSubview(mainButton)
        addSubview(recordInfo)
        addSubview(setButton)

        recordingBar.backgroundColor = R8Theme.tallyRed
        recordingBar.isUserInteractionEnabled = false
        recordingBar.isHidden = true
        recordingBar.layer.shadowColor = R8Theme.tallyRed.cgColor
        recordingBar.layer.shadowOpacity = 0.4
        recordingBar.layer.shadowRadius = 4
        recordingBar.layer.shadowOffset = .zero
        if #available(iOS 13.0, *) { recordingBar.layer.cornerCurve = .continuous }

        for key in Key.allCases {
            let button = ActionButton("\(key.title)\n--") {}
            button.onTap = { [weak self, weak button] in
                if let button = button { self?.onKey?(key, button) }
            }
            button.clipsToBounds = true
            button.layer.cornerRadius = 5
            button.layer.borderWidth = 1
            button.layer.borderColor = R8Theme.border.cgColor
            button.backgroundColor = R8Theme.surface
            button.setTitleColor(R8Theme.textPrimary, for: .normal)
            button.titleLabel?.font = UIFont.monospacedSystemFont(ofSize: 8.5, weight: .semibold)
            button.titleLabel?.numberOfLines = 2
            button.titleLabel?.adjustsFontSizeToFitWidth = true
            button.titleLabel?.minimumScaleFactor = 0.68
            keys[key] = button
            addSubview(button)
        }
        addSubview(recordingBar)
        applyVisibility()
        update(stills: false, recording: false, showKelvin: false, elapsed: 0)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Empty regions remain transparent to touches, allowing tap-to-focus on the image.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }

    private var visibleKeys: [Key] {
        if stills {
            var result: [Key] = [.shutter, .iris, .iso, .wb]
            if showKelvin { result.append(.kelvin) }
            result += [.shutterType, .drive, .zoom, .lut, .quality, .system]
            return result
        }
        var result: [Key] = [.resolution, .rate, .shutter, .iris, .iso, .wb]
        if showKelvin { result.append(.kelvin) }
        result += [.zoom, .lut, .quality, .system]
        return result
    }

    private func applyVisibility() {
        let visible = Set(visibleKeys)
        for (key, button) in keys { button.isHidden = !visible.contains(key) }
    }

    func setValue(_ key: Key, _ value: String, on: Bool = false) {
        guard let button = keys[key] else { return }
        let title = "\(key.title)\n\(value)"
        if button.title(for: .normal) != title {
            UIView.transition(with: button, duration: 0.16,
                               options: [.transitionCrossDissolve, .allowUserInteraction],
                               animations: { button.setTitle(title, for: .normal) }, completion: nil)
        }
        if button.isOn != on { button.isOn = on }
    }

    func update(stills: Bool, recording: Bool, showKelvin: Bool, elapsed: Int) {
        let modeChanged = stills != self.stills
        let recChanged = recording != self.recording
        let layoutChanged = modeChanged || showKelvin != self.showKelvin
        self.stills = stills
        self.recording = recording
        self.showKelvin = showKelvin
        self.elapsedSeconds = max(0, elapsed)

        mainButton.setTitle(recording ? "STOP" : (stills ? "PHOTO" : "REC"), for: .normal)
        mainButton.isOn = recording
        mainButton.isTally = recording || !stills
        mainButton.backgroundColor = recording ? R8Theme.tallyRed.withAlphaComponent(0.18) : R8Theme.surface
        mainButton.setTitleColor(recording ? R8Theme.tallyRed : R8Theme.textPrimary, for: .normal)

        let tc = recording
            ? String(format: "REC\n%02d:%02d:%02d", elapsedSeconds / 3600, elapsedSeconds / 60 % 60, elapsedSeconds % 60)
            : (stills ? "PHOTO\nSTANDBY" : "STBY\n--:--:--")
        recordInfo.text = tc
        recordInfo.textColor = recording ? R8Theme.tallyRed : R8Theme.textSecondary
        recordingBar.isHidden = !recording

        if recChanged && !isHidden { recHaptic.notificationOccurred(.success) }
        guard layoutChanged else { setNeedsLayout(); return }
        applyVisibility()
        setNeedsLayout()
        guard modeChanged && !isHidden else { layoutIfNeeded(); return }
        modeHaptic.impactOccurred()
        layoutIfNeeded()
        for (index, button) in ([mainButton, setButton] + visibleKeys.compactMap { keys[$0] }).enumerated() {
            button.alpha = 0
            button.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
            UIView.animate(withDuration: 0.22, delay: 0.012 * Double(index),
                           usingSpringWithDamping: 0.88, initialSpringVelocity: 0.35,
                           options: [.allowUserInteraction], animations: {
                button.alpha = 1
                button.transform = .identity
            }, completion: nil)
        }
    }

    func arrange(notchLeft: Bool, videoFrame: CGRect, safeInsets: UIEdgeInsets) {
        self.notchLeft = notchLeft
        self.videoFrame = videoFrame
        self.parentSafeInsets = safeInsets
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        func place(_ button: UIView, _ rect: CGRect) {
            button.frame = rect.integral
        }

        let safe = bounds.inset(by: parentSafeInsets)
        let previewCandidate = videoFrame.isEmpty ? safe : videoFrame.intersection(bounds)
        let previewClip = previewCandidate.intersection(safe)
        let preview = previewClip.isEmpty ? safe : previewClip
        let landscape = safe.width > safe.height
        let mainOnLeft = isPad || notchLeft

        if landscape {
            let mainWidth = mainSideWidth
            let mainX = mainOnLeft ? safe.minX : safe.maxX - mainWidth
            place(mainButton, CGRect(x: mainX + 6, y: safe.minY + 10,
                                     width: mainWidth - 12, height: 46))
            place(recordInfo, CGRect(x: mainX + 4, y: safe.minY + 60,
                                     width: mainWidth - 8, height: 42))
            place(setButton, CGRect(x: mainX + 6, y: safe.maxY - 54,
                                    width: mainWidth - 12, height: 44))

            let gridWidth = controlSideWidth
            let gridX = mainOnLeft ? safe.maxX - gridWidth : safe.minX
            let grid = CGRect(x: gridX + 4, y: safe.minY + 8,
                              width: gridWidth - 8, height: safe.height - 16)
            let inset: CGFloat = 2
            let gapX: CGFloat = 4
            let gapY: CGFloat = 5
            let cellWidth = (grid.width - inset * 2 - gapX) / 2
            let cellHeight = min(44, (grid.height - inset * 2 - gapY * 5) / 6)
            for (index, key) in visibleKeys.enumerated() {
                guard let button = keys[key] else { continue }
                let row = index / 2
                let column = index % 2
                place(button, CGRect(x: grid.minX + inset + CGFloat(column) * (cellWidth + gapX),
                                     y: grid.minY + inset + CGFloat(row) * (cellHeight + gapY),
                                     width: cellWidth, height: cellHeight))
            }
        } else {
            let topHeight: CGFloat = 48
            place(mainButton, CGRect(x: safe.minX + 6, y: safe.minY + 4, width: 76, height: 40))
            place(setButton, CGRect(x: safe.maxX - 82, y: safe.minY + 4, width: 76, height: 40))
            place(recordInfo, CGRect(x: safe.minX + 88, y: safe.minY + 3,
                                     width: max(90, safe.width - 176), height: 42))

            let gridHeight: CGFloat = min(92, max(74, safe.height * 0.13))
            let grid = CGRect(x: safe.minX + 4, y: safe.maxY - gridHeight - 4,
                              width: safe.width - 8, height: gridHeight)
            let gapX: CGFloat = 4
            let gapY: CGFloat = 4
            let cellWidth = (grid.width - gapX * 5) / 6
            let cellHeight = (grid.height - gapY) / 2
            for (index, key) in visibleKeys.enumerated() {
                guard let button = keys[key] else { continue }
                let row = index / 6
                let column = index % 6
                place(button, CGRect(x: grid.minX + CGFloat(column) * (cellWidth + gapX),
                                     y: grid.minY + CGFloat(row) * (cellHeight + gapY),
                                     width: cellWidth, height: cellHeight))
            }
        }

        // Independent, rounded red recording marker at the top of the 16:9 feed.
        let tallyWidth = min(preview.width * 0.40, isPad ? 280 : 210)
        let tallyHeight: CGFloat = 8
        recordingBar.frame = CGRect(x: preview.midX - tallyWidth / 2,
                                    y: preview.minY + 4,
                                    width: tallyWidth, height: tallyHeight)
        recordingBar.layer.cornerRadius = tallyHeight / 2
        if #available(iOS 13.0, *) { recordingBar.layer.cornerCurve = .continuous }
        bringSubviewToFront(recordingBar)
    }
}
