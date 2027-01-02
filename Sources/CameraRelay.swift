import Foundation
import Network
import UIKit

/// Wire packet types for app-to-app R8Control relay (iPhone USB Host <-> iPad iOS 12 Client).
enum RelayPacketType: UInt8 {
    case frame = 1   // Host -> Client: raw JPEG bytes (zero re-encoding, up to 30 fps)
    case event = 2   // Host -> Client: JSON RelayEvent
    case command = 3 // Client -> Host: JSON RelayCommand
}

struct RelayEvent: Codable {
    var kind: String
    var text: String?
    var settingKey: String?
    var current: String?
    var options: [String]?
    var isRecording: Bool?
    var batteryPercent: Int?
    var batteryLevelText: String?
    var remainingShots: Int?
    var lens: String?
    var overheatWarning: Bool?
}

struct RelayCommand: Codable {
    var kind: String
    var settingKey: String?
    var option: String?
    var isRecording: Bool?
    var x: Double?
    var y: Double?
    var step: Int?
    var zoomLevel: Int?
    var videoSystem: String?
}

private enum RelayFraming {
    static let maxPayloadBytes: Int = 8 * 1024 * 1024

    static func encode(type: RelayPacketType, payload: Data) -> Data {
        var header = Data(capacity: 5 + payload.count)
        header.append(type.rawValue)
        var len = UInt32(payload.count).bigEndian
        withUnsafeBytes(of: &len) { header.append(contentsOf: $0) }
        header.append(payload)
        return header
    }

    static func readPacket(
        from connection: NWConnection,
        queue: DispatchQueue,
        onPacket: @escaping (RelayPacketType, Data) -> Void,
        onClose: @escaping () -> Void
    ) {
        connection.receive(minimumIncompleteLength: 5, maximumLength: 5) { headerData, _, isComplete, error in
            if error != nil || isComplete || headerData == nil || headerData!.count < 5 {
                onClose()
                return
            }
            let h = [UInt8](headerData!)
            guard let type = RelayPacketType(rawValue: h[0]) else {
                onClose()
                return
            }
            let length = Int(UInt32(h[1]) << 24 | UInt32(h[2]) << 16 | UInt32(h[3]) << 8 | UInt32(h[4]))
            guard length >= 0 && length <= maxPayloadBytes else {
                onClose()
                return
            }
            if length == 0 {
                onPacket(type, Data())
                readPacket(from: connection, queue: queue, onPacket: onPacket, onClose: onClose)
                return
            }
            receiveExact(length: length, from: connection, accumulated: Data()) { payload in
                guard let payload = payload else {
                    onClose()
                    return
                }
                onPacket(type, payload)
                readPacket(from: connection, queue: queue, onPacket: onPacket, onClose: onClose)
            }
        }
    }

    private static func receiveExact(
        length: Int,
        from connection: NWConnection,
        accumulated: Data,
        done: @escaping (Data?) -> Void
    ) {
        let remaining = length - accumulated.count
        if remaining <= 0 {
            done(accumulated)
            return
        }
        connection.receive(minimumIncompleteLength: 1, maximumLength: remaining) { chunk, _, isComplete, error in
            if error != nil || (isComplete && (chunk == nil || chunk!.isEmpty)) {
                done(nil)
                return
            }
            var next = accumulated
            if let chunk = chunk { next.append(chunk) }
            if next.count >= length {
                done(next)
            } else {
                receiveExact(length: length, from: connection, accumulated: next, done: done)
            }
        }
    }
}

/// Host/Sender running on the iPhone connected to the EOS R8 (USB PTP / Wi-Fi).
/// Relays raw JPEG frames (up to 30 fps) and executes full remote commands from iPad clients.
final class CameraRelayServer {
    static let shared = CameraRelayServer()
    static let defaultPort: UInt16 = 9090

    private let queue = DispatchQueue(label: "com.r8control.relay.server")
    private var listener: NWListener?
    private var clients: [ObjectIdentifier: NWConnection] = [:]
    private var lastFrameSentAt: TimeInterval = 0
    private let minFrameInterval: TimeInterval = 1.0 / 30.0

