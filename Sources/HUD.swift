import UIKit

/// Camera controls live in the black bands around the live feed.
/// Landscape: REC/SET on the notch rail, 2x6 controls on the opposite rail.
/// Portrait: top REC/SET and a compact bottom control tray.
final class HUDControls: UIView {
    enum Key: CaseIterable {
        case resolution, rate, quality, system, shutter, iris, iso, wb, kelvin, shutterType, drive, zoom, lut, liveRate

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
            case .liveRate: return "LIVE"
            }
        }

        var compactTitle: String {
            switch self {
            case .resolution: return "RES"
            case .rate: return "FPS"
            case .quality: return "Q"
            case .system: return "SYS"
            case .shutter: return "SS"
            case .iris: return "F"
            case .iso: return "ISO"
            case .wb: return "WB"
            case .kelvin: return "K"
            case .shutterType: return "SHUT"
            case .drive: return "DRV"
            case .zoom: return "ZOOM"
            case .lut: return "LUT"
            case .liveRate: return "LIVE"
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
    private var controlValues: [Key: String] = [:]
    private var compactControls = false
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
    private let panel = UIView()
    private let buildLabel = UILabel()

    // Keep the notch rail narrow so the live image starts close to the notch's inner edge.
    var mainSideWidth: CGFloat { return isPad ? 108 : 68 }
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

        panel.isUserInteractionEnabled = false
        panel.backgroundColor = .black
        panel.layer.borderWidth = 1
        panel.layer.borderColor = R8Theme.borderStrong.cgColor
        panel.layer.cornerRadius = 15
        panel.isHidden = true
        addSubview(panel)
        buildLabel.text = "BUILD\n\(UpdateChecker.build)"
        buildLabel.numberOfLines = 2
        buildLabel.textAlignment = .center
        buildLabel.font = UIFont.systemFont(ofSize: 10, weight: .semibold)
        buildLabel.textColor = R8Theme.textSecondary
        buildLabel.isHidden = true
        addSubview(buildLabel)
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
            button.titleLabel?.font = UIFont(name: "Menlo-Bold", size: 8.5) ?? UIFont.boldSystemFont(ofSize: 8.5)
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

    private var isNotchHUD: Bool {
        let safe = bounds.inset(by: parentSafeInsets)
        return !isPad && !stills && safe.width > safe.height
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
        if isNotchHUD { result.append(.liveRate) }
        return result
    }

    private func applyVisibility() {
        let visible = Set(visibleKeys)
        for (key, button) in keys {
            let hide = !visible.contains(key)
            if button.isHidden != hide { button.isHidden = hide }
        }
    }

    func setValue(_ key: Key, _ value: String, on: Bool = false) {
        controlValues[key] = value
        guard let button = keys[key] else { return }
        updateTitle(for: key, button: button)
        if button.isOn != on { button.isOn = on }
    }

    private func updateTitle(for key: Key, button: ActionButton) {
        let value = controlValues[key] ?? "--"
        let title = compactControls ? "\(key.compactTitle) \(value)" : "\(key.title)\n\(value)"
        if button.title(for: .normal) != title {
            if window != nil && !isHidden {
                UIView.transition(with: button, duration: 0.18, options: [.transitionCrossDissolve, .allowUserInteraction],
                                  animations: { button.setTitle(title, for: .normal) }, completion: nil)
            } else {
                button.setTitle(title, for: .normal)
            }
        }
        button.titleLabel?.numberOfLines = compactControls ? 1 : 2
        button.titleLabel?.font = UIFont(name: "Menlo-Bold", size: compactControls ? 7.4 : 8.5)
            ?? UIFont.boldSystemFont(ofSize: compactControls ? 7.4 : 8.5)
        button.titleLabel?.minimumScaleFactor = compactControls ? 0.58 : 0.68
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
        animateIn()
    }

    /// Keys settle into place one after another.
    func animateIn() {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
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

    /// Segmented keys share one panel: hairline gaps, only the outer corners rounded.
    /// Otherwise each key is its own cap, as the iPad and portrait layouts expect.
    private func styleKeys(segmented: Bool) {
        panel.isHidden = !segmented
        let shown = visibleKeys
        for (key, button) in keys {
            var corners: CACornerMask = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            if segmented, let i = shown.firstIndex(of: key) {
                corners = []
                if i == 0 { corners.insert(.layerMinXMinYCorner) }
                if i == 1 { corners.insert(.layerMaxXMinYCorner) }
                if i == (shown.count - 1) / 2 * 2 { corners.insert(.layerMinXMaxYCorner) }
                if i == shown.count - 1 { corners.insert(.layerMaxXMaxYCorner) }
            }
            button.layer.maskedCorners = corners
            button.layer.cornerRadius = segmented ? (corners.isEmpty ? 0 : 14) : 5
            button.layer.borderWidth = segmented ? 0 : 1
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
        let candidate = videoFrame.isEmpty ? safe : videoFrame.intersection(bounds)
        let preview = candidate.isEmpty ? safe : candidate
        let leftWidth = max(0, preview.minX - safe.minX)
        let rightWidth = max(0, safe.maxX - preview.maxX)
        let topHeight = max(0, preview.minY - safe.minY)
        let bottomHeight = max(0, safe.maxY - preview.maxY)
        let landscape = safe.width > safe.height
        let useSideBars = landscape
            && max(leftWidth, rightWidth) >= 58
            && (leftWidth + rightWidth) >= (topHeight + bottomHeight)

        let notchLayout = isNotchHUD
        applyVisibility()
        styleKeys(segmented: notchLayout)
        buildLabel.isHidden = !notchLayout
        if !notchLayout {
            mainButton.titleColorOverride = nil
            for button in [mainButton, setButton] {
                button.layer.cornerRadius = 6
                button.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
                button.contentEdgeInsets = .zero
                button.layer.borderWidth = 1
            }
            setButton.backgroundColor = R8Theme.surface
        }
        if notchLayout {
            compactControls = false
            for key in Key.allCases {
                if let button = keys[key] { updateTitle(for: key, button: button) }
            }

            // REC and SET are tabs that fill the screen corners on the notch side. The screen's own
            // curve rounds the outer corner, so only the inward one is rounded here.
            let strip = notchLeft ? preview.minX : bounds.maxX - preview.maxX
            let tabWidth = min(64, max(48, strip))
            let tabX = notchLeft ? 0 : bounds.maxX - tabWidth
            let height: CGFloat = 66
            place(mainButton, CGRect(x: tabX, y: 0, width: tabWidth, height: height))
            place(recordInfo, CGRect(x: tabX, y: height + 4, width: tabWidth, height: 38))
            place(buildLabel, CGRect(x: tabX, y: bounds.maxY - height - 34, width: tabWidth, height: 28))
            place(setButton, CGRect(x: tabX, y: bounds.maxY - height, width: tabWidth, height: height))
            mainButton.layer.maskedCorners = notchLeft ? .layerMaxXMaxYCorner : .layerMinXMaxYCorner
            setButton.layer.maskedCorners = notchLeft ? .layerMaxXMinYCorner : .layerMinXMinYCorner
            // Push the words inward, away from the curved corner.
            let inward: CGFloat = notchLeft ? 8 : 0, outward: CGFloat = notchLeft ? 0 : 8
            mainButton.contentEdgeInsets = UIEdgeInsets(top: 12, left: inward, bottom: 0, right: outward)
            setButton.contentEdgeInsets = UIEdgeInsets(top: 0, left: inward, bottom: 12, right: outward)
            for button in [mainButton, setButton] {
                button.layer.cornerRadius = 20
                button.layer.borderWidth = 0
            }
            setButton.backgroundColor = R8Theme.surfaceElevated
            mainButton.backgroundColor = stills ? R8Theme.surfaceElevated : R8Theme.tallyRed
            mainButton.titleColorOverride = stills ? nil : .white

            // Everything else goes 2x6 in the space opposite the notch. A very wide picture
            // leaves little room, so the grid keeps a usable width and overlaps its edge.
            let free = notchLeft ? bounds.maxX - preview.maxX : preview.minX
            let width = max(96, free - 16)
            let x = notchLeft ? bounds.maxX - 12 - width : 12
            let gapX: CGFloat = 1, gapY: CGFloat = 1
            let cellWidth = (width - gapX) / 2
            let cellHeight = min(58, (bounds.height - 24 - gapY * 5) / 6)
            let top = (bounds.height - cellHeight * 6 - gapY * 5) / 2
            for (index, key) in visibleKeys.enumerated() {
                guard let button = keys[key] else { continue }
                place(button, CGRect(x: x + CGFloat(index % 2) * (cellWidth + gapX),
                                     y: top + CGFloat(index / 2) * (cellHeight + gapY),
                                     width: index % 2 == 0 && index == visibleKeys.count - 1 ? width : cellWidth,
                                     height: cellHeight))
            }
            let rows = CGFloat((visibleKeys.count + 1) / 2)
            panel.frame = CGRect(x: x, y: top, width: width, height: rows * (cellHeight + gapY) - gapY).insetBy(dx: -1, dy: -1)
        } else if useSideBars {
            let leftBar = CGRect(x: safe.minX, y: safe.minY, width: leftWidth, height: safe.height)
            let rightBar = CGRect(x: preview.maxX, y: safe.minY, width: rightWidth, height: safe.height)
            let mainBar = (isPad || notchLeft) ? leftBar : rightBar
            let controlBar = (isPad || notchLeft) ? rightBar : leftBar

            let mainWidth = max(0, mainBar.width - 4)
            let mainButtonWidth = min(isPad ? 88 : 60, max(0, mainWidth - 4))
            let mainX = mainBar.midX - mainButtonWidth / 2
            let mainButtonHeight: CGFloat = 42
            place(mainButton, CGRect(x: mainX, y: safe.minY + 8,
                                     width: mainButtonWidth, height: mainButtonHeight))
            place(recordInfo, CGRect(x: mainBar.minX + 2, y: safe.minY + 54,
                                     width: max(0, mainBar.width - 4), height: 48))
            place(setButton, CGRect(x: mainX, y: safe.maxY - 50,
                                    width: mainButtonWidth, height: 42))

            let grid = CGRect(x: controlBar.minX + 2, y: safe.minY + 5,
                              width: max(0, controlBar.width - 4), height: max(0, safe.height - 10))
            compactControls = grid.width < 104
            for key in Key.allCases {
                if let button = keys[key] { updateTitle(for: key, button: button) }
            }

            if compactControls {
                let count = max(1, visibleKeys.count)
                let gap: CGFloat = 2
                let cellHeight = min(30, max(20, (grid.height - gap * CGFloat(count - 1)) / CGFloat(count)))
                let totalHeight = cellHeight * CGFloat(count) + gap * CGFloat(count - 1)
                let startY = grid.midY - totalHeight / 2
                for (index, key) in visibleKeys.enumerated() {
                    guard let button = keys[key] else { continue }
                    place(button, CGRect(x: grid.minX, y: startY + CGFloat(index) * (cellHeight + gap),
                                         width: grid.width, height: cellHeight))
                }
            } else {
                let inset: CGFloat = 2
                let gapX: CGFloat = 4
                let gapY: CGFloat = 5
                let cellWidth = (grid.width - inset * 2 - gapX) / 2
                let cellHeight = min(isPad ? 60 : 58,
                                     max(34, (grid.height - inset * 2 - gapY * 5) / 6))
                for (index, key) in visibleKeys.enumerated() {
                    guard let button = keys[key] else { continue }
                    let row = index / 2
                    let column = index % 2
                    place(button, CGRect(x: grid.minX + inset + CGFloat(column) * (cellWidth + gapX),
                                         y: grid.minY + inset + CGFloat(row) * (cellHeight + gapY),
                                         width: cellWidth, height: cellHeight))
                }
            }
        } else {
            compactControls = false
            for key in Key.allCases {
                if let button = keys[key] { updateTitle(for: key, button: button) }
            }

            let topBandHeight = max(0, topHeight)
            let topRowY = topBandHeight >= 48
                ? safe.minY + (topBandHeight - 42) / 2
                : safe.minY + 4
            place(mainButton, CGRect(x: safe.minX + 6, y: topRowY, width: 76, height: 40))
            place(setButton, CGRect(x: safe.maxX - 82, y: topRowY, width: 76, height: 40))
            place(recordInfo, CGRect(x: safe.minX + 88, y: topRowY - 1,
                                     width: max(90, safe.width - 176), height: 42))

            let bottomBandHeight = max(0, bottomHeight)
            let gridHeight = min(112, max(74, bottomBandHeight - 8))
            let gridY = bottomBandHeight >= gridHeight
                ? preview.maxY + (bottomBandHeight - gridHeight) / 2
                : safe.maxY - gridHeight - 4
            let grid = CGRect(x: safe.minX + 4, y: gridY,
                              width: safe.width - 8, height: gridHeight)
            let gapX: CGFloat = 4
            let gapY: CGFloat = 4
            let cellWidth = (grid.width - gapX * 5) / 6
            let cellHeight = max(18, (grid.height - gapY) / 2)
            for (index, key) in visibleKeys.enumerated() {
                guard let button = keys[key] else { continue }
                let row = index / 6
                let column = index % 6
                place(button, CGRect(x: grid.minX + CGFloat(column) * (cellWidth + gapX),
                                     y: grid.minY + CGFloat(row) * (cellHeight + gapY),
                                     width: cellWidth, height: cellHeight))
            }
        }

        // Use the upper letterbox band for the tally when one exists; otherwise
        // keep the indicator just inside the image edge.
        let tallyWidth = min(preview.width * 0.40, isPad ? 280 : 210)
        let tallyHeight: CGFloat = 8
        let tallyY = topHeight >= tallyHeight + 8
            ? safe.minY + (topHeight - tallyHeight) / 2
            : preview.minY + 4
        recordingBar.frame = CGRect(x: preview.midX - tallyWidth / 2,
                                    y: tallyY, width: tallyWidth, height: tallyHeight)
        recordingBar.layer.cornerRadius = tallyHeight / 2
        if #available(iOS 13.0, *) { recordingBar.layer.cornerCurve = .continuous }
        bringSubviewToFront(recordingBar)
    }

}
