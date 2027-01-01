import Foundation
import UIKit

/// Canon EOS PTP over USB with priority queueing, DeviceBusy (0x2019) backoff retries, and watchdog recovery.
final class USBCamera: Camera {
    weak var delegate: CameraDelegate?
    var onCardMediaUpdated: (() -> Void)?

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

    private enum PTPCode {
        static let ok: UInt16 = 0x2001
        static let generalError: UInt16 = 0x2002
        static let accessDenied: UInt16 = 0x200F
        static let deviceBusy: UInt16 = 0x2019
        static let propNotSupported: UInt16 = 0x200A
        static let invalidPropValue: UInt16 = 0x201C
        static let invalidParam: UInt16 = 0x201D
        static let notReady: UInt16 = 0x201F

        static func describe(_ code: UInt16) -> String {
            switch code {
            case ok: return "OK"
            case generalError: return "General error"
            case accessDenied: return "Access denied"
            case deviceBusy: return "Camera busy (0x2019)"
            case propNotSupported: return "Unsupported property"
            case invalidPropValue: return "Invalid value"
            case invalidParam: return "Invalid parameter"
            case notReady: return "Not ready"
            default: return String(format: "0x%04X", code)
            }
        }
    }

    private var props: [Setting: UInt32] {
        var map: [Setting: UInt32] = [
            .aperture: 0xD101,
            .shutter: 0xD102,
            .iso: 0xD103,
            .ev: 0xD104,
            .wb: 0xD109,
            .kelvin: 0xD10A,
            .framerate: CanonMovieRegistry.shared.boundProp(for: .framerate) ?? CanonMovieRegistry.defaultFramerateProp,
            .driveMode: 0xD106, // PTP_DPC_CANON_EOS_DriveMode
            .meteringMode: 0xD107, // PTP_DPC_CANON_EOS_MeteringMode
            .afOperation: 0xD108, // PTP_DPC_CANON_EOS_FocusMode
            .pictureStyle: 0xD110, // PTP_DPC_CANON_EOS_PictureStyle
            .wbAdjustA: 0xD10B, // PTP_DPC_CANON_EOS_WhiteBalanceAdjustA
            .wbAdjustB: 0xD10C, // PTP_DPC_CANON_EOS_WhiteBalanceAdjustB
            .colorSpace: 0xD10F, // PTP_DPC_CANON_EOS_ColorSpace
            .autoPowerOff: 0xD114, // PTP_DPC_CANON_EOS_AutoPowerOff
            // 0xD120 is a packed UINT16 RAW/JPEG pair, not a flat list.
            // It is intentionally read-only until a descriptor-driven UINT16 writer exists.
            .afMethod: 0xD13C, // PTP_DPC_CANON_EOS_AFSelectFocusArea
            .aspectRatio: 0xD194, // PTP_DPC_CANON_EOS_MultiAspect
            .highISONR: 0xD178, // PTP_DPC_CANON_EOS_HighISONoiseReduction
            .movieServoAF: 0xD179, // PTP_DPC_CANON_EOS_MovieServoAF
            .autoLightingOptimization: 0xD1C1, // PTP_DPC_CANON_EOS_AloMode
            .continuousAF: 0xD1C9, // PTP_DPC_CANON_EOS_ContinousAFMode
            .aeb: 0xD1D9 // PTP_DPC_CANON_EOS_AEB
        ]
        if let isProp = CanonMovieRegistry.shared.boundProp(for: .stabilization) {
            map[.stabilization] = isProp
        }
        return map
    }
    private var didStop = false
    private var cardTransferActive = false

    // MARK: Video format (0xD20D, observed on the R8: a 40-byte entry plus the camera's allowed list)
    private var formatNow = Data()
    private var formatList: [Data] = []
    private var rawValues: [UInt32: UInt32] = [:]
    private var lastJpeg = Data()
    private var statUnique = 0
    private var newFrames = 0
    private var listLogged = Data()

    // MARK: Stills/movie and shutter type (0xD1C2 FixedMovie and 0xD21A ShutterType in libgphoto2)
    private let movieSwitchProp: UInt32 = 0xD1C2
    private let shutterTypeProp: UInt32 = 0xD21A
    private var shutterTypeValues: [UInt32] = []
    private var testing = false
    private var modeDirty = false
    /// Modern devices default to 45 Hz; low-memory legacy devices keep 30 Hz.
    static var prefers45 = ProcessInfo.processInfo.physicalMemory > 2_200_000_000 &&
                              ProcessInfo.processInfo.processorCount > 2

    // EOS R8 controls identified in libgphoto2's camera profile.
    // Descriptor reads are read-only; a setting becomes writable only after choices are returned.
    private var extendedEOSDiscoveryRequested = false

    // MARK: Shooting mode and movie switch (codes verified in libgphoto2)
    private var modeValues: [UInt32] = []
    private var seenRecords: [String: String] = [:]
    private var modeValue: UInt32?
    private static let modeNames: [UInt32: String] = [
        0x00: "P", 0x01: "Tv", 0x02: "Av", 0x03: "Manual", 0x04: "Bulb",
        0x05: "A-DEP", 0x06: "DEP", 0x07: "Custom", 0x08: "Lock", 0x09: "Auto+",
        0x0A: "Night Portrait", 0x0B: "Sports", 0x0C: "Portrait", 0x0D: "Landscape",
        0x0E: "Close-up", 0x0F: "Flash Off", 0x10: "C2", 0x11: "C3",
        0x13: "Creative Auto", 0x14: "Movie", 0x16: "Auto", 0x17: "Handheld Night",
        0x18: "HDR Backlight", 0x19: "SCN", 0x1B: "Food", 0x1E: "Grainy B/W",
        0x1F: "Soft Focus", 0x20: "Toy Camera", 0x21: "Fish-eye", 0x22: "Water Painting",
        0x23: "Miniature", 0x24: "HDR Art Std", 0x25: "HDR Art Vivid",
        0x26: "HDR Art Bold", 0x27: "HDR Art Emboss", 0x2D: "Panning",
        0x31: "HDR", 0x32: "Self Portrait", 0x33: "Hybrid Auto", 0x34: "Smooth Skin",
        0x37: "Fv"
    ]
    func modeName(_ v: UInt32) -> String { return USBCamera.name(mode: v) }
    static func name(mode v: UInt32) -> String { return modeNames[v] ?? String(format: "Mode 0x%X", v) }
    var shootingMode: String? { return modeValue.map { USBCamera.name(mode: $0) } }
    /// Only what the camera itself advertises; empty when the mode dial locks it.
    var shootingModes: [UInt32] { return modeValues }

    func setShootingMode(_ raw: UInt32) {
        guard !cardTransferBlocksControl("Shooting mode") else { return }
        guard modeValues.contains(raw) else { return }
        setProp(0xD105, raw) { [weak self] ok, code in
            if !ok { self?.delegate?.cameraStatus("Mode change refused: \(PTPCode.describe(code))") }
        }
    }

    func setMovieMode(_ on: Bool) {
        guard !cardTransferBlocksControl("Movie/Stills switch") else { return }
        let op: UInt16 = on ? 0x9133 : 0x9134
        send(op, [], highPriority: true, retries: 5) { [weak self] _, code in
            DebugLog.shared.add("Movie switch \(on ? "on" : "off") -> \(PTPCode.describe(code))")
            self?.delegate?.cameraStatus(code == PTPCode.ok ? (on ? "Movie mode" : "Stills mode")
                : "Camera refused: use its stills/movie switch")
        }
    }
    static var keepCameraScreenOn: Bool {
        get { return UserDefaults.standard.bool(forKey: "r8.usb.keepScreenOn") }
        set { UserDefaults.standard.set(newValue, forKey: "r8.usb.keepScreenOn") }
    }
    private let captureTargetProp: UInt32 = 0xD11C
    private let outputDeviceProp: UInt32 = 0xD1B0
    private let recordProp: UInt32 = 0xD1B8
    private let batteryProp: UInt32 = 0xD111
    private let availableShotsProp: UInt32 = 0xD11B // PTP_DPC_CANON_EOS_AvailableShots
    private var telemetry = CameraTelemetry()

    private final class Request {
        let code: UInt16
        let params: [UInt32]
        let out: Data?
        let highPriority: Bool
        var retriesLeft: Int
        var attempts = 0
        let done: (Data, UInt16) -> Void
        /// Set only for coalescable property writes: the property ID and this write's sequence number.
        var writeKey: (prop: UInt32, gen: Int)?

