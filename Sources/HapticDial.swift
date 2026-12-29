import UIKit

/// Tactile "Not Boring Camera"-style horizontal ruler dial with spring detents and per-tick haptics.
final class HapticDialOverlay: UIView, UIScrollViewDelegate {
    private let card = UIView()
    private let titleLabel = UILabel()
    private let valueLabel = UILabel()
    private let closeButton = UIButton(type: .system)
    private let scrollView = UIScrollView()
    private let tickCanvas = UIView()
    private let needle = UIView()
    private let hintLabel = UILabel()

    private var options: [String] = []
    private var selectedIndex: Int = 0
    private var lastTickIndex: Int = -1
    private var onSelect: ((String) -> Void)?
    private var tickSpacing: CGFloat = 24
    private let selHaptic = UISelectionFeedbackGenerator()
    private let majorHaptic = UIImpactFeedbackGenerator(style: .medium)
    private let minorHaptic = UIImpactFeedbackGenerator(style: .light)
    private var isProgrammaticScroll = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        alpha = 0
        isHidden = true

        let tapBg = UITapGestureRecognizer(target: self, action: #selector(dismissSelf))
        tapBg.cancelsTouchesInView = false
        tapBg.delegate = nil
        let bgView = UIView()
        bgView.backgroundColor = UIColor(white: 0, alpha: 0.25)
        bgView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        bgView.frame = bounds
        bgView.addGestureRecognizer(tapBg)
        addSubview(bgView)

        card.backgroundColor = UIColor(white: 0.06, alpha: 0.92)
        card.layer.cornerRadius = 22
        card.layer.borderWidth = 1
        card.layer.borderColor = UIColor(white: 1, alpha: 0.16).cgColor
        if #available(iOS 13.0, *) { card.layer.cornerCurve = .continuous }
        card.clipsToBounds = true
        addSubview(card)

        titleLabel.font = UIFont.systemFont(ofSize: 11, weight: .heavy)
        titleLabel.textColor = UIColor(white: 0.62, alpha: 1)
        titleLabel.textAlignment = .left
        card.addSubview(titleLabel)

        valueLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 28, weight: .bold)
        valueLabel.textColor = .white
        valueLabel.textAlignment = .center
        valueLabel.adjustsFontSizeToFitWidth = true
        valueLabel.minimumScaleFactor = 0.65
        card.addSubview(valueLabel)

        closeButton.setTitle("DONE", for: .normal)
        closeButton.setTitleColor(UIColor(red: 1.0, green: 0.56, blue: 0.10, alpha: 1), for: .normal)
        closeButton.titleLabel?.font = UIFont.systemFont(ofSize: 12, weight: .heavy)
        closeButton.addTarget(self, action: #selector(dismissSelf), for: .touchUpInside)
        card.addSubview(closeButton)

        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.decelerationRate = .fast
        scrollView.delegate = self
        card.addSubview(scrollView)
        scrollView.addSubview(tickCanvas)

        needle.backgroundColor = UIColor(red: 1.0, green: 0.56, blue: 0.10, alpha: 1)
        needle.layer.cornerRadius = 1.5
        needle.layer.shadowColor = UIColor(red: 1.0, green: 0.56, blue: 0.10, alpha: 1).cgColor
        needle.layer.shadowRadius = 6
        needle.layer.shadowOpacity = 0.85
        needle.layer.shadowOffset = .zero
        needle.isUserInteractionEnabled = false
        card.addSubview(needle)

        hintLabel.font = UIFont.systemFont(ofSize: 10, weight: .semibold)
        hintLabel.textColor = UIColor(white: 0.48, alpha: 1)
        hintLabel.textAlignment = .center
        hintLabel.text = "SLIDE TO ADJUST"
        card.addSubview(hintLabel)
    }

    required init?(coder: NSCoder) { fatalError() }

    func present(title: String, current: String, options: [String], onSelect: @escaping (String) -> Void) {
        guard !options.isEmpty else { return }
        self.options = options
        self.onSelect = onSelect
        self.selectedIndex = options.firstIndex(of: current) ?? 0
        self.lastTickIndex = self.selectedIndex

        titleLabel.text = title.uppercased()
        valueLabel.text = options[selectedIndex]
        hintLabel.text = options.count > 1 ? "SLIDE TO ADJUST • \(options.count) STEPS" : "FIXED VALUE"

        selHaptic.prepare()
        minorHaptic.prepare()
        majorHaptic.prepare()

        isHidden = false
        setNeedsLayout()
        layoutIfNeeded()
        rebuildTicks()
        scrollToIndex(selectedIndex, animated: false)

        card.transform = CGAffineTransform(translationX: 0, y: 28).scaledBy(x: 0.96, y: 0.96)
        UIView.animate(withDuration: 0.24, delay: 0, usingSpringWithDamping: 0.82, initialSpringVelocity: 0.5,
                       options: [.allowUserInteraction], animations: {
            self.alpha = 1
            self.card.transform = .identity
        }, completion: nil)
    }

