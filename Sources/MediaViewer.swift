import AVKit
import ImageIO
import Photos
import UIKit

/// Full screen viewer: swipe between shots, pinch or double tap to zoom, share, save, slideshow.
final class MediaViewerController: UIViewController, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
    private let camera: Camera
    private let items: [CardMediaItem]
    private let thumbs: [String: UIImage]
    private var index: Int
    private let pages = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal, options: nil)
    private let caption = UILabel()
    private var buttons: [ActionButton] = []
    private var slideshow: Timer?

    init(camera: Camera, items: [CardMediaItem], index: Int, thumbs: [String: UIImage]) {
        self.camera = camera
        self.items = items
        self.index = index
        self.thumbs = thumbs
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        modalTransitionStyle = .crossDissolve
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = R8Theme.canvas
        pages.dataSource = self
        pages.delegate = self
        addChild(pages)
        view.addSubview(pages.view)
        pages.didMove(toParent: self)
        caption.textColor = R8Theme.textPrimary
        caption.backgroundColor = R8Theme.surface.withAlphaComponent(0.86)
        caption.layer.cornerRadius = 11
        caption.layer.borderWidth = 1.0 / UIScreen.main.scale
        caption.layer.borderColor = R8Theme.border.cgColor
        caption.clipsToBounds = true
        caption.textAlignment = .center
        caption.font = UIFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        view.addSubview(caption)
        buttons = [
            ActionButton("‹ BACK") { [weak self] in self?.dismiss(animated: true) },
            ActionButton("SAVE") { [weak self] in self?.save() },
            ActionButton("SHARE") { [weak self] in self?.share() },
            ActionButton("SLIDESHOW") { [weak self] in self?.toggleSlideshow() }
        ]
        buttons.forEach { view.addSubview($0) }
        pages.setViewControllers([page(index)], direction: .forward, animated: false)
        updateCaption()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        slideshow?.invalidate()
        slideshow = nil
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let area = view.bounds.inset(by: view.safeAreaInsets)
        pages.view.frame = view.bounds
        caption.frame = CGRect(x: area.midX - min(360, area.width - 24) / 2, y: area.minY + 4, width: min(360, area.width - 24), height: 22)
        let w = min(90, (area.width - 50) / 4)
        let left = area.midX - (w * 4 + 30) / 2
        for (i, b) in buttons.enumerated() {
            b.frame = CGRect(x: left + CGFloat(i) * (w + 10), y: area.maxY - 46, width: w, height: 38)
        }
    }

    private func page(_ i: Int) -> MediaPage {
        return MediaPage(camera: camera, item: items[i], index: i, thumbnail: thumbs[items[i].id] ?? items[i].thumbnail)
    }
    private func updateCaption() { caption.text = "\(index + 1)/\(items.count)  \(items[index].isVideo ? "VIDEO" : "PHOTO")  \(items[index].name)" }

    func pageViewController(_ p: UIPageViewController, viewControllerBefore vc: UIViewController) -> UIViewController? {
        guard let m = vc as? MediaPage, m.index > 0 else { return nil }
        return page(m.index - 1)
    }
    func pageViewController(_ p: UIPageViewController, viewControllerAfter vc: UIViewController) -> UIViewController? {
        guard let m = vc as? MediaPage, m.index < items.count - 1 else { return nil }
        return page(m.index + 1)
    }
    func pageViewController(_ p: UIPageViewController, didFinishAnimating finished: Bool,
                            previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
        if let m = pages.viewControllers?.first as? MediaPage { index = m.index; updateCaption() }
    }

    private func toggleSlideshow() {
        if slideshow != nil { slideshow?.invalidate(); slideshow = nil; return }
        slideshow = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.index = (self.index + 1) % self.items.count
            self.pages.setViewControllers([self.page(self.index)], direction: .forward, animated: true)
            self.updateCaption()
        }
    }

    private func withFile(_ use: @escaping (URL) -> Void) {
        if let url = (pages.viewControllers?.first as? MediaPage)?.fileURL { use(url); return }
        caption.text = "Downloading \(items[index].name)…"
        camera.downloadCardMedia(items[index], progress: { _ in }) { [weak self] url, error in
            if let url = url { use(url) } else { self?.caption.text = error ?? "Download failed" }
        }
    }
    private func share() {
        withFile { [weak self] url in
            guard let self = self else { return }
            let a = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            a.popoverPresentationController?.sourceView = self.buttons[2]
            a.popoverPresentationController?.sourceRect = self.buttons[2].bounds
            self.present(a, animated: true)
        }
    }
    private func save() {
        let isVideo = items[index].isVideo
        withFile { url in
            PHPhotoLibrary.requestAuthorization { _ in
                PHPhotoLibrary.shared().performChanges({
                    if isVideo { _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url) }
                    else { _ = PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url) }
                }) { [weak self] ok, _ in
                    DispatchQueue.main.async { self?.caption.text = ok ? "Saved to Photos" : "Could not save" }
                }
            }
        }
    }
}

