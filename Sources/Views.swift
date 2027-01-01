import UIKit

final class ActionButton: UIButton {
    var itemID: String = ""
    var onTap: (() -> Void)?
    var isTally = false {
        didSet { applyStyle(animated: false) }
    }
    var isOn = false {
        didSet { applyStyle(animated: true) }
    }

    private func applyStyle(animated: Bool) {
        let bg: UIColor
        let border: CGColor
        let text: UIColor
        if isTally {
            bg = isOn ? R8Theme.tallyRed : R8Theme.surfaceElevated.withAlphaComponent(0.90)
            border = (isOn ? UIColor(white: 1, alpha: 0.45) : R8Theme.tallyRed.withAlphaComponent(0.45)).cgColor
            text = isOn ? .white : R8Theme.tallyRed
        } else {
            bg = isOn ? R8Theme.amber : R8Theme.surfaceElevated.withAlphaComponent(0.90)
            border = (isOn ? UIColor(white: 1, alpha: 0.42) : R8Theme.border).cgColor
            text = isOn ? .black : R8Theme.textPrimary
        }
        let apply = {
            self.backgroundColor = bg
            self.layer.borderColor = border
            self.setTitleColor(text, for: .normal)
            self.restyleTitle(text)
        }
        if animated {
            UIView.animate(withDuration: 0.16, delay: 0, options: [.allowUserInteraction, .curveEaseOut], animations: apply, completion: nil)
        } else {
            apply()
        }
    }

    // MARK: Keycap typography: small caption over a large monospaced value.
    override func setTitle(_ title: String?, for state: UIControl.State) {
        super.setTitle(title, for: state)
        if state == .normal { restyleTitle(isOn ? (isTally ? .white : .black) : (isTally ? R8Theme.tallyRed : R8Theme.textPrimary)) }
    }

    /// Fixed title colour for buttons on a filled background, where the state colour would vanish.
    var titleColorOverride: UIColor? {
        didSet { restyleTitle(titleColorOverride ?? (isOn ? (isTally ? .white : .black) : (isTally ? R8Theme.tallyRed : R8Theme.textPrimary))) }
    }

    private func restyleTitle(_ stateColor: UIColor) {
        guard let title = title(for: .normal) else { return }
        let color = titleColorOverride ?? stateColor
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let parts = title.components(separatedBy: "\n")
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let big = R8Theme.mono(isPad ? 17 : 15, weight: .heavy)
        let text = NSMutableAttributedString(string: title, attributes: [.font: parts.count > 1 ? big : UIFont.systemFont(ofSize: isPad ? 14 : 12, weight: .heavy),
                                                                         .foregroundColor: color, .paragraphStyle: style])
        if parts.count > 1 {
            text.addAttributes([.font: UIFont.systemFont(ofSize: isPad ? 10 : 9, weight: .heavy), .kern: 1.4,
                                .foregroundColor: isOn ? color.withAlphaComponent(0.65) : R8Theme.amber],
                               range: NSRange(location: 0, length: (parts[0] as NSString).length))
        }
        setAttributedTitle(text, for: .normal)
    }

    var isJiggling = false {
        didSet {
            guard isJiggling != oldValue else { return }
            if isJiggling {
                let anim = CAKeyframeAnimation(keyPath: "transform.rotation.z")
                let angle: Double = 0.032
                anim.values = [-angle, angle, -angle]
                anim.duration = 0.24
                anim.repeatCount = .infinity
                anim.timeOffset = Double(arc4random_uniform(100)) / 400.0
                anim.isAdditive = true
                layer.add(anim, forKey: "jiggle")
                layer.borderColor = R8Theme.amber.withAlphaComponent(0.72).cgColor
            } else {
                layer.removeAnimation(forKey: "jiggle")
                layer.borderColor = isOn ? UIColor(white: 1, alpha: 0.42).cgColor : R8Theme.border.cgColor
            }
        }
    }

