import UIKit

enum VideoSystem: String, CaseIterable {
    case ntsc = "NTSC"
    case pal = "PAL"

    var frameRates: [String] {
        switch self {
        case .ntsc:
            return ["4K 24p", "4K 30p", "4K 60p", "FHD 24p", "FHD 30p", "FHD 60p", "FHD 120p", "FHD 180p"]
        case .pal:
            return ["4K 25p", "4K 50p", "FHD 25p", "FHD 50p", "FHD 100p", "FHD 150p"]
        }
    }
}

enum Setting: String, CaseIterable, Codable {
    case iso, shutter, aperture, wb, kelvin, ev, framerate, stabilization, driveMode, meteringMode, afOperation, pictureStyle
    case colorSpace, wbAdjustA, wbAdjustB, autoPowerOff, imageFormat, afMethod, continuousAF
    case highISONR, autoLightingOptimization, aspectRatio, aeb, movieServoAF

    static let quickAccessCases: [Setting] = [
        .iso, .shutter, .aperture, .wb, .kelvin, .ev, .framerate,
        .stabilization, .driveMode, .meteringMode, .afOperation, .pictureStyle
    ]

    var title: String {
        switch self {
        case .iso: return "ISO"
        case .shutter: return "SHUTTER"
        case .aperture: return "IRIS"
        case .wb: return "WB"
        case .kelvin: return "KELVIN"
        case .ev: return "EV"
        case .framerate: return "FPS"
        case .stabilization: return "IS"
        case .driveMode: return "DRIVE"
        case .meteringMode: return "METER"
        case .afOperation: return "AF OP"
        case .pictureStyle: return "STYLE"
        case .colorSpace: return "COLOR"
        case .wbAdjustA: return "WB A"
        case .wbAdjustB: return "WB B"
        case .autoPowerOff: return "POWER"
        case .imageFormat: return "IMAGE"
        case .afMethod: return "AF AREA"
        case .continuousAF: return "CONT AF"
        case .highISONR: return "HIGH ISO NR"
        case .autoLightingOptimization: return "ALO"
        case .aspectRatio: return "ASPECT"
        case .aeb: return "AEB"
        case .movieServoAF: return "MOVIE AF"
        }
    }
}

struct SettingState {
    var current: String
    var options: [String]
}

struct CardMediaItem {
    let id: String
    let name: String
    let path: String
    let isVideo: Bool
    let sizeBytes: Int64
    let createdAt: Date?
    var thumbnail: UIImage?
}

struct CameraTelemetry {
    var batteryPercent: Int?
    var batteryLevelText: String?
    var remainingShots: Int?
    var lens: String?
    var liveViewFPS: Double? = nil
    var uniqueLiveViewFPS: Double? = nil
    var transferMilliseconds: Double? = nil
    var overheatWarning: Bool = false
}

extension CameraDelegate {
    func cameraLinkLost() {}
}

protocol CameraDelegate: AnyObject {
    /// The cable or connection dropped; the camera object keeps waiting for it to return.
    func cameraLinkLost()
    func cameraStatus(_ text: String)
    func cameraFrame(_ jpeg: Data)
    func cameraSetting(_ setting: Setting, _ state: SettingState)
    func cameraRecording(_ on: Bool)
    func cameraTelemetry(_ telemetry: CameraTelemetry)
    func cameraAFBox(_ rect: CGRect)
    /// Stills/movie switch, shutter type or video format changed.
    func cameraModeChanged()
}

extension CameraDelegate {
    func cameraTelemetry(_ telemetry: CameraTelemetry) {}
    func cameraAFBox(_ rect: CGRect) {}
    func cameraModeChanged() {}
}

/// All methods and callbacks run on the main queue.
protocol Camera: AnyObject {
    var delegate: CameraDelegate? { get set }
    var onCardMediaUpdated: (() -> Void)? { get set }
    func connect()
    func disconnect()
    func set(_ setting: Setting, to option: String)
    func setRecording(_ on: Bool)
    func takePhoto()
    func autofocus()
    /// Normalized coordinate in (0...1, 0...1) within the displayed image frame.
    func autofocus(at point: CGPoint)
    /// Negative is nearer, positive is farther; magnitude 1...3.
    func focus(step: Int)
    func setCameraZoom(level: Int)
    func setVideoSystem(_ system: VideoSystem)
    func pauseLiveView()
    func resumeLiveView()
    func listCardMedia(_ done: @escaping ([CardMediaItem], String?) -> Void)
    func fetchThumbnail(for item: CardMediaItem, done: @escaping (UIImage?) -> Void)
    func downloadCardMedia(_ item: CardMediaItem,
                           progress: @escaping (Double) -> Void,
                           done: @escaping (URL?, String?) -> Void)
    /// Lowers live-view polling while ImageCaptureCore is moving a file over USB.
    func setCardTransferActive(_ active: Bool)
    /// Stops the export queue after the current iOS ImageCaptureCore file download completes.
    func stopCardMediaDownloadAfterCurrentFile()
}

