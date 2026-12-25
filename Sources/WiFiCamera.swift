import Foundation
import UIKit

/// Canon Camera Control API (CCAPI) over Wi-Fi. CCAPI must be activated on the camera.
final class WiFiCamera: Camera {
    weak var delegate: CameraDelegate?
    private let host: String
    private let base: String
    private let session: URLSession
    private var running = false
    private var liveViewPaused = false
    private var timer: Timer?
    private var lastRecordingState = false

    private let keys: [Setting: String] = [
        .iso: "iso",
        .shutter: "tv",
        .aperture: "av",
        .wb: "wb",
        .kelvin: "colortemperature",
        .ev: "exposure",
        .framerate: "moviesize"
    ]

    init(address: String) {
        let normalized = address.contains(":") ? address : address + ":8080"
        host = "http://\(normalized)"
        base = "\(host)/ccapi/ver100"
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        session = URLSession(configuration: config)
    }

    private func call(_ method: String, _ path: String, _ body: [String: Any]? = nil,
                      absoluteURL: String? = nil,
                      done: @escaping (Data?, Int) -> Void = { _, _ in }) {
        let urlString = absoluteURL ?? (base + path)
        guard let url = URL(string: urlString) else { delegate?.cameraStatus("Bad IP address"); return }
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let body = body {
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        session.dataTask(with: request) { data, response, _ in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            DispatchQueue.main.async { done(data, status) }
        }.resume()
    }

    func connect() {
        running = true
        liveViewPaused = false
        lastRecordingState = false
        delegate?.cameraRecording(false)
        delegate?.cameraStatus("Wi-Fi: connecting…")
        call("POST", "/shooting/liveview", ["liveviewsize": "medium", "cameradisplay": "on"]) { [weak self] _, status in
            guard let self = self, self.running else { return }
            if status == 200 {
                self.delegate?.cameraStatus("Wi-Fi connected")
                self.nextFrame()
                self.refresh()
                self.timer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in self?.refresh() }
            } else {
                self.delegate?.cameraStatus("Wi-Fi failed (\(status)): check IP and CCAPI")
            }
        }
    }

    func disconnect() {
        running = false
        liveViewPaused = false
        timer?.invalidate()
        timer = nil
        lastRecordingState = false
        delegate?.cameraRecording(false)
        call("POST", "/shooting/liveview", ["liveviewsize": "off", "cameradisplay": "on"])
        session.finishTasksAndInvalidate()
    }

    func pauseLiveView() { liveViewPaused = true }

    func resumeLiveView() {
        guard running, liveViewPaused else { return }
        liveViewPaused = false
        nextFrame()
    }

    private func nextFrame() {
        guard running, !liveViewPaused else { return }
        call("GET", "/shooting/liveview/flip") { [weak self] data, status in
            guard let self = self, self.running, !self.liveViewPaused else { return }
            if status == 200, let data = data { self.delegate?.cameraFrame(data) }
            DispatchQueue.main.asyncAfter(deadline: .now() + (status == 200 ? 0.015 : 0.25)) { self.nextFrame() }
        }
    }

    private func refresh() {
        call("GET", "/shooting/settings") { [weak self] data, _ in
            guard let self = self, self.running, let data = data,
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
            for (setting, key) in self.keys {
                guard let item = json[key] as? [String: Any], let value = item["value"] else { continue }
                var options: [String] = []
                if let list = item["ability"] as? [Any] {
                    options = list.map { "\($0)" }
                } else if let range = item["ability"] as? [String: Any],
                          let low = range["min"] as? Int, let high = range["max"] as? Int,
                          let step = range["step"] as? Int, step > 0 {
                    options = stride(from: low, through: high, by: step).map { "\($0)" }
                }
                self.delegate?.cameraSetting(setting, SettingState(current: "\(value)", options: options))
            }
        }
        // Keep recording tally synced with the camera's actual state.
        call("GET", "/event/polling?continue=off") { [weak self] data, status in
            guard let self = self, self.running, status == 200, let data = data,
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
            if let recStatus = json["movierecord"] as? [String: Any],
               let val = recStatus["status"] as? String {
                let isRec = (val.lowercased() == "start" || val.lowercased() == "recording")
                if isRec != self.lastRecordingState {
                    self.lastRecordingState = isRec
                    self.delegate?.cameraRecording(isRec)
                }
            }
        }
    }

