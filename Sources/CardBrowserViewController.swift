import Photos
import UIKit

final class CardBrowserViewController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    private let camera: Camera
    private var allItems: [CardMediaItem] = []
    private var filteredItems: [CardMediaItem] = []
    private var thumbnails: [String: UIImage] = [:]
    private var filterIndex = 0 // 0 all, 1 photo, 2 video

    private let header = UIView()
    private let titleLabel = UILabel()
    private let closeButton = ActionButton("CLOSE") {}
    private let refreshButton = ActionButton("REFRESH") {}
    private let segment = UISegmentedControl(items: ["ALL", "PHOTOS", "VIDEOS"])
    private let messageLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .white)
    private let progressBar = UIProgressView(progressViewStyle: .bar)
    private var collection: UICollectionView!

    var onDismiss: (() -> Void)?

    init(camera: Camera) {
        self.camera = camera
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(white: 0.06, alpha: 1)

        titleLabel.text = "CARD BROWSER"
        titleLabel.font = UIFont.systemFont(ofSize: 15, weight: .bold)
        titleLabel.textColor = .white

        closeButton.onTap = { [weak self] in
            self?.dismiss(animated: true) { self?.onDismiss?() }
        }
        refreshButton.onTap = { [weak self] in self?.loadMedia() }

        segment.selectedSegmentIndex = 0
        segment.backgroundColor = UIColor(white: 0.16, alpha: 1)
        segment.tintColor = UIColor(red: 1.0, green: 0.56, blue: 0.10, alpha: 1)
        if #available(iOS 13.0, *) {
            segment.selectedSegmentTintColor = UIColor(red: 1.0, green: 0.56, blue: 0.10, alpha: 1)
        }
        segment.setTitleTextAttributes([.foregroundColor: UIColor.white], for: .normal)
        segment.setTitleTextAttributes([.foregroundColor: UIColor.black], for: .selected)
        segment.addTarget(self, action: #selector(filterChanged), for: .valueChanged)

        messageLabel.font = UIFont.systemFont(ofSize: 13, weight: .medium)
        messageLabel.textColor = UIColor(white: 0.72, alpha: 1)
        messageLabel.textAlignment = .center
        messageLabel.numberOfLines = 2
        messageLabel.text = "Loading camera card…"

        progressBar.trackTintColor = UIColor(white: 0.2, alpha: 1)
        progressBar.progressTintColor = UIColor(red: 1.0, green: 0.56, blue: 0.10, alpha: 1)
        progressBar.isHidden = true

        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 10
        layout.minimumLineSpacing = 10
        layout.sectionInset = UIEdgeInsets(top: 10, left: 12, bottom: 16, right: 12)
        collection = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collection.backgroundColor = .clear
        collection.dataSource = self
        collection.delegate = self
        collection.register(MediaCell.self, forCellWithReuseIdentifier: MediaCell.reuseId)

        header.addSubview(titleLabel)
        header.addSubview(refreshButton)
        header.addSubview(closeButton)
        spinner.hidesWhenStopped = true
        [header, segment, progressBar, messageLabel, spinner, collection].forEach { view.addSubview($0) }

        DebugLog.shared.add("CARD browser opened")
        camera.pauseLiveView()
        camera.onCardMediaUpdated = { [weak self] in
            DispatchQueue.main.async {
                guard let self = self, self.isViewLoaded, self.view.window != nil, self.presentedViewController == nil else { return }
                self.loadMedia()
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            self?.loadMedia()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed {
            camera.onCardMediaUpdated = nil
            camera.resumeLiveView()
            onDismiss?()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let area = view.bounds.inset(by: view.safeAreaInsets)
        header.frame = CGRect(x: area.minX, y: area.minY + 6, width: area.width, height: 40)
        titleLabel.frame = CGRect(x: 14, y: 0, width: area.width - 180, height: 40)
        closeButton.frame = CGRect(x: area.width - 78, y: 3, width: 66, height: 34)
        refreshButton.frame = CGRect(x: area.width - 160, y: 3, width: 76, height: 34)

        segment.frame = CGRect(x: area.minX + 12, y: header.frame.maxY + 8, width: area.width - 24, height: 32)
        progressBar.frame = CGRect(x: area.minX + 12, y: segment.frame.maxY + 6, width: area.width - 24, height: 4)
        let listTop = progressBar.frame.maxY + 6
        collection.frame = CGRect(x: area.minX, y: listTop, width: area.width, height: area.maxY - listTop)
        messageLabel.frame = CGRect(x: area.minX + 24, y: listTop + 40, width: area.width - 48, height: 60)
        spinner.center = CGPoint(x: area.midX, y: messageLabel.frame.maxY + 24)
    }

    private func loadMedia() {
        messageLabel.isHidden = false
        messageLabel.text = "Scanning camera card…"
        spinner.startAnimating()
        camera.listCardMedia { [weak self] items, note in
            DispatchQueue.main.async {
                guard let self = self else { return }
            self.spinner.stopAnimating()
            self.allItems = items
            self.applyFilter()
            if items.isEmpty {
                self.messageLabel.isHidden = false
                self.messageLabel.text = note ?? "No photos or video clips found."
            } else {
                self.messageLabel.isHidden = true
            }
                DebugLog.shared.add("CARD loaded \(items.count) items note=\(note ?? "ok")")
            }
        }
    }

    @objc private func filterChanged() {
        filterIndex = segment.selectedSegmentIndex
        applyFilter()
    }

    private func applyFilter() {
        switch filterIndex {
        case 1: filteredItems = allItems.filter { !$0.isVideo }
        case 2: filteredItems = allItems.filter { $0.isVideo }
        default: filteredItems = allItems
        }
        messageLabel.isHidden = !filteredItems.isEmpty
        if filteredItems.isEmpty && !allItems.isEmpty {
            messageLabel.text = "No matching items in this filter."
        }
        collection.reloadData()
    }

    // MARK: Collection Data Source
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        return filteredItems.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: MediaCell.reuseId, for: indexPath) as! MediaCell
        let item = filteredItems[indexPath.item]
        cell.configure(with: item, thumbnail: thumbnails[item.id] ?? item.thumbnail)
        if thumbnails[item.id] == nil && item.thumbnail == nil {
            camera.fetchThumbnail(for: item) { [weak self] img in
                DispatchQueue.main.async {
                guard let self = self, let img = img else { return }
                self.thumbnails[item.id] = img
                if let currentIndex = self.filteredItems.firstIndex(where: { $0.id == item.id }) {
                    let ip = IndexPath(item: currentIndex, section: 0)
                    if let visible = self.collection.cellForItem(at: ip) as? MediaCell {
                        visible.setThumbnail(img)
                    }
                }
                }
            }
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        let width = max(collectionView.bounds.width, view.bounds.width, 320)
        let cols: CGFloat = width > 550 ? 4 : 2
        let totalGap = 12 * 2 + 10 * (cols - 1)
        let w = max(60, floor((width - totalGap) / cols))
        return CGSize(width: w, height: max(48, w * 0.78))
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        cell.alpha = 0
        cell.transform = CGAffineTransform(scaleX: 0.85, y: 0.85)
        UIView.animate(withDuration: 0.4, delay: 0.03 * Double(indexPath.item % 8), usingSpringWithDamping: 0.75,
                       initialSpringVelocity: 0.4, options: [.allowUserInteraction], animations: {
            cell.alpha = 1
            cell.transform = .identity
        })
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard indexPath.item >= 0, indexPath.item < filteredItems.count, presentedViewController == nil else { return }
        DebugLog.shared.add("CARD open item #\(indexPath.item): \(filteredItems[indexPath.item].name)")
        present(MediaViewerController(camera: camera, items: filteredItems, index: indexPath.item, thumbs: thumbnails), animated: true)
    }

    private func showAlert(_ title: String, _ message: String) {
        let a = UIAlertController(title: title, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default))
        present(a, animated: true)
    }

    private func formatSize(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "Camera card file" }
        let mb = Double(bytes) / 1_048_576.0
        return mb >= 1000 ? String(format: "%.2f GB", mb / 1024.0) : String(format: "%.1f MB", mb)
    }
}