        init(code: UInt16, params: [UInt32], out: Data?, highPriority: Bool, retriesLeft: Int, done: @escaping (Data, UInt16) -> Void) {
            self.code = code
            self.params = params
            self.out = out
            self.highPriority = highPriority
            self.retriesLeft = retriesLeft
            self.done = done
        }
    }

    private let usb: USBTransport
    private var link: String { return usb is PTPIPTransport ? "Wi-Fi" : "USB" }

    init(transport: USBTransport = USBTransport()) { usb = transport }
    private var queue: [Request] = []
    /// Newest unfinished write per property ID, used to drop stale values.
    private var latestWrite: [UInt32: Int] = [:]
    private var writeGen = 0
    /// Local result code (never sent by the camera) for a write replaced by a newer value.
    private static let superseded: UInt16 = 0xFFFF
    private var busy = false
    private var running = false
    private var liveViewPaused = false
    private var criticalInFlight = false
    private var nextFrameScheduled = false
    private var watchdogWork: DispatchWorkItem?
    private var busyStreak = 0
    private var transaction: UInt32 = 0
    private var current: [Setting: UInt32] = [:]
    private var available: [Setting: [UInt32]] = [:]
    private var captureTargetCurrent: UInt32?
    private var captureTargetAvailable: [UInt32] = []
    private var sensorSize = CGSize(width: 6000, height: 4000)
    private var sensorSizeDetected = false
    private var lastEvent = Date.distantPast
    /// Prevents slow or unanswered event requests from accumulating in the PTP queue.
    private var eventPollPending = false
    private var lastKeepOn = Date()
    private var lastRecordingState = false
    private var loggedSegments = Set<UInt32>()

    func connect() {
        lastRecordingState = false
        busyStreak = 0
        criticalInFlight = false
        nextFrameScheduled = false
        eventPollPending = false
        extendedEOSDiscoveryRequested = false
        delegate?.cameraRecording(false)
        didStop = false
        CanonMovieRegistry.shared.onBindingChanged = { [weak self] in
            self?.syncDynamicBindings()
        }
        delegate?.cameraStatus(usb is PTPIPTransport ? "Wi-Fi: connecting…" : "USB: plug in the camera and turn it on")
        usb.onReady = { [weak self] name in self?.begin(name) }
        usb.onMediaChanged = { [weak self] in self?.onCardMediaUpdated?() }
        usb.onLost = { [weak self] reason in
            guard let self = self else { return }
            self.resetState()
            self.delegate?.cameraRecording(false)
            self.delegate?.cameraLinkLost()
            self.delegate?.cameraStatus(reason)
        }
        usb.start()
    }

    private func stopTransportOnce() {
        guard !didStop else { return }
        didStop = true
        usb.stop()
    }

    func disconnect() {
        CanonMovieRegistry.shared.onBindingChanged = nil
        guard running else { stopTransportOnce(); return }
        running = false
        liveViewPaused = false
        criticalInFlight = false
        eventPollPending = false
        extendedEOSDiscoveryRequested = false
        watchdogWork?.cancel()
        watchdogWork = nil
        queue.removeAll()
        latestWrite.removeAll()
        lastRecordingState = false
        delegate?.cameraRecording(false)
        setProp(outputDeviceProp, 0)
        send(Op.remoteMode, [0], highPriority: true, retries: 1) { _, _ in self.stopTransportOnce() }
        // Stop even if that reply never arrives; this also keeps self alive until then.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.stopTransportOnce() }
    }

    func applyOutputDevicePreference() {
        guard running else { return }
        let mode: UInt32 = USBCamera.keepCameraScreenOn ? 3 : 2
        setProp(outputDeviceProp, mode) { [weak self] ok, code in
            if ok {
                self?.delegate?.cameraStatus(mode == 3 ? "Output: Camera + Monitor" : "Output: Monitor only")
            } else {
                DebugLog.shared.add("OutputDevice 0xD1B0=\(mode) refused: \(PTPCode.describe(code))")
                self?.delegate?.cameraStatus("Camera refused output mode \(mode) (\(PTPCode.describe(code)))")
            }
        }
    }

    func discoverExtendedEOSSettings() {
        guard running else {
            delegate?.cameraStatus("Connect the R8 over USB or PTP/IP before scanning EOS controls")
            return
        }
        guard !extendedEOSDiscoveryRequested else {
            delegate?.cameraStatus("EOS control scan already requested for this connection")
            return
        }
        extendedEOSDiscoveryRequested = true
        // Stop scheduling live-view and event-poll traffic while descriptor requests run.
        // Build 65 showed repeated 0x2019 responses when this scan competed with live view.
        pauseLiveView()
        criticalInFlight = true
        let properties: [(String, UInt32)] = [
            ("Exposure Compensation", 0xD104),
            ("White Balance Shift A", 0xD10B), ("White Balance Shift B", 0xD10C),
            ("Color Space", 0xD10F), ("Auto Power Off", 0xD114),
            ("Image Format", 0xD120), ("AF Method", 0xD13C),
            ("Aspect Ratio", 0xD194), ("High ISO Noise Reduction", 0xD178),
            ("Movie Servo AF", 0xD179), ("Auto Lighting Optimization", 0xD1C1),
            ("Continuous AF", 0xD1C9), ("Auto Exposure Bracketing", 0xD1D9)
        ]
        DebugLog.shared.add("EOS R8 descriptor scan: \(properties.count) read-only requests; live view paused")
        requestExtendedEOSProperty(properties, index: 0)
    }