    private let pressHaptic = UIImpactFeedbackGenerator(style: .medium)
    override var isHighlighted: Bool {
        didSet {
            guard !isJiggling else { return }
            if isHighlighted && !oldValue { pressHaptic.impactOccurred() }
            UIView.animate(withDuration: 0.12, delay: 0, usingSpringWithDamping: 0.72, initialSpringVelocity: 0.8,
                           options: [.allowUserInteraction, .beginFromCurrentState], animations: {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.93, y: 0.93) : .identity
                self.alpha = self.isHighlighted ? 0.82 : 1.0
            }, completion: nil)
        }
    }

    convenience init(_ title: String, id: String = "", _ action: @escaping () -> Void) {
        self.init(type: .custom)
        self.itemID = id.isEmpty ? title : id
        self.onTap = action
        setTitle(title, for: .normal)
        setTitleColor(.white, for: .normal)
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        titleLabel?.font = UIFont.systemFont(ofSize: isPad ? 13.0 : 11.5, weight: .bold)
        titleLabel?.numberOfLines = 2
        titleLabel?.textAlignment = .center
        titleLabel?.adjustsFontSizeToFitWidth = true
        titleLabel?.minimumScaleFactor = 0.72
        layer.cornerRadius = isPad ? 16 : 14
        // Raised keycap: a hard shadow under each key.
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.9
        layer.shadowRadius = 0
        layer.shadowOffset = CGSize(width: 0, height: 3)
        restyleTitle(R8Theme.textPrimary)
        layer.borderWidth = 1
        backgroundColor = R8Theme.surfaceElevated.withAlphaComponent(0.90)
        layer.borderColor = R8Theme.border.cgColor
        if #available(iOS 13.0, *) { layer.cornerCurve = .continuous }
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
    }

    @objc private func tapped() {
        guard !isJiggling else { return }
        onTap?()
    }
}

/// A scrolling row or column of equally sized buttons with free full-range drag reordering & auto-scroll.
final class ButtonStrip: UIScrollView, UIGestureRecognizerDelegate {
    var vertical = false
    var itemSize = CGSize(width: 74, height: 42)
    var spacing: CGFloat = 6
    private var notchShift: CGFloat = 0
    private var notchBand: ClosedRange<CGFloat> = 0...0
    /// Positive shift: notch on the left edge. Negative: on the right. Zero: none.
    func setNotch(shift: CGFloat, band: ClosedRange<CGFloat>) {
        notchShift = shift
        notchBand = band
        setNeedsLayout()
    }
    var reorderEnabled = false
    var isEditingOrder = false {
        didSet {
            buttons.forEach { $0.isJiggling = isEditingOrder && reorderEnabled }
            if !isEditingOrder { finishDragging() }
        }
    }
    var onEnterEditMode: (() -> Void)?
    var onOrderChanged: (([String]) -> Void)?

    private var draggingButton: ActionButton?
    private var draggingIndex: Int?
    private var dragDisplayLink: CADisplayLink?
    private var lastTouchInSelf: CGPoint = .zero
    private var autoScrollVelocity: CGFloat = 0
    private let haptic = UIImpactFeedbackGenerator(style: .light)

    var pinsLastToBottom = false
    var buttons: [ActionButton] = [] {
        didSet {
            oldValue.forEach { $0.removeFromSuperview() }
            for b in buttons {
                addSubview(b)
                b.isJiggling = isEditingOrder && reorderEnabled
                if reorderEnabled {
                    attachDragRecognizersIfNeeded(to: b)
                }
            }
            setNeedsLayout()
        }
    }