private final class MediaCell: UICollectionViewCell {
    static let reuseId = "MediaCell"
    private let thumb = UIImageView()
    private let badge = UILabel()
    private let nameLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(white: 0.11, alpha: 1)
        layer.cornerRadius = 12
        layer.borderWidth = 1
        layer.borderColor = UIColor(white: 1, alpha: 0.12).cgColor
        clipsToBounds = true
        if #available(iOS 13.0, *) { layer.cornerCurve = .continuous }

        thumb.contentMode = .scaleAspectFill
        thumb.clipsToBounds = true
        thumb.backgroundColor = UIColor(white: 0.18, alpha: 1)

        badge.font = UIFont.systemFont(ofSize: 9.5, weight: .bold)
        badge.textColor = .white
        badge.textAlignment = .center
        badge.layer.cornerRadius = 5
        badge.clipsToBounds = true

        nameLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        nameLabel.textColor = .white
        nameLabel.backgroundColor = UIColor(white: 0, alpha: 0.65)
        nameLabel.textAlignment = .center

        contentView.addSubview(thumb)
        contentView.addSubview(badge)
        contentView.addSubview(nameLabel)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        thumb.frame = contentView.bounds
        badge.frame = CGRect(x: 6, y: 6, width: 46, height: 18)
        nameLabel.frame = CGRect(x: 0, y: contentView.bounds.height - 22, width: contentView.bounds.width, height: 22)
    }

    func configure(with item: CardMediaItem, thumbnail: UIImage?) {
        thumb.image = thumbnail
        nameLabel.text = item.name
        badge.text = item.isVideo ? "▶ VIDEO" : "PHOTO"
        badge.backgroundColor = item.isVideo
            ? UIColor(red: 1.0, green: 0.62, blue: 0.16, alpha: 0.95)
            : UIColor(white: 0, alpha: 0.7)
        badge.textColor = item.isVideo ? .black : .white
    }

    func setThumbnail(_ img: UIImage) {
        UIView.transition(with: thumb, duration: 0.18, options: .transitionCrossDissolve, animations: {
            self.thumb.image = img
        }, completion: nil)
    }
}
