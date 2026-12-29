import Network
import Foundation
import UIKit

/// Canon Camera Control API (CCAPI) over Wi-Fi. CCAPI must be activated on the camera.
final class WiFiCamera: Camera {
    weak var delegate: CameraDelegate?
    var onCardMediaUpdated: (() -> Void)?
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
        .framerate: "moviesize",
        .stabilization: "moviedigitalis"
    ]


    private func probePTPIPPort() {
        guard #available(iOS 12.0, *) else { return }
        guard let hostStr = URL(string: base)?.host else { return }
        let host = NWEndpoint.Host(hostStr)
        guard let port = NWEndpoint.Port(rawValue: 15740) else { return }
        let conn = NWConnection(host: host, port: port, using: .tcp)
        conn.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                conn.cancel()
                DispatchQueue.main.async {
                    DebugLog.shared.add("WiFi PTP/IP port 15740 OPEN on \(hostStr)")
                    self?.delegate?.cameraStatus("PTP/IP (15740) detected — CCAPI not active on camera")
                }
            case .failed:
                conn.cancel()
            default:
                break
            }
        }
        conn.start(queue: .global(qos: .utility))
        DispatchQueue.global().asyncAfter(deadline: .now() + 2.5) {
            if conn.state != .cancelled { conn.cancel() }
        }
    }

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
                self.probePTPIPPort()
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
            let delay: TimeInterval = (status == 200) ? 0.02 : (status == 503 ? 0.35 : 0.25)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self.nextFrame() }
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
        // Poll camera battery status for telemetry.
        call("GET", "/devicestatus/battery") { [weak self] data, status in
            guard let self = self, self.running, status == 200, let data = data,
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
            let level = (json["level"] as? String) ?? ""
            var t = CameraTelemetry()
            if let num = Int(level.replacingOccurrences(of: "%", with: "")) {
                t.batteryPercent = num
                t.batteryLevelText = "\(num)%"
            } else if !level.isEmpty {
                t.batteryLevelText = level.uppercased()
            }
            self.delegate?.cameraTelemetry(t)
        }
    }

    func set(_ setting: Setting, to option: String) {
        guard let key = keys[setting] else { return }
        let value: Any = setting == .kelvin ? (Int(option) ?? 5600) as Any : option as Any
        call("PUT", "/shooting/settings/\(key)", ["value": value]) { [weak self] _, status in
            if status == 503 {
                self?.delegate?.cameraStatus("Camera busy (503) — try \(setting.title) again")
            } else if status != 200 {
                self?.delegate?.cameraStatus("Camera refused \(setting.title) (\(status))")
            }
            self?.refresh()
        }
    }

    func setRecording(_ on: Bool) {
        call("POST", "/shooting/control/recbutton", ["action": on ? "start" : "stop"]) { [weak self] _, status in
            guard let self = self else { return }
            if status == 200 {
                self.lastRecordingState = on
                self.delegate?.cameraRecording(on)
            } else if status == 503 {
                self.delegate?.cameraStatus("Camera busy (503) — retrying REC…")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                    self?.call("POST", "/shooting/control/recbutton", ["action": on ? "start" : "stop"]) { [weak self] _, retryStatus in
                        guard let self = self else { return }
                        if retryStatus == 200 {
                            self.lastRecordingState = on
                            self.delegate?.cameraRecording(on)
                        } else {
                            self.delegate?.cameraStatus("Record refused (\(retryStatus)): set camera to movie mode")
                        }
                    }
                }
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

    /// Moves the AF frame using the live view's own coordinate size.
    func autofocus(at point: CGPoint) {
        let p = AFCalibration.apply(point)
        call("GET", "/shooting/liveview/flipdetail?kind=info") { [weak self] data, _ in
            guard let self = self else { return }
            var width = 6000.0, height = 4000.0
            if let d = data, let a = d.firstIndex(of: 0x7B), let b = d.lastIndex(of: 0x7D), a < b,
               let json = (try? JSONSerialization.jsonObject(with: d.subdata(in: a..<(b + 1)))) as? [String: Any],
               let live = json["liveviewdata"] as? [String: Any], let image = live["image"] as? [String: Any],
               let w = image["positionwidth"] as? Double, let h = image["positionheight"] as? Double {
                width = w
                height = h
            }
            let body: [String: Any] = ["positionx": Int(Double(p.x) * width), "positiony": Int(Double(p.y) * height)]
            self.call("PUT", "/shooting/liveview/afframeposition", body) { [weak self] _, status in
                DebugLog.shared.add("CCAPI afframeposition \(body) -> \(status)")
                if status == 200 { self?.autofocus() }
                else { self?.delegate?.cameraStatus("Camera refused tap position (\(status))") }
            }
        }
    }

    func focus(step: Int) {
        let size = min(max(abs(step), 1), 3)
        call("POST", "/shooting/control/drivefocus", ["value": (step < 0 ? "near" : "far") + "\(size)"])
    }

    // MARK: Card Browser (CCAPI — scans ALL SD card folders)
    func setCameraZoom(level: Int) {
        let action = level > 1 ? "magnify" : "off"
        DebugLog.shared.add("WiFi Zoom -> \(level)x (\(action))")
        call("POST", "/shooting/liveview/clickdetail", ["position": ["x": 50, "y": 50]]) { [weak self] _, status in
            if status >= 200 && status < 300 {
                self?.delegate?.cameraStatus("Camera Zoom \(level)x")
            } else {
                self?.call("POST", "/shooting/control/zoom", ["value": max(0, min(level, 10))]) { [weak self] _, s2 in
                    self?.delegate?.cameraStatus(s2 >= 200 && s2 < 300 ? "Camera Zoom \(level)x" : "Camera zoom unsupported (\(s2))")
                }
            }
        }
    }

    func setVideoSystem(_ system: VideoSystem) {
        let val = system == .pal ? "pal" : "ntsc"
        DebugLog.shared.add("WiFi VideoSystem -> \(val)")
        call("PUT", "/shooting/settings/videoformat", ["value": val]) { [weak self] _, status in
            if status >= 200 && status < 300 {
                self?.delegate?.cameraStatus("Video system: \(system.rawValue)")
                self?.refresh()
            } else {
                self?.delegate?.cameraStatus("Switch \(system.rawValue) in camera menu (\(status))")
            }
        }
    }

    func listCardMedia(_ done: @escaping ([CardMediaItem], String?) -> Void) {
        call("GET", "/contents/sd") { [weak self] data, status in
            guard let self = self, status == 200, let data = data,
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let dirs = json["path"] as? [String], !dirs.isEmpty else {
                done([], "Could not list SD card folders over Wi-Fi (status \(status)).")
                return
            }

            let group = DispatchGroup()
            var allPaths: [String] = []
            var lastErrorStatus: Int?

            for dir in dirs {
                let dirURL = dir.hasPrefix("http") ? dir : self.host + dir
                let sep = dirURL.contains("?") ? "&" : "?"
                let fullURL = dirURL + "\(sep)type=all"
                group.enter()
                self.call("GET", "", nil, absoluteURL: fullURL) { folderData, folderStatus in
                    defer { group.leave() }
                    guard folderStatus == 200, let folderData = folderData,
                          let folderJson = (try? JSONSerialization.jsonObject(with: folderData)) as? [String: Any],
                          let paths = folderJson["path"] as? [String] else {
                        lastErrorStatus = folderStatus
                        return
                    }
                    allPaths.append(contentsOf: paths)
                }
            }

            group.notify(queue: .main) {
                var seen = Set<String>()
                let items: [CardMediaItem] = allPaths.reversed().compactMap { p in
                    guard seen.insert(p).inserted else { return nil }
                    let name = (p as NSString).lastPathComponent
                    let lower = name.lowercased()
                    let isVideo = lower.hasSuffix(".mp4") || lower.hasSuffix(".mov") || lower.hasSuffix(".crm") || lower.hasSuffix(".mxf")
                    return CardMediaItem(id: p, name: name, path: p, isVideo: isVideo, sizeBytes: 0, createdAt: nil, thumbnail: nil)
                }
                let msg: String?
                if items.isEmpty {
                    msg = lastErrorStatus.map { "No media found (folder status \($0))." } ?? "SD card folders are empty."
                } else {
                    msg = nil
                }
                done(items, msg)
            }
        }
    }

    func fetchThumbnail(for item: CardMediaItem, done: @escaping (UIImage?) -> Void) {
        let full = item.path.hasPrefix("http") ? item.path : host + item.path
        let sep = full.contains("?") ? "&" : "?"
        let thumbURL = full + "\(sep)kind=thumbnail"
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
        let task = session.downloadTask(with: url) { tempURL, _, error in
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