    private func attachDragRecognizersIfNeeded(to button: ActionButton) {
        if button.gestureRecognizers?.contains(where: { $0 is UILongPressGestureRecognizer }) != true {
            let lp = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
            lp.minimumPressDuration = 0.30
            lp.allowableMovement = 32
            lp.delegate = self
            button.addGestureRecognizer(lp)
        }
        if button.gestureRecognizers?.contains(where: { $0 is UIPanGestureRecognizer }) != true {
            let pan = UIPanGestureRecognizer(target: self, action: #selector(handleEditPan(_:)))
            pan.delegate = self
            button.addGestureRecognizer(pan)
        }
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer is UIPanGestureRecognizer && gestureRecognizer.view is ActionButton {
            return reorderEnabled && isEditingOrder
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        return false
    }

    @objc private func handleLongPress(_ g: UILongPressGestureRecognizer) {
        guard reorderEnabled, let btn = g.view as? ActionButton else { return }
        handleDragGesture(g, button: btn)
    }

    @objc private func handleEditPan(_ g: UIPanGestureRecognizer) {
        guard reorderEnabled, isEditingOrder, let btn = g.view as? ActionButton else { return }
        handleDragGesture(g, button: btn)
    }

    private func handleDragGesture(_ g: UIGestureRecognizer, button btn: ActionButton) {
        let loc = g.location(in: self)
        switch g.state {
        case .began:
            if !isEditingOrder {
                isEditingOrder = true
                onEnterEditMode?()
            }
            isScrollEnabled = false
            haptic.impactOccurred()
            draggingButton = btn
            draggingIndex = buttons.firstIndex(where: { $0 === btn })
            lastTouchInSelf = loc
            btn.isJiggling = false
            bringSubviewToFront(btn)
            UIView.animate(withDuration: 0.14, delay: 0, usingSpringWithDamping: 0.72, initialSpringVelocity: 0.6,
                           options: [.allowUserInteraction], animations: {
                btn.transform = CGAffineTransform(scaleX: 1.12, y: 1.12)
                btn.alpha = 0.92
                btn.layer.shadowColor = UIColor.black.cgColor
                btn.layer.shadowOpacity = 0.55
                btn.layer.shadowRadius = 8
                btn.layer.shadowOffset = CGSize(width: 0, height: 4)
            }, completion: nil)
            startAutoScroll()

        case .changed:
            lastTouchInSelf = loc
            updateDragPosition()

        case .ended, .cancelled, .failed:
            finishDragging()
            let ids = buttons.map { $0.itemID }
            onOrderChanged?(ids)

        default:
            break
        }
    }

    private func startAutoScroll() {
        dragDisplayLink?.invalidate()
        let link = CADisplayLink(target: self, selector: #selector(autoScrollTick))
        link.add(to: .main, forMode: .common)
        dragDisplayLink = link
    }

    @objc private func autoScrollTick() {
        guard let active = draggingButton else {
            dragDisplayLink?.invalidate()
            dragDisplayLink = nil
            return
        }
        let edgeZone: CGFloat = 44
        let maxSpeed: CGFloat = 7.5
        if vertical {
            let yInView = lastTouchInSelf.y - contentOffset.y
            if yInView < edgeZone {
                autoScrollVelocity = -maxSpeed * (1.0 - max(0, yInView) / edgeZone)
            } else if yInView > bounds.height - edgeZone {
                autoScrollVelocity = maxSpeed * min(1.0, (yInView - (bounds.height - edgeZone)) / edgeZone)
            } else {
                autoScrollVelocity = 0
            }
            let maxOff = max(0, contentSize.height - bounds.height)
            let nextY = max(0, min(maxOff, contentOffset.y + autoScrollVelocity))
            if abs(nextY - contentOffset.y) > 0.1 {
                let delta = nextY - contentOffset.y
                contentOffset.y = nextY
                lastTouchInSelf.y += delta
                active.center = CGPoint(x: bounds.width / 2, y: lastTouchInSelf.y)
                updateDragTargetIndex(active: active)
            }
        } else {
            let xInView = lastTouchInSelf.x - contentOffset.x
            if xInView < edgeZone {
                autoScrollVelocity = -maxSpeed * (1.0 - max(0, xInView) / edgeZone)
            } else if xInView > bounds.width - edgeZone {
                autoScrollVelocity = maxSpeed * min(1.0, (xInView - (bounds.width - edgeZone)) / edgeZone)
            } else {
                autoScrollVelocity = 0
            }
            let maxOff = max(0, contentSize.width - bounds.width)
            let nextX = max(0, min(maxOff, contentOffset.x + autoScrollVelocity))
            if abs(nextX - contentOffset.x) > 0.1 {
                let delta = nextX - contentOffset.x
                contentOffset.x = nextX
                lastTouchInSelf.x += delta
                active.center = CGPoint(x: lastTouchInSelf.x, y: bounds.height / 2)
                updateDragTargetIndex(active: active)
            }
        }
    }

    private func updateDragPosition() {
        guard let active = draggingButton else { return }
        active.center = vertical
            ? CGPoint(x: bounds.width / 2, y: lastTouchInSelf.y)
            : CGPoint(x: lastTouchInSelf.x, y: bounds.height / 2)
        updateDragTargetIndex(active: active)
    }

    private func updateDragTargetIndex(active: ActionButton) {
        guard let fromIdx = draggingIndex, !buttons.isEmpty else { return }
        let strideLen = max(1, (vertical ? itemSize.height : itemSize.width) + spacing)
        let rawPos = vertical ? lastTouchInSelf.y : lastTouchInSelf.x
        let targetIdx = max(0, min(buttons.count - 1, Int(rawPos / strideLen)))
        if targetIdx != fromIdx {
            let moved = buttons.remove(at: fromIdx)
            buttons.insert(moved, at: targetIdx)
            draggingIndex = targetIdx
            haptic.impactOccurred()
            UIView.animate(withDuration: 0.18, delay: 0, usingSpringWithDamping: 0.82, initialSpringVelocity: 0.5,
                           options: [.allowUserInteraction], animations: {
                self.layoutButtons(excluding: active)
            }, completion: nil)
        }
    }

    private func finishDragging() {
        dragDisplayLink?.invalidate()
        dragDisplayLink = nil
        autoScrollVelocity = 0
        isScrollEnabled = true
        guard let active = draggingButton else { return }
        draggingButton = nil
        draggingIndex = nil
        UIView.animate(withDuration: 0.20, delay: 0, usingSpringWithDamping: 0.80, initialSpringVelocity: 0.6,
                       options: [.allowUserInteraction], animations: {
            active.transform = .identity
            active.alpha = 1.0
            active.layer.shadowOpacity = 0
            self.layoutButtons(excluding: nil)
        }) { _ in
            active.isJiggling = self.isEditingOrder && self.reorderEnabled
        }
    }

    private func notchX(_ y: CGFloat) -> CGFloat {
        let beside = y + itemSize.height > notchBand.lowerBound && y < notchBand.upperBound
        if notchShift > 0 { return beside ? notchShift : 0 }
        return beside ? 0 : -notchShift
    }

    private func layoutButtons(excluding: ActionButton?) {
        var offset: CGFloat = 0
        for b in buttons {
            if vertical, pinsLastToBottom, b === buttons.last, b !== excluding {
                let y = max(offset, bounds.height - itemSize.height - 4)
                b.frame = CGRect(x: notchX(y), y: y, width: bounds.width - abs(notchShift), height: itemSize.height)
                offset = y + itemSize.height + spacing
                continue
            }
            let targetFrame = vertical
                ? CGRect(x: notchX(offset), y: offset, width: bounds.width - abs(notchShift), height: itemSize.height)
                : CGRect(x: offset, y: 0, width: itemSize.width, height: bounds.height)
            if b !== excluding {
                b.frame = targetFrame
            }
            offset += (vertical ? itemSize.height : itemSize.width) + spacing
        }
        contentSize = vertical
            ? CGSize(width: bounds.width, height: max(0, offset - spacing))
            : CGSize(width: max(0, offset - spacing), height: bounds.height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        alwaysBounceHorizontal = !vertical
        alwaysBounceVertical = vertical
        layoutButtons(excluding: draggingButton)
    }
}

final class OverlayView: UIView {
    var grid = 0 { didSet { setNeedsDisplay() } }          // 0 off, 1 thirds, 2 quarters
    var ratio: CGFloat = 0 { didSet { setNeedsDisplay() } } // frame guide, 0 off
    var cross = false { didSet { setNeedsDisplay() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ rect: CGRect) {
        let w = bounds.width, h = bounds.height
        let path = UIBezierPath()
        if grid > 0 {
            let n = grid == 1 ? 3 : 4
            for i in 1..<n {
                let fx = w * CGFloat(i) / CGFloat(n), fy = h * CGFloat(i) / CGFloat(n)
                path.move(to: CGPoint(x: fx, y: 0)); path.addLine(to: CGPoint(x: fx, y: h))
                path.move(to: CGPoint(x: 0, y: fy)); path.addLine(to: CGPoint(x: w, y: fy))
            }
        }
        if cross {
            path.move(to: CGPoint(x: w / 2 - 16, y: h / 2)); path.addLine(to: CGPoint(x: w / 2 + 16, y: h / 2))
            path.move(to: CGPoint(x: w / 2, y: h / 2 - 16)); path.addLine(to: CGPoint(x: w / 2, y: h / 2 + 16))
        }
        UIColor(white: 1, alpha: 0.55).setStroke()
        path.lineWidth = 1
        path.stroke()
        if ratio > 0, w > 0, h > 0 {
            var inner = bounds
            if ratio > w / h { inner.size.height = w / ratio; inner.origin.y = (h - inner.height) / 2 }
            else { inner.size.width = h * ratio; inner.origin.x = (w - inner.width) / 2 }
            let mask = UIBezierPath(rect: bounds)
            mask.append(UIBezierPath(rect: inner))
            mask.usesEvenOddFillRule = true
            UIColor(white: 0, alpha: 0.62).setFill()
            mask.fill()
        }
    }
}

final class HistogramView: UIView {
    var bins: [Int] = [] { didSet { setNeedsDisplay() } }
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(white: 0, alpha: 0.65)
        layer.cornerRadius = 8
        clipsToBounds = true
        if #available(iOS 13.0, *) { layer.cornerCurve = .continuous }
        isUserInteractionEnabled = false
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ rect: CGRect) {
        guard let top = bins.max(), top > 0 else { return }
        UIColor(white: 1, alpha: 0.88).setFill()
        let step = bounds.width / CGFloat(bins.count)
        for (i, v) in bins.enumerated() {
            let h = bounds.height * CGFloat(v) / CGFloat(top)
            UIRectFill(CGRect(x: CGFloat(i) * step, y: bounds.height - h, width: max(1, step - 1), height: h))
        }
    }
}

/// Sleek animated corner-bracket Touch AF reticle.
final class FocusReticleView: UIView {
    private let shape = CAShapeLayer()
    private var hideWork: DispatchWorkItem?

    override init(frame: CGRect) {
        super.init(frame: CGRect(x: 0, y: 0, width: 68, height: 68))
        isUserInteractionEnabled = false
        alpha = 0
        shape.fillColor = UIColor.clear.cgColor
        shape.strokeColor = R8Theme.okGreen.cgColor
        shape.lineWidth = 2.2
        shape.lineCap = .round
        shape.lineJoin = .round
        layer.addSublayer(shape)
        buildBracketPath()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func buildBracketPath() {
        let w = bounds.width, h = bounds.height, c: CGFloat = 15
        let p = UIBezierPath()
        // Top-left
        p.move(to: CGPoint(x: 0, y: c)); p.addLine(to: .zero); p.addLine(to: CGPoint(x: c, y: 0))
        // Top-right
        p.move(to: CGPoint(x: w - c, y: 0)); p.addLine(to: CGPoint(x: w, y: 0)); p.addLine(to: CGPoint(x: w, y: c))
        // Bottom-right
        p.move(to: CGPoint(x: w, y: h - c)); p.addLine(to: CGPoint(x: w, y: h)); p.addLine(to: CGPoint(x: w - c, y: h))
        // Bottom-left
        p.move(to: CGPoint(x: c, y: h)); p.addLine(to: CGPoint(x: 0, y: h)); p.addLine(to: CGPoint(x: 0, y: h - c))
        shape.path = p.cgPath
        shape.frame = bounds
    }

    func show(at point: CGPoint) {
        hideWork?.cancel()
        layer.removeAllAnimations()
        center = point
        alpha = 1
        shape.strokeColor = R8Theme.amber.cgColor
        transform = CGAffineTransform(scaleX: 1.38, y: 1.38)
        UIView.animate(withDuration: 0.26, delay: 0, usingSpringWithDamping: 0.68, initialSpringVelocity: 0.9,
                       options: [.allowUserInteraction], animations: {
            self.transform = .identity
        }) { _ in
            self.shape.strokeColor = R8Theme.okGreen.cgColor
        }
        let work = DispatchWorkItem { [weak self] in
            UIView.animate(withDuration: 0.35, animations: { self?.alpha = 0 })
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.35, execute: work)
    }
}

/// Notch- and rounded-corner-safe pulsing tally pill for recording state (replaces boxy screen border).
final class RecordingPillView: UIView {
    private let dot = UIView()
    private let label = UILabel()
    private var pulsing = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = R8Theme.tallyRed.withAlphaComponent(0.94)
        layer.cornerRadius = 11
        if #available(iOS 13.0, *) { layer.cornerCurve = .continuous }
        dot.backgroundColor = .white
        dot.layer.cornerRadius = 4
        label.font = UIFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .bold)
        label.textColor = .white
        label.text = "REC 00:00:00"
        addSubview(dot)
        addSubview(label)
        alpha = 0
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        dot.frame = CGRect(x: 9, y: (bounds.height - 8) / 2, width: 8, height: 8)
        label.frame = CGRect(x: 22, y: 0, width: bounds.width - 28, height: bounds.height)
    }

    func update(recording: Bool, elapsed: Int) {
        if recording {
            label.text = String(format: "REC %02d:%02d:%02d", elapsed / 3600, elapsed / 60 % 60, elapsed % 60)
            if !pulsing {
                pulsing = true
                UIView.animate(withDuration: 0.2, animations: { self.alpha = 1 })
                let anim = CABasicAnimation(keyPath: "opacity")
                anim.fromValue = 1.0
                anim.toValue = 0.25
                anim.duration = 0.7
                anim.autoreverses = true
                anim.repeatCount = .infinity
                dot.layer.add(anim, forKey: "pulse")
            }
        } else {
            pulsing = false
            dot.layer.removeAnimation(forKey: "pulse")
            dot.alpha = 1
            UIView.animate(withDuration: 0.2, animations: { self.alpha = 0 })
        }
    }
}

/// Floating A/B focus pull controller bar for smooth rack focus moves.
final class FocusPullBar: UIView {
    var onSetA: (() -> Void)?
    var onSetB: (() -> Void)?
    var onGoA: (() -> Void)?
    var onGoB: (() -> Void)?
    var onStop: (() -> Void)?
    var onReset: (() -> Void)?
    var onSpeedChange: ((Int) -> Void)?

    private let btnSetA = ActionButton("SET A") {}
    private let btnSetB = ActionButton("SET B") {}
    private let btnGoA = ActionButton("GO A") {}
    private let btnGoB = ActionButton("GO B") {}
    private let btnSpeed = ActionButton("SPD\nMED") {}
    private let btnStop = ActionButton("STOP") {}
    private let btnReset = ActionButton("ZERO") {}
    private let info = UILabel()
    private let progress = UIProgressView(progressViewStyle: .bar)
    private var speedIndex = 1 // 0 slow, 1 med, 2 fast
    private let speeds = ["SLOW", "MED", "FAST"]

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = R8Theme.surface.withAlphaComponent(0.92)
        layer.cornerRadius = 12
        layer.borderWidth = 1
        layer.borderColor = R8Theme.border.cgColor
        if #available(iOS 13.0, *) { layer.cornerCurve = .continuous }

        info.font = UIFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        info.textColor = R8Theme.textPrimary
        info.textAlignment = .center
        info.text = "POS 0   A: --   B: --"

        progress.trackTintColor = UIColor(white: 0.25, alpha: 1)
        progress.progressTintColor = R8Theme.amber
        progress.layer.cornerRadius = 2
        progress.clipsToBounds = true

        btnSetA.onTap = { [weak self] in self?.onSetA?() }
        btnSetB.onTap = { [weak self] in self?.onSetB?() }
        btnGoA.onTap = { [weak self] in self?.onGoA?() }
        btnGoB.onTap = { [weak self] in self?.onGoB?() }
        btnStop.onTap = { [weak self] in self?.onStop?() }
        btnReset.onTap = { [weak self] in self?.onReset?() }
        btnSpeed.onTap = { [weak self] in
            guard let self = self else { return }
            self.speedIndex = (self.speedIndex + 1) % self.speeds.count
            self.btnSpeed.setTitle("SPD\n\(self.speeds[self.speedIndex])", for: .normal)
            self.onSpeedChange?(self.speedIndex)
        }
        btnStop.setTitleColor(R8Theme.tallyRed, for: .normal)

        [info, progress, btnSetA, btnSetB, btnGoA, btnGoB, btnSpeed, btnStop, btnReset].forEach { addSubview($0) }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let pad: CGFloat = 8
        let w = bounds.width - pad * 2
        info.frame = CGRect(x: pad, y: 4, width: w, height: 14)
        progress.frame = CGRect(x: pad, y: 20, width: w, height: 4)
        let rowY: CGFloat = 28
        let rowH = bounds.height - rowY - 6
        let buttons = [btnSetA, btnGoA, btnGoB, btnSetB, btnSpeed, btnStop, btnReset]
        let gap: CGFloat = 5
        let bw = (w - gap * CGFloat(buttons.count - 1)) / CGFloat(buttons.count)
        for (i, b) in buttons.enumerated() {
            b.frame = CGRect(x: pad + CGFloat(i) * (bw + gap), y: rowY, width: bw, height: rowH)
        }
    }

    func update(current: Int, pointA: Int?, pointB: Int?, moving: Bool) {
        let aStr = pointA.map { "\($0)" } ?? "--"
        let bStr = pointB.map { "\($0)" } ?? "--"
        info.text = "POS \(current)   A: \(aStr)   B: \(bStr)" + (moving ? "   MOVING…" : "")
        btnSetA.isOn = pointA != nil
        btnSetB.isOn = pointB != nil
        btnStop.isEnabled = moving
        btnStop.alpha = moving ? 1.0 : 0.45
        if let a = pointA, let b = pointB, a != b {
            let frac = Float(current - a) / Float(b - a)
            progress.setProgress(max(0, min(1, frac)), animated: true)
        } else {
            progress.setProgress(0, animated: false)
        }
    }
}

/// Translucent corner-bracket boxes around detected persons inside the video frame.
final class PersonOverlayView: UIView {
    var normalizedBoxes: [CGRect] = [] { didSet { setNeedsDisplay() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ rect: CGRect) {
        guard !normalizedBoxes.isEmpty, bounds.width > 0, bounds.height > 0 else { return }
        let color = UIColor(red: 0.18, green: 0.90, blue: 0.98, alpha: 0.95)
        let fill = UIColor(red: 0.18, green: 0.90, blue: 0.98, alpha: 0.10)
        color.setStroke()
        fill.setFill()
        for nb in normalizedBoxes {
            let r = CGRect(
                x: nb.minX * bounds.width,
                y: nb.minY * bounds.height,
                width: nb.width * bounds.width,
                height: nb.height * bounds.height
            )
            let boxPath = UIBezierPath(roundedRect: r, cornerRadius: 6)
            boxPath.fill()

            let c = min(18, min(r.width, r.height) * 0.25)
            let p = UIBezierPath()
            p.move(to: CGPoint(x: r.minX, y: r.minY + c)); p.addLine(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.minX + c, y: r.minY))
            p.move(to: CGPoint(x: r.maxX - c, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY + c))
            p.move(to: CGPoint(x: r.maxX, y: r.maxY - c)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.addLine(to: CGPoint(x: r.maxX - c, y: r.maxY))
            p.move(to: CGPoint(x: r.minX + c, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY - c))
            p.lineWidth = 2.0
            p.lineCapStyle = .round
            p.stroke()
        }
    }
}

/// Minimal low-glare telemetry strip rendered inside top/bottom letterbox black bars in Clean Feed mode.
final class CleanFeedTelemetryView: UIView {
    private let dot = UIView()
    private let textLabel = UILabel()
    private let bgPill = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        alpha = 0

        bgPill.backgroundColor = UIColor(white: 0, alpha: 0.45)
        bgPill.layer.cornerRadius = 10
        if #available(iOS 13.0, *) { bgPill.layer.cornerCurve = .continuous }
        bgPill.layer.masksToBounds = true
        addSubview(bgPill)

        dot.layer.cornerRadius = 3.5
        dot.backgroundColor = .white
        dot.isHidden = true
        addSubview(dot)

        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        textLabel.font = UIFont.monospacedDigitSystemFont(ofSize: isPad ? 13.0 : 10.5, weight: .semibold)
        textLabel.textColor = UIColor(white: 0.92, alpha: 0.90)
        textLabel.textAlignment = .center
        textLabel.adjustsFontSizeToFitWidth = true
        textLabel.minimumScaleFactor = 0.72
        addSubview(textLabel)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = bounds.height
        let textW = min(bounds.width - 16, max(120, bounds.width - 20))
        textLabel.frame = CGRect(x: (bounds.width - textW) / 2, y: 0, width: textW, height: h)
        let needed = min(bounds.width - 4, textLabel.sizeThatFits(CGSize(width: bounds.width, height: h)).width + (dot.isHidden ? 20 : 34))
        bgPill.frame = CGRect(x: (bounds.width - needed) / 2, y: (h - 20) / 2, width: needed, height: 20)
        dot.frame = CGRect(x: bgPill.frame.minX + 8, y: (h - 7) / 2, width: 7, height: 7)
    }

    func update(text: String, showRecDot: Bool, insideBlackBar: Bool) {
        textLabel.text = text
        dot.isHidden = !showRecDot
        // Clean Feed uses a rounded red recording pill while recording.
        // In standby it returns to the neutral dark telemetry background.
        bgPill.backgroundColor = showRecDot
            ? R8Theme.tallyRed.withAlphaComponent(0.96)
            : UIColor(white: 0, alpha: 0.45)
        bgPill.alpha = insideBlackBar ? 0.0 : 1.0
        dot.backgroundColor = showRecDot ? .white : R8Theme.tallyRed
        textLabel.textColor = showRecDot
            ? UIColor.white
            : UIColor(white: 0.88, alpha: 0.90)
        setNeedsLayout()
    }
}

/// Compact stereo vertical audio VU meter (green -> yellow -> red).
final class AudioVUMeterView: UIView {
    private let leftBar = CALayer()
    private let rightBar = CALayer()
    private let sourceLabel = UILabel()
    private var leftLevel: CGFloat = 0
    private var rightLevel: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(white: 0, alpha: 0.68)
        layer.cornerRadius = 6
        layer.borderWidth = 0.5
        layer.borderColor = UIColor(white: 1, alpha: 0.22).cgColor
        clipsToBounds = true
        isUserInteractionEnabled = false
        layer.addSublayer(leftBar)
        layer.addSublayer(rightBar)
        sourceLabel.text = "MIC"
        sourceLabel.font = UIFont.systemFont(ofSize: 7, weight: .bold)
        sourceLabel.textColor = UIColor(white: 1, alpha: 0.85)
        sourceLabel.textAlignment = .center
        addSubview(sourceLabel)
    }
    required init?(coder: NSCoder) { fatalError() }

    func update(leftDB: Float, rightDB: Float) {
        // Map -60dB ... 0dB into 0...1
        leftLevel = CGFloat(max(0, min(1, (leftDB + 60.0) / 60.0)))
        rightLevel = CGFloat(max(0, min(1, (rightDB + 60.0) / 60.0)))
        layoutBars()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutBars()
    }

    private func layoutBars() {
        let pad: CGFloat = 3
        let gap: CGFloat = 2
        let colW = max(2, (bounds.width - pad * 2 - gap) / 2)
        let labelH: CGFloat = 10
        sourceLabel.frame = CGRect(x: 0, y: 1, width: bounds.width, height: labelH)
        let maxH = max(0, bounds.height - pad * 2 - labelH)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let lh = maxH * leftLevel
        let rh = maxH * rightLevel
        leftBar.frame = CGRect(x: pad, y: bounds.height - pad - lh, width: colW, height: lh)
        rightBar.frame = CGRect(x: pad + colW + gap, y: bounds.height - pad - rh, width: colW, height: rh)
        leftBar.backgroundColor = color(for: leftLevel).cgColor
        rightBar.backgroundColor = color(for: rightLevel).cgColor
        CATransaction.commit()
    }

    private func color(for level: CGFloat) -> UIColor {
        if level > 0.88 { return R8Theme.tallyRed.withAlphaComponent(0.95) }
        if level > 0.68 { return R8Theme.amber.withAlphaComponent(0.95) }
        return R8Theme.okGreen.withAlphaComponent(0.95)
    }
}

/// Shown over the black preview until the first USB frame arrives.
final class ConnectView: UIView {
    var onOther: (() -> Void)?
    var onDemo: (() -> Void)?
    var detail: String = "" { didSet { detailLabel.text = detail } }
    var title: String = "" { didSet { titleLabel.text = title } }
    private let reticle = CAShapeLayer()

