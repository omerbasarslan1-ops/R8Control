import Foundation
import Network

/// PTP/IP (TCP 15740) transport. It speaks the same interface as USBTransport, so USBCamera
/// drives the camera over Wi-Fi with the same command queue. Card browsing stays USB-only.
@available(iOS 15.2, *)
final class PTPIPTransport: USBTransport {
    private let host: String
    private var command: NWConnection?
    private var event: NWConnection?
    private var pending: (tx: UInt32, done: (Data, Data, Error?) -> Void)?
    private var incoming = Data()
    private var ready = false
    private var closed = false

    init(host: String) {
        self.host = host
        super.init()
    }

    override func start() {
        closed = false
        command = open("command") { [weak self] c in self?.initCommand(c) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            if let self = self, !self.ready { self.fail("no answer from \(self.host)") }
        }
    }

    override func stop() {
        closed = true
        command?.cancel()
        event?.cancel()
        command = nil
        event = nil
        pending = nil
    }

    override func send(_ command: Data, outData: Data?, completion: @escaping (Data, Data, Error?) -> Void) {
        guard let c = self.command, command.count >= 12 else {
            completion(Data(), Data(), NSError(domain: "PTPIP", code: 1, userInfo: [NSLocalizedDescriptionKey: "Not connected"]))
            return
        }
        let tx = command.le32(8)
        pending = (tx, completion)
        incoming = Data()
        var request = Data()
        request.appendLE(outData == nil ? 1 : 2)
        request.appendLE16(command.le16(6))
        request.appendLE(tx)
        request.append(Data(command.dropFirst(12)))
        write(c, 6, request)
        if let out = outData {
            var start = Data()
            start.appendLE(tx)
            start.appendLE(UInt32(out.count))
            start.appendLE(0)
            write(c, 9, start)
            var end = Data()
            end.appendLE(tx)
            end.append(out)
            write(c, 12, end)
        }
    }

    private func open(_ channel: String, _ then: @escaping (NWConnection) -> Void) -> NWConnection {
        let c = NWConnection(host: NWEndpoint.Host(host), port: 15740, using: .tcp)
        c.stateUpdateHandler = { [weak self, weak c] state in
            guard let c = c else { return }
            switch state {
            case .ready:
                DebugLog.shared.add("PTP/IP: \(channel) channel TCP connected")
                then(c)
            case .waiting(let error):
                DebugLog.shared.add("PTP/IP: waiting (\(error.localizedDescription)). Check Local Network permission and the IP")
            case .failed(let error): self?.fail(error.localizedDescription)
            default: break
            }
        }
        c.start(queue: .main)
        return c
    }

    private func fail(_ reason: String) {
        guard !closed else { return }
        let waiting = pending
        stop()
        DebugLog.shared.add("PTP/IP: \(reason)")
        onLost?("Wi-Fi: \(reason)")
        waiting?.done(Data(), Data(), nil)
    }

    private func write(_ c: NWConnection, _ type: UInt32, _ body: Data) {
        var packet = Data()
        packet.appendLE(UInt32(8 + body.count))
        packet.appendLE(type)
        packet.append(body)
        c.send(content: packet, completion: .contentProcessed { [weak self] error in
            if let error = error { self?.fail(error.localizedDescription) }
        })
    }

    private func read(_ c: NWConnection, _ done: @escaping (UInt32, Data) -> Void) {
        c.receive(minimumIncompleteLength: 8, maximumLength: 8) { [weak self] head, _, isComplete, error in
            guard let self = self, !self.closed else { return }
            guard let head = head, head.count == 8, head.le32(0) >= 8, head.le32(0) < 20_000_000 else {
                let got = head?.map { String(format: "%02X", $0) }.joined() ?? "nothing"
                self.fail("connection closed (got \(got), complete \(isComplete), error \(error?.localizedDescription ?? "none"))")
                return
            }
            let type = head.le32(4)
            let length = Int(head.le32(0)) - 8
            if length == 0 { done(type, Data()); return }
            c.receive(minimumIncompleteLength: length, maximumLength: length) { [weak self] body, _, _, _ in
                guard let body = body, body.count == length else { self?.fail("connection closed"); return }
                done(type, body)
            }
        }
    }