    @objc func dismissSelf() {
        guard !isHidden else { return }
        UIView.animate(withDuration: 0.16, animations: {
            self.alpha = 0
            self.card.transform = CGAffineTransform(translationX: 0, y: 18)
        }) { _ in
            self.isHidden = true
            self.card.transform = .identity
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = min(420, max(240, bounds.width - 36))
        let h: CGFloat = 132
        let y = max(12, bounds.height - h - max(14, safeAreaInsets.bottom))
        card.frame = CGRect(x: (bounds.width - w) / 2, y: y, width: w, height: h)

        titleLabel.frame = CGRect(x: 18, y: 12, width: 120, height: 18)
        closeButton.frame = CGRect(x: w - 68, y: 8, width: 56, height: 26)
        valueLabel.frame = CGRect(x: 16, y: 26, width: w - 32, height: 34)
        scrollView.frame = CGRect(x: 0, y: 64, width: w, height: 48)
        needle.frame = CGRect(x: w / 2 - 1.5, y: 64, width: 3, height: 42)
        hintLabel.frame = CGRect(x: 12, y: 112, width: w - 24, height: 14)

        if !options.isEmpty {
            rebuildTicks()
            scrollToIndex(selectedIndex, animated: false)
        }
    }

    private func rebuildTicks() {
        tickCanvas.subviews.forEach { $0.removeFromSuperview() }
        let halfW = scrollView.bounds.width / 2
        let count = options.count
        let totalW = max(scrollView.bounds.width, CGFloat(max(0, count - 1)) * tickSpacing + halfW * 2)
        tickCanvas.frame = CGRect(x: 0, y: 0, width: totalW, height: scrollView.bounds.height)
        scrollView.contentSize = tickCanvas.frame.size

        for i in 0..<count {
            let x = halfW + CGFloat(i) * tickSpacing
            let isMajor = (i % 3 == 0) || i == 0 || i == count - 1
            let tick = UIView()
            let th: CGFloat = isMajor ? 24 : 13
            tick.frame = CGRect(x: x - (isMajor ? 1.0 : 0.75), y: 28 - th, width: isMajor ? 2.0 : 1.5, height: th)
            tick.backgroundColor = isMajor ? UIColor(white: 0.92, alpha: 0.9) : UIColor(white: 0.55, alpha: 0.7)
            tick.layer.cornerRadius = 0.75
            tickCanvas.addSubview(tick)

            if isMajor {
                let lbl = UILabel()
                lbl.text = options[i]
                lbl.font = UIFont.monospacedDigitSystemFont(ofSize: 9, weight: .semibold)
                lbl.textColor = UIColor(white: 0.62, alpha: 1)
                lbl.textAlignment = .center
                lbl.frame = CGRect(x: x - 26, y: 31, width: 52, height: 13)
                tickCanvas.addSubview(lbl)
            }
        }
    }

    private func scrollToIndex(_ idx: Int, animated: Bool) {
        let clamped = max(0, min(max(0, options.count - 1), idx))
        let targetX = CGFloat(clamped) * tickSpacing
        isProgrammaticScroll = true
        scrollView.setContentOffset(CGPoint(x: targetX, y: 0), animated: animated)
        isProgrammaticScroll = false
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !isProgrammaticScroll, !options.isEmpty else { return }
        let raw = scrollView.contentOffset.x / tickSpacing
        let idx = max(0, min(options.count - 1, Int(round(raw))))
        if idx != lastTickIndex {
            lastTickIndex = idx
            selectedIndex = idx
            valueLabel.text = options[idx]
            if idx % 3 == 0 {
                majorHaptic.impactOccurred()
            } else {
                selHaptic.selectionChanged()
            }
            onSelect?(options[idx])
        }
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { snapToNearest() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        snapToNearest()
    }

    private func snapToNearest() {
        guard !options.isEmpty else { return }
        let idx = max(0, min(options.count - 1, Int(round(scrollView.contentOffset.x / tickSpacing))))
        selectedIndex = idx
        scrollToIndex(idx, animated: true)
    }
}