    private var cachedSettings: [Setting: SettingState] = [:]
    private var cachedRecording: Bool = false
    private var cachedStatus: String = "Relay ready"
    private var cachedTelemetry: CameraTelemetry?

    weak var hostCamera: Camera?
    private(set) var isRunning: Bool = false
    private(set) var port: UInt16 = CameraRelayServer.defaultPort

    private init() {}

    var hasClients: Bool {
        return queue.sync { !clients.isEmpty }
    }

    var endpointString: String? {
        guard isRunning else { return nil }
        let ip = WebMonitorServer.localWiFiIPAddress() ?? "localhost"
        return "\(ip):\(port)"
    }

    func start(camera: Camera?, port: UInt16 = CameraRelayServer.defaultPort) -> Bool {
        return queue.sync {
            self.hostCamera = camera
            if isRunning { return true }
            guard let nwPort = NWEndpoint.Port(rawValue: port) else { return false }
            do {
                let params = NWParameters.tcp
                params.allowLocalEndpointReuse = true
                let newListener = try NWListener(using: params, on: nwPort)
                newListener.newConnectionHandler = { [weak self] conn in
                    self?.accept(conn)
                }
                newListener.stateUpdateHandler = { [weak self] state in
                    if case .failed = state {
                        self?.stopLocked()
                    }
                }
                newListener.start(queue: queue)
                self.listener = newListener
                self.port = port
                self.isRunning = true
                return true
            } catch {
                self.listener = nil
                self.isRunning = false
                return false
            }
        }
    }

    func stop() {
        queue.sync {
            stopLocked()
        }
    }

    private func stopLocked() {
        listener?.cancel()
        listener = nil
        isRunning = false
        for (_, conn) in clients { conn.cancel() }
        clients.removeAll()
    }

    func broadcastFrame(_ jpeg: Data) {
        queue.async {
            guard self.isRunning, !self.clients.isEmpty else { return }
            let now = CFAbsoluteTimeGetCurrent()
            guard now - self.lastFrameSentAt >= self.minFrameInterval else { return }
            self.lastFrameSentAt = now
            let packet = RelayFraming.encode(type: .frame, payload: jpeg)
            self.sendToAll(packet)
        }
    }

    func broadcastStatus(_ text: String) {
        queue.async {
            self.cachedStatus = text
            guard self.isRunning, !self.clients.isEmpty else { return }
            self.sendEvent(RelayEvent(kind: "status", text: text))
        }
    }

    func broadcastSetting(_ setting: Setting, _ state: SettingState) {
        queue.async {
            self.cachedSettings[setting] = state
            guard self.isRunning, !self.clients.isEmpty else { return }
            self.sendEvent(RelayEvent(
                kind: "setting",
                settingKey: setting.rawValue,
                current: state.current,
                options: state.options
            ))
        }
    }

    func broadcastRecording(_ on: Bool) {
        queue.async {
            self.cachedRecording = on
            guard self.isRunning, !self.clients.isEmpty else { return }
            self.sendEvent(RelayEvent(kind: "recording", isRecording: on))
        }
    }

    func broadcastTelemetry(_ t: CameraTelemetry) {
        queue.async {
            self.cachedTelemetry = t
            guard self.isRunning, !self.clients.isEmpty else { return }
            self.sendEvent(RelayEvent(
                kind: "telemetry",
                batteryPercent: t.batteryPercent,
                batteryLevelText: t.batteryLevelText,
                remainingShots: t.remainingShots,
                lens: t.lens,
                overheatWarning: t.overheatWarning
            ))
        }
    }

    func broadcastModeChanged() {
        queue.async {
            guard self.isRunning, !self.clients.isEmpty else { return }
            self.sendEvent(RelayEvent(kind: "modeChanged"))
        }
    }

