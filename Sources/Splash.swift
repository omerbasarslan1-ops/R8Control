import UIKit

/// Opening animation: aperture blades open over the name. Tap to skip.
final class SplashView: UIView {
    private let ring = CAShapeLayer()
    private let iris = UIView()
    private let title = UILabel()
    private let subtitle = UILabel()
    private var started = false
    private let accent = UIColor(red: 1.0, green: 0.56, blue: 0.10, alpha: 1)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        iris.frame = CGRect(x: 0, y: 0, width: 160, height: 160)
        for i in 0..<8 {
            let blade = CAShapeLayer()
            let p = UIBezierPath()
            p.move(to: CGPoint(x: 0, y: -68))
            p.addQuadCurve(to: CGPoint(x: 56, y: -22), controlPoint: CGPoint(x: 52, y: -64))
            p.addLine(to: CGPoint(x: 8, y: -12))
            p.close()
            blade.path = p.cgPath
            blade.fillColor = UIColor(white: 0.22 + CGFloat(i % 2) * 0.08, alpha: 1).cgColor
            blade.position = CGPoint(x: 80, y: 80)
            blade.transform = CATransform3DMakeRotation(CGFloat(i) * .pi / 4, 0, 0, 1)
            iris.layer.addSublayer(blade)
        }
        ring.path = UIBezierPath(arcCenter: CGPoint(x: 80, y: 80), radius: 76, startAngle: -.pi / 2,
                                 endAngle: .pi * 1.5, clockwise: true).cgPath
        ring.strokeColor = accent.cgColor
        ring.fillColor = UIColor.clear.cgColor
        ring.lineWidth = 3
        iris.layer.addSublayer(ring)
        title.text = "R8 CONTROL"
        title.font = UIFont.systemFont(ofSize: 30, weight: .heavy)
        title.textColor = .white
        subtitle.text = "ULTIMATE CAMERA CONTROL"
        subtitle.font = UIFont.systemFont(ofSize: 11, weight: .semibold)
        subtitle.textColor = accent
        [title, subtitle].forEach { $0.textAlignment = .center; $0.alpha = 0; addSubview($0) }
        addSubview(iris)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(finish)))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        iris.center = CGPoint(x: bounds.midX, y: bounds.midY - 40)
        title.bounds = CGRect(x: 0, y: 0, width: bounds.width, height: 38)
        title.center = CGPoint(x: bounds.midX, y: bounds.midY + 70)
        subtitle.bounds = CGRect(x: 0, y: 0, width: bounds.width, height: 18)
        subtitle.center = CGPoint(x: bounds.midX, y: bounds.midY + 100)
        if !started { started = true; animate() }
    }

    private func animate() {
        let draw = CABasicAnimation(keyPath: "strokeEnd")
        draw.fromValue = 0
        draw.toValue = 1
        draw.duration = 0.9
        ring.add(draw, forKey: "draw")
        iris.transform = CGAffineTransform(rotationAngle: -2.4).scaledBy(x: 0.3, y: 0.3)
        UIView.animate(withDuration: 1.0, delay: 0, usingSpringWithDamping: 0.7, initialSpringVelocity: 0.4,
                       options: [], animations: { self.iris.transform = .identity })
        title.transform = CGAffineTransform(translationX: 0, y: 24)
        UIView.animate(withDuration: 0.5, delay: 0.6, options: .curveEaseOut, animations: {
            self.title.alpha = 1
            self.title.transform = .identity
        })
        UIView.animate(withDuration: 0.4, delay: 0.95, options: [], animations: { self.subtitle.alpha = 1 })
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.1) { [weak self] in self?.finish() }
    }

    @objc private func finish() {
        guard isUserInteractionEnabled else { return }
        isUserInteractionEnabled = false
        UIView.animate(withDuration: 0.45, animations: {
            self.iris.transform = CGAffineTransform(scaleX: 4, y: 4)
            self.alpha = 0
        }) { _ in self.removeFromSuperview() }
    }
}
