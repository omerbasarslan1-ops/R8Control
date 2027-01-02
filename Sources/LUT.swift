import CoreImage
import Foundation
import UIKit

struct CubeLUT {
    let name: String
    let dimension: Int
    /// BGRA/RGBA float cube data (size = dimension^3 * 4 floats) for CIColorCubeWithColorSpace.
    let data: Data
    let isBuiltIn: Bool
}

final class LUTManager {
    static let shared = LUTManager()

    private let context: CIContext
    private let colorSpace = CGColorSpaceCreateDeviceRGB()
    private let stateLock = NSLock()
    private let renderLock = NSLock()
    private var _availableLUTs: [String] = []
    private var cache: [String: CubeLUT] = [:]

    var availableLUTs: [String] {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _availableLUTs
    }

    static let offName = "OFF"
    static let clog3BuiltInName = "C-Log3→709"
    static let clog3CinemaGamutName = "C-Log3 CG→709"
    static let cleanNeutralName = "Clean Neutral"
    static let tealOrangeName = "Teal & Orange"
    static let warmFilmName = "Warm Film"
    static let moodyGreenName = "Moody Green"
    static let bwContrastName = "B&W Contrast"
    static let builtInNames = [offName, clog3BuiltInName, clog3CinemaGamutName, cleanNeutralName, tealOrangeName, warmFilmName, moodyGreenName, bwContrastName]

    private init() {
        context = CIContext(options: [.useSoftwareRenderer: false])
        reloadList()
    }

    private var directory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("LUTs", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    func reloadList() {
        var names = Self.builtInNames
        if let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            let files = urls
                .filter { $0.pathExtension.lowercased() == "cube" }
                .map { $0.deletingPathExtension().lastPathComponent }
                .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            names.append(contentsOf: files)
        }
        stateLock.lock()
        _availableLUTs = names
        stateLock.unlock()
    }

    func isCustomLUT(_ name: String) -> Bool {
        return !Self.builtInNames.contains(name)
    }

