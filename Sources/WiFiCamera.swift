import Foundation

/// Canon Camera Control API (CCAPI) over Wi-Fi. CCAPI must be activated on the camera.
final class WiFiCamera: Camera {
    weak var delegate: CameraDelegate?
    private let base: String
    private let session: URLSession
    private var running = false
    private var timer: Timer?
    private let keys: [Setting: String] = [
        .iso: "iso", .shutter: "tv", .aperture: "av", .wb: "wb", .kelvin: "colortemperature", .ev: "exposure",
        .imageStabilization: "is", .videoSystem: "videosystem", .imageQuality: "imagequality", .movieMode: "moviemode"
    ]

    init(address: String) {
        base = "http://\(address.contains(":") ? address : address + ":8080")/ccapi/ver100"
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 6
        session = URLSession(configuration: config)
    }

    private func call(_ method: String, _ path: String, _ body: [String: Any]? = nil,
                      done: @escaping (Data?, Int) -> Void = { _, _ in }) {
        guard let url = URL(string: base + path) else { delegate?.cameraStatus("Bad IP address"); return }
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
        delegate?.cameraStatus("Wi-Fi: connecting…")
        call("POST", "/shooting/liveview", ["liveviewsize": "medium", "cameradisplay": "on"]) { [weak self] _, status in
            guard let self = self, self.running else { return }
            if status == 200 {
                self.delegate?.cameraStatus("Wi-Fi connected")
                self.nextFrame()
                self.refresh()
                self.timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.refresh() }
            } else {
                self.delegate?.cameraStatus("Wi-Fi failed (\(status)): check IP and CCAPI")
            }
        }
    }

    func disconnect() {
        running = false
        timer?.invalidate()
        call("POST", "/shooting/liveview", ["liveviewsize": "off", "cameradisplay": "on"])
        session.finishTasksAndInvalidate()
    }

    private func nextFrame() {
        guard running else { return }
        call("GET", "/shooting/liveview/flip") { [weak self] data, status in
            guard let self = self, self.running else { return }
            if status == 200, let data = data { self.delegate?.cameraFrame(data) }
            DispatchQueue.main.asyncAfter(deadline: .now() + (status == 200 ? 0.01 : 0.3)) { self.nextFrame() }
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
            if status == 200 { self?.delegate?.cameraRecording(on) }
            else { self?.delegate?.cameraStatus("Record refused: set camera to movie mode") }
        }
    }
    func takePhoto() { call("POST", "/shooting/control/shutterbutton", ["af": true]) }
    func autofocus() {
        call("POST", "/shooting/control/af", ["action": "start"])
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.call("POST", "/shooting/control/af", ["action": "stop"])
        }
    }
    func focus(step: Int) {
        let size = min(max(abs(step), 1), 3)
        call("POST", "/shooting/control/drivefocus", ["value": (step < 0 ? "near" : "far") + "\(size)"])
    }
}