    func set(_ setting: Setting, to option: String) {
        guard let key = keys[setting] else { return }
        let value: Any = setting == .kelvin ? (Int(option) ?? 5600) as Any : option as Any
        call("PUT", "/shooting/settings/\(key)", ["value": value]) { [weak self] _, status in
            if status != 200 { self?.delegate?.cameraStatus("Camera refused \(setting.title) (\(status))") }
            self?.refresh()
        }
    }

    func setRecording(_ on: Bool) {
        call("POST", "/shooting/control/recbutton", ["action": on ? "start" : "stop"]) { [weak self] _, status in
            guard let self = self else { return }
            if status == 200 {
                self.lastRecordingState = on
                self.delegate?.cameraRecording(on)
            } else {
                self.delegate?.cameraStatus("Record refused (\(status)): set camera to movie mode")
            }
        }
    }

    func takePhoto() { call("POST", "/shooting/control/shutterbutton", ["af": true]) }

    func autofocus() {
        call("POST", "/shooting/control/af", ["action": "start"])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            self?.call("POST", "/shooting/control/af", ["action": "stop"])
        }
    }

    func autofocus(at point: CGPoint) {
        let body: [String: Any] = [
            "positionx": Int(max(0, min(1, point.x)) * 1000),
            "positiony": Int(max(0, min(1, point.y)) * 1000)
        ]
        call("POST", "/shooting/control/af", ["action": "start"]) { [weak self] _, _ in
            self?.call("PUT", "/shooting/settings/afarea", body) { _, _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
                    self?.call("POST", "/shooting/control/af", ["action": "stop"])
                }
            }
        }
    }

    func focus(step: Int) {
        let size = min(max(abs(step), 1), 3)
        call("POST", "/shooting/control/drivefocus", ["value": (step < 0 ? "near" : "far") + "\(size)"])
    }

    // MARK: Card Browser (CCAPI)
    func listCardMedia(_ done: @escaping ([CardMediaItem], String?) -> Void) {
        call("GET", "/contents/sd") { [weak self] data, status in
            guard let self = self, status == 200, let data = data,
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let dirs = json["path"] as? [String], let firstDir = dirs.last else {
                done([], "Could not list SD card folders over Wi-Fi (status \(status)).")
                return
            }
            let dirURL = firstDir.hasPrefix("http") ? firstDir : self.host + firstDir
            self.call("GET", "", nil, absoluteURL: dirURL) { data, status in
                guard status == 200, let data = data,
                      let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      let paths = json["path"] as? [String] else {
                    done([], "Could not read folder contents (status \(status)).")
                    return
                }
                let items: [CardMediaItem] = paths.reversed().map { p in
                    let name = (p as NSString).lastPathComponent
                    let lower = name.lowercased()
                    let isVideo = lower.hasSuffix(".mp4") || lower.hasSuffix(".mov") || lower.hasSuffix(".crm")
                    return CardMediaItem(id: p, name: name, path: p, isVideo: isVideo, sizeBytes: 0, createdAt: nil, thumbnail: nil)
                }
                done(items, items.isEmpty ? "SD card folder is empty." : nil)
            }
        }
    }

    func fetchThumbnail(for item: CardMediaItem, done: @escaping (UIImage?) -> Void) {
        let full = item.path.hasPrefix("http") ? item.path : host + item.path
        let thumbURL = full + "?kind=thumbnail"
        call("GET", "", nil, absoluteURL: thumbURL) { data, status in
            if status == 200, let data = data {
                done(UIImage(data: data))
            } else {
                done(nil)
            }
        }
    }

    func downloadCardMedia(_ item: CardMediaItem,
                           progress: @escaping (Double) -> Void,
                           done: @escaping (URL?, String?) -> Void) {
        let full = item.path.hasPrefix("http") ? item.path : host + item.path
        guard let url = URL(string: full) else {
            done(nil, "Invalid media URL.")
            return
        }
        progress(0.15)
        let task = session.downloadTask(with: url) { tempURL, response, error in
            DispatchQueue.main.async {
                progress(1.0)
                if let error = error {
                    done(nil, error.localizedDescription)
                    return
                }
                guard let tempURL = tempURL else {
                    done(nil, "No file data received.")
                    return
                }
                let dest = FileManager.default.temporaryDirectory.appendingPathComponent(item.name)
                try? FileManager.default.removeItem(at: dest)
                do {
                    try FileManager.default.moveItem(at: tempURL, to: dest)
                    done(dest, nil)
                } catch {
                    done(nil, error.localizedDescription)
                }
            }
        }
        task.resume()
    }
}