    func importCube(from sourceURL: URL) -> Result<String, Error> {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }\n
        do {
            let content = try String(contentsOf: sourceURL, encoding: .utf8)
            let baseName = sourceURL.deletingPathExtension().lastPathComponent
            let safeName = baseName.isEmpty ? "ImportedLUT" : baseName
            let parsed = try Self.parseCube(content, name: safeName)
            let dest = directory.appendingPathComponent("\(safeName).cube")
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try content.write(to: dest, atomically: true, encoding: .utf8)
            stateLock.lock()
            cache[safeName] = parsed
            stateLock.unlock()
            reloadList()
            return .success(safeName)
        } catch {
            return .failure(error)
        }
    }

    func deleteCustomLUT(named name: String) {
        guard isCustomLUT(name) else { return }
        let dest = directory.appendingPathComponent("\(name).cube")
        try? FileManager.default.removeItem(at: dest)
        stateLock.lock()
        cache.removeValue(forKey: name)
        stateLock.unlock()
        reloadList()
    }

    func loadLUT(named name: String) -> CubeLUT? {
        if name == Self.offName { return nil }
        stateLock.lock()
        if let cached = cache[name] {
            stateLock.unlock()
            return cached
        }
        stateLock.unlock()

        let loaded: CubeLUT?
        if Self.builtInNames.contains(name) && name != Self.offName {
            loaded = (name == Self.clog3BuiltInName || name == Self.clog3CinemaGamutName)
                ? Self.makeBuiltInCLog3To709(cinemaGamut: name == Self.clog3CinemaGamutName)
                : Self.makeStylizedLUT(name: name)
        } else {
            let url = directory.appendingPathComponent("\(name).cube")
            if let text = try? String(contentsOf: url, encoding: .utf8),
               let parsed = try? Self.parseCube(text, name: name) {
                loaded = parsed
            } else {
                loaded = nil
            }
        }

        if let lut = loaded {
            stateLock.lock()
            cache[name] = lut
            stateLock.unlock()
        }
        return loaded
    }

    /// Applies the selected 3D LUT with 0...1 intensity using Core Image's hardware-accelerated color cube.
    func apply(_ image: CGImage, lutName: String, intensity: Float) -> CGImage {
        let clamped = max(0, min(1, intensity))
        guard clamped > 0.001, let lut = loadLUT(named: lutName) else { return image }
        let expectedBytes = lut.dimension * lut.dimension * lut.dimension * 4 * MemoryLayout<Float>.size
        guard lut.dimension >= 2, lut.dimension <= 64, lut.data.count == expectedBytes else { return image }

        renderLock.lock()
        defer { renderLock.unlock() }

        let baseCI = CIImage(cgImage: image)
        guard !baseCI.extent.isEmpty,
              let filter = CIFilter(name: "CIColorCubeWithColorSpace") else { return image }
        filter.setValue(lut.dimension, forKey: "inputCubeDimension")
        filter.setValue(lut.data, forKey: "inputCubeData")
        filter.setValue(colorSpace, forKey: "inputColorSpace")
        filter.setValue(baseCI, forKey: kCIInputImageKey)
        guard let cubeOut = filter.outputImage else { return image }

        let finalCI: CIImage
        if clamped < 0.999, let dissolve = CIFilter(name: "CIDissolveTransition") {
            dissolve.setValue(baseCI, forKey: kCIInputImageKey)
            dissolve.setValue(cubeOut, forKey: kCIInputTargetImageKey)
            dissolve.setValue(clamped, forKey: kCIInputTimeKey)
            finalCI = dissolve.outputImage ?? cubeOut
        } else {
            finalCI = cubeOut
        }
        return context.createCGImage(finalCI, from: baseCI.extent) ?? image
    }

    // MARK: Parser
    enum LUTError: LocalizedError {
        case missingSize
        case invalidSize(Int)
        case wrongEntryCount(expected: Int, got: Int)

        var errorDescription: String? {
            switch self {
            case .missingSize: return "Missing LUT_3D_SIZE in .cube file."
            case .invalidSize(let n): return "Unsupported LUT size \(n) (must be 2...64)."
            case .wrongEntryCount(let expected, let got):
                return "Incomplete LUT data (expected \(expected) RGB rows, got \(got))."
            }
        }
    }

    static func parseCube(_ text: String, name: String) throws -> CubeLUT {
        var size = 0
        var domainMin: (Float, Float, Float) = (0, 0, 0)
        var domainMax: (Float, Float, Float) = (1, 1, 1)
        var rgbValues: [Float] = []

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("TITLE") { continue }
            if line.hasPrefix("LUT_3D_SIZE") {
                let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
                if parts.count >= 2, let n = Int(parts[1]) { size = n }
                continue
            }
            if line.hasPrefix("DOMAIN_MIN") {
                let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
                if parts.count >= 4,
                   let r = Float(parts[1]), let g = Float(parts[2]), let b = Float(parts[3]) {
                    domainMin = (r, g, b)
                }
                continue
            }
            if line.hasPrefix("DOMAIN_MAX") {
                let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
                if parts.count >= 4,
                   let r = Float(parts[1]), let g = Float(parts[2]), let b = Float(parts[3]) {
                    domainMax = (r, g, b)
                }
                continue
            }
            if line.hasPrefix("LUT_1D_SIZE") || line.hasPrefix("LUT_1D_INPUT_RANGE") { continue }

            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            if parts.count >= 3,
               let r = Float(parts[0]), let g = Float(parts[1]), let b = Float(parts[2]) {
                let nr = max(0, min(1, (r - domainMin.0) / max(0.0001, domainMax.0 - domainMin.0)))
                let ng = max(0, min(1, (g - domainMin.1) / max(0.0001, domainMax.1 - domainMin.1)))
                let nb = max(0, min(1, (b - domainMin.2) / max(0.0001, domainMax.2 - domainMin.2)))
                rgbValues.append(nr)
                rgbValues.append(ng)
                rgbValues.append(nb)
                rgbValues.append(1.0)
            }
        }

        guard size > 0 else { throw LUTError.missingSize }
        guard size >= 2 && size <= 64 else { throw LUTError.invalidSize(size) }
        let expected = size * size * size
        let got = rgbValues.count / 4
        guard got == expected else { throw LUTError.wrongEntryCount(expected: expected, got: got) }

        let data = rgbValues.withUnsafeBufferPointer { Data(buffer: $0) }
        return CubeLUT(name: name, dimension: size, data: data, isBuiltIn: false)
    }

    // MARK: Built-in Canon C-Log3 -> Rec.709 (official Canon Log 3 curve, neutral BT.709 default)
    private static func makeBuiltInCLog3To709(cinemaGamut: Bool = false) -> CubeLUT {
        let size = 17
        var cube = [Float]()
        cube.reserveCapacity(size * size * size * 4)

        func clog3ToLinear(_ x: Float) -> Float {
            if x < 0.097465473 {
                return -(pow(10.0, (0.12783901 - x) / 0.36726845) - 1.0) / 14.98325
            } else if x <= 0.15277891 {
                return (x - 0.12512219) / 1.9754798
            } else {
                return (pow(10.0, (x - 0.12240537) / 0.36726845) - 1.0) / 14.98325
            }
        }

        func linearToRec709(_ lin: Float) -> Float {
            let v = max(0.0, lin)
            let mapped = v <= 0.8 ? v : (0.8 + (v - 0.8) / (1.0 + (v - 0.8) * 1.4))
            let c = max(0.0, min(1.0, mapped))
            if c < 0.018 { return 4.5 * c }
            return 1.099 * pow(c, 0.45) - 0.099
        }

        for bi in 0..<size {
            for gi in 0..<size {
                for ri in 0..<size {
                    let rIn = Float(ri) / Float(size - 1)
                    let gIn = Float(gi) / Float(size - 1)
                    let bIn = Float(bi) / Float(size - 1)

                    var lr = clog3ToLinear(rIn)
                    var lg = clog3ToLinear(gIn)
                    var lb = clog3ToLinear(bIn)

                    if cinemaGamut {
                        let r709 = 1.24 * lr - 0.18 * lg - 0.06 * lb
                        let g709 = -0.06 * lr + 1.11 * lg - 0.05 * lb
                        let b709 = -0.01 * lr - 0.09 * lg + 1.10 * lb
                        lr = r709; lg = g709; lb = b709
                    }

                    cube.append(linearToRec709(lr))
                    cube.append(linearToRec709(lg))
                    cube.append(linearToRec709(lb))
                    cube.append(1.0)
                }
            }
        }
        let data = cube.withUnsafeBufferPointer { Data(buffer: $0) }
        let label = cinemaGamut ? Self.clog3CinemaGamutName : Self.clog3BuiltInName
        return CubeLUT(name: label, dimension: size, data: data, isBuiltIn: true)
    }
}

