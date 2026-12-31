import UIKit

/// Full screen HUD. The notch side holds only the main key (REC or PHOTO) and SET, above and below
/// the notch. Everything else sits on the opposite side, so nothing covers the picture.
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

    private let mainButton = ActionButton("● REC") {}
    private let setButton = ActionButton("⚙\nSET") {}
    private var keys: [Key: ActionButton] = [:]
    private var stills = false
    private var recording = false
    private var showKelvin = false
    private var notchLeft = false
    private let isPad = UIDevice.current.userInterfaceIdiom == .pad
    private let modeHaptic = UIImpactFeedbackGenerator(style: .heavy)
    private let recHaptic = UINotificationFeedbackGenerator()
    private let recordingBar = UIView()

    private var keyWidth: CGFloat { return isPad ? 84 : 64 }
    private var columns: Int { return (!isPad && bounds.width > bounds.height) ? 2 : 1 }
    var mainSideWidth: CGFloat { return isPad ? 100 : 84 }
    func controlSideWidth(landscape: Bool) -> CGFloat {
        let n: CGFloat = (!isPad && landscape) ? 2 : 1
        return n * keyWidth + (n - 1) * 6 + 12
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        mainButton.isTally = true
        mainButton.onTap = { [weak self] in self?.onMain?() }
        setButton.onTap = { [weak self] in self?.onSettings?() }
        addSubview(mainButton)
        addSubview(setButton)
        recordingBar.backgroundColor = R8Theme.tallyRed
        recordingBar.isUserInteractionEnabled = false
        recordingBar.isHidden = true
        recordingBar.layer.cornerRadius = 4
        if #available(iOS 13.0, *) { recordingBar.layer.cornerCurve = .continuous }
        recordingBar.layer.shadowColor = R8Theme.tallyRed.cgColor
        recordingBar.layer.shadowOpacity = 0.85
        recordingBar.layer.shadowRadius = 12
        recordingBar.layer.shadowOffset = .zero
        for key in Key.allCases {
            let b = ActionButton("\(key.title)\n--") {}
            b.onTap = { [weak self, weak b] in
                if let b = b { self?.onKey?(key, b) }
            }
            keys[key] = b
            addSubview(b)
        }
        addSubview(recordingBar)
        applyVisibility()
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Touches between keys go to the picture underneath.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }

    private var visibleKeys: [Key] {
        var list: [Key] = stills
            ? [.shutter, .iris, .iso, .wb, .shutterType, .drive, .zoom, .lut]
            : [.resolution, .rate, .quality, .system, .shutter, .iris, .iso, .wb, .zoom, .lut]
        if showKelvin, let i = list.firstIndex(of: .wb) { list.insert(.kelvin, at: i + 1) }
        return list
    }

    private func applyVisibility() {
        let visible = visibleKeys
        for (key, b) in keys { b.isHidden = !visible.contains(key) }
    }

    func setValue(_ key: Key, _ value: String, on: Bool = false) {
        guard let b = keys[key] else { return }
        let title = "\(key.title)\n\(value)"
        if b.title(for: .normal) != title {
            UIView.transition(with: b, duration: 0.18, options: [.transitionCrossDissolve, .allowUserInteraction],
                              animations: { b.setTitle(title, for: .normal) }, completion: nil)
        }
        if b.isOn != on { b.isOn = on }
    }

    func update(stills: Bool, recording: Bool, showKelvin: Bool) {
        let modeChanged = stills != self.stills
        let recChanged = recording != self.recording
        let layoutChanged = modeChanged || showKelvin != self.showKelvin
        self.stills = stills
        self.recording = recording
        self.showKelvin = showKelvin
        recordingBar.isHidden = !recording

        let title = recording ? "■ STOP" : (stills ? "◉\nPHOTO" : "● REC")
        if mainButton.title(for: .normal) != title {
            mainButton.isTally = recording || !stills
            mainButton.isOn = recording
            mainButton.setTitle(title, for: .normal)
        }
        if recChanged && !isHidden { recHaptic.notificationOccurred(.success) }
        guard layoutChanged else { return }
        applyVisibility()
        setNeedsLayout()
        guard modeChanged && !isHidden else { layoutIfNeeded(); return }
        modeHaptic.impactOccurred()
        layoutIfNeeded()
        for (i, b) in ([mainButton] + visibleKeys.compactMap { keys[$0] }).enumerated() {
            b.alpha = 0
            b.transform = CGAffineTransform(scaleX: 0.7, y: 0.7)
            UIView.animate(withDuration: 0.34, delay: 0.025 * Double(i), usingSpringWithDamping: 0.72,
                           initialSpringVelocity: 0.4, options: [.allowUserInteraction], animations: {
                b.alpha = 1
                b.transform = .identity
            }, completion: nil)
        }
    }

    func arrange(notchLeft: Bool) {
        self.notchLeft = notchLeft
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let top = max(14, safeAreaInsets.top + 6)
        let bottom = bounds.height - max(14, safeAreaInsets.bottom + 6)
        // bounds/center rather than frame: a key may be mid-press with a transform.
        func place(_ b: UIView, _ r: CGRect) {
            b.bounds = CGRect(origin: .zero, size: r.size)
            b.center = CGPoint(x: r.midX, y: r.midY)
        }
        let side: CGFloat = isPad ? 76 : 64
        let leftMargin = max(6, safeAreaInsets.left + 6)
        let rightMargin = max(6, safeAreaInsets.right + 6)
        let mainX = notchLeft ? leftMargin : bounds.width - rightMargin - side
        place(mainButton, CGRect(x: mainX, y: top + 16, width: side, height: side))
        place(setButton, CGRect(x: mainX, y: bottom - 66, width: side, height: 50))
        // Keep the primary REC / PHOTO control circular; the tally is a separate status light.
        mainButton.layer.cornerRadius = side / 2

        let list = visibleKeys
        let cols = columns
        let rows = (list.count + cols - 1) / cols
        let gap: CGFloat = 6
        let keyH = min(isPad ? 54 : 46, (bottom - top - gap * CGFloat(rows - 1)) / CGFloat(rows))
        let blockW = CGFloat(cols) * keyWidth + CGFloat(cols - 1) * gap
        let startX = notchLeft ? bounds.width - rightMargin - blockW : leftMargin
        let startY = max(top, (bounds.height - CGFloat(rows) * keyH - CGFloat(rows - 1) * gap) / 2)
        for (i, key) in list.enumerated() {
            guard let b = keys[key] else { continue }
            place(b, CGRect(x: startX + CGFloat(i % cols) * (keyWidth + gap),
                            y: startY + CGFloat(i / cols) * (keyH + gap), width: keyWidth, height: keyH))
        }
        let tallyHeight: CGFloat = isPad ? 18 : 16
        let tallyInset = max(12, safeAreaInsets.left + 10)
        recordingBar.frame = CGRect(x: tallyInset, y: max(4, safeAreaInsets.top + 3),
                                    width: max(0, bounds.width - 2 * tallyInset), height: tallyHeight)
        recordingBar.layer.cornerRadius = 4
        bringSubviewToFront(recordingBar)
    }
}
