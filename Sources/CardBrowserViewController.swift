import Photos
import UIKit

final class CardBrowserViewController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout, UIDocumentPickerDelegate {
    private let camera: Camera
    private var allItems: [CardMediaItem] = []
    private var filteredItems: [CardMediaItem] = []
    private var thumbnails: [String: UIImage] = [:]
    private var filterIndex = 0 // 0 all, 1 photo, 2 video
    private var selectionMode = false
    private var selectedIDs = Set<String>()
    private var batchItems: [CardMediaItem] = []
    private var batchURLs: [URL] = []
    private var batchErrors: [String] = []
    private var batchIndex = 0
    private var batchTotalBytes: Int64 = 1
    private var batchCompletedBytes: Int64 = 0
    private var batchActive = false
    private var batchStopRequested = false
    private var pausedLiveViewForBrowser = false

    /// Supplied by the live monitor so browsing does not stop the feed during recording.
    var isRecordingProvider: (() -> Bool)?

    private let header = UIView()
    private let titleLabel = UILabel()
    private let closeButton = ActionButton("CLOSE") {}
    private let refreshButton = ActionButton("REFRESH") {}
    private let selectButton = ActionButton("SELECT") {}
    private let downloadButton = ActionButton("DOWNLOAD") {}
    private let selectionLabel = UILabel()
    private let segment = UISegmentedControl(items: ["ALL", "PHOTOS", "VIDEOS"])
    private let messageLabel = UILabel()
    private let spinner: UIActivityIndicatorView = {
        let s: UIActivityIndicatorView
        if #available(iOS 13.0, *) { s = UIActivityIndicatorView(style: .medium) }
        else { s = UIActivityIndicatorView(style: .white) }
        s.color = .white
        return s
    }()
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
        view.backgroundColor = R8Theme.canvas

        titleLabel.text = "CARD BROWSER"
        titleLabel.font = UIFont.systemFont(ofSize: 15, weight: .bold)
        titleLabel.textColor = R8Theme.textPrimary

        closeButton.accessibilityLabel = "Close card browser"
        refreshButton.accessibilityLabel = "Refresh card media"
        segment.accessibilityLabel = "Filter media type"
        closeButton.onTap = { [weak self] in
            guard let self = self else { return }
            if self.batchActive {
                self.batchStopRequested = true
                self.messageLabel.text = "Stopping after the current file finishes…"
                self.downloadButton.setTitle("STOPPING…", for: .normal)
                self.camera.stopCardMediaDownloadAfterCurrentFile()
                return
            }
            self.dismiss(animated: true) { self.onDismiss?() }
        }
        refreshButton.onTap = { [weak self] in
            guard let self = self, !self.batchActive else { return }
            self.loadMedia()
        }
        selectButton.onTap = { [weak self] in self?.toggleSelectionMode() }
        downloadButton.onTap = { [weak self] in self?.downloadSelectionOrStop() }