    private let ring = UIView()
    private let dot = UIView()
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private lazy var other = ActionButton("OTHER") { [weak self] in self?.onOther?() }
    private lazy var demo = ActionButton("DEMO") { [weak self] in self?.onDemo?() }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = R8Theme.canvas
        ring.layer.borderWidth = 2
        ring.layer.borderColor = R8Theme.amber.cgColor
        dot.backgroundColor = R8Theme.amber
        titleLabel.text = "Plug in your R8"
        reticle.strokeColor = R8Theme.amber.withAlphaComponent(0.5).cgColor
        reticle.fillColor = UIColor.clear.cgColor
        reticle.lineWidth = 2
        layer.addSublayer(reticle)
        titleLabel.font = UIFont.systemFont(ofSize: 20, weight: .bold)
        titleLabel.textColor = R8Theme.textPrimary
        detailLabel.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        detailLabel.textColor = R8Theme.textSecondary
        detailLabel.numberOfLines = 2
        [titleLabel, detailLabel].forEach { $0.textAlignment = .center }
        [ring, dot, titleLabel, detailLabel, other, demo].forEach { addSubview($0) }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let mid = bounds.midX
        let top = max(8, bounds.midY - 100)
        ring.bounds = CGRect(x: 0, y: 0, width: 56, height: 56)
        ring.center = CGPoint(x: mid, y: top + 30)
        ring.layer.cornerRadius = 28
        dot.frame = CGRect(x: mid - 7, y: top + 23, width: 14, height: 14)
        dot.layer.cornerRadius = 7
        let centre = CGPoint(x: mid, y: top + 30)
        let path = UIBezierPath(arcCenter: centre, radius: 30, startAngle: 0, endAngle: 2 * .pi, clockwise: true)
        for (dx, dy) in [(CGFloat(1), CGFloat(0)), (-1, 0), (0, 1), (0, -1)] {
            path.move(to: CGPoint(x: centre.x + dx * 22, y: centre.y + dy * 22))
            path.addLine(to: CGPoint(x: centre.x + dx * 38, y: centre.y + dy * 38))
        }
        reticle.path = path.cgPath
        titleLabel.frame = CGRect(x: 12, y: top + 72, width: bounds.width - 24, height: 26)
        detailLabel.frame = CGRect(x: 12, y: top + 100, width: bounds.width - 24, height: 34)
        other.frame = CGRect(x: mid - 104, y: top + 144, width: 100, height: 40)
        demo.frame = CGRect(x: mid + 4, y: top + 144, width: 100, height: 40)
        pulse()
    }

    private func pulse() {
        guard ring.layer.animation(forKey: "pulse") == nil, !UIAccessibility.isReduceMotionEnabled else { return }
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 0.6; scale.toValue = 1.35
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1; fade.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [scale, fade]
        group.duration = 1.4
        group.repeatCount = .infinity
        group.isRemovedOnCompletion = false // survives a trip to the background
        ring.layer.add(group, forKey: "pulse")
    }

    func setShown(_ shown: Bool) {
        guard shown == isHidden else { return }
        if shown { isHidden = false; setNeedsLayout() }
        UIView.animate(withDuration: 0.3, delay: 0, options: [.beginFromCurrentState], animations: {
            self.alpha = shown ? 1 : 0
        }) { done in
            if done && !shown { self.isHidden = true }
        }
    }
}