    private func clientGUID() -> Data {
        if let saved = UserDefaults.standard.data(forKey: "ptpip.guid"), saved.count == 16 { return saved }
        let fresh = Data((0..<16).map { _ in UInt8.random(in: 0...255) })
        UserDefaults.standard.set(fresh, forKey: "ptpip.guid")
        return fresh
    }

    private func initCommand(_ c: NWConnection) {
        var body = clientGUID()
        "R8Control".utf16.forEach { body.appendLE16($0) }
        body.appendLE16(0)
        body.appendLE(0x0001_0000)
        write(c, 1, body)
        DebugLog.shared.add("PTP/IP: handshake sent, waiting for the camera (confirm on its screen if asked)")
        read(c) { [weak self] type, reply in
            guard let self = self else { return }
            guard type == 2, reply.count >= 4 else {
                self.fail("camera rejected the connection (packet type \(type))")
                return
            }
            let number = reply.le32(0)
            DebugLog.shared.add("PTP/IP: camera accepted, opening event channel")
            self.event = self.open("event") { [weak self] e in self?.initEvent(e, number) }
        }
    }

    private func initEvent(_ e: NWConnection, _ number: UInt32) {
        var body = Data()
        body.appendLE(number)
        write(e, 3, body)
        DebugLog.shared.add("PTP/IP: event init sent (connection \(number)), waiting for ack")
        // Name the step that stalls instead of waiting silently for the 60 s limit.
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            if let self = self, !self.ready { self.fail("stalled after camera approval, see the last PTP/IP step above") }
        }
        read(e) { [weak self] type, _ in
            guard let self = self, let c = self.command else { return }
            DebugLog.shared.add("PTP/IP: event channel replied, packet type \(type)")
            guard type == 4 else { self.fail("event channel refused"); return }
            self.drainEvents(e)
            self.readCommand(c)
            var open = Data()
            open.appendLE(16)
            open.appendLE16(1)
            open.appendLE16(0x1002)
            open.appendLE(0)
            open.appendLE(1)
            DebugLog.shared.add("PTP/IP: OpenSession sent, waiting for response")
            self.send(open, outData: nil) { [weak self] response, _, _ in
                guard let self = self else { return }
                let code = response.count >= 8 ? response.le16(6) : 0
                DebugLog.shared.add(String(format: "PTP/IP: OpenSession response 0x%04X", code))
                guard code == 0x2001 || code == 0x201E else { self.fail("could not open a session"); return }
                self.ready = true
                self.onReady?("Camera at \(self.host)")
            }
        }
    }

    private func drainEvents(_ e: NWConnection) {
        read(e) { [weak self] type, _ in
            if type == 13 { self?.write(e, 14, Data()) }
            self?.drainEvents(e)
        }
    }

    private func readCommand(_ c: NWConnection) {
        read(c) { [weak self] type, body in
            guard let self = self else { return }
            if (type == 10 || type == 12), body.count >= 4, body.le32(0) == self.pending?.tx {
                self.incoming.append(Data(body.dropFirst(4)))
            } else if type == 7, body.count >= 6, let p = self.pending, body.le32(2) == p.tx {
                var response = Data()
                response.appendLE(12)
                response.appendLE16(3)
                response.appendLE16(body.le16(0))
                response.appendLE(p.tx)
                let data = self.incoming
                self.pending = nil
                p.done(response, data, nil)
            }
            if !self.ready { DebugLog.shared.add("PTP/IP: command channel packet type \(type), \(body.count) bytes") }
            self.readCommand(c)
        }
    }
}