extension Camera {
    func autofocus(at point: CGPoint) { autofocus() }
    func setCameraZoom(level: Int) {}
    func setVideoSystem(_ system: VideoSystem) {}
    func pauseLiveView() {}
    func resumeLiveView() {}
    func listCardMedia(_ done: @escaping ([CardMediaItem], String?) -> Void) {
        done([], "Card browser is not supported on this connection.")
    }
    func fetchThumbnail(for item: CardMediaItem, done: @escaping (UIImage?) -> Void) {
        done(item.thumbnail)
    }
    func downloadCardMedia(_ item: CardMediaItem,
                           progress: @escaping (Double) -> Void,
                           done: @escaping (URL?, String?) -> Void) {
        done(nil, "Downloads are not supported on this connection.")
    }
    func setCardTransferActive(_ active: Bool) {}
    func stopCardMediaDownloadAfterCurrentFile() {}
}

/// Moving test picture, so every tool can be tried without a camera.
final class DemoCamera: Camera {
    weak var delegate: CameraDelegate?
    var onCardMediaUpdated: (() -> Void)?
    private var timer: Timer?
    private var t: CGFloat = 0
    private var paused = false
    private var recording = false
    private var states: [Setting: SettingState] = [
        .iso: SettingState(current: "400", options: ["100", "200", "400", "800", "1600", "3200", "6400"]),
        .shutter: SettingState(current: "1/50", options: ["1/25", "1/50", "1/100", "1/125", "1/200", "1/500"]),
        .aperture: SettingState(current: "f/4", options: ["f/1.8", "f/2.8", "f/4", "f/5.6", "f/8", "f/11"]),
        .wb: SettingState(current: "Auto", options: ["Auto", "Daylight", "Cloudy", "Tungsten", "Kelvin"]),
        .kelvin: SettingState(current: "5600K", options: ["3200K", "4300K", "5600K", "6500K"]),
        .ev: SettingState(current: "+0.0", options: ["-2.0", "-1.0", "-0.3", "+0.0", "+0.3", "+1.0", "+2.0"]),
        .framerate: SettingState(current: "4K 24p", options: VideoSystem.ntsc.frameRates),
        .stabilization: SettingState(current: "ON", options: ["OFF", "ON", "ENH"]),
        .driveMode: SettingState(current: "Single", options: ["Single", "High+", "High", "Low", "Self 10s", "Self 2s"]),
        .meteringMode: SettingState(current: "Eval", options: ["Eval", "Partial", "Spot", "Center"]),
        .afOperation: SettingState(current: "One-Shot", options: ["One-Shot", "AI Focus", "AI Servo"]),
        .pictureStyle: SettingState(current: "Standard", options: ["Standard", "Portrait", "Landscape", "Fine Detail", "Neutral", "Faithful", "Monochrome", "Auto"])
    ]
    private var videoSystem: VideoSystem = .ntsc

