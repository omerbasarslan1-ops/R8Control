import UIKit

enum Setting: String, CaseIterable {
    case iso, shutter, aperture, wb, kelvin, ev, imageStabilization, videoSystem, imageQuality, movieMode
    var title: String {
        switch self {
        case .iso: return "ISO"
        case .shutter: return "SHUTTER"
        case .aperture: return "IRIS"
        case .wb: return "WB"
        case .kelvin: return "KELVIN"
        case .ev: return "EV"
        case .imageStabilization: return "IS"
        case .videoSystem: return "VIDEO\nSYS"
        case .imageQuality: return "QUALITY"
        case .movieMode: return "MOVIE\nMODE"
        }
    }
}

struct SettingState {
    var current: String
    var options: [String]
}

protocol CameraDelegate: AnyObject {
    func cameraStatus(_ text: String)
    func cameraFrame(_ jpeg: Data)
    func cameraSetting(_ setting: Setting, _ state: SettingState)
    func cameraRecording(_ on: Bool)
}

/// All methods and callbacks run on the main queue.
protocol Camera: AnyObject {
    var delegate: CameraDelegate? { get set }
    func connect()
    func disconnect()
    func set(_ setting: Setting, to option: String)
    func setRecording(_ on: Bool)
    func takePhoto()
    func autofocus()
    /// Negative is nearer, positive is farther; magnitude 1...3.
    func focus(step: Int)
}

/// Moving test picture, so every tool can be tried without a camera.
final class DemoCamera: Camera {
    weak var delegate: CameraDelegate?
    private var timer: Timer?
    private var t: CGFloat = 0
    private var states: [Setting: SettingState] = [
        .iso: SettingState(current: "400", options: ["100", "200", "400", "800", "1600", "3200", "6400"]),
        .shutter: SettingState(current: "1/50", options: ["1/25", "1/50", "1/100", "1/200", "1/500"]),
        .aperture: SettingState(current: "f/4", options: ["f/4", "f/5.6", "f/8", "f/11"]),
        .wb: SettingState(current: "Auto", options: ["Auto", "Daylight", "Cloudy", "Tungsten", "Kelvin"]),
        .kelvin: SettingState(current: "5600K", options: ["3200K", "4300K", "5600K", "6500K"]),
        .imageStabilization: SettingState(current: "OFF", options: ["OFF", "ON"]),
        .videoSystem: SettingState(current: "NTSC", options: ["NTSC", "PAL"]),
        .imageQuality: SettingState(current: "JPEG", options: ["JPEG", "RAW", "CRAW"]),
        .movieMode: SettingState(current: "OFF", options: ["OFF", "ON"])
    ]

    func connect() {
        delegate?.cameraStatus("Demo mode")
        for (k, v) in states { delegate?.cameraSetting(k, v) }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 20.0, repeats: true) { [weak self] _ in self?.tick() }
    }
    func disconnect() { timer?.invalidate(); timer = nil }

    private func tick() {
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
        UIColor.white.setFill()
        UIBezierPath(ovalIn: CGRect(x: t.truncatingRemainder(dividingBy: 800), y: 230, width: 150, height: 150)).fill()
        if let img = UIGraphicsGetImageFromCurrentImageContext(), let d = img.jpegData(compressionQuality: 0.8) {
            delegate?.cameraFrame(d)
        }
    }

    func set(_ setting: Setting, to option: String) {
        states[setting]?.current = option
        if let s = states[setting] { delegate?.cameraSetting(setting, s) }
    }
    func setRecording(_ on: Bool) { delegate?.cameraRecording(on) }
    func takePhoto() { delegate?.cameraStatus("Demo: photo") }
    func autofocus() { delegate?.cameraStatus("Demo: AF") }
    func focus(step: Int) { delegate?.cameraStatus("Demo: focus \(step)") }
}
