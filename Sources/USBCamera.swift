import Foundation

/// Canon EOS PTP over USB. Operation codes follow libgphoto2.
@available(iOS 15.2, *)
final class USBCamera: Camera {
    weak var delegate: CameraDelegate?

    private enum Op {
        static let setValue: UInt16 = 0x9110
        static let remoteMode: UInt16 = 0x9114
        static let eventMode: UInt16 = 0x9115
        static let getEvent: UInt16 = 0x9116
        static let releaseOn: UInt16 = 0x9128
        static let releaseOff: UInt16 = 0x9129
        static let keepOn: UInt16 = 0x911D
        static let viewFinder: UInt16 = 0x9153
        static let driveLens: UInt16 = 0x9155
        static let doAF: UInt16 = 0x9154
        static let cancelAF: UInt16 = 0x9160
    }
    private let props: [Setting: UInt32] = [
        .aperture: 0xD101, .shutter: 0xD102, .iso: 0xD103, .ev: 0xD104, .wb: 0xD109, .kelvin: 0xD10A,
        .imageQuality: 0xD106, .imageStabilization: 0xD150, .videoSystem: 0xD151, .movieMode: 0xD152
    ]
    private let outputDeviceProp: UInt32 = 0xD1B0
    private let recordProp: UInt32 = 0xD1B8

    private struct Request {
        let code: UInt16
        let params: [UInt32]
        let out: Data?
        let done: (Data, UInt16) -> Void
    }

    private let usb = USBTransport()
    private var queue: [Request] = []
    private var busy = false
    private var sendTimer: Timer?
    private var running = false
    private var transaction: UInt32 = 0
    private var current: [Setting: UInt32] = [:]
    private var available: [Setting: [UInt32]] = [:]
    private var lastEvent = Date.distantPast
    private var lastKeepOn = Date()

    func connect() {
        delegate?.cameraStatus("USB: plug in the camera and turn it on")
        usb.onReady = { [weak self] name in self?.begin(name) }
        usb.onLost = { [weak self] reason in
            self?.running = false
            self?.queue.removeAll()
            self?.busy = false
            self?.delegate?.cameraStatus(reason)
        }
        usb.start()
    }

    func disconnect() {
        guard running else { usb.stop(); return }
        running = false
        sendTimer?.invalidate()
        sendTimer = nil
        queue.removeAll()
        setProp(outputDeviceProp, 0)
        send(Op.remoteMode, [0]) { [weak self] _, _ in self?.usb.stop() }
    }

    private func begin(_ name: String) {
        running = true
        delegate?.cameraStatus("USB: \(name)")
        send(Op.remoteMode, [1])
        send(Op.eventMode, [1])
        pollEvents()
        setProp(outputDeviceProp, 2)
        nextFrame()
    }

    // MARK: Transactions, strictly one at a time
    private func send(_ code: UInt16, _ params: [UInt32] = [], out: Data? = nil,
                      done: @escaping (Data, UInt16) -> Void = { _, _ in }) {
        queue.append(Request(code: code, params: params, out: out, done: done))
        pump()
    }

