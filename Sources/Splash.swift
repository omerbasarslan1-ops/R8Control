import UIKit

/// Fast, non-blocking startup overlay (tap to skip immediately).
final class SplashView: UIView {
    private let title = UILabel()
    private var started = false
    private let accent = UIColor(red: 1.0, green: 0.56, blue: 0.10, alpha: 1)

    static var enabled: Bool {
        get { return UserDefaults.standard.bool(forKey: "r8.splash.enabled") } // default false -> instant launch!
        set { UserDefaults.standard.set(newValue, forKey: "r8.splash.enabled") }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        autoresizingMask = [.flexibleWidth, .flexibleHeight]

        if !SplashView.enabled {
            isHidden = true
            isUserInteractionEnabled = false
            return
        }

        title.text = "R8 CONTROL"
        title.font = UIFont.systemFont(ofSize: 26, weight: .heavy)
        title.textColor = .white
        title.textAlignment = .center
        addSubview(title)

        let line = UIView()
        line.backgroundColor = accent
        line.tag = 99
        addSubview(line)

        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(finish)))
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard SplashView.enabled else {
            removeFromSuperview()
            return
        }
        title.frame = CGRect(x: 16, y: bounds.midY - 22, width: bounds.width - 32, height: 34)
        if let line = viewWithTag(99) {
            line.frame = CGRect(x: bounds.midX - 42, y: title.frame.maxY + 6, width: 84, height: 3)
        }
        if !started {
            started = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.finish() }
        }
    }

    @objc private func finish() {
        guard isUserInteractionEnabled else { return }
        isUserInteractionEnabled = false
        UIView.animate(withDuration: 0.22, animations: { self.alpha = 0 }) { _ in
            self.removeFromSuperview()
        }
    }
}
