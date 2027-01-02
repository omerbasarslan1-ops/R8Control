import UIKit

/// Outputs a clean, guide-free, LUT-graded, desqueezed feed to any connected HDMI or AirPlay display.
final class ExternalMonitor {
    static let shared = ExternalMonitor()

    private var externalWindow: UIWindow?
    private let imageView = UIImageView()
    private var currentSqueeze: CGFloat = 1.0
    private var currentFlipped = false
    var onConnectionChanged: ((Bool) -> Void)?

    var isConnected: Bool { return externalWindow != nil }

    func start() {
        NotificationCenter.default.addObserver(self, selector: #selector(screenDidConnect(_:)), name: UIScreen.didConnectNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screenDidDisconnect(_:)), name: UIScreen.didDisconnectNotification, object: nil)
        if UIScreen.screens.count > 1 {
            setupWindow(for: UIScreen.screens[1])
        }
    }

    func stop() {
        NotificationCenter.default.removeObserver(self)
        tearDown()
    }

    func updateFrame(_ image: UIImage, squeeze: CGFloat, flipped: Bool) {
        guard externalWindow != nil else { return }
        imageView.image = image
        let prevSize = imageView.image?.size ?? .zero
        if currentSqueeze != squeeze || currentFlipped != flipped || prevSize != image.size {
            currentSqueeze = squeeze
            currentFlipped = flipped
            layoutImage()
        }
    }

    @objc private func screenDidConnect(_ note: Notification) {
        guard let screen = note.object as? UIScreen else { return }
        setupWindow(for: screen)
    }

    @objc private func screenDidDisconnect(_ note: Notification) {
        tearDown()
    }

    private func setupWindow(for screen: UIScreen) {
        let win = UIWindow(frame: screen.bounds)
        win.screen = screen
        let vc = UIViewController()
        vc.view.backgroundColor = .black
        imageView.contentMode = .scaleAspectFit
        imageView.backgroundColor = .black
        vc.view.addSubview(imageView)
        win.rootViewController = vc
        win.isHidden = false
        externalWindow = win
        layoutImage()
        DebugLog.shared.add("EXT MONITOR connected: \(Int(screen.bounds.width))x\(Int(screen.bounds.height))")
        onConnectionChanged?(true)
    }

    private func layoutImage() {
        guard let root = externalWindow?.rootViewController?.view else { return }
        let b = root.bounds
        imageView.transform = .identity
        guard b.width > 0, b.height > 0 else { return }
        let imgAspect = (imageView.image?.size.height ?? 0) > 0
            ? (imageView.image!.size.width / imageView.image!.size.height)
            : (3.0 / 2.0)
        let targetAspect = imgAspect * max(1.0, currentSqueeze)
        var size = CGSize(width: b.width, height: b.width / targetAspect)
        if size.height > b.height { size = CGSize(width: b.height * targetAspect, height: b.height) }
        imageView.bounds = CGRect(origin: .zero, size: size)
        imageView.center = CGPoint(x: b.midX, y: b.midY)
        imageView.contentMode = .scaleToFill
        imageView.transform = CGAffineTransform(scaleX: currentFlipped ? -1 : 1, y: 1)
    }

    private func tearDown() {
        guard externalWindow != nil else { return }
        externalWindow?.isHidden = true
        externalWindow = nil
        DebugLog.shared.add("EXT MONITOR disconnected")
        onConnectionChanged?(false)
    }
}