    private func requestExtendedEOSProperty(_ properties: [(String, UInt32)], index: Int) {
        guard running, properties.indices.contains(index) else { return }
        let (name, code) = properties[index]
        send(0x9127, [code], retries: 3) { [weak self] _, result in
            guard let self = self, self.running else { return }
            DebugLog.shared.add(String(format: "EOS DESC %@ 0x%04X -> %@", name, code, PTPCode.describe(result)))
            // Still busy after all retries means the camera will not answer the rest either.
            if result == PTPCode.deviceBusy {
                DebugLog.shared.add("EOS scan stopped: camera busy, live view resumed")
            }
            if result != PTPCode.deviceBusy && index + 1 < properties.count {
                // Give the R8 a quiet interval between descriptor transactions.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) {
                    self.requestExtendedEOSProperty(properties, index: index + 1)
                }
            } else {
                self.extendedEOSDiscoveryRequested = false
                self.criticalInFlight = false
                self.pollEvents()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    self.resumeLiveView()
                    self.delegate?.cameraStatus(result == PTPCode.deviceBusy ? "EOS scan stopped: camera busy" : "EOS scan complete — available controls are in Settings")
                }
            }
        }
    }

    private func resetState() {
        running = false
        liveViewPaused = false
        criticalInFlight = false
        nextFrameScheduled = false
        eventPollPending = false
        busy = false
        busyStreak = 0
        watchdogWork?.cancel()
        watchdogWork = nil
        queue.removeAll()
        latestWrite.removeAll()
        lastRecordingState = false
        testing = false
        extendedEOSDiscoveryRequested = false
        cardTransferActive = false
        afActive = false
    }

    func pauseLiveView() { liveViewPaused = true }

    func resumeLiveView() {
        guard running, liveViewPaused else { return }
        liveViewPaused = false
        scheduleNextFrame(after: 0.05)
    }

    private func begin(_ name: String) {
        running = true
        liveViewPaused = false
        busyStreak = 0
        lastRecordingState = false
        delegate?.cameraRecording(false)
        delegate?.cameraStatus("\(link): \(name)")
        send(Op.remoteMode, [1], highPriority: true, retries: 3)
        send(Op.eventMode, [1], highPriority: true, retries: 3)
        // Ask for the movie properties the R8 does not volunteer (read-only request, 0x9127).
        seenRecords = [:]
        for prop: UInt32 in [0xD1BB, 0xD1BE, 0xD1CA, 0xD1CC, 0xD1CD, 0xD20D, 0xD179] {
            send(0x9127, [prop]) { _, code in
                DebugLog.shared.add(String(format: "ASK 0x%04X -> %@", prop, PTPCode.describe(code)))
            }
        }
        // Ensure stills/movies default to the SD card rather than host RAM when supported.
        setProp(captureTargetProp, 1) { _, _ in }
        pollEvents()
        let lvTarget: UInt32 = USBCamera.keepCameraScreenOn ? 3 : 2
        setProp(outputDeviceProp, lvTarget)
        scheduleNextFrame(after: 0.15)
    }

    // MARK: Transactions, strictly serialized with priority + 0x2019 backoff retry
    private func send(_ code: UInt16, _ params: [UInt32] = [], out: Data? = nil,
                      highPriority: Bool = false, retries: Int = 0,
                      done: @escaping (Data, UInt16) -> Void = { _, _ in }) {
        // Deduplicate queued viewFinder polls so they never pile up behind user actions.
        if code == Op.viewFinder, queue.contains(where: { $0.code == Op.viewFinder }) {
            return
        }
        let req = Request(code: code, params: params, out: out, highPriority: highPriority, retriesLeft: retries, done: done)
        if highPriority {
            if let insertIdx = queue.firstIndex(where: { !$0.highPriority }) {
                queue.insert(req, at: insertIdx)
            } else {
                queue.append(req)
            }
        } else {
            queue.append(req)
        }
        pump()
    }

    private func pump() {
        guard !busy, !queue.isEmpty else { return }
        busy = true
        let r = queue.removeFirst()
        let activeTx = transaction &+ 1
        transaction = activeTx

        var cmd = Data()
        cmd.appendLE(UInt32(12 + 4 * r.params.count))
        cmd.appendLE16(1)
        cmd.appendLE16(r.code)
        cmd.appendLE(activeTx)
        r.params.forEach { cmd.appendLE($0) }

        watchdogWork?.cancel()
        let timeoutWork = DispatchWorkItem { [weak self] in
            guard let self = self, self.busy, self.transaction == activeTx else { return }
            self.busy = false
            self.criticalInFlight = false
            r.done(Data(), 0)
            self.pump()
        }
        watchdogWork = timeoutWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.5, execute: timeoutWork)

        usb.send(cmd, outData: r.out) { [weak self] a, b, error in
            guard let self = self, self.transaction == activeTx else { return }
            self.watchdogWork?.cancel()
            self.watchdogWork = nil
            self.busy = false

            let aIsResponse = USBCamera.isResponse(a)
            let response = aIsResponse ? a : b
            let payload = aIsResponse ? b : a
            let code = response.count >= 8 ? response.le16(6) : 0

            if let error = error {
                self.delegate?.cameraStatus("\(self.link): \(error.localizedDescription)")
            }

            // Automatic exponential backoff retry when camera reports DeviceBusy (0x2019).
            if code == PTPCode.deviceBusy {
                self.busyStreak += 1
                DebugLog.shared.add(String(format: "USB BUSY 0x2019 op=0x%04X retriesLeft=%d", r.code, r.retriesLeft))
                if r.retriesLeft > 0 {
                    r.retriesLeft -= 1
                    // Exponential backoff: 0.16, 0.32, 0.64, then capped at 1.0 s.
                    let delay = min(1.0, 0.16 * pow(2.0, Double(r.attempts)))
                    r.attempts += 1
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                        guard let self = self, self.running else { return }
                        // A newer value was requested while we waited: never resend the old one.
                        if let key = r.writeKey, self.latestWrite[key.prop] != key.gen {
                            r.done(Data(), USBCamera.superseded)
                            self.pump()
                            return
                        }
                        if r.highPriority {
                            self.queue.insert(r, at: 0)
                        } else {
                            self.queue.append(r)
                        }
                        self.pump()
                    }
                    // Give the camera a brief breathing window before pumping anything else.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.pump() }
                    return
                }
            } else if code == PTPCode.ok {
                self.busyStreak = 0
            }

            r.done(payload, code)
            let pace: TimeInterval = (code == PTPCode.deviceBusy) ? 0.08 : (r.code == Op.viewFinder ? 0.001 : 0.01)
            DispatchQueue.main.asyncAfter(deadline: .now() + pace) { [weak self] in self?.pump() }
        }
    }

    private static func isResponse(_ d: Data) -> Bool {
        return d.count >= 12 && d.count <= 32 && d.le16(4) == 3 && Int(d.le32(0)) == d.count
    }

    private func propData(_ prop: UInt32, _ value: UInt32) -> Data {
        var d = Data()
        d.appendLE(12)
        d.appendLE(prop)
        d.appendLE(value)
        return d
    }

    private func setProp(_ prop: UInt32, _ value: UInt32, done: @escaping (Bool, UInt16) -> Void = { _, _ in }) {
        send(Op.setValue, [], out: propData(prop, value), highPriority: true, retries: 4) { _, code in
            done(code == PTPCode.ok, code)
        }
    }

    /// Like setProp, but only the newest value per property waits in the queue. Use for dial and
    /// menu settings, not for record or output-device commands, where every step matters.
    private func setLatestProp(_ prop: UInt32, _ value: UInt32, done: @escaping (Bool, UInt16) -> Void) {
        writeGen += 1
        let gen = writeGen
        latestWrite[prop] = gen
        let finish: (Data, UInt16) -> Void = { [weak self] _, code in
            if self?.latestWrite[prop] == gen { self?.latestWrite[prop] = nil }
            done(code == PTPCode.ok, code)
        }
        let req = Request(code: Op.setValue, params: [], out: propData(prop, value),
                          highPriority: true, retriesLeft: 4, done: finish)
        req.writeKey = (prop, gen)
        if let i = queue.firstIndex(where: { $0.writeKey?.prop == prop }) {
            let old = queue[i]
            queue[i] = req
            old.done(Data(), USBCamera.superseded)
        } else if let i = queue.firstIndex(where: { !$0.highPriority }) {
            queue.insert(req, at: i)
        } else {
            queue.append(req)
        }
        pump()
    }

    // MARK: Live view and events
    private func scheduleNextFrame(after delay: TimeInterval) {
        guard running, !liveViewPaused, !nextFrameScheduled else { return }
        nextFrameScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self else { return }
            self.nextFrameScheduled = false
            self.nextFrame()
        }
    }

    private var statStart = Date(), statFrames = 0, statTransfer = 0.0
    private var nextDue = Date.distantPast

    /// 50p and faster movie formats always run the monitor at 45 Hz, whatever the setting says.
    var requires45: Bool {
        return !isStills && (VideoFormatHelper.parse(videoFormat).fpsValue ?? 0) >= 50
    }
    private var targetRate: Double {
        if cardTransferActive { return 8 }
        return requires45 || USBCamera.prefers45 ? 45 : 30
    }

    private func nextFrame() {
        guard running, !liveViewPaused else { return }
        if criticalInFlight {
            scheduleNextFrame(after: 0.14)
            return
        }
        // ImageCaptureCore owns the active file-transfer transaction. Do not
        // inject GetEvent or KeepDeviceOn PTP commands into that same transfer.
        if !cardTransferActive {
            if Date().timeIntervalSince(lastEvent) > 0.75 { pollEvents() }
            if Date().timeIntervalSince(lastKeepOn) > 20 { lastKeepOn = Date(); send(Op.keepOn) }
        }
        let requested = Date()
        send(Op.viewFinder, [0x0020_0000, 0, 0]) { [weak self] data, code in
            guard let self = self, self.running, !self.liveViewPaused else { return }
            var delay: TimeInterval = (code == PTPCode.deviceBusy) ? min(0.35, 0.10 + Double(self.busyStreak) * 0.05) : 0.012
            self.parseLiveViewSegments(data)
            if let start = data.range(of: Data([0xFF, 0xD8, 0xFF])),
               let end = data.range(of: Data([0xFF, 0xD9]), options: .backwards),
               end.upperBound > start.lowerBound {
                let jpeg = data.subdata(in: start.lowerBound..<end.upperBound)
                self.delegate?.cameraFrame(jpeg)
                // Lower polling while ImageCaptureCore exports a card file. This leaves
                // the camera's recording session alone and avoids hammering the same USB/PTP
                // connection with full-rate live-view requests during file transfer.
                let took = Date().timeIntervalSince(requested)
                // Pace against a running deadline, not "now + interval", so timer lateness is
                // made up on the next frame instead of piling up below the target rate.
                let period = 1.0 / self.targetRate
                let now = Date()
                self.nextDue = max(self.nextDue.addingTimeInterval(period), now.addingTimeInterval(-period))
                delay = min(period, max(0, self.nextDue.timeIntervalSince(now)))
                if jpeg != self.lastJpeg { self.statUnique += 1; self.newFrames += 1; self.lastJpeg = jpeg }
                self.statFrames += 1
                self.statTransfer += took
                let span = Date().timeIntervalSince(self.statStart)
                if span >= 5 {
                    let measuredFPS = Double(self.statFrames) / span
                    let measuredUniqueFPS = Double(self.statUnique) / span
                    let measuredTransferMS = 1000 * self.statTransfer / Double(self.statFrames)
                    self.telemetry.liveViewFPS = measuredFPS
                    self.telemetry.uniqueLiveViewFPS = measuredUniqueFPS
                    self.telemetry.transferMilliseconds = measuredTransferMS
                    self.delegate?.cameraTelemetry(self.telemetry)
                    let pollRate = Int(self.targetRate)
                    DebugLog.shared.add(String(format: "LV rate %.1f fps (%.1f new), camera+cable %.0f ms per frame, %d Hz poll",
                                               measuredFPS, measuredUniqueFPS, measuredTransferMS, pollRate))
                    self.statStart = Date(); self.statFrames = 0; self.statTransfer = 0; self.statUnique = 0
                }
            }
            self.scheduleNextFrame(after: delay)
        }
    }

    /// Parses Canon EOS 0x9153 live view segments to extract true sensor resolution (segment 0x0E) for accurate Touch AF.
    private func parseLiveViewSegments(_ data: Data) {
        var offset = 0
        while offset + 8 <= data.count {
            let size = Int(data.le32(offset))
            let segType = data.le32(offset + 4)
            if size < 8 || offset + size > data.count { break }
            if !loggedSegments.contains(segType) {
                loggedSegments.insert(segType)
                let head = data.subdata(in: (data.startIndex + offset)..<(data.startIndex + offset + min(size, 40)))
                let hex = head.map { String(format: "%02X", $0) }.joined()
                DebugLog.shared.add(String(format: "LV segment 0x%X size %d: ", segType, size) + hex)
            }
            // Segment 0x8: the AF rectangle the camera is using (x, y = top left, sensor pixels).
            if segType == 0x08, size >= 36 {
                let x = CGFloat(data.le32(offset + 20)), y = CGFloat(data.le32(offset + 24))
                let w = CGFloat(data.le32(offset + 28)), h = CGFloat(data.le32(offset + 32))
                if w > 0, h > 0, x + w <= sensorSize.width, y + h <= sensorSize.height {
                    delegate?.cameraAFBox(CGRect(x: x / sensorSize.width, y: y / sensorSize.height,
                                                 width: w / sensorSize.width, height: h / sensorSize.height))
                }
            }
            if segType == 0x0E, size >= 16 {
                let sw = CGFloat(data.le32(offset + 8))
                let sh = CGFloat(data.le32(offset + 12))
                if sw >= 1000 && sh >= 600 && (sw != sensorSize.width || sh != sensorSize.height) {
                    sensorSize = CGSize(width: sw, height: sh)
                    if !sensorSizeDetected {
                        sensorSizeDetected = true
                        DebugLog.shared.add("LiveView sensorResolution (0x0E): \(Int(sw))x\(Int(sh))")
                    }
                }
            }
            offset += size
        }
    }

    private func pollEvents() {
        guard running, !eventPollPending else { return }
        eventPollPending = true
        lastEvent = Date()
        send(Op.getEvent) { [weak self] data, _ in
            guard let self = self else { return }
            self.eventPollPending = false
            if !data.isEmpty { self.parseEvents(data) }
        }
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
                if type == 0xC189, size == 16 { rawValues[prop] = d.le32(offset + 12) }
                if prop == 0xD20D, size >= 52, offset + size <= d.count {
                    let bytes = Data(d.dropFirst(offset).prefix(size))
                    if type == 0xC189 { formatNow = Data(bytes.dropFirst(12).prefix(40)) }
                    if type == 0xC18A {
                        let n = Int(bytes.le32(16))
                        if n > 0, n < 64, n > 1 || formatList.isEmpty, 20 + n * 40 <= size {
                            formatList = (0..<n).map { Data(bytes.dropFirst(20 + $0 * 40).prefix(40)) }
                        }
                    }
                }
                // Discovery: log any property whose record changes, whatever its number.
                if prop != 0xD111 && prop != 0xD11B && (type == 0xC189 || (type == 0xC18A && prop == 0xD20D)) {
                    let key = String(format: "%04X/%04X", prop, type)
                    let raw = (offset..<(offset + min(size, 64))).map { String(format: "%02X", d[d.startIndex + $0]) }.joined()
                    if seenRecords[key] != raw {
                        seenRecords[key] = raw
                        DebugLog.shared.add("REC \(key) size \(size): \(raw)")
                    }
                }
                if prop == 0xD20D, type == 0xC18A { logFormatList() }
                if type == 0xC18A, prop == shutterTypeProp, size >= 20 {
                    let n = Int(d.le32(offset + 16))
                    if n < 16, 20 + n * 4 <= size {
                        shutterTypeValues = (0..<n).map { d.le32(offset + 20 + $0 * 4) }
                        DebugLog.shared.add("Shutter type values: \(shutterTypeValues)")
                    }
                }
                if type == 0xC189, prop == movieSwitchProp || prop == shutterTypeProp || prop == 0xD20D {
                    modeDirty = true
                }
                if prop == 0xD105 || prop == 0xD1BB {
                    if prop == 0xD105, type == 0xC189 { modeValue = d.le32(offset + 12) }
                    if prop == 0xD105, type == 0xC18A, size >= 20 {
                        let n = Int(d.le32(offset + 16))
                        if n < 64, 20 + n * 4 <= size { modeValues = (0..<n).map { d.le32(offset + 20 + $0 * 4) } }
                    }
                }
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
                    } else if prop == availableShotsProp {
                        let shots = Int(value)
                        if telemetry.remainingShots != shots {
                            telemetry.remainingShots = shots
                            delegate?.cameraTelemetry(telemetry)
                        }
                    } else if prop == 0xD1D8 {
                        // Four ASCII bytes, little-endian (0x34324652 is "RF24").
                        var bytes: [UInt8] = []
                        for index in 0..<4 {
                            let shift: UInt32 = UInt32(index) * 8
                            let byte = UInt8(truncatingIfNeeded: value >> shift)
                            if byte > 32 && byte < 127 { bytes.append(byte) }
                        }
                        let lensName = bytes.isEmpty ? nil : String(bytes: bytes, encoding: .ascii)
                        if telemetry.lens != lensName {
                            telemetry.lens = lensName
                            delegate?.cameraTelemetry(telemetry)
                        }
                    } else if prop == batteryProp {
                        let txt: String
                        switch value {
                        case 0: txt = "LOW"
                        case 1: txt = "33%"
                        case 2: txt = "66%"
                        case 3: txt = "FULL"
                        case 4...100: txt = "\(Int(value))%"
                        default: txt = "EXT"
                        }
                        if telemetry.batteryLevelText != txt {
                            telemetry.batteryLevelText = txt
                            telemetry.batteryPercent = (value >= 4 && value <= 100) ? Int(value) : nil
                            delegate?.cameraTelemetry(telemetry)
                            DebugLog.shared.add("\(link) battery (0xD111) raw=\(value) -> \(txt)")
                        }
                    } else if prop >= 0xD100 && prop <= 0xD1FF && prop != recordProp && prop != outputDeviceProp {
                        CanonMovieRegistry.shared.recordValue(propID: prop, value: value)
                    }
                    for (s, p) in props where p == prop { current[s] = value; changed.insert(s) }
                } else if type == 0xC18A, size >= 20 {
                    let count = Int(d.le32(offset + 16))
                    if count == 0 {
                        if prop >= 0xD100 && prop <= 0xD1FF && prop != recordProp && prop != outputDeviceProp {
                            CanonMovieRegistry.shared.recordList(propID: prop, values: [])
                        }
                        for (s, p) in props where p == prop { available[s] = []; changed.insert(s) }
                    } else if count > 0, count < 512, 20 + count * 4 <= size {
                        let values = (0..<count).map { d.le32(offset + 20 + $0 * 4) }
                        if prop == captureTargetProp { captureTargetAvailable = values }
                        if prop >= 0xD100 && prop <= 0xD1FF && prop != recordProp && prop != outputDeviceProp {
                            CanonMovieRegistry.shared.recordList(propID: prop, values: values)
                        }
                        for (s, p) in props where p == prop { available[s] = values; changed.insert(s) }
                    }
                }
            }
            offset += size
        }
        for s in changed { publish(s) }
        if modeDirty { modeDirty = false; delegate?.cameraModeChanged() }
    }

    private func syncDynamicBindings() {
        for s in [Setting.framerate, Setting.stabilization] {
            if let prop = props[s], let rec = CanonMovieRegistry.shared.record(for: prop) {
                current[s] = rec.currentValue
                available[s] = rec.availableValues
                publish(s)
            } else {
                current[s] = nil
                available[s] = []
                publish(s)
            }
        }
    }

    private func publish(_ s: Setting) {
        var values = available[s] ?? []
        if s == .kelvin, values.isEmpty { values = stride(from: 2500, through: 10000, by: 100).map { UInt32($0) } }
        let now = current[s].map { CanonValues.name(s, $0) } ?? "--"
        delegate?.cameraSetting(s, SettingState(current: now, options: values.map { CanonValues.name(s, $0) }))
    }

    // MARK: Controls
    private func cardTransferBlocksControl(_ action: String) -> Bool {
        guard cardTransferActive else { return false }
        delegate?.cameraStatus("\(action) is paused during USB card export")
        return true
    }

    func set(_ setting: Setting, to option: String) {
        guard !cardTransferBlocksControl("Camera setting changes") else { return }
        var values = available[setting] ?? []
        if setting == .kelvin, values.isEmpty { values = stride(from: 2500, through: 10000, by: 100).map { UInt32($0) } }
        guard let prop = props[setting] else {
            if setting == .stabilization {
                delegate?.cameraStatus("IS unbound — open 4K/FPS/IS Auto-Map in Settings")
            } else if setting == .imageFormat {
                delegate?.cameraStatus("RAW / cRAW / JPEG remote writes disabled: Canon 0xD120 is a packed 16-bit value. Change image quality on the camera to avoid ERR70.")
            }
            return
        }
        let names = values.map { CanonValues.name(setting, $0) }
        let resolvedName = VideoFormatHelper.matchOption(desired: option, setting: setting, options: names) ?? option
        guard let raw = values.first(where: { CanonValues.name(setting, $0) == resolvedName }) else { return }
        // Skip the write if the camera already reports this value and nothing is pending.
        if current[setting] == raw, latestWrite[prop] == nil {
            publish(setting)
            return
        }
        criticalInFlight = true
        setLatestProp(prop, raw) { [weak self] ok, code in
            guard let self = self, code != USBCamera.superseded else { return }
            self.criticalInFlight = false
            if ok {
                self.current[setting] = raw
                self.publish(setting)
            } else {
                if setting == .shutter && (code == PTPCode.invalidPropValue || code == PTPCode.accessDenied || code == PTPCode.generalError) {
                    self.delegate?.cameraStatus("Shutter locked — check HF Anti-Flicker / mode dial")
                } else {
                    self.delegate?.cameraStatus("Refused \(setting.title): \(PTPCode.describe(code))")
                }
                // Put the control back to the value the camera actually holds.
                self.publish(setting)
            }
        }
    }

    /// The R8 answers DeviceBusy to a record command while AF is still being driven,
    /// so every AF drive goes through these two and record can release it first.
    private var afGeneration = 0
    private var afActive = false

    private func driveAF(for hold: TimeInterval) {
        guard !criticalInFlight else { return } // a record or photo command is on its way
        afGeneration += 1
        let generation = afGeneration
        afActive = true
        send(Op.doAF, highPriority: true, retries: 2)
        DispatchQueue.main.asyncAfter(deadline: .now() + hold) { [weak self] in
            if self?.afGeneration == generation { self?.releaseAF() }
        }
    }

    private func releaseAF() {
        guard afActive else { return }
        afActive = false
        send(Op.cancelAF, highPriority: true, retries: 2)
    }

    func setRecording(_ on: Bool) {
        guard !cardTransferBlocksControl("Recording control") else { return }
        releaseAF()
        criticalInFlight = true
        let startBlock: () -> Void = { [weak self] in
            guard let self = self else { return }
            let targetValue: UInt32 = on ? 4 : 0
            self.setProp(self.recordProp, targetValue) { [weak self] ok, code in
                guard let self = self else { return }
                self.criticalInFlight = false
                if ok {
                    self.lastRecordingState = on
                    self.delegate?.cameraRecording(on)
                } else {
                    self.delegate?.cameraStatus("Record refused: \(PTPCode.describe(code)) — check Movie mode & SD card")
                }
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
        guard !cardTransferBlocksControl("Photo capture") else { return }
        criticalInFlight = true
        send(Op.releaseOn, [1, 0], highPriority: true, retries: 3)
        send(Op.releaseOn, [2, 0], highPriority: true, retries: 3)
        send(Op.releaseOff, [2], highPriority: true, retries: 2)
        send(Op.releaseOff, [1], highPriority: true, retries: 2) { [weak self] _, code in
            guard let self = self else { return }
            self.criticalInFlight = false
            if code != PTPCode.ok && code != 0 {
                self.delegate?.cameraStatus("Photo: \(PTPCode.describe(code))")
            }
        }
    }

    func autofocus() {
        guard !cardTransferBlocksControl("Autofocus") else { return }
        driveAF(for: 0.9)
    }

    func autofocus(at point: CGPoint) {
        guard !cardTransferBlocksControl("Touch autofocus") else { return }
        // MainViewController has already converted the screen tap into normalized
        // coordinates inside the displayed camera image. Do not apply another
        // unverified offset here: Build 65 showed the tap being shifted by +6–9%.
        let nx = max(0.0, min(1.0, point.x))
        let ny = max(0.0, min(1.0, point.y))
        let cx = UInt32(round(nx * sensorSize.width))
        let cy = UInt32(round(ny * sensorSize.height))
        DebugLog.shared.add(String(format: "Touch AF tap->sensor norm(%.3f, %.3f) sensor(%u, %u / %dx%d) [0x915B mode=3]",
                                   nx, ny, cx, cy, Int(sensorSize.width), Int(sensorSize.height)))
        send(Op.touchAF, [3, cx, cy], highPriority: true, retries: 2) { [weak self] _, code in
            guard let self = self else { return }
            if code != PTPCode.ok {
                DebugLog.shared.add("Touch AF mode=3 returned \(PTPCode.describe(code)), retrying mode=1")
                self.send(Op.touchAF, [1, cx, cy], highPriority: true, retries: 1) { [weak self] _, code2 in
                    if code2 != PTPCode.ok && code2 != 0 {
                        self?.delegate?.cameraStatus("Camera refused tap position: \(PTPCode.describe(code2)). Try 1-point AF")
                        return
                    }
                    self?.driveAF(for: 0.85)
                }
            } else {
                self.driveAF(for: 0.85)
            }
        }
    }

    func focus(step: Int) {
        guard !cardTransferBlocksControl("Manual focus") else { return }
        let size = UInt32(min(max(abs(step), 1), 3))
        let param: UInt32 = step < 0 ? size : (0x8000 | size)
        send(Op.driveLens, [param], highPriority: true, retries: 4) { [weak self] _, code in
            if code != PTPCode.ok && code != 0 {
                DebugLog.shared.add("Focus pull (0x9155) param=0x\(String(param, radix: 16)) -> \(PTPCode.describe(code))")
                self?.delegate?.cameraStatus("Focus pull refused: \(PTPCode.describe(code))")
            }
        }
    }

    // MARK: Card Browser
    func setCameraZoom(level: Int) {
        guard !cardTransferBlocksControl("Camera zoom") else { return }
        send(0x9158, [UInt32(level)], highPriority: true, retries: 2) { [weak self] _, code in
            DebugLog.shared.add("USB Zoom \(level)x -> \(PTPCode.describe(code))")
            if code != PTPCode.ok { self?.delegate?.cameraStatus("Camera refused \(level)x zoom") }
        }
    }

    func setVideoSystem(_ system: VideoSystem) {
        switchVideoSystem(to: system)
    }

    func listCardMedia(_ done: @escaping ([CardMediaItem], String?) -> Void) {
        if usb is PTPIPTransport {
            done([], "Card browser is USB-only on PTP/IP. Connect via USB or CCAPI to browse SD card.")
            return
        }
        let raw = usb.mediaFileDescriptors()
        let items: [CardMediaItem] = raw.compactMap { d in
            guard let id = d["id"] as? String,
                  let name = d["name"] as? String else { return nil }
            let path = (d["path"] as? String) ?? name
            let isVideo = (d["isVideo"] as? Bool) ?? false
            let size = (d["size"] as? NSNumber)?.int64Value ?? 0
            let date = d["date"] as? Date
            return CardMediaItem(id: id, name: name, path: path, isVideo: isVideo, sizeBytes: size, createdAt: date, thumbnail: nil)
        }
        let sorted = items.sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
        let note: String?
        if sorted.isEmpty {
            note = usb.catalogReady
                ? "No photos or videos found on the camera SD card."
                : "Reading camera card catalog… it will refresh automatically."
        } else {
            note = nil
        }
        done(sorted, note)
    }

    func fetchThumbnail(for item: CardMediaItem, done: @escaping (UIImage?) -> Void) {
        usb.fetchThumbnail(forIdentifier: item.id, completion: done)
    }

    func setCardTransferActive(_ active: Bool) {
        guard cardTransferActive != active else { return }
        cardTransferActive = active
        DebugLog.shared.add(active
            ? "Card export active — live-view polling reduced to 8 Hz"
            : "Card export finished — normal live-view polling restored")
    }

    func stopCardMediaDownloadAfterCurrentFile() {
        usb.requestStopAfterCurrentDownload()
    }

    func downloadCardMedia(_ item: CardMediaItem,
                           progress: @escaping (Double) -> Void,
                           done: @escaping (URL?, String?) -> Void) {
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent(item.name)
        usb.downloadFile(forIdentifier: item.id, to: dest, progress: progress) { url, error in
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
            if v == 0xFFFF { return "Default" }
            return "\(nice(100 * pow(2, (Double(v) - 72) / 8), [6,12,25,50,64,80,100,125,160,200,250,320,400,500,640,800,1000,1250,1600,2000,2500,3200,4000,5000,6400,8000,10000,12800,16000,20000,25600,32000,40000,51200,64000,80000,102400,204800,409600]))"
        case .shutter:
            let table: [UInt32: String] = [
                0x00: "Auto", 0x04: "Bulb", 0x0C: "Bulb",
                0x10: "30\"", 0x13: "25\"", 0x14: "20.3\"", 0x15: "20\"",
                0x18: "15\"", 0x1B: "13\"", 0x1C: "10\"", 0x1D: "10.3\"",
                0x20: "8\"", 0x23: "6.3\"", 0x24: "6\"", 0x25: "5\"",
                0x28: "4\"", 0x2B: "3.2\"", 0x2C: "3\"", 0x2D: "2.5\"",
                0x30: "2\"", 0x33: "1.6\"", 0x34: "1.5\"", 0x35: "1.3\"",
                0x38: "1\"", 0x3B: "0.8\"", 0x3C: "0.7\"", 0x3D: "0.6\"",
                0x40: "0.5\"", 0x43: "0.4\"", 0x44: "0.3\"", 0x45: "0.3\"",
                0x48: "1/4", 0x4B: "1/5", 0x4C: "1/6", 0x4D: "1/6",
                0x50: "1/8", 0x53: "1/10", 0x54: "1/10", 0x55: "1/13",
                0x58: "1/15", 0x5B: "1/20", 0x5C: "1/20", 0x5D: "1/25",
                0x60: "1/30", 0x63: "1/40", 0x64: "1/45", 0x65: "1/50",
                0x68: "1/60", 0x6B: "1/80", 0x6C: "1/90", 0x6D: "1/100",
                0x70: "1/125", 0x73: "1/160", 0x74: "1/180", 0x75: "1/200",
                0x78: "1/250", 0x7B: "1/320", 0x7C: "1/350", 0x7D: "1/400",
                0x80: "1/500", 0x83: "1/640", 0x84: "1/750", 0x85: "1/800",
                0x88: "1/1000", 0x8B: "1/1250", 0x8C: "1/1500", 0x8D: "1/1600",
                0x90: "1/2000", 0x93: "1/2500", 0x94: "1/3000", 0x95: "1/3200",
                0x98: "1/4000", 0x9B: "1/5000", 0x9C: "1/6000", 0x9D: "1/6400",
                0xA0: "1/8000", 0xA8: "1/16000"
            ]
            if let exact = table[v] { return exact }
            let seconds = pow(2, (56 - Double(v)) / 8)
            if seconds >= 0.3 { return String(format: "%g\"", (seconds * 10).rounded() / 10) }
            return "1/\(nice(1 / seconds, [4,5,6,8,10,13,15,20,25,30,40,45,50,60,80,90,100,125,160,180,200,250,320,350,400,500,640,750,800,1000,1250,1500,1600,2000,2500,3000,3200,4000,5000,6000,6400,8000,10000,12800,16000]))"
        case .aperture:
            let table: [UInt32: String] = [
                0x00: "Auto",
                0x08: "f/1.0", 0x0B: "f/1.1", 0x0C: "f/1.2", 0x0D: "f/1.2", 0x10: "f/1.4",
                0x13: "f/1.6", 0x14: "f/1.8", 0x15: "f/1.8", 0x18: "f/2.0", 0x1B: "f/2.2",
                0x1C: "f/2.4", 0x1D: "f/2.5", 0x20: "f/2.8", 0x23: "f/3.2", 0x24: "f/3.3",
                0x25: "f/3.5", 0x28: "f/4.0", 0x2B: "f/4.5", 0x2C: "f/4.5", 0x2D: "f/5.0",
                0x30: "f/5.6", 0x33: "f/6.3", 0x34: "f/6.7", 0x35: "f/7.1", 0x38: "f/8.0",
                0x3B: "f/9.0", 0x3C: "f/9.5", 0x3D: "f/10",  0x40: "f/11",  0x43: "f/13",
                0x44: "f/13",  0x45: "f/14",  0x48: "f/16",  0x4B: "f/18",  0x4C: "f/19",
                0x4D: "f/20",  0x50: "f/22",  0x53: "f/25",  0x54: "f/27",  0x55: "f/29",
                0x58: "f/32",  0x5B: "f/36",  0x5D: "f/40",  0x60: "f/45"
            ]
            if let exact = table[v] { return exact }
            let f = pow(2, (Double(v) - 8) / 16)
            return f < 10 ? String(format: "f/%.1f", f) : String(format: "f/%.0f", f)
        case .wb:
            let names: [UInt32: String] = [
                0: "Auto", 1: "Daylight", 2: "Cloudy", 3: "Tungsten", 4: "Fluorescent",
                5: "Flash", 6: "Custom", 8: "Shade", 9: "Kelvin",
                10: "PC-1", 11: "PC-2", 12: "PC-3",
                15: "Manual 2", 16: "Manual 3", 18: "Manual 4", 19: "Manual 5",
                20: "PC-4", 21: "PC-5", 23: "AWB White"
            ]
            return names[v] ?? "WB \(v)"
        case .kelvin:
            return "\(v)K"
        case .ev:
            let signed = Int(Int8(bitPattern: UInt8(v & 0xFF)))
            return String(format: "%+.1f", Double(signed) / 8)
        case .framerate:
            if let custom = CanonMovieRegistry.shared.customLabel(for: .framerate, raw: v) { return custom }
            let names: [UInt32: String] = [
                0: "4K 24p", 1: "4K 25p", 2: "4K 30p", 3: "4K 50p", 4: "4K 60p",
                5: "FHD 24p", 6: "FHD 25p", 7: "FHD 30p", 8: "FHD 50p", 9: "FHD 60p",
                10: "FHD 100p", 11: "FHD 120p", 12: "FHD 180p",
                13: "FHD 150p"
            ]
            return names[v] ?? String(format: "M-%X", v)
        case .stabilization:
            if let custom = CanonMovieRegistry.shared.customLabel(for: .stabilization, raw: v) { return custom }
            let modes: [UInt32: String] = [0: "OFF", 1: "ON", 2: "ENH", 3: "HIGH"]
            return modes[v] ?? "IS-\(v)"
        case .driveMode:
            let d: [UInt32: String] = [
                0x00: "Single", 0x01: "Cont", 0x02: "Video",
                0x04: "High", 0x05: "Low", 0x06: "Silent 1", 0x07: "Cont Timer",
                0x10: "Self 10s", 0x11: "Self 2s", 0x12: "High+",
                0x13: "Silent S", 0x14: "Silent C", 0x15: "Silent H", 0x16: "Silent L"
            ]
            return d[v] ?? "D-\(v)"
        case .meteringMode:
            let m: [UInt32: String] = [
                0: "Center-wtd", 1: "Spot", 2: "Average", 3: "Eval",
                4: "Partial", 5: "Center", 6: "Spot AF", 7: "Multi Spot"
            ]
            return m[v] ?? "M-\(v)"
        case .afOperation:
            let a: [UInt32: String] = [0: "One-Shot", 1: "AI Servo", 2: "AI Focus", 3: "MF"]
            return a[v] ?? "AF-\(v)"
        case .pictureStyle:
            let p: [UInt32: String] = [
                0x21: "User 1", 0x22: "User 2", 0x23: "User 3",
                0x81: "Standard", 0x82: "Portrait", 0x83: "Landscape", 0x84: "Neutral",
                0x85: "Faithful", 0x86: "Monochrome", 0x87: "Auto", 0x88: "Fine Detail"
            ]
            return p[v] ?? String(format: "PS-%X", v)
        case .colorSpace:
            // Canon EOS ColorSpace uses 0x01 for sRGB and 0x02 for Adobe RGB.
            switch v { case 1: return "sRGB"; case 2: return "Adobe RGB"; default: return "Color \(v)" }
        case .wbAdjustA, .wbAdjustB:
            return String(format: "%+d", Int(v) - 9)
        case .autoPowerOff:
            // Build 65 reports the property values in seconds, not option indices.
            let durations: [UInt32: String] = [
                15: "15 sec", 30: "30 sec", 60: "1 min", 180: "3 min",
                300: "5 min", 600: "10 min", 1800: "30 min", 0: "Off"
            ]
            return durations[v] ?? "Power \(v)"
        case .imageFormat:
            // D120 is a packed UINT16 value, not an ordinal into a menu array.
            return String(format: "D120 0x%04X", UInt16(truncatingIfNeeded: v))
        case .afMethod:
            let methods = ["Live Spot AF", "Live AF", "Single + Expand Cross", "Single + Expand Surround",
                           "Flexible Zone 1", "Flexible Zone 2", "Flexible Zone 3", "Whole Area AF"]
            return methods.indices.contains(Int(v)) ? methods[Int(v)] : "AF Area \(v)"
        case .continuousAF, .movieServoAF:
            return v == 0 ? "Off" : (v == 1 ? "On" : "Mode \(v)")
        case .highISONR:
            let levels = ["Off", "Low", "Normal", "High", "Multi-Shot"]
            return levels.indices.contains(Int(v)) ? levels[Int(v)] : "NR \(v)"
        case .autoLightingOptimization:
            let levels = ["Standard", "Level 1", "Level 2", "Level 3"]
            return levels.indices.contains(Int(v)) ? levels[Int(v)] : "ALO \(v)"
        case .aspectRatio:
            let ratios = ["3:2", "1:1", "4:3", "16:9", "1.6x"]
            return ratios.indices.contains(Int(v)) ? ratios[Int(v)] : "Aspect \(v)"
        case .aeb:
            let levels = ["Off", "±1/3", "±2/3", "±1", "±1⅓", "±1⅔", "±2", "±2⅓", "±2⅔", "±3"]
            return levels.indices.contains(Int(v)) ? levels[Int(v)] : "AEB \(v)"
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

/// Lets screens built for older iOS reach these controls without naming USBCamera.
protocol ModeSwitching: AnyObject {
    var shootingMode: String? { get }
    var shootingModes: [UInt32] { get }
    func modeName(_ v: UInt32) -> String
    func setShootingMode(_ raw: UInt32)
    func setMovieMode(_ on: Bool)
    var videoFormat: String { get }
    var videoFormats: [String] { get }
    func setVideoFormat(_ index: Int)
    func setVideoFormat(size: String, rate: String)
    var isStills: Bool { get }
    var shutterType: String { get }
    func toggleShutterType()
    var qualityLabel: String { get }
    func cycleQuality()
    var currentSystem: VideoSystem? { get }
    func switchVideoSystem(to system: VideoSystem)
    func runSelfTest()
}

extension USBCamera: ModeSwitching {}

extension USBCamera {
    /// Each entry is 40 bytes. Word 1: frame rate x100. Word 2: 5 looks like 4K and 0 like Full HD.
    private func sizeName(_ e: Data) -> String {
        return e.le32(8) == 5 ? "4K" : (e.le32(8) == 0 ? "FHD" : "Size \(e.le32(8))")
    }
    private func rateName(_ e: Data) -> String { return String(format: "%.2fp", Double(e.le32(4)) / 100) }
    private func formatName(_ e: Data) -> String {
        guard e.count == 40 else { return "Not reported" }
        return "\(sizeName(e)) \(rateName(e))"
    }
    var videoFormat: String { return formatName(formatNow) }
    var videoFormats: [String] {
        return formatList.enumerated().map { i, e in
            let name = formatName(e)
            let earlier = formatList.prefix(i).filter { formatName($0) == name }.count
            return earlier == 0 ? name : "\(name) (option \(earlier + 1))"
        }
    }

    private func hex(_ d: Data) -> String { return d.map { String(format: "%02X", $0) }.joined() }

    /// The normal record log stops at 64 bytes, so print every entry of a new list.
    private func logFormatList() {
        let all = formatList.reduce(into: Data()) { $0.append($1) }
        guard formatList.count > 1, all != listLogged else { return }
        listLogged = all
        DebugLog.shared.add("FMT LIST \(formatList.count) entries")
        for (i, e) in formatList.enumerated() {
            DebugLog.shared.add("FMT \(i) \(formatName(e)): \(hex(e))")
        }
        if let system = system(of: formatList) {
            UserDefaults.standard.set(formatList, forKey: "r8.fmt.\(system.rawValue)")
        }
    }

    private func system(of entries: [Data]) -> VideoSystem? {
        let rates = Set(entries.filter { $0.count == 40 }.map { $0.le32(4) })
        if !rates.isDisjoint(with: [2500, 5000, 10000, 15000]) { return .pal }
        if !rates.isDisjoint(with: [2398, 2997, 5994, 11988, 17982]) { return .ntsc }
        return nil
    }
    var currentSystem: VideoSystem? { return system(of: [formatNow]) }

    private func writeFormat(_ entry: Data, done: @escaping (UInt16) -> Void = { _ in }) {
        guard !cardTransferBlocksControl("Video format") else { return }
        var out = Data()
        out.appendLE(UInt32(48))
        out.appendLE(UInt32(0xD20D))
        out.append(entry)
        send(Op.setValue, [], out: out, highPriority: true, retries: 4) { [weak self] _, code in
            DebugLog.shared.add("Video format set \(self?.formatName(entry) ?? "") -> \(PTPCode.describe(code))")
            if code != PTPCode.ok { self?.delegate?.cameraStatus("Camera refused that format") }
            done(code)
        }
    }

    func setVideoFormat(_ index: Int) {
        guard formatList.indices.contains(index) else { return }
        writeFormat(formatList[index])
    }

    /// Keeps the current quality variant when the camera offers it at the new size and rate.
    func setVideoFormat(size: String, rate: String) {
        let matches = formatList.filter { sizeName($0) == size && rateName($0) == rate }
        let tail = formatNow.dropFirst(12)
        if let entry = matches.first(where: { $0.dropFirst(12) == tail }) ?? matches.first { writeFormat(entry) }
    }

    private var qualityVariants: [Data] {
        return formatList.filter { formatName($0) == videoFormat }
    }
    var qualityLabel: String {
        let variants = qualityVariants
        guard let i = variants.firstIndex(of: formatNow) else { return "--" }
        return "\(i + 1)/\(variants.count)"
    }
    func cycleQuality() {
        let variants = qualityVariants
        guard variants.count > 1, let i = variants.firstIndex(of: formatNow) else {
            delegate?.cameraStatus("Camera offers one quality for this format")
            return
        }
        writeFormat(variants[(i + 1) % variants.count])
    }

    // MARK: PAL / NTSC (experimental)
    /// There is no known property for the video system. This writes a format captured from the other
    /// system and then reads back what the camera actually did.
    private func entryForSystem(_ system: VideoSystem) -> Data? {
        guard formatNow.count == 40,
              let saved = UserDefaults.standard.array(forKey: "r8.fmt.\(system.rawValue)") as? [Data] else { return nil }
        let pairs: [UInt32: UInt32] = system == .pal ? [5994: 5000, 2997: 2500, 2398: 2500] : [5000: 5994, 2500: 2997]
        let wanted = pairs[formatNow.le32(4)]
        let sameSize = saved.filter { $0.count == 40 && $0.le32(8) == formatNow.le32(8) }
        return sameSize.first(where: { $0.le32(4) == wanted && $0.dropFirst(12) == formatNow.dropFirst(12) })
            ?? sameSize.first(where: { $0.le32(4) == wanted }) ?? sameSize.first
    }

    func switchVideoSystem(to target: VideoSystem) {
        guard !cardTransferBlocksControl("Video system") else { return }
        guard currentSystem != target else { return }
        guard let entry = entryForSystem(target) else {
            delegate?.cameraStatus("Set \(target.rawValue) once on the camera so the app can learn its formats")
            return
        }
        writeFormat(entry) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                guard let self = self, self.running else { return }
                let ok = self.currentSystem == target
                DebugLog.shared.add("SYSTEM \(target.rawValue) probe -> \(ok ? "PASS" : "FAIL")")
                self.delegate?.cameraStatus(ok ? "Switched to \(target.rawValue)"
                    : "Camera kept its system. Use Setup → Video system")
                self.delegate?.cameraModeChanged()
            }
        }
    }

    // MARK: Stills / shutter type
    var isStills: Bool { return rawValues[movieSwitchProp] == 0 }
    var shutterType: String {
        switch rawValues[shutterTypeProp] {
        case 0: return "EFCS"
        case 3: return "ELEC"
        default: return "--"
        }
    }
    func toggleShutterType() {
        guard !cardTransferBlocksControl("Shutter type") else { return }
        guard isStills, let now = rawValues[shutterTypeProp] else {
            delegate?.cameraStatus("Shutter type is a stills mode setting")
            return
        }
        let next: UInt32 = now == 3 ? 0 : 3
        guard shutterTypeValues.isEmpty || shutterTypeValues.contains(next) else {
            delegate?.cameraStatus("Camera has locked the shutter type")
            return
        }
        setProp(shutterTypeProp, next) { [weak self] ok, code in
            DebugLog.shared.add("Shutter type \(next) -> \(PTPCode.describe(code))")
            if !ok { self?.delegate?.cameraStatus("Shutter type refused: \(PTPCode.describe(code))") }
        }
    }

    // MARK: Self test
    /// Changes each control, checks the camera reports the change, then puts the old value back.
    func runSelfTest() {
        guard running, !testing else { return }
        guard !lastRecordingState else {
            delegate?.cameraStatus("Stop recording before the self test")
            return
        }
        testing = true
        let startedInStills = isStills
        DebugLog.shared.add("TEST start: \(startedInStills ? "stills" : "movie"), \(videoFormat), shutter type \(shutterType)")

        runSteps(exposureSteps()) { [weak self] in self?.testBothModes(startedInStills) }
    }

    /// Mode tests run in the current mode first, then the other one, then the camera is switched back.
    private func testBothModes(_ startedInStills: Bool) {
        runSteps(modeSteps(stills: startedInStills)) { [weak self] in
            self?.runSteps([TestStep(4) { self?.setMovieMode(startedInStills) }]) {
                self?.testOtherMode(startedInStills)
            }
        }
    }

    private func testOtherMode(_ startedInStills: Bool) {
        runSteps(modeSteps(stills: !startedInStills)) { [weak self] in
            guard let self = self else { return }
            let back = TestStep(4) { [weak self] in self?.setMovieMode(!startedInStills) }
            self.runSteps([back] + self.finalSteps()) { [weak self] in
                self?.testing = false
                DebugLog.shared.add("TEST done")
                self?.delegate?.cameraStatus("Self test done: see Live Debug Log")
            }
        }
    }

    private func modeSteps(stills: Bool) -> [TestStep] {
        return stills ? shutterTypeSteps() : formatSteps()
    }

    /// Runs the action, then waits `wait` seconds before the next one.
    private struct TestStep {
        let wait: TimeInterval
        let run: () -> Void
        init(_ wait: TimeInterval, _ run: @escaping () -> Void) { self.wait = wait; self.run = run }
    }

    private func runSteps(_ steps: [TestStep], then: @escaping () -> Void) {
        guard running, !lastRecordingState else {
            testing = false
            DebugLog.shared.add("TEST aborted")
            return
        }
        guard let first = steps.first else { then(); return }
        first.run()
        DispatchQueue.main.asyncAfter(deadline: .now() + first.wait) { [weak self] in
            self?.runSteps(Array(steps.dropFirst()), then: then)
        }
    }

    private func exposureSteps() -> [TestStep] {
        var steps: [TestStep] = []
        for setting in [Setting.iso, .shutter, .aperture, .wb] {
            guard let prop = props[setting], let old = rawValues[prop],
                  let other = (available[setting] ?? []).first(where: { $0 != old }) else {
                DebugLog.shared.add("TEST \(setting.title) SKIP (camera offers no other value)")
                continue
            }
            steps.append(TestStep(2) { [weak self] in self?.setProp(prop, other) })
            steps.append(TestStep(1) { [weak self] in
                DebugLog.shared.add("TEST \(setting.title) \(self?.rawValues[prop] == other ? "PASS" : "FAIL")")
                self?.setProp(prop, old)
            })
        }
        return steps
    }

    /// Counts new live view frames over 4 seconds.
    private func measureSteps(_ label: @escaping () -> String) -> [TestStep] {
        var start = 0
        return [TestStep(4) { [weak self] in start = self?.newFrames ?? 0 },
                TestStep(0) { [weak self] in
                    guard let self = self else { return }
                    DebugLog.shared.add(String(format: "TEST %@: %.1f new fps", label(), Double(self.newFrames - start) / 4))
                }]
    }

    private func formatSteps() -> [TestStep] {
        guard !isStills, formatNow.count == 40, !formatList.isEmpty else {
            DebugLog.shared.add("TEST Video formats SKIP (not in movie mode or no list)")
            return []
        }
        let old = formatNow
        let oldPrefers45 = USBCamera.prefers45
        var steps: [TestStep] = []
        for (i, entry) in formatList.enumerated() {
            let name = formatName(entry)
            steps.append(TestStep(3) { [weak self] in self?.writeFormat(entry) })
            steps.append(TestStep(0) { [weak self] in
                DebugLog.shared.add("TEST FMT \(i) \(name) \(self?.formatNow == entry ? "PASS" : "FAIL")")
            })
            steps += measureSteps { "FMT \(i) \(name) live view" }
        }
        steps.append(TestStep(3) { [weak self] in self?.writeFormat(old) })

        // The camera sends no more frames than it records, so measure 45 Hz at its fastest rate.
        if let fastest = formatList.max(by: { $0.le32(4) < $1.le32(4) }) {
            steps.append(TestStep(3) { [weak self] in self?.writeFormat(fastest) })
        }
        steps.append(TestStep(3) { USBCamera.prefers45 = true })
        steps += measureSteps { [weak self] in "45 Hz poll at \(self?.videoFormat ?? "")" }
        steps.append(TestStep(1) { USBCamera.prefers45 = oldPrefers45 })
        steps.append(TestStep(3) { [weak self] in self?.writeFormat(old) })

        let other: VideoSystem = currentSystem == .pal ? .ntsc : .pal
        if let probe = entryForSystem(other) {
            steps.append(TestStep(4) { [weak self] in self?.writeFormat(probe) })
            steps.append(TestStep(4) { [weak self] in
                DebugLog.shared.add("TEST SYSTEM \(other.rawValue) \(self?.currentSystem == other ? "PASS" : "FAIL")")
                self?.writeFormat(old)
            })
        } else {
            DebugLog.shared.add("TEST SYSTEM \(other.rawValue) SKIP (set it once on the camera first)")
        }
        return steps
    }

    private func shutterTypeSteps() -> [TestStep] {
        guard isStills, let old = rawValues[shutterTypeProp] else {
            DebugLog.shared.add("TEST Shutter type SKIP (camera did not enter stills mode)")
            return []
        }
        let other: UInt32 = old == 3 ? 0 : 3
        return [TestStep(3) { [weak self] in self?.toggleShutterType() },
                TestStep(3) { [weak self] in
                    guard let self = self else { return }
                    DebugLog.shared.add("TEST Shutter type \(self.rawValues[self.shutterTypeProp] == other ? "PASS" : "FAIL")")
                    self.toggleShutterType()
                }]
    }

    private func finalSteps() -> [TestStep] {
        return [5, 10, 1].map { level in TestStep(2) { [weak self] in self?.setCameraZoom(level: level) } }
    }
}