    private func pump() {
        guard !busy, !queue.isEmpty else { return }
        busy = true
        let r = queue.removeFirst()
        transaction &+= 1
        var cmd = Data()
        cmd.appendLE(UInt32(12 + 4 * r.params.count))
        cmd.appendLE16(1)
        cmd.appendLE16(r.code)
        cmd.appendLE(transaction)
        r.params.forEach { cmd.appendLE($0) }
        sendTimer?.invalidate()
        sendTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            self.busy = false
            self.delegate?.cameraStatus("USB: command timeout")
            r.done(Data(), 0xFFFF)
            self.pump()
        }
        usb.send(cmd, outData: r.out) { [weak self] a, b, error in
            guard let self = self else { return }
            self.sendTimer?.invalidate()
            self.sendTimer = nil
            self.busy = false
            // Pick out which buffer is the PTP response container.
            let aIsResponse = USBCamera.isResponse(a)
            let response = aIsResponse ? a : b
            let payload = aIsResponse ? b : a
            let code = response.count >= 8 ? response.le16(6) : 0
            if let error = error { self.delegate?.cameraStatus("USB: \(error.localizedDescription)") }
            r.done(payload, code)
            self.pump()
        }
    }

    private static func isResponse(_ d: Data) -> Bool {
        return d.count >= 12 && d.count <= 32 && d.le16(4) == 3 && Int(d.le32(0)) == d.count
    }

    private func setProp(_ prop: UInt32, _ value: UInt32, done: @escaping (Bool) -> Void = { _ in }) {
        var d = Data()
        d.appendLE(12)
        d.appendLE(prop)
        d.appendLE(value)
        send(Op.setValue, [], out: d) { _, code in done(code == 0x2001) }
    }

    // MARK: Live view and events
    private func nextFrame() {
        guard running else { return }
        if Date().timeIntervalSince(lastEvent) > 0.6 { pollEvents() }
        if Date().timeIntervalSince(lastKeepOn) > 20 { lastKeepOn = Date(); send(Op.keepOn) }
        send(Op.viewFinder, [0x0020_0000, 0, 0]) { [weak self] data, _ in
            guard let self = self else { return }
            var delay = 0.1
            if let start = data.range(of: Data([0xFF, 0xD8, 0xFF])),
               let end = data.range(of: Data([0xFF, 0xD9]), options: .backwards),
               end.upperBound > start.lowerBound {
                self.delegate?.cameraFrame(data.subdata(in: start.lowerBound..<end.upperBound))
                delay = 0.015
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self.nextFrame() }
        }
    }

    private func pollEvents() {
        lastEvent = Date()
        send(Op.getEvent) { [weak self] data, _ in self?.parseEvents(data) }
    }

    private func parseEvents(_ d: Data) {
        var offset = 0
        var changed = Set<Setting>()
        while offset + 8 <= d.count {
            let size = Int(d.le32(offset))
            let type = d.le32(offset + 4)
            if size < 8 || offset + size > d.count || type == 0 { break }
            if size >= 16 {
                let prop = d.le32(offset + 8)
                if type == 0xC189 {
                    let value = d.le32(offset + 12)
                    if prop == recordProp { delegate?.cameraRecording(value != 0) }
                    for (s, p) in props where p == prop { current[s] = value; changed.insert(s) }
                } else if type == 0xC18A, size >= 20 {
                    let count = Int(d.le32(offset + 16))
                    if count > 0, count < 512, 20 + count * 4 <= size {
                        let values = (0..<count).map { d.le32(offset + 20 + $0 * 4) }
                        for (s, p) in props where p == prop { available[s] = values; changed.insert(s) }
                    }
                }
            }
            offset += size
        }
        for s in changed { publish(s) }
    }

    private func publish(_ s: Setting) {
        var values = available[s] ?? []
        if s == .kelvin, values.isEmpty { values = stride(from: 2500, through: 10000, by: 100).map { UInt32($0) } }
        let now = current[s].map { CanonValues.name(s, $0) } ?? "--"
        delegate?.cameraSetting(s, SettingState(current: now, options: values.map { CanonValues.name(s, $0) }))
    }

    // MARK: Controls
    func set(_ setting: Setting, to option: String) {
        var values = available[setting] ?? []
        if setting == .kelvin, values.isEmpty { values = stride(from: 2500, through: 10000, by: 100).map { UInt32($0) } }
        guard let prop = props[setting],
              let raw = values.first(where: { CanonValues.name(setting, $0) == option }) else { return }
        setProp(prop, raw) { [weak self] ok in
            guard let self = self else { return }
            if ok { self.current[setting] = raw; self.publish(setting) }
            else { self.delegate?.cameraStatus("Camera refused \(setting.title) (check mode dial)") }
        }
    }

    func setRecording(_ on: Bool) {
        setProp(recordProp, on ? 4 : 0) { [weak self] ok in
            if ok { self?.delegate?.cameraRecording(on) }
            else { self?.delegate?.cameraStatus("Record refused: set camera to movie mode") }
        }
    }

    func takePhoto() {
        send(Op.releaseOn, [1, 0])
        send(Op.releaseOn, [2, 0])
        send(Op.releaseOff, [2])
        send(Op.releaseOff, [1])
    }

    func autofocus() {
        send(Op.doAF)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.send(Op.cancelAF) }
    }

    func focus(step: Int) {
        let size = UInt32(min(max(abs(step), 1), 3))
        send(Op.driveLens, [step < 0 ? size : 0x8000 | size])
    }
}

