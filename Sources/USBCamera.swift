import Foundation
import UIKit

/// Canon EOS PTP over USB. Operation codes follow libgphoto2.
@available(iOS 15.2, *)
final class USBCamera: Camera {
    weak var delegate: CameraDelegate?

    private enum Op {
        static let setValue: UInt16 = 0x9110
        static let remoteMode: UInt16 = 0x9114
        static let eventMode: UInt16 = 0x9115
        static let getEvent: UInt16 = 0x9116
        static let keepOn: UInt16 = 0x911D
        static let releaseOn: UInt16 = 0x9128
        static let releaseOff: UInt16 = 0x9129
        static let viewFinder: UInt16 = 0x9153
        static let doAF: UInt16 = 0x9154
        static let driveLens: UInt16 = 0x9155
        static let touchAF: UInt16 = 0x915B
        static let cancelAF: UInt16 = 0x9160
    }

    private let props: [Setting: UInt32] = [
        .aperture: 0xD101,
        .shutter: 0xD102,
        .iso: 0xD103,
        .ev: 0xD104,
        .wb: 0xD109,
        .kelvin: 0xD10A,
        .framerate: 0xD1BB // PTP_DPC_CANON_EOS_MovSize
    ]
    private let captureTargetProp: UInt32 = 0xD11C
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
    private var running = false
    private var liveViewPaused = false
    private var transaction: UInt32 = 0
    private var current: [Setting: UInt32] = [:]
    private var available: [Setting: [UInt32]] = [:]
    private var captureTargetCurrent: UInt32?
    private var captureTargetAvailable: [UInt32] = []
    private var liveFrameSize = CGSize(width: 960, height: 640)
    private var lastEvent = Date.distantPast
    private var lastKeepOn = Date()
    private var lastRecordingState = false

    func connect() {
        lastRecordingState = false
        delegate?.cameraRecording(false)
        delegate?.cameraStatus("USB: plug in the camera and turn it on")
        usb.onReady = { [weak self] name in self?.begin(name) }
        usb.onLost = { [weak self] reason in
            guard let self = self else { return }
            self.running = false
            self.liveViewPaused = false
            self.queue.removeAll()
            self.busy = false
            self.lastRecordingState = false
            self.delegate?.cameraRecording(false)
            self.delegate?.cameraStatus(reason)
        }
        usb.start()
    }

    func disconnect() {
        guard running else { usb.stop(); return }
        running = false
        liveViewPaused = false
        queue.removeAll()
        lastRecordingState = false
        delegate?.cameraRecording(false)
        setProp(outputDeviceProp, 0)
        send(Op.remoteMode, [0]) { [weak self] _, _ in self?.usb.stop() }
    }

    func pauseLiveView() { liveViewPaused = true }

    func resumeLiveView() {
        guard running, liveViewPaused else { return }
        liveViewPaused = false
        nextFrame()
    }

