import Network
import Foundation
import UIKit

/// Canon Camera Control API (CCAPI) over Wi-Fi with automatic ver100/ver110/ver120 endpoint discovery.
final class WiFiCamera: Camera {
    weak var delegate: CameraDelegate?
    var onCardMediaUpdated: (() -> Void)?
    var onPTPIPDetected: ((String) -> Void)?
    private let host: String
    var hostAddress: String { host }
    private let base: String
    private let session: URLSession
    private var running = false
    private var liveViewPaused = false
    private var timer: Timer?
    private var lastRecordingState = false
    private var telemetry = CameraTelemetry()

    /// Discovered setting key -> absolute endpoint URL (prefers highest supported CCAPI version).
    private var discoveredEndpoints: [String: String] = [:]
    /// Cached latest option lists for smart matching (e.g. "4K 24p" -> "4kuhd_2398p_ipb", "ON" -> "enable").
    private var cachedOptions: [Setting: [String]] = [:]
    private var videoSystemEndpoint: String?

    private let candidateKeys: [Setting: [String]] = [
        .iso: ["iso"],
        .shutter: ["tv"],
        .aperture: ["av"],
        .wb: ["wb"],
        .kelvin: ["colortemperature"],
        .ev: ["exposure"],
        .framerate: ["moviesize", "moviequality", "movierecordingsize"],
        .stabilization: ["moviedigitalis", "digitalis", "movieis"],
        .driveMode: ["drive", "drivemode"],
        .meteringMode: ["metering", "meteringmode"],
        .afOperation: ["afoperation", "afmethod"],
        .pictureStyle: ["picturestyle"]
    ]

    private func probePTPIPPort() {
        guard #available(iOS 12.0, *) else { return }
        guard let hostStr = URL(string: base)?.host else { return }
        let nwHost = NWEndpoint.Host(hostStr)
        guard let port = NWEndpoint.Port(rawValue: 15740) else { return }
        let conn = NWConnection(host: nwHost, port: port, using: .tcp)
        conn.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                conn.cancel()
                DispatchQueue.main.async {
                    DebugLog.shared.add("WiFi PTP/IP port 15740 OPEN on \(hostStr)")
                    self?.delegate?.cameraStatus("PTP/IP (15740) detected — switching transport…")
                    self?.onPTPIPDetected?(hostStr)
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
        guard let url = URL(string: urlString) else {
            delegate?.cameraStatus("Bad IP address")
            done(nil, 0)
            return
        }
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
        discoveredEndpoints.removeAll()
        cachedOptions.removeAll()
        videoSystemEndpoint = nil
        telemetry = CameraTelemetry()
        delegate?.cameraRecording(false)
        delegate?.cameraStatus("Wi-Fi: connecting…")

        // Discover actual CCAPI API versions/endpoints (ver100 / ver110 / ver120 / ver130) first.
        discoverEndpoints { [weak self] in
            guard let self = self, self.running else { return }
            let lvURL = self.discoveredEndpoints["liveview"]
            self.call("POST", "/shooting/liveview", ["liveviewsize": "medium", "cameradisplay": "on"], absoluteURL: lvURL) { [weak self] _, status in
                guard let self = self, self.running else { return }
                DebugLog.shared.add("CCAPI connect liveview status=\(status)")
                if status == 200 {
                    self.delegate?.cameraStatus("Wi-Fi connected")
                    self.nextFrame()
                    self.refresh()
                    self.timer?.invalidate()
                    self.timer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in self?.refresh() }
                } else {
                    self.delegate?.cameraStatus("Wi-Fi failed (\(status)): check IP and CCAPI")
                    self.probePTPIPPort()
                }
            }
        }
    }