// MARK: Procedural Cinematic LUT Generator
extension LUTManager {
    private static func makeStylizedLUT(name: String) -> CubeLUT {
        let size = 17
        var cube: [Float] = []
        cube.reserveCapacity(size * size * size * 4)

        func clamp01(_ v: Float) -> Float { return max(0, min(1, v)) }
        func sCurve(_ x: Float, amount: Float) -> Float {
            let centered = x - 0.5
            return clamp01(x + amount * centered * (1.0 - 4.0 * centered * centered))
        }

        for bi in 0..<size {
            for gi in 0..<size {
                for ri in 0..<size {
                    var r = Float(ri) / Float(size - 1)
                    var g = Float(gi) / Float(size - 1)
                    var b = Float(bi) / Float(size - 1)
                    let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b

                    switch name {
                    case cleanNeutralName:
                        r = sCurve(r, amount: 0.14)
                        g = sCurve(g, amount: 0.14)
                        b = sCurve(b, amount: 0.14)
                    case tealOrangeName:
                        let shadow = max(0, 1.0 - luma * 1.45)
                        let high = max(0, luma - 0.35)
                        r = sCurve(r + high * 0.16 - shadow * 0.09, amount: 0.24)
                        g = sCurve(g + high * 0.03 + shadow * 0.03, amount: 0.22)
                        b = sCurve(b - high * 0.12 + shadow * 0.15, amount: 0.24)
                    case warmFilmName:
                        r = sCurve(r * 1.06 + 0.03, amount: 0.16)
                        g = sCurve(g * 1.01 + 0.01, amount: 0.14)
                        b = sCurve(b * 0.90 + 0.03, amount: 0.12)
                    case moodyGreenName:
                        r = luma + (r - luma) * 0.72
                        g = luma + (g - luma) * 0.80 + 0.025
                        b = luma + (b - luma) * 0.68
                        r = sCurve(r * 0.95, amount: 0.22)
                        g = sCurve(g * 0.98, amount: 0.20)
                        b = sCurve(b * 0.93, amount: 0.22)
                    case bwContrastName:
                        let bw = sCurve(luma, amount: 0.42)
                        r = bw; g = bw; b = bw
                    default:
                        break
                    }

                    cube.append(clamp01(r))
                    cube.append(clamp01(g))
                    cube.append(clamp01(b))
                    cube.append(1.0)
                }
            }
        }
        let data = cube.withUnsafeBufferPointer { Data(buffer: $0) }
        return CubeLUT(name: name, dimension: size, data: data, isBuiltIn: true)
    }

    func thumbnail(for image: CGImage, lutName: String) -> UIImage {
        let out = lutName == Self.offName ? image : apply(image, lutName: lutName, intensity: 1.0)
        return UIImage(cgImage: out)
    }
}