    func connect() {
        recording = false
        delegate?.cameraRecording(false)
        delegate?.cameraStatus("Demo mode")
        for (k, v) in states { delegate?.cameraSetting(k, v) }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20.0, repeats: true) { [weak self] _ in self?.tick() }
    }

    func disconnect() {
        timer?.invalidate()
        timer = nil
    }

    func pauseLiveView() { paused = true }
    func resumeLiveView() { paused = false }

    private func tick() {
        guard !paused else { return }
        t += 3
        let size = CGSize(width: 960, height: 640)
        UIGraphicsBeginImageContextWithOptions(size, true, 1)
        defer { UIGraphicsEndImageContext() }
        for i in 0..<32 {
            UIColor(white: CGFloat(i) / 31, alpha: 1).setFill()
            UIRectFill(CGRect(x: i * 30, y: 420, width: 30, height: 220))
        }
        let colors: [UIColor] = [.red, .yellow, .green, .cyan, .blue, .magenta]
        for (i, c) in colors.enumerated() {
            c.setFill()
            UIRectFill(CGRect(x: i * 160, y: 0, width: 160, height: 180))
        }
        UIColor(white: 0.22, alpha: 1).setFill()
        UIRectFill(CGRect(x: 0, y: 180, width: 960, height: 240))
        UIColor.white.setFill()
        UIBezierPath(ovalIn: CGRect(x: t.truncatingRemainder(dividingBy: 800), y: 230, width: 150, height: 150)).fill()
        if let img = UIGraphicsGetImageFromCurrentImageContext(), let d = img.jpegData(compressionQuality: 0.8) {
            delegate?.cameraFrame(d)
        }
    }

    func set(_ setting: Setting, to option: String) {
        states[setting]?.current = option
        if let s = states[setting] { delegate?.cameraSetting(setting, s) }
        delegate?.cameraStatus("Demo: \(setting.title) → \(option)")
    }

    func setRecording(_ on: Bool) {
        recording = on
        delegate?.cameraRecording(on)
        delegate?.cameraStatus(on ? "Demo: recording started" : "Demo: recording stopped")
    }

    func takePhoto() { delegate?.cameraStatus("Demo: photo captured") }
    func autofocus() { delegate?.cameraStatus("Demo: AF") }
    func autofocus(at point: CGPoint) {
        delegate?.cameraStatus(String(format: "Demo: Touch AF (%d%%, %d%%)", Int(point.x * 100), Int(point.y * 100)))
    }
    func focus(step: Int) { delegate?.cameraStatus("Demo: focus \(step > 0 ? "+\(step)" : "\(step)")") }
    func setCameraZoom(level: Int) { delegate?.cameraStatus("Demo: Camera Zoom \(level)x") }
    func setVideoSystem(_ system: VideoSystem) {
        videoSystem = system
        let rates = system.frameRates
        let current = rates.first ?? "4K 24p"
        states[.framerate] = SettingState(current: current, options: rates)
        if let st = states[.framerate] { delegate?.cameraSetting(.framerate, st) }
        delegate?.cameraStatus("Demo: Video system \(system.rawValue)")
    }

    func listCardMedia(_ done: @escaping ([CardMediaItem], String?) -> Void) {
        let now = Date()
        let items: [CardMediaItem] = [
            CardMediaItem(id: "demo-1", name: "IMG_0421.JPG", path: "100CANON/IMG_0421.JPG", isVideo: false, sizeBytes: 7_420_000, createdAt: now.addingTimeInterval(-3600), thumbnail: DemoCamera.sampleThumb(color: UIColor(red: 0.90, green: 0.45, blue: 0.25, alpha: 1), label: "JPG")),
            CardMediaItem(id: "demo-2", name: "MVI_0422.MP4", path: "100CANON/MVI_0422.MP4", isVideo: true, sizeBytes: 184_500_000, createdAt: now.addingTimeInterval(-2400), thumbnail: DemoCamera.sampleThumb(color: UIColor(red: 0.20, green: 0.55, blue: 0.85, alpha: 1), label: "4K 24p")),
            CardMediaItem(id: "demo-3", name: "IMG_0423.JPG", path: "100CANON/IMG_0423.JPG", isVideo: false, sizeBytes: 8_110_000, createdAt: now.addingTimeInterval(-1200), thumbnail: DemoCamera.sampleThumb(color: UIColor(red: 0.25, green: 0.68, blue: 0.45, alpha: 1), label: "JPG")),
            CardMediaItem(id: "demo-4", name: "MVI_0424.MP4", path: "100CANON/MVI_0424.MP4", isVideo: true, sizeBytes: 312_000_000, createdAt: now.addingTimeInterval(-300), thumbnail: DemoCamera.sampleThumb(color: UIColor(red: 0.55, green: 0.35, blue: 0.78, alpha: 1), label: "C-Log3"))
        ]
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { done(items, nil) }
    }

    func downloadCardMedia(_ item: CardMediaItem,
                           progress: @escaping (Double) -> Void,
                           done: @escaping (URL?, String?) -> Void) {
        progress(0.4)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            progress(1.0)
            if item.isVideo {
                done(nil, "Demo mode: connect over USB or Wi-Fi to download real video clips.")
                return
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(item.name)
            if let img = DemoCamera.sampleThumb(color: UIColor(red: 0.9, green: 0.45, blue: 0.25, alpha: 1), label: item.name, size: CGSize(width: 1280, height: 853)),
               let data = img.jpegData(compressionQuality: 0.9) {
                try? data.write(to: url)
                done(url, nil)
            } else {
                done(nil, "Could not generate demo image.")
            }
        }
    }

    private static func sampleThumb(color: UIColor, label: String, size: CGSize = CGSize(width: 320, height: 213)) -> UIImage? {
        UIGraphicsBeginImageContextWithOptions(size, true, 1)
        defer { UIGraphicsEndImageContext() }
        color.setFill()
        UIRectFill(CGRect(origin: .zero, size: size))
        UIColor(white: 0, alpha: 0.25).setFill()
        UIRectFill(CGRect(x: 0, y: size.height * 0.65, width: size.width, height: size.height * 0.35))
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.boldSystemFont(ofSize: size.width * 0.1),
            .foregroundColor: UIColor.white
        ]
        let text = label as NSString
        let tSize = text.size(withAttributes: attrs)
        text.draw(at: CGPoint(x: (size.width - tSize.width) / 2, y: (size.height - tSize.height) / 2), withAttributes: attrs)
        return UIGraphicsGetImageFromCurrentImageContext()
    }
}