        segment.selectedSegmentIndex = 0
        R8Theme.styleSegment(segment)
        segment.addTarget(self, action: #selector(filterChanged), for: .valueChanged)

        messageLabel.font = UIFont.systemFont(ofSize: 13, weight: .medium)
        messageLabel.textColor = UIColor(white: 0.72, alpha: 1)
        messageLabel.textAlignment = .center
        messageLabel.numberOfLines = 2
        messageLabel.text = "Loading camera card…"

        progressBar.trackTintColor = UIColor(white: 0.2, alpha: 1)
        progressBar.progressTintColor = R8Theme.amber
        progressBar.isHidden = true

        selectionLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        selectionLabel.textColor = R8Theme.textSecondary
        selectionLabel.textAlignment = .right
        selectButton.titleLabel?.font = UIFont.systemFont(ofSize: 10, weight: .bold)
        downloadButton.titleLabel?.font = UIFont.systemFont(ofSize: 10, weight: .bold)
        downloadButton.backgroundColor = R8Theme.amber
        downloadButton.setTitleColor(.black, for: .normal)
        downloadButton.isHidden = true
        selectionLabel.isHidden = true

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
        [header, segment, selectButton, downloadButton, selectionLabel,
         progressBar, messageLabel, spinner, collection].forEach { view.addSubview($0) }

        DebugLog.shared.add("CARD browser opened")
        pausedLiveViewForBrowser = !(isRecordingProvider?() ?? false)
        if pausedLiveViewForBrowser { camera.pauseLiveView() }
        if isRecordingProvider?() == true {
            messageLabel.text = "Recording continues · existing card files can be exported"
        }
        camera.onCardMediaUpdated = { [weak self] in
            DispatchQueue.main.async {
                guard let self = self, self.isViewLoaded, self.view.window != nil,
                      self.presentedViewController == nil, !self.batchActive else { return }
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
            camera.setCardTransferActive(false)
            if pausedLiveViewForBrowser { camera.resumeLiveView() }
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
        let selectionY = segment.frame.maxY + 7
        selectButton.frame = CGRect(x: area.minX + 12, y: selectionY, width: 72, height: 30)
        downloadButton.frame = CGRect(x: area.minX + 90, y: selectionY, width: 112, height: 30)
        selectionLabel.frame = CGRect(x: area.minX + 210, y: selectionY, width: max(40, area.width - 222), height: 30)
        progressBar.frame = CGRect(x: area.minX + 12, y: selectionY + 34, width: area.width - 24, height: 4)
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
            self.selectedIDs.formIntersection(Set(items.map { $0.id }))
            self.applyFilter()
            self.updateSelectionControls()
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
        cell.configure(with: item, thumbnail: thumbnails[item.id] ?? item.thumbnail,
                       selected: selectionMode && selectedIDs.contains(item.id))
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
        let item = filteredItems[indexPath.item]
        if selectionMode {
            if selectedIDs.contains(item.id) { selectedIDs.remove(item.id) }
            else { selectedIDs.insert(item.id) }
            collectionView.deselectItem(at: indexPath, animated: false)
            (collectionView.cellForItem(at: indexPath) as? MediaCell)?.setSelectedVisual(selectedIDs.contains(item.id))
            updateSelectionControls()
            return
        }
        DebugLog.shared.add("CARD open item #\(indexPath.item): \(item.name)")
        present(MediaViewerController(camera: camera, items: filteredItems, index: indexPath.item, thumbs: thumbnails), animated: true)
    }

    private func toggleSelectionMode() {
        guard !batchActive else { return }
        selectionMode.toggle()
        selectedIDs.removeAll()
        collection.reloadData()
        updateSelectionControls()
    }

    private func updateSelectionControls() {
        selectButton.setTitle(selectionMode ? "DONE" : "SELECT", for: .normal)
        downloadButton.isHidden = !selectionMode
        selectionLabel.isHidden = !selectionMode
        selectionLabel.text = "\(selectedIDs.count) selected"
        downloadButton.setTitle("EXPORT \(selectedIDs.count)", for: .normal)
        downloadButton.isEnabled = !selectedIDs.isEmpty && !batchActive
        selectButton.isEnabled = !batchActive
    }

    private func downloadSelectionOrStop() {
        if batchActive {
            batchStopRequested = true
            downloadButton.setTitle("STOPPING…", for: .normal)
            messageLabel.isHidden = false
            messageLabel.text = "Stopping after the current file finishes…"
            camera.stopCardMediaDownloadAfterCurrentFile()
            return
        }
        let selected = allItems.filter { selectedIDs.contains($0.id) }
        guard !selected.isEmpty else { return }

        if isRecordingProvider?() == true {
            let warning = UIAlertController(
                title: "Export while recording?",
                message: "The R8 is recording. Only files already finalized on the card are safe to export; the active clip may not appear until recording stops. File export shares the USB/PTP connection, so the live monitor will slow to about 8 fps during transfer. Continue with the selected files?",
                preferredStyle: .alert
            )
            warning.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            warning.addAction(UIAlertAction(title: "Export", style: .default) { [weak self] _ in
                self?.startBatchDownload(selected)
            })
            present(warning, animated: true)
        } else {
            startBatchDownload(selected)
        }
    }

    private func startBatchDownload(_ selected: [CardMediaItem]) {
        guard !selected.isEmpty, !batchActive else { return }
        batchItems = selected
        batchURLs.removeAll()
        batchErrors.removeAll()
        batchIndex = 0
        batchTotalBytes = max(1, selected.reduce(Int64(0)) { $0 + max(1, $1.sizeBytes) })
        batchCompletedBytes = 0
        batchStopRequested = false
        batchActive = true
        collection.isUserInteractionEnabled = false
        progressBar.isHidden = false
        progressBar.progress = 0
        downloadButton.isEnabled = true
        downloadButton.setTitle("STOP AFTER FILE", for: .normal)
        selectButton.isEnabled = false
        camera.setCardTransferActive(true)
        if isRecordingProvider?() == true {
            messageLabel.text = "Recording continues · USB export running · live view reduced"
        }
        downloadNextItem()
    }

    private func updateBatchProgress(for item: CardMediaItem, fraction: Double) {
        let safeFraction = max(0, min(1, fraction))
        let itemBytes = max(1, item.sizeBytes)
        let currentBytes = batchCompletedBytes + Int64(Double(itemBytes) * safeFraction)
        let ratio = min(1.0, Double(currentBytes) / Double(batchTotalBytes))
        progressBar.progress = Float(ratio)
        let percent = Int((ratio * 100).rounded())
        messageLabel.isHidden = false
        messageLabel.text = "Exporting \(batchIndex + 1)/\(batchItems.count) · \(percent)%\n\(item.name)"
    }

    private func downloadNextItem() {
        guard batchActive else { return }
        if batchStopRequested || batchIndex >= batchItems.count {
            finishBatchDownload()
            return
        }
        let item = batchItems[batchIndex]
        updateBatchProgress(for: item, fraction: 0)
        camera.downloadCardMedia(item, progress: { [weak self] fraction in
            DispatchQueue.main.async {
                guard let self = self, self.batchActive else { return }
                self.updateBatchProgress(for: item, fraction: fraction)
            }
        }) { [weak self] url, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if let url = url {
                    self.batchURLs.append(url)
                    self.batchCompletedBytes += max(1, item.sizeBytes)
                } else {
                    if !self.batchStopRequested {
                        self.batchErrors.append("\(item.name): \(error ?? "Download failed")")
                    }
                }
                self.batchIndex += 1
                if self.batchStopRequested || self.batchIndex >= self.batchItems.count {
                    self.finishBatchDownload()
                } else {
                    self.downloadNextItem()
                }
            }
        }
    }

    private func finishBatchDownload() {
        camera.setCardTransferActive(false)
        batchActive = false
        collection.isUserInteractionEnabled = true
        selectButton.isEnabled = true
        downloadButton.isEnabled = !selectedIDs.isEmpty
        downloadButton.setTitle("EXPORT \(selectedIDs.count)", for: .normal)
        let total = batchItems.count
        let completed = batchURLs.count
        let suffix = batchStopRequested ? "stopped" : "complete"
        messageLabel.isHidden = false
        messageLabel.text = "USB export \(suffix): \(completed)/\(total) files downloaded."
        progressBar.progress = Float(min(1.0, Double(batchCompletedBytes) / Double(batchTotalBytes)))
        DebugLog.shared.add("CARD USB export \(completed)/\(total), errors=\(batchErrors.count), stopped=\(batchStopRequested)")

        guard view.window != nil else { return }
        if !batchURLs.isEmpty {
            if #available(iOS 14.0, *) {
                let picker = UIDocumentPickerViewController(forExporting: batchURLs, asCopy: true)
                picker.delegate = self
                present(picker, animated: true)
            } else {
                let activity = UIActivityViewController(activityItems: batchURLs, applicationActivities: nil)
                activity.popoverPresentationController?.sourceView = downloadButton
                activity.popoverPresentationController?.sourceRect = downloadButton.bounds
                present(activity, animated: true)
            }
        } else if !batchErrors.isEmpty {
            showAlert("USB Export", batchErrors.prefix(4).joined(separator: "\n"))
        } else {
            showAlert("USB Export", "No files were exported.")
        }
        updateSelectionControls()
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        messageLabel.text = "Exported \(urls.count) item(s) to Files."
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
    private var baseName = ""

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = R8Theme.surface
        layer.cornerRadius = 12
        layer.borderWidth = 1
        layer.borderColor = R8Theme.border.cgColor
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

    func configure(with item: CardMediaItem, thumbnail: UIImage?, selected: Bool) {
        thumb.image = thumbnail
        baseName = item.name
        nameLabel.text = item.name
        badge.text = item.isVideo ? "▶ VIDEO" : "PHOTO"
        badge.backgroundColor = item.isVideo
            ? R8Theme.amber.withAlphaComponent(0.95)
            : UIColor(white: 0, alpha: 0.7)
        badge.textColor = item.isVideo ? .black : .white
        setSelectedVisual(selected)
    }

    func setSelectedVisual(_ selected: Bool) {
        layer.borderColor = (selected ? R8Theme.amber : R8Theme.border).cgColor
        layer.borderWidth = selected ? 2 : 1
        nameLabel.text = selected ? "✓  \(baseName)" : baseName
    }

    func setThumbnail(_ img: UIImage) {
        UIView.transition(with: thumb, duration: 0.18, options: .transitionCrossDissolve, animations: {
            self.thumb.image = img
        }, completion: nil)
    }
}