// MARK: Visual LUT Studio Drawer
final class LUTStudioViewController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    private var luts: [String] = []
    private var selectedName: String
    private var intensity: Float
    private var splitEnabled: Bool
    private let sampleImage: CGImage?
    private var thumbCache: [String: UIImage] = [:]
    private let thumbQueue = DispatchQueue(label: "com.r8control.lut.thumbnails", qos: .userInitiated)
    private var pendingThumbs: Set<String> = []

    var onSelect: ((String) -> Void)?
    var onIntensityChange: ((Float) -> Void)?
    var onSplitToggle: ((Bool) -> Void)?
    var onImportTap: (() -> Void)?
    var onDeleteTap: ((String) -> Void)?

    private let header = UIView()
    private let titleLabel = UILabel()
    private let closeBtn = ActionButton("DONE") {}
    private let importBtn = ActionButton("+ .CUBE") {}
    private let splitBtn = ActionButton("A/B SPLIT") {}
    private let deleteBtn = ActionButton("DEL") {}
    private let sliderLabel = UILabel()
    private let slider = UISlider()
    private var collection: UICollectionView!

    private static func downsampleCGImage(_ image: CGImage, maxDimension: Int = 320) -> CGImage? {
        let w = image.width
        let h = image.height
        guard w > 0, h > 0 else { return nil }
        let longest = max(w, h)
        if longest <= maxDimension { return image }
        let scale = CGFloat(maxDimension) / CGFloat(longest)
        let nw = max(1, Int(CGFloat(w) * scale))
        let nh = max(1, Int(CGFloat(h) * scale))
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: nw,
            height: nh,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: nw, height: nh))
        return ctx.makeImage() ?? image
    }

    init(selected: String, intensity: Float, splitEnabled: Bool, sampleImage: CGImage?) {
        self.selectedName = selected
        self.intensity = intensity
        self.splitEnabled = splitEnabled
        self.sampleImage = sampleImage.flatMap { Self.downsampleCGImage($0, maxDimension: 320) }
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = R8Theme.canvas
        LUTManager.shared.reloadList()
        luts = LUTManager.shared.availableLUTs

        titleLabel.text = "LUT STUDIO"
        titleLabel.font = UIFont.systemFont(ofSize: 15, weight: .heavy)
        titleLabel.textColor = .white

        closeBtn.onTap = { [weak self] in self?.dismiss(animated: true) }
        importBtn.onTap = { [weak self] in
            self?.dismiss(animated: true) { self?.onImportTap?() }
        }
        splitBtn.isOn = splitEnabled
        splitBtn.onTap = { [weak self] in
            guard let self = self else { return }
            self.splitEnabled.toggle()
            self.splitBtn.isOn = self.splitEnabled
            self.onSplitToggle?(self.splitEnabled)
        }
        deleteBtn.onTap = { [weak self] in
            guard let self = self, LUTManager.shared.isCustomLUT(self.selectedName) else { return }
            let name = self.selectedName
            self.onDeleteTap?(name)
            LUTManager.shared.reloadList()
            self.luts = LUTManager.shared.availableLUTs
            self.thumbCache.removeValue(forKey: name)
            self.pendingThumbs.remove(name)
            self.selectedName = LUTManager.offName
            self.deleteBtn.isHidden = true
            self.collection.reloadData()
        }
        deleteBtn.isHidden = !LUTManager.shared.isCustomLUT(selectedName)

        sliderLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        sliderLabel.textColor = R8Theme.textPrimary
        sliderLabel.text = "INTENSITY: \(Int(intensity * 100))%"

        slider.minimumValue = 0
        slider.maximumValue = 1
        slider.value = intensity
        slider.minimumTrackTintColor = R8Theme.amber
        slider.addTarget(self, action: #selector(sliderChanged), for: .valueChanged)

        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 10
        layout.minimumLineSpacing = 12
        layout.sectionInset = UIEdgeInsets(top: 10, left: 12, bottom: 16, right: 12)
        collection = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collection.backgroundColor = .clear
        collection.dataSource = self
        collection.delegate = self
        collection.register(LUTCell.self, forCellWithReuseIdentifier: LUTCell.reuseId)

        [titleLabel, splitBtn, importBtn, deleteBtn, closeBtn].forEach { header.addSubview($0) }
        [header, sliderLabel, slider, collection].forEach { view.addSubview($0) }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let area = view.bounds.inset(by: view.safeAreaInsets)
        header.frame = CGRect(x: area.minX, y: area.minY + 8, width: area.width, height: 38)
        closeBtn.frame = CGRect(x: area.width - 66, y: 2, width: 58, height: 34)
        importBtn.frame = CGRect(x: closeBtn.frame.minX - 76, y: 2, width: 70, height: 34)
        splitBtn.frame = CGRect(x: importBtn.frame.minX - 82, y: 2, width: 76, height: 34)
        deleteBtn.frame = CGRect(x: splitBtn.frame.minX - 50, y: 2, width: 44, height: 34)
        titleLabel.frame = CGRect(x: 14, y: 0, width: max(80, deleteBtn.frame.minX - 18), height: 38)

        sliderLabel.frame = CGRect(x: area.minX + 14, y: header.frame.maxY + 10, width: 130, height: 24)
        slider.frame = CGRect(x: sliderLabel.frame.maxX + 8, y: header.frame.maxY + 6, width: max(100, area.width - 166), height: 32)
        collection.frame = CGRect(x: area.minX, y: slider.frame.maxY + 8, width: area.width, height: max(80, area.maxY - slider.frame.maxY - 8))
    }

    @objc private func sliderChanged() {
        intensity = slider.value
        sliderLabel.text = "INTENSITY: \(Int(intensity * 100))%"
        onIntensityChange?(intensity)
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        return luts.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(withReuseIdentifier: LUTCell.reuseId, for: indexPath) as? LUTCell else {
            return UICollectionViewCell()
        }
        guard indexPath.item >= 0, indexPath.item < luts.count else { return cell }
        let name = luts[indexPath.item]
        cell.configure(name: name, selected: name == selectedName, image: thumbCache[name])
        if thumbCache[name] == nil, !pendingThumbs.contains(name), let src = sampleImage {
            pendingThumbs.insert(name)
            thumbQueue.async { [weak self] in
                let small = LUTManager.shared.thumbnail(for: src, lutName: name)
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.pendingThumbs.remove(name)
                    self.thumbCache[name] = small
                    guard let idx = self.luts.firstIndex(of: name),
                          idx < self.collection.numberOfItems(inSection: 0),
                          let visible = self.collection.cellForItem(at: IndexPath(item: idx, section: 0)) as? LUTCell else {
                        return
                    }
                    visible.setPreview(small)
                }
            }
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        let w = max(collectionView.bounds.width, view.bounds.width, 320)
        let cols: CGFloat = w > 550 ? 4 : 2
        let cellW = max(90, floor((w - 24 - 10 * (cols - 1)) / cols))
        return CGSize(width: cellW, height: cellW * 0.68)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard indexPath.item >= 0, indexPath.item < luts.count else { return }
        selectedName = luts[indexPath.item]
        deleteBtn.isHidden = !LUTManager.shared.isCustomLUT(selectedName)
        UISelectionFeedbackGenerator().selectionChanged()
        onSelect?(selectedName)
        for visiblePath in collectionView.indexPathsForVisibleItems {
            guard visiblePath.item >= 0, visiblePath.item < luts.count,
                  let cell = collectionView.cellForItem(at: visiblePath) as? LUTCell else { continue }
            let name = luts[visiblePath.item]
            cell.configure(name: name, selected: name == selectedName, image: thumbCache[name])
        }
    }
}