    private func accept(_ conn: NWConnection) {
        let id = ObjectIdentifier(conn)
        clients[id] = conn
        conn.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.clients.removeValue(forKey: id)
            default:
                break
            }
        }
        conn.start(queue: queue)
        sendInitialSnapshot(to: conn)
        RelayFraming.readPacket(
            from: conn,
            queue: queue,
            onPacket: { [weak self] type, payload in
                if type == .command {
                    self?.handleCommandPayload(payload)
                }
            },
            onClose: { [weak self] in
                self?.clients.removeValue(forKey: id)?.cancel()
            }
        )
    }

    private func sendInitialSnapshot(to conn: NWConnection) {
        sendEvent(RelayEvent(kind: "status", text: cachedStatus), to: conn)
        sendEvent(RelayEvent(kind: "recording", isRecording: cachedRecording), to: conn)
        for (setting, state) in cachedSettings {
            sendEvent(RelayEvent(
                kind: "setting",
                settingKey: setting.rawValue,
                current: state.current,
                options: state.options
            ), to: conn)
        }
        if let t = cachedTelemetry {
            sendEvent(RelayEvent(
                kind: "telemetry",
                batteryPercent: t.batteryPercent,
                batteryLevelText: t.batteryLevelText,
                remainingShots: t.remainingShots,
                lens: t.lens,
                overheatWarning: t.overheatWarning
            ), to: conn)
        }
    }

    private func sendEvent(_ event: RelayEvent, to target: NWConnection? = nil) {
        guard let data = try? JSONEncoder().encode(event) else { return }
        let packet = RelayFraming.encode(type: .event, payload: data)
        if let target = target {
            target.send(content: packet, completion: .contentProcessed { _ in })
        } else {
            sendToAll(packet)
        }
    }

    private func sendToAll(_ packet: Data) {
        for (id, conn) in clients {
            conn.send(content: packet, completion: .contentProcessed { [weak self] error in
                if error != nil {
                    self?.queue.async {
                        self?.clients.removeValue(forKey: id)?.cancel()
                    }
                }
            })
        }
    }

    private func handleCommandPayload(_ payload: Data) {
        guard let cmd = try? JSONDecoder().decode(RelayCommand.self, from: payload) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let cam = self?.hostCamera else { return }
            switch cmd.kind {
            case "set":
                if let key = cmd.settingKey, let setting = Setting(rawValue: key), let opt = cmd.option {
                    cam.set(setting, to: opt)
                }
            case "setRecording":
                if let on = cmd.isRecording { cam.setRecording(on) }
            case "takePhoto":
                cam.takePhoto()
            case "autofocus":
                cam.autofocus()
            case "autofocusAt":
                if let x = cmd.x, let y = cmd.y { cam.autofocus(at: CGPoint(x: x, y: y)) }
            case "focusStep":
                if let step = cmd.step { cam.focus(step: step) }
            case "setCameraZoom":
                if let level = cmd.zoomLevel { cam.setCameraZoom(level: level) }
            case "setVideoSystem":
                if let raw = cmd.videoSystem, let sys = VideoSystem(rawValue: raw) { cam.setVideoSystem(sys) }
            case "pauseLiveView":
                cam.pauseLiveView()
            case "resumeLiveView":
                cam.resumeLiveView()
            default:
                break
            }
        }
    }
}

/// Client/Receiver running on iPad (iOS 12+) inside R8Control.
/// Conforms to Camera so every HUD button, dial, scope, and setting controls the host iPhone's R8 identically.
final class RemoteRelayCamera: Camera {
    weak var delegate: CameraDelegate?
    var onCardMediaUpdated: (() -> Void)?

    private let host: String
    private let port: UInt16
    private let queue = DispatchQueue(label: "com.r8control.relay.client")
    private var connection: NWConnection?
    private var paused: Bool = false

    init(host: String, port: UInt16 = CameraRelayServer.defaultPort) {
        self.host = host
        self.port = port
    }