private final class MediaPage: UIViewController, UIScrollViewDelegate {
    let index: Int
    private(set) var fileURL: URL?
    private let camera: Camera
    private let item: CardMediaItem
    private let scroll = UIScrollView()
    private let image = UIImageView()
    private let spinner: UIActivityIndicatorView = {
        let s: UIActivityIndicatorView
        if #available(iOS 13.0, *) { s = UIActivityIndicatorView(style: .large) }
        else { s = UIActivityIndicatorView(style: .whiteLarge) }
        s.color = .white
        return s
    }()
    private let play = ActionButton("▶ PLAY") {}
    private let retry = ActionButton("RETRY") {}
    private let status = UILabel()
    private var loading = false

    init(camera: Camera, item: CardMediaItem, index: Int, thumbnail: UIImage?) {
        self.camera = camera
        self.item = item
        self.index = index
        super.init(nibName: nil, bundle: nil)
        image.image = thumbnail
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        scroll.delegate = self
        scroll.maximumZoomScale = 6
        image.contentMode = .scaleAspectFit
        scroll.addSubview(image)
        view.addSubview(scroll)
        view.addSubview(spinner)
        status.textColor = R8Theme.textSecondary
        status.font = UIFont.systemFont(ofSize: 13, weight: .medium)
        status.textAlignment = .center
        status.numberOfLines = 2
        view.addSubview(status)
        retry.isHidden = true
        retry.onTap = { [weak self] in self?.load() }
        view.addSubview(retry)
        let tap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped))
        tap.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(tap)
        if item.isVideo {
            play.onTap = { [weak self] in self?.load() }
            view.addSubview(play)
        } else {
            load()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        scroll.frame = view.bounds
        if scroll.zoomScale == 1 { image.frame = scroll.bounds }
        spinner.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        play.frame = CGRect(x: view.bounds.midX - 60, y: view.bounds.midY - 24, width: 120, height: 48)
        status.frame = CGRect(x: 24, y: view.bounds.midY + 30, width: view.bounds.width - 48, height: 40)
        retry.frame = CGRect(x: view.bounds.midX - 50, y: view.bounds.midY + 76, width: 100, height: 44)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { return image }

    @objc private func doubleTapped() { scroll.setZoomScale(scroll.zoomScale > 1 ? 1 : 3, animated: true) }

    private func load() {
        if let url = fileURL { show(url); return }
        if loading { return }
        loading = true
        retry.isHidden = true
        status.text = "Downloading from camera…"
        spinner.startAnimating()
        camera.downloadCardMedia(item, progress: { _ in }) { [weak self] url, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.loading = false
                self.spinner.stopAnimating()
                if let url = url {
                    self.status.text = nil
                    self.show(url)
                } else {
                    self.status.text = error ?? "Download failed"
                    self.retry.isHidden = false
                }
            }
        }
    }

    private func show(_ url: URL) {
        fileURL = url
        if item.isVideo {
            let player = AVPlayerViewController()
            player.player = AVPlayer(url: url)
            present(player, animated: true) { player.player?.play() }
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceCreateThumbnailWithTransform: true,
                                            kCGImageSourceThumbnailMaxPixelSize: 3000]
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else { return }
            DispatchQueue.main.async {
                guard let self = self else { return }
                UIView.transition(with: self.image, duration: 0.25, options: .transitionCrossDissolve, animations: {
                    self.image.image = UIImage(cgImage: cg)
                })
            }
        }
    }
}