private final class LUTCell: UICollectionViewCell {
    static let reuseId = "LUTCell"
    private let preview = UIImageView()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = R8Theme.surface
        layer.cornerRadius = 10
        if #available(iOS 13.0, *) { layer.cornerCurve = .continuous }
        layer.borderColor = R8Theme.amber.cgColor
        clipsToBounds = true
        preview.contentMode = .scaleAspectFill
        preview.clipsToBounds = true
        preview.backgroundColor = R8Theme.surfaceElevated
        label.font = UIFont.systemFont(ofSize: 11, weight: .bold)
        label.textColor = .white
        label.backgroundColor = UIColor(white: 0, alpha: 0.65)
        label.textAlignment = .center
        contentView.addSubview(preview)
        contentView.addSubview(label)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        preview.frame = contentView.bounds
        label.frame = CGRect(x: 0, y: contentView.bounds.height - 22, width: contentView.bounds.width, height: 22)
    }

    func configure(name: String, selected: Bool, image: UIImage?) {
        label.text = name
        preview.image = image
        layer.borderColor = (selected ? R8Theme.amber : R8Theme.border).cgColor
        layer.borderWidth = selected ? 2.5 : (1.0 / UIScreen.main.scale)
    }

    func setPreview(_ image: UIImage) {
        preview.image = image
    }
}