    private func discoverEndpoints(_ done: @escaping () -> Void) {
        call("GET", "", nil, absoluteURL: "\(host)/ccapi") { [weak self] data, status in
            guard let self = self else { return }
            if status == 200, let data = data,
               let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                let versions = root.keys.sorted() // ver100 < ver110 < ver120 < ver130
                var foundLog: [String] = []
                for ver in versions {
                    guard let entries = root[ver] as? [[String: Any]] else { continue }
                    for entry in entries {
                        guard let path = entry["path"] as? String else { continue }
                        let full = path.hasPrefix("http") ? path : self.host + path
                        let lower = path.lowercased()
                        if lower.hasSuffix("/shooting/liveview") {
                            self.discoveredEndpoints["liveview"] = full
                        } else if lower.contains("/shooting/settings/videoformat") || lower.contains("/shooting/settings/videosystem") {
                            self.videoSystemEndpoint = full
                            foundLog.append("videosys(\(ver))")
                        } else if lower.contains("/shooting/settings/") {
                            let tail = (lower as NSString).lastPathComponent
                            self.discoveredEndpoints[tail] = full
                            if tail.contains("movie") || tail.contains("digital") {
                                foundLog.append("\(tail)(\(ver))")
                            }
                        }
                    }
                }
                DebugLog.shared.add("CCAPI discovered versions=\(versions.joined(separator: ",")) movie/is=[\(foundLog.joined(separator: ", "))]")
            } else {
                DebugLog.shared.add("CCAPI /ccapi discovery status=\(status), using ver100 defaults")
            }
            done()
        }
    }

    private func resolvedKeyAndURL(for setting: Setting) -> (key: String, url: String)? {
        guard let keys = candidateKeys[setting] else { return nil }
        for k in keys {
            if let url = discoveredEndpoints[k] {
                return (k, url)
            }
        }
        guard let fallback = keys.first else { return nil }
        return (fallback, "\(base)/shooting/settings/\(fallback)")
    }

    func disconnect() {
        running = false
        liveViewPaused = false
        timer?.invalidate()
        timer = nil
        lastRecordingState = false
        delegate?.cameraRecording(false)
        let lvURL = discoveredEndpoints["liveview"]
        call("POST", "/shooting/liveview", ["liveviewsize": "off", "cameradisplay": "on"], absoluteURL: lvURL)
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
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.nextFrame() }
        }
    }

    private func publishItem(_ setting: Setting, item: [String: Any]) {
        guard let value = item["value"] else { return }
        var options: [String] = []
        if let list = item["ability"] as? [Any] {
            options = list.map { "\($0)" }
        } else if let range = item["ability"] as? [String: Any],
                  let low = range["min"] as? Int, let high = range["max"] as? Int,
                  let step = range["step"] as? Int, step > 0 {
            options = stride(from: low, through: high, by: step).map { "\($0)" }
        }
        cachedOptions[setting] = options
        delegate?.cameraSetting(setting, SettingState(current: "\(value)", options: options))
    }

    private func refresh() {
        call("GET", "/shooting/settings") { [weak self] data, _ in
            guard let self = self, self.running, let data = data,
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
            var missingSettings: [Setting] = []
            for (setting, keys) in self.candidateKeys {
                var matched = false
                for key in keys {
                    if let item = json[key] as? [String: Any] {
                        self.publishItem(setting, item: item)
                        matched = true
                        break
                    }
                }
                if !matched, keys.contains(where: { self.discoveredEndpoints[$0] != nil }) {
                    missingSettings.append(setting)
                }
            }
            // Fetch newer ver110+ endpoints (such as moviedigitalis / moviequality) directly when advertised.
            for setting in missingSettings {
                guard let resolved = self.resolvedKeyAndURL(for: setting) else { continue }
                self.call("GET", "", nil, absoluteURL: resolved.url) { [weak self] sData, sStatus in
                    guard let self = self, self.running, sStatus == 200, let sData = sData,
                          let item = (try? JSONSerialization.jsonObject(with: sData)) as? [String: Any] else { return }
                    self.publishItem(setting, item: item)
                }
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
        // Poll camera battery status for telemetry (deduplicated).
        call("GET", "/devicestatus/battery") { [weak self] data, status in
            guard let self = self, self.running, status == 200, let data = data,
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
            let level = (json["level"] as? String) ?? ""
            var newPct: Int? = nil
            var newTxt: String? = nil
            if let num = Int(level.replacingOccurrences(of: "%", with: "")) {
                newPct = num
                newTxt = "\(num)%"
            } else if !level.isEmpty {
                newTxt = level.uppercased()
            }
            if newPct != self.telemetry.batteryPercent || newTxt != self.telemetry.batteryLevelText {
                self.telemetry.batteryPercent = newPct
                self.telemetry.batteryLevelText = newTxt
                self.delegate?.cameraTelemetry(self.telemetry)
            }
        }
    }

    func set(_ setting: Setting, to option: String) {
        guard let resolved = resolvedKeyAndURL(for: setting) else { return }
        let options = cachedOptions[setting] ?? []
        let target = options.isEmpty
            ? option
            : (VideoFormatHelper.matchOption(desired: option, setting: setting, options: options) ?? option)
        let value: Any = setting == .kelvin ? (Int(target) ?? 5600) as Any : target as Any
        call("PUT", "", ["value": value], absoluteURL: resolved.url) { [weak self] _, status in
            if status == 503 {
                DebugLog.shared.add("CCAPI 503 busy setting \(resolved.key)=\(target)")
                self?.delegate?.cameraStatus("Camera busy (503) — try \(setting.title) again")
            } else if status != 200 {
                DebugLog.shared.add("CCAPI refused \(resolved.key)=\(target) status=\(status)")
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
                            DebugLog.shared.add("CCAPI REC retry refused status=\(retryStatus)")
                            self.delegate?.cameraStatus("Record refused (\(retryStatus)): set camera to movie mode")
                        }
                    }
                }
            } else {
                DebugLog.shared.add("CCAPI REC refused status=\(status)")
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
        DebugLog.shared.add("WiFi Zoom \(level)x (\(action))")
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
        DebugLog.shared.add("WiFi VideoSystem \(val)")
        let targetURL = videoSystemEndpoint ?? "\(base)/shooting/settings/videoformat"
        call("PUT", "", ["value": val], absoluteURL: targetURL) { [weak self] _, status in
            if status >= 200 && status < 300 {
                self?.delegate?.cameraStatus("Video system: \(system.rawValue)")
                self?.refresh()
            } else {
                DebugLog.shared.add("CCAPI VideoSystem refused status=\(status)")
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
