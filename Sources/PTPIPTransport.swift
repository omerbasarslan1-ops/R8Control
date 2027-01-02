import Foundation
import Network

/// PTP/IP (TCP 15740) transport. It speaks the same interface as USBTransport, so USBCamera
/// drives the camera over Wi-Fi with the same command queue. Card browsing stays USB-only.
final class PTPIPTransport: USBTransport {
    let host: String
    private var command: NWConnection?
    private var event: NWConnection?
    private var pending: (tx: UInt32, done: (Data, Data, Error?) -> Void)?
    private var incoming = Data()
    private var ready = false
    private var closed = false
    private var generation = 0
    private var connectTimeoutWork: DispatchWorkItem?
    private var eventTimeoutWork: DispatchWorkItem?
    private var reconnectWork: DispatchWorkItem?
    private var everReady = false
    private var reconnects = 0

    init(host: String) {
        self.host = host
        super.init()
    }

    override func start() {
        stop()
        closed = false
        ready = false
        generation += 1
        let gen = generation
        command = open("command", gen: gen) { [weak self] c in self?.initCommand(c, gen: gen) }
        let timeout = DispatchWorkItem { [weak self] in
            guard let self = self, self.generation == gen, !self.ready, !self.closed else { return }
            self.fail("no answer from \(self.host)")
        }
        connectTimeoutWork = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: timeout)
    }

    override func stop() {
        closed = true
        ready = false
        reconnectWork?.cancel()
        reconnectWork = nil
        connectTimeoutWork?.cancel()
        connectTimeoutWork = nil
        eventTimeoutWork?.cancel()
        eventTimeoutWork = nil
        command?.cancel()
        event?.cancel()
        command = nil
        event = nil
        let stale = pending
        pending = nil
        incoming = Data()
        stale?.done(Data(), Data(), nil)
    }

    override func send(_ command: Data, outData: Data?, completion: @escaping (Data, Data, Error?) -> Void) {
        guard let c = self.command, !closed, command.count >= 12 else {
            completion(Data(), Data(), NSError(domain: "PTPIP", code: 1, userInfo: [NSLocalizedDescriptionKey: "Not connected"]))
            return
        }
        if let prev = pending {
            pending = nil
            prev.done(Data(), Data(), NSError(domain: "PTPIP", code: 2, userInfo: [NSLocalizedDescriptionKey: "Request superseded"]))
        }
        let tx = command.le32(8)
        pending = (tx, completion)
        incoming = Data()
        write(c, 6, PTPIPPacket.operationRequest(command, hasDataOut: outData != nil))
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

    private func open(_ channel: String, gen: Int, _ then: @escaping (NWConnection) -> Void) -> NWConnection {
        // A camera access point has no internet, so keep iOS from trying cellular.
        // (Prohibit rather than require Wi-Fi: the phone's own hotspot must still work.)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true // small PTP requests must not wait on Nagle
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.prohibitedInterfaceTypes = [.cellular]
        let c = NWConnection(host: NWEndpoint.Host(host), port: 15740, using: parameters)
        c.stateUpdateHandler = { [weak self] state in
            guard let self = self, self.generation == gen, !self.closed else { return }
            switch state {
            case .ready:
                DebugLog.shared.add("PTP/IP: \(channel) channel TCP connected")
                then(c)
            case .waiting(let error):
                DebugLog.shared.add("PTP/IP: waiting (\(error.localizedDescription)). Check Local Network permission and the IP")
                // Nothing retries on its own after a refusal or the permission prompt.
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self, weak c] in
                    guard let self = self, self.generation == gen, !self.closed,
                          let c = c, case .waiting = c.state else { return }
                    c.restart()
                }
            case .failed(let error):
                self.fail(error.localizedDescription)
            default:
                break
            }
        }
        c.start(queue: .main)
        return c
    }

    private func fail(_ reason: String) {
        guard !closed else { return }
        DebugLog.shared.add("PTP/IP: \(reason)")
        stop()
        onLost?("Wi-Fi: \(reason)")
        // A dropped session comes back by itself; a camera that never accepted is not hammered.
        guard everReady, reconnects < 3 else { return }
        reconnects += 1
        let work = DispatchWorkItem { [weak self] in self?.start() }
        reconnectWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    private func write(_ c: NWConnection, _ type: UInt32, _ body: Data) {
        c.send(content: PTPIPPacket.frame(type, body), completion: .contentProcessed { [weak self, weak c] error in
            if let error = error, let self = self, !self.closed, c === self.command || c === self.event { self.fail(error.localizedDescription) }
        })
    }

    private func read(_ c: NWConnection, gen: Int, _ done: @escaping (UInt32, Data) -> Void) {
        c.receive(minimumIncompleteLength: 8, maximumLength: 8) { [weak self] head, _, isComplete, error in
            guard let self = self, self.generation == gen, !self.closed else { return }
            guard let head = head, head.count == 8, head.le32(0) >= 8, head.le32(0) < 20_000_000 else {
                let got = head?.map { String(format: "%02X", $0) }.joined() ?? "nothing"
                self.fail("connection closed (got \(got), complete \(isComplete), error \(error?.localizedDescription ?? "none"))")
                return
            }
            let type = head.le32(4)
            let length = Int(head.le32(0)) - 8
            if length == 0 { done(type, Data()); return }
            c.receive(minimumIncompleteLength: length, maximumLength: length) { [weak self] body, _, bodyComplete, bodyError in
                guard let self = self, self.generation == gen, !self.closed else { return }
                guard let body = body, body.count == length else {
                    self.fail("connection closed mid-packet (complete \(bodyComplete), error \(bodyError?.localizedDescription ?? "none"))")
                    return
                }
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

    private func initCommand(_ c: NWConnection, gen: Int) {
        var body = clientGUID()
        "R8Control".utf16.forEach { body.appendLE16($0) }
        body.appendLE16(0)
        body.appendLE(0x0001_0000)
        write(c, 1, body)
        DebugLog.shared.add("PTP/IP: handshake sent, waiting for the camera (confirm on its screen if asked)")
        read(c, gen: gen) { [weak self] type, reply in
            guard let self = self, self.generation == gen, !self.closed else { return }
            guard type == 2, reply.count >= 4 else {
                DebugLog.shared.add("PTP/IP: rejected, packet type \(type)")
                self.fail(type == 5 ? PTPIPPacket.initFailMessage(reply) : "unexpected reply \(type)")
                return
            }
            let number = reply.le32(0)
            DebugLog.shared.add("PTP/IP: camera accepted, opening event channel")
            self.event = self.open("event", gen: gen) { [weak self] e in self?.initEvent(e, number, gen: gen) }
        }
    }

    private func initEvent(_ e: NWConnection, _ number: UInt32, gen: Int) {
        var body = Data()
        body.appendLE(number)
        write(e, 3, body)
        DebugLog.shared.add("PTP/IP: event init sent (connection \(number)), waiting for ack")
        eventTimeoutWork?.cancel()
        let stall = DispatchWorkItem { [weak self] in
            guard let self = self, self.generation == gen, !self.ready, !self.closed else { return }
            self.fail("stalled after camera approval, see the last PTP/IP step above")
        }
        eventTimeoutWork = stall
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: stall)
        read(e, gen: gen) { [weak self] type, _ in
            guard let self = self, self.generation == gen, !self.closed, let c = self.command else { return }
            DebugLog.shared.add("PTP/IP: event channel replied, packet type \(type)")
            guard type == 4 else { self.fail("event channel refused"); return }
            self.drainEvents(e, gen: gen)
            self.readCommand(c, gen: gen)
            var open = Data()
            open.appendLE(16)
            open.appendLE16(1)
            open.appendLE16(0x1002)
            open.appendLE(0)
            open.appendLE(1)
            DebugLog.shared.add("PTP/IP: OpenSession sent, waiting for response")
            self.send(open, outData: nil) { [weak self] response, _, _ in
                guard let self = self, self.generation == gen, !self.closed else { return }
                let code = response.count >= 8 ? response.le16(6) : 0
                DebugLog.shared.add(String(format: "PTP/IP: OpenSession response 0x%04X", code))
                guard code == 0x2001 || code == 0x201E else { self.fail("could not open a session"); return }
                self.connectTimeoutWork?.cancel()
                self.connectTimeoutWork = nil
                self.eventTimeoutWork?.cancel()
                self.eventTimeoutWork = nil
                self.ready = true
                self.everReady = true
                self.reconnects = 0
                self.onReady?("Camera at \(self.host)")
            }
        }
    }

    private func drainEvents(_ e: NWConnection, gen: Int) {
        read(e, gen: gen) { [weak self] type, _ in
            guard let self = self, self.generation == gen, !self.closed else { return }
            if type == 13 { self.write(e, 14, Data()) }
            self.drainEvents(e, gen: gen)
        }
    }

    private func readCommand(_ c: NWConnection, gen: Int) {
        read(c, gen: gen) { [weak self] type, body in
            guard let self = self, self.generation == gen, !self.closed else { return }
            if type == 9, body.count >= 4, body.le32(0) == self.pending?.tx {
                self.incoming = Data()
            } else if (type == 10 || type == 12), body.count >= 4, body.le32(0) == self.pending?.tx {
                self.incoming.append(Data(body.dropFirst(4)))
            } else if type == 11, body.count >= 4, let p = self.pending, body.le32(0) == p.tx {
                self.pending = nil
                self.incoming = Data()
                p.done(Data(), Data(), NSError(domain: "PTPIP", code: 3, userInfo: [NSLocalizedDescriptionKey: "Transaction cancelled"]))
            } else if type == 7, let p = self.pending, let response = PTPIPPacket.response(from: body, transaction: p.tx) {
                let data = self.incoming
                self.incoming = Data()
                self.pending = nil
                p.done(response, data, nil)
            }
            if !self.ready { DebugLog.shared.add("PTP/IP: command channel packet type \(type), \(body.count) bytes") }
            self.readCommand(c, gen: gen)
        }
    }
}
