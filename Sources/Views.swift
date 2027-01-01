import UIKit

final class ActionButton: UIButton {
    var onTap: (() -> Void)?
    var isOn = false { didSet { backgroundColor = isOn ? UIColor.orange : UIColor(white: 0.12, alpha: 0.8) } }

    convenience init(_ title: String, _ action: @escaping () -> Void) {
        self.init(type: .custom)
        self.onTap = action
        setTitle(title, for: .normal)
        titleLabel?.font = UIFont.boldSystemFont(ofSize: 12)
        titleLabel?.numberOfLines = 2
        titleLabel?.textAlignment = .center
        titleLabel?.adjustsFontSizeToFitWidth = true
        layer.cornerRadius = 8
        isOn = false
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
    }
    @objc private func tapped() { onTap?() }
}

/// A scrolling row or column of equally sized buttons.
final class ButtonStrip: UIScrollView {
    var vertical = false
    var itemSize = CGSize(width: 74, height: 42)
    var buttons: [ActionButton] = [] {
        didSet {
            oldValue.forEach { $0.removeFromSuperview() }
            buttons.forEach { addSubview($0) }
            setNeedsLayout()
        }
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        var offset: CGFloat = 0
        for b in buttons {
            if vertical {
                b.frame = CGRect(x: 0, y: offset, width: bounds.width, height: itemSize.height)
                offset += itemSize.height + 6
            } else {
                b.frame = CGRect(x: offset, y: 0, width: itemSize.width, height: bounds.height)
                offset += itemSize.width + 6
            }
        }
        contentSize = vertical ? CGSize(width: bounds.width, height: offset) : CGSize(width: offset, height: bounds.height)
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
            UIColor(white: 0, alpha: 0.6).setFill()
            mask.fill()
        }
    }
}

final class HistogramView: UIView {
    var bins: [Int] = [] { didSet { setNeedsDisplay() } }
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(white: 0, alpha: 0.7)
        isUserInteractionEnabled = false
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ rect: CGRect) {
        guard let top = bins.max(), top > 0 else { return }
        UIColor.white.setFill()
        let step = bounds.width / CGFloat(bins.count)
        for (i, v) in bins.enumerated() {
            let h = bounds.height * CGFloat(v) / CGFloat(top)
            UIRectFill(CGRect(x: CGFloat(i) * step, y: bounds.height - h, width: max(1, step - 1), height: h))
        }
    }
}