enum CanonValues {
    static func name(_ s: Setting, _ v: UInt32) -> String {
        switch s {
        case .iso:
            if v == 0 { return "Auto" }
            return "\(nice(100 * pow(2, (Double(v) - 72) / 8), [100,125,160,200,250,320,400,500,640,800,1000,1250,1600,2000,2500,3200,4000,5000,6400,8000,10000,12800,16000,20000,25600,32000,40000,51200,64000,80000,102400]))"
        case .shutter:
            let seconds = pow(2, (56 - Double(v)) / 8)
            if seconds >= 0.3 { return String(format: "%g\"", (seconds * 10).rounded() / 10) }
            return "1/\(nice(1 / seconds, [4,5,6,8,10,13,15,20,25,30,40,50,60,80,100,125,160,200,250,320,400,500,640,800,1000,1250,1600,2000,2500,3200,4000,5000,6400,8000,10000,12800,16000]))"
        case .aperture:
            let f = pow(2, (Double(v) - 8) / 16)
            let stops: [Double] = [1.2,1.4,1.6,1.8,2,2.2,2.5,2.8,3.2,3.5,4,4.5,5,5.6,6.3,7.1,8,9,10,11,13,14,16,18,20,22,25,29,32,36,40]
            let best = stops.min { abs(log($0 / f)) < abs(log($1 / f)) } ?? f
            return String(format: "f/%g", best)
        case .wb:
            let names: [UInt32: String] = [0: "Auto", 1: "Daylight", 2: "Cloudy", 3: "Tungsten", 4: "Fluorescent",
                                           5: "Flash", 6: "Custom", 8: "Shade", 9: "Kelvin", 23: "AWB White"]
            return names[v] ?? "WB \(v)"
        case .kelvin:
            return "\(v)K"
        case .ev:
            let signed = Int(Int8(bitPattern: UInt8(v & 0xFF)))
            return String(format: "%+.1f", Double(signed) / 8)
        case .imageStabilization:
            return v == 0 ? "OFF" : "ON"
        case .videoSystem:
            return v == 0 ? "NTSC" : "PAL"
        case .imageQuality:
            switch v {
            case 0: return "JPEG"
            case 1: return "RAW"
            case 2: return "CRAW"
            default: return "\(v)"
            }
        case .movieMode:
            return v == 0 ? "OFF" : "ON"
        }
    }
    private static func nice(_ x: Double, _ list: [Int]) -> Int {
        return list.min { abs(log(Double($0) / x)) < abs(log(Double($1) / x)) } ?? Int(x)
    }
}

extension Data {
    mutating func appendLE16(_ v: UInt16) { append(UInt8(v & 0xFF)); append(UInt8(v >> 8)) }
    mutating func appendLE(_ v: UInt32) { for i in 0..<4 { append(UInt8((v >> UInt32(8 * i)) & 0xFF)) } }
    func le16(_ o: Int) -> UInt16 {
        let i = startIndex + o
        return UInt16(self[i]) | UInt16(self[i + 1]) << 8
    }
    func le32(_ o: Int) -> UInt32 {
        let i = startIndex + o
        return UInt32(self[i]) | UInt32(self[i + 1]) << 8 | UInt32(self[i + 2]) << 16 | UInt32(self[i + 3]) << 24
    }
}