    private func begin(_ name: String) {
        running = true
        liveViewPaused = false
        lastRecordingState = false
        delegate?.cameraRecording(false)
        delegate?.cameraStatus("USB: \(name)")
        send(Op.remoteMode, [1])
        send(Op.eventMode, [1])
        // Ensure stills/movies default to the SD card rather than host RAM when supported.
        setProp(captureTargetProp, 1) { _, _ in }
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
        usb.send(cmd, outData: r.out) { [weak self] a, b, error in
            guard let self = self else { return }
            self.busy = false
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

    private func setProp(_ prop: UInt32, _ value: UInt32, done: @escaping (Bool, UInt16) -> Void = { _, _ in }) {
        var d = Data()
        d.appendLE(12)
        d.appendLE(prop)
        d.appendLE(value)
        send(Op.setValue, [], out: d) { _, code in done(code == 0x2001, code) }
    }

    // MARK: Live view and events
    private func nextFrame() {
        guard running, !liveViewPaused else { return }
        if Date().timeIntervalSince(lastEvent) > 0.6 { pollEvents() }
        if Date().timeIntervalSince(lastKeepOn) > 20 { lastKeepOn = Date(); send(Op.keepOn) }
        send(Op.viewFinder, [0x0020_0000, 0, 0]) { [weak self] data, _ in
            guard let self = self, self.running, !self.liveViewPaused else { return }
            var delay = 0.08
            if let start = data.range(of: Data([0xFF, 0xD8, 0xFF])),
               let end = data.range(of: Data([0xFF, 0xD9]), options: .backwards),
               end.upperBound > start.lowerBound {
                let jpeg = data.subdata(in: start.lowerBound..<end.upperBound)
                if let img = UIImage(data: jpeg), let cg = img.cgImage {
                    self.liveFrameSize = CGSize(width: cg.width, height: cg.height)
                }
                self.delegate?.cameraFrame(jpeg)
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
                    if prop == recordProp {
                        // Canon EOS R cameras report non-zero standby values (e.g. 3) when NOT recording.
                        // Value 4 means actively recording to the memory card.
                        let isRec = (value == 4)
                        if isRec != lastRecordingState {
                            lastRecordingState = isRec
                            delegate?.cameraRecording(isRec)
                        }
                    } else if prop == captureTargetProp {
                        captureTargetCurrent = value
                    }
                    for (s, p) in props where p == prop { current[s] = value; changed.insert(s) }
                } else if type == 0xC18A, size >= 20 {
                    let count = Int(d.le32(offset + 16))
                    if count > 0, count < 512, 20 + count * 4 <= size {
                        let values = (0..<count).map { d.le32(offset + 20 + $0 * 4) }
                        if prop == captureTargetProp { captureTargetAvailable = values }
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
        setProp(prop, raw) { [weak self] ok, code in
            guard let self = self else { return }
            if ok {
                self.current[setting] = raw
                self.publish(setting)
            } else {
                self.delegate?.cameraStatus(String(format: "Camera refused %@ (0x%04X)", setting.title, code))
            }
        }
    }

    func setRecording(_ on: Bool) {
        let startBlock: () -> Void = { [weak self] in
            guard let self = self else { return }
            let targetValue: UInt32 = on ? 4 : 0
            self.setProp(self.recordProp, targetValue) { [weak self] ok, code in
                guard let self = self else { return }
                if ok {
                    self.lastRecordingState = on
                    self.delegate?.cameraRecording(on)
                } else {
                    self.delegate?.cameraStatus(String(format: "Record refused (0x%04X): check Movie mode & SD card", code))
                }
                // Re-sync actual recording state from camera events.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                    self?.pollEvents()
                }
            }
        }

        if on, let cardVal = preferredCardTarget(), captureTargetCurrent != cardVal {
            setProp(captureTargetProp, cardVal) { [weak self] _, _ in
                self?.captureTargetCurrent = cardVal
                startBlock()
            }
        } else {
            startBlock()
        }
    }

    private func preferredCardTarget() -> UInt32? {
        if captureTargetAvailable.contains(2) { return 2 }
        if captureTargetAvailable.contains(1) { return 1 }
        return captureTargetAvailable.first(where: { $0 != 0 }) ?? 1
    }

    func takePhoto() {
        send(Op.releaseOn, [1, 0])
        send(Op.releaseOn, [2, 0])
        send(Op.releaseOff, [2])
        send(Op.releaseOff, [1])
    }

    func autofocus() {
        send(Op.doAF)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in self?.send(Op.cancelAF) }
    }

    func autofocus(at point: CGPoint) {
        let cx = UInt32(max(0, min(1, point.x)) * liveFrameSize.width)
        let cy = UInt32(max(0, min(1, point.y)) * liveFrameSize.height)
        send(Op.touchAF, [1, cx, cy]) { [weak self] _, code in
            guard let self = self else { return }
            if code != 0x2001 {
                self.delegate?.cameraStatus(String(format: "Touch AF fallback (0x%04X)", code))
            }
            self.send(Op.doAF)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in self?.send(Op.cancelAF) }
        }
    }

    func focus(step: Int) {
        let size = UInt32(min(max(abs(step), 1), 3))
        send(Op.driveLens, [step < 0 ? size : 0x8000 | size])
    }

    // MARK: Card Browser
    func listCardMedia(_ done: @escaping ([CardMediaItem], String?) -> Void) {
        let raw = usb.mediaFileDescriptors()
        let items: [CardMediaItem] = raw.compactMap { d in
            guard let id = d["id"] as? String,
                  let name = d["name"] as? String else { return nil }
            let isVideo = (d["isVideo"] as? Bool) ?? false
            let size = (d["size"] as? NSNumber)?.int64Value ?? 0
            let date = d["date"] as? Date
            return CardMediaItem(id: id, name: name, path: name, isVideo: isVideo, sizeBytes: size, createdAt: date, thumbnail: nil)
        }
        let sorted = items.sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
        done(sorted, sorted.isEmpty ? "No files found yet on camera card (wait a second and refresh)." : nil)
    }

    func fetchThumbnail(for item: CardMediaItem, done: @escaping (UIImage?) -> Void) {
        usb.fetchThumbnail(forIdentifier: item.id, completion: done)
    }

    func downloadCardMedia(_ item: CardMediaItem,
                           progress: @escaping (Double) -> Void,
                           done: @escaping (URL?, String?) -> Void) {
        progress(0.2)
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent(item.name)
        usb.downloadFile(forIdentifier: item.id, to: dest) { url, error in
            progress(1.0)
            if let error = error {
                done(nil, error.localizedDescription)
            } else {
                done(url, nil)
            }
        }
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
        case .framerate:
            let names: [UInt32: String] = [
                0: "4K 24p", 1: "4K 25p", 2: "4K 30p", 3: "4K 50p", 4: "4K 60p",
                5: "FHD 24p", 6: "FHD 25p", 7: "FHD 30p", 8: "FHD 50p", 9: "FHD 60p",
                10: "FHD 100p", 11: "FHD 120p", 12: "FHD 180p"
            ]
            return names[v] ?? String(format: "M-%X", v)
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
