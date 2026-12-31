import UIKit

/// Full-screen camera HUD. REC/PHOTO and SET stay beside the notch; camera controls
/// are grouped into adaptive corners over the live preview.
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
    private var videoFrame = CGRect.zero
    private var parentSafeInsets = UIEdgeInsets.zero
    private let isPad = UIDevice.current.userInterfaceIdiom == .pad
    private let modeHaptic = UIImpactFeedbackGenerator(style: .heavy)
    private let recHaptic = UINotificationFeedbackGenerator()
    private let recordingBar = UIView()

    var mainSideWidth: CGFloat { return isPad ? 100 : 82 }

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
        recordingBar.layer.shadowOpacity = 0.35
        recordingBar.layer.shadowRadius = 4
        recordingBar.layer.shadowOffset = .zero

        for key in Key.allCases {
            let button = ActionButton("\(key.title)\n--") {}
            button.onTap = { [weak self, weak button] in
                if let button = button { self?.onKey?(key, button) }
            }
            keys[key] = button
            addSubview(button)
        }
        addSubview(recordingBar)
        applyVisibility()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Empty regions remain transparent to touches, allowing tap-to-focus on the image.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }

    private var cornerGroups: [[Key]] {
        var wbCluster: [Key] = [.wb]
        if showKelvin { wbCluster.append(.kelvin) }

        if stills {
            return [
                [.shutter, .iris],
                [.iso] + wbCluster,
                [.shutterType, .drive],
                [.zoom, .lut]
            ]
        }

        return [
            [.resolution, .rate],
            [.quality, .system],
            [.shutter, .iris, .iso],
            wbCluster + [.zoom, .lut]
        ]
    }

    private var visibleKeys: [Key] { return cornerGroups.flatMap { $0 } }

    private func applyVisibility() {
        let visible = visibleKeys
        for (key, button) in keys { button.isHidden = !visible.contains(key) }
    }

    func setValue(_ key: Key, _ value: String, on: Bool = false) {
        guard let button = keys[key] else { return }
        let title = "\(key.title)\n\(value)"
        if button.title(for: .normal) != title {
            UIView.transition(with: button, duration: 0.18,
                               options: [.transitionCrossDissolve, .allowUserInteraction],
                               animations: { button.setTitle(title, for: .normal) }, completion: nil)
        }
        if button.isOn != on { button.isOn = on }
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
        for (index, button) in ([mainButton] + visibleKeys.compactMap { keys[$0] }).enumerated() {
            button.alpha = 0
            button.transform = CGAffineTransform(scaleX: 0.7, y: 0.7)
            UIView.animate(withDuration: 0.34, delay: 0.025 * Double(index),
                           usingSpringWithDamping: 0.72, initialSpringVelocity: 0.4,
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
            button.bounds = CGRect(origin: .zero, size: rect.size)
            button.center = CGPoint(x: rect.midX, y: rect.midY)
        }

        // Use the root controller's insets explicitly. A full-screen child overlay
        // can report zero safeAreaInsets on some iPhone orientations.
        let safe = bounds.inset(by: parentSafeInsets)
        let previewCandidate = videoFrame.isEmpty ? safe : videoFrame.intersection(bounds)
        let previewIntersection = previewCandidate.intersection(safe)
        let preview = previewIntersection.isEmpty ? safe : previewIntersection

        let side: CGFloat = isPad ? 76 : 64
        let mainX = notchLeft ? safe.minX + 6 : safe.maxX - side - 6
        let mainY = safe.minY + 16
        place(mainButton, CGRect(x: mainX, y: mainY, width: side, height: side))
        place(setButton, CGRect(x: mainX, y: safe.maxY - 66, width: side, height: 50))
        mainButton.layer.cornerRadius = side / 2

        let baseWidth: CGFloat = isPad ? 78 : (preview.width < 500 ? 48 : 56)
        let keyHeight: CGFloat = isPad ? 44 : 36
        let gap: CGFloat = 5
        let edgeInset: CGFloat = isPad ? 12 : 10
        let maxColumns = max(1, cornerGroups.map { $0.count }.max() ?? 1)
        let availableWidth = max(40, preview.width - edgeInset * 2)
        let widthForGroup = (availableWidth - CGFloat(maxColumns - 1) * gap) / CGFloat(maxColumns)
        let keyWidth = max(30, min(baseWidth, widthForGroup))
        let groupWidthFor = { (count: Int) -> CGFloat in
            CGFloat(count) * keyWidth + CGFloat(max(0, count - 1)) * gap
        }

        let minX = preview.minX + edgeInset
        let maxX = preview.maxX - edgeInset
        let minY = max(preview.minY + edgeInset, safe.minY + edgeInset)
        let maxY = min(preview.maxY - edgeInset - keyHeight, safe.maxY - edgeInset - keyHeight)
        let topY = min(minY, maxY)
        let bottomY = max(minY, maxY)

        for (index, group) in cornerGroups.enumerated() {
            let groupWidth = groupWidthFor(group.count)
            let leftCorner = index % 2 == 0
            let topCorner = index < 2
            let proposedX = leftCorner ? minX : maxX - groupWidth
            let x = max(minX, min(proposedX, maxX - groupWidth))
            let y = topCorner ? topY : bottomY
            for (column, key) in group.enumerated() {
                guard let button = keys[key] else { continue }
                place(button, CGRect(x: x + CGFloat(column) * (keyWidth + gap),
                                     y: y, width: keyWidth, height: keyHeight))
            }
        }

        // Small centered tally; controls remain inside the camera preview safe area.
        let tallyWidth = min(bounds.width * 0.38, isPad ? 320 : 250)
        let tallyHeight: CGFloat = isPad ? 9 : 7
        recordingBar.frame = CGRect(x: bounds.midX - tallyWidth / 2,
                                    y: max(4, parentSafeInsets.top + 4),
                                    width: tallyWidth, height: tallyHeight)
        recordingBar.layer.cornerRadius = tallyHeight / 2
        bringSubviewToFront(recordingBar)
    }
}