    func connect() {
        disconnect()
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            delegate?.cameraStatus("Relay: invalid port")
            return
        }
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        self.connection = conn
        conn.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            DispatchQueue.main.async {
                switch state {
                case .ready:
                    self.delegate?.cameraStatus("Relay connected: \(self.host):\(self.port)")
                case .waiting(let err):
                    self.delegate?.cameraStatus("Relay waiting: \(err.localizedDescription)")
                case .failed(let err):
                    self.delegate?.cameraStatus("Relay failed: \(err.localizedDescription)")
                    self.delegate?.cameraLinkLost()
                case .cancelled:
                    self.delegate?.cameraLinkLost()
                default:
                    break
                }
            }
        }
        conn.start(queue: queue)
        RelayFraming.readPacket(
            from: conn,
            queue: queue,
            onPacket: { [weak self] type, payload in
                self?.handlePacket(type: type, payload: payload)
            },
            onClose: { [weak self] in
                DispatchQueue.main.async {
                    self?.delegate?.cameraLinkLost()
                    self?.delegate?.cameraStatus("Relay disconnected")
                }
            }
        )
    }

    func disconnect() {
        connection?.cancel()
        connection = nil
    }

    private func handlePacket(type: RelayPacketType, payload: Data) {
        switch type {
        case .frame:
            guard !paused else { return }
            DispatchQueue.main.async { [weak self] in
                self?.delegate?.cameraFrame(payload)
            }
        case .event:
            guard let ev = try? JSONDecoder().decode(RelayEvent.self, from: payload) else { return }
            DispatchQueue.main.async { [weak self] in
                guard let delegate = self?.delegate else { return }
                switch ev.kind {
                case "status":
                    if let text = ev.text { delegate.cameraStatus(text) }
                case "setting":
                    if let key = ev.settingKey, let setting = Setting(rawValue: key),
                       let cur = ev.current, let opts = ev.options {
                        delegate.cameraSetting(setting, SettingState(current: cur, options: opts))
                    }
                case "recording":
                    if let on = ev.isRecording { delegate.cameraRecording(on) }
                case "telemetry":
                    let t = CameraTelemetry(
                        batteryPercent: ev.batteryPercent,
                        batteryLevelText: ev.batteryLevelText,
                        remainingShots: ev.remainingShots,
                        lens: ev.lens,
                        overheatWarning: ev.overheatWarning ?? false
                    )
                    delegate.cameraTelemetry(t)
                case "modeChanged":
                    delegate.cameraModeChanged()
                default:
                    break
                }
            }
        case .command:
            break
        }
    }

    private func send(_ cmd: RelayCommand) {
        guard let data = try? JSONEncoder().encode(cmd) else { return }
        let packet = RelayFraming.encode(type: .command, payload: data)
        queue.async { [weak self] in
            self?.connection?.send(content: packet, completion: .contentProcessed { _ in })
        }
    }

    func set(_ setting: Setting, to option: String) {
        send(RelayCommand(kind: "set", settingKey: setting.rawValue, option: option))
    }

    func setRecording(_ on: Bool) {
        send(RelayCommand(kind: "setRecording", isRecording: on))
    }

    func takePhoto() {
        send(RelayCommand(kind: "takePhoto"))
    }

    func autofocus() {
        send(RelayCommand(kind: "autofocus"))
    }

    func autofocus(at point: CGPoint) {
        send(RelayCommand(kind: "autofocusAt", x: Double(point.x), y: Double(point.y)))
    }

    func focus(step: Int) {
        send(RelayCommand(kind: "focusStep", step: step))
    }

    func setCameraZoom(level: Int) {
        send(RelayCommand(kind: "setCameraZoom", zoomLevel: level))
    }

    func setVideoSystem(_ system: VideoSystem) {
        send(RelayCommand(kind: "setVideoSystem", videoSystem: system.rawValue))
    }

    func pauseLiveView() {
        paused = true
        send(RelayCommand(kind: "pauseLiveView"))
    }

    func resumeLiveView() {
        paused = false
        send(RelayCommand(kind: "resumeLiveView"))
    }
}
