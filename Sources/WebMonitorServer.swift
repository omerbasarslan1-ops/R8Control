import Foundation
import Network
import UIKit

/// Zero-install local HTTP + MJPEG server for iPad/Mac/phone Safari Director Mode with REC Tally.
final class WebMonitorServer {
    static let shared = WebMonitorServer()

    private let queue = DispatchQueue(label: "com.r8control.webmonitor.server")
    private var listener: NWListener?
    private var streamConnections: [ObjectIdentifier: NWConnection] = [:]
    private var lastFrameSentAt: TimeInterval = 0
    private let minFrameInterval: TimeInterval = 1.0 / 12.0 // Cap at ~12 fps for low heat & Wi-Fi stability

    private(set) var isRunning: Bool = false
    private(set) var port: UInt16 = WebMonitorProtocol.defaultPort
    private var currentStatus = WebMonitorStatus(isRecording: false)
    private var recordingStartedAt: Date?

    private init() {}

    var hasConnectedClients: Bool {
        return queue.sync { !streamConnections.isEmpty }
    }

    var urlString: String? {
        guard isRunning else { return nil }
        let ip = WebMonitorServer.localWiFiIPAddress() ?? "localhost"
        return "http://\(ip):\(port)"
    }

    func start(port: UInt16 = WebMonitorProtocol.defaultPort) -> Bool {
        return queue.sync {
            if isRunning { return true }
            guard let nwPort = NWEndpoint.Port(rawValue: port) else { return false }
            do {
                let params = NWParameters.tcp
                params.allowLocalEndpointReuse = true
                let newListener = try NWListener(using: params, on: nwPort)
                newListener.newConnectionHandler = { [weak self] conn in
                    self?.handleConnection(conn)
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
        for (_, conn) in streamConnections {
            conn.cancel()
        }
        streamConnections.removeAll()
    }

    func updateRecordingState(
        isRecording: Bool,
        iso: String = "",
        shutter: String = "",
        aperture: String = "",
        fps: String = "",
        lutName: String = ""
    ) {
        queue.async {
            if isRecording {
                if self.recordingStartedAt == nil {
                    self.recordingStartedAt = Date()
                }
            } else {
                self.recordingStartedAt = nil
            }
            let elapsed = self.recordingStartedAt.map { Int(max(0, Date().timeIntervalSince($0))) } ?? 0
            UIDevice.current.isBatteryMonitoringEnabled = true
            let level = UIDevice.current.batteryLevel
            let batteryPct: Int? = level >= 0 ? Int(level * 100) : nil
            let thermal = WebMonitorServer.thermalLabel()
            self.currentStatus = WebMonitorStatus(
                isRecording: isRecording,
                elapsedSeconds: elapsed,
                iso: iso.isEmpty ? self.currentStatus.iso : iso,
                shutter: shutter.isEmpty ? self.currentStatus.shutter : shutter,
                aperture: aperture.isEmpty ? self.currentStatus.aperture : aperture,
                fps: fps.isEmpty ? self.currentStatus.fps : fps,
                lutName: lutName.isEmpty ? self.currentStatus.lutName : lutName,
                batteryPercent: batteryPct,
                thermalLabel: thermal
            )
        }
    }

    func updateFrame(cgImage: CGImage) {
        queue.async {
            guard self.isRunning, !self.streamConnections.isEmpty else { return }
            let now = CFAbsoluteTimeGetCurrent()
            guard now - self.lastFrameSentAt >= self.minFrameInterval else { return }
            self.lastFrameSentAt = now

            guard let jpeg = UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.6) else { return }
            let packet = WebMonitorProtocol.mjpegFramePacket(jpegData: jpeg)
            for (id, conn) in self.streamConnections {
                conn.send(content: packet, completion: .contentProcessed { [weak self] error in
                    if error != nil {
                        self?.queue.async {
                            self?.streamConnections.removeValue(forKey: id)?.cancel()
                        }
                    }
                })
            }
        }
    }

    private func handleConnection(_ conn: NWConnection) {
        conn.start(queue: queue)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, _, error in
            guard let self = self, error == nil, let data = data,
                  let req = String(data: data, encoding: .utf8) else {
                conn.cancel()
                return
            }
            let path = WebMonitorProtocol.parseRequestPath(from: req)
            switch WebMonitorProtocol.route(path: path) {
            case .index:
                let resp = WebMonitorProtocol.indexHTMLResponse()
                conn.send(content: resp, completion: .contentProcessed { _ in conn.cancel() })
            case .status:
                let elapsed = self.recordingStartedAt.map { Int(max(0, Date().timeIntervalSince($0))) } ?? 0
                let liveStatus = WebMonitorStatus(
                    isRecording: self.currentStatus.isRecording,
                    elapsedSeconds: elapsed,
                    iso: self.currentStatus.iso,
                    shutter: self.currentStatus.shutter,
                    aperture: self.currentStatus.aperture,
                    fps: self.currentStatus.fps,
                    lutName: self.currentStatus.lutName,
                    batteryPercent: self.currentStatus.batteryPercent,
                    thermalLabel: WebMonitorServer.thermalLabel()
                )
                let resp = (try? WebMonitorProtocol.statusJSONResponse(liveStatus)) ??
                    WebMonitorProtocol.httpResponse(statusCode: 500, statusText: "Error", contentType: "text/plain", body: Data("encode error".utf8))
                conn.send(content: resp, completion: .contentProcessed { _ in conn.cancel() })
            case .stream:
                let id = ObjectIdentifier(conn)
                self.streamConnections[id] = conn
                conn.stateUpdateHandler = { [weak self] state in
                    switch state {
                    case .failed, .cancelled:
                        self?.streamConnections.removeValue(forKey: id)
                    default:
                        break
                    }
                }
                let header = WebMonitorProtocol.mjpegStreamHeader()
                conn.send(content: header, completion: .contentProcessed { [weak self] err in
                    if err != nil {
                        self?.streamConnections.removeValue(forKey: id)?.cancel()
                    }
                })
            case .notFound:
                let resp = WebMonitorProtocol.httpResponse(
                    statusCode: 404,
                    statusText: "Not Found",
                    contentType: "text/plain; charset=utf-8",
                    body: Data("Not Found".utf8)
                )
                conn.send(content: resp, completion: .contentProcessed { _ in conn.cancel() })
            }
        }
    }

    static func thermalLabel() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }

    static func localWiFiIPAddress() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
            let interface = ptr.pointee
            let addrFamily = interface.ifa_addr.pointee.sa_family
            if addrFamily == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                if name == "en0" || name == "en1" || name == "bridge100" {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    getnameinfo(interface.ifa_addr, socklen_t(interface.ifa_addr.pointee.sa_len),
                                &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST)
                    address = String(cString: hostname)
                    if name == "en0" { break }
                }
            }
        }
        return address
    }
}
