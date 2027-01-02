import Foundation
import UIKit

/// Central runtime hub connecting the core feature modules to MainViewController and Settings.
final class R8FeatureHub {
    static let shared = R8FeatureHub()

    static let gyroOrientationKey = "r8control.gyroLogger.orientation"
    static let focusEasingKey = "r8control.focusPull.easing"
    static let intervalPowerSaverKey = "r8control.intervalPowerSaver.enabled"
    static let extCleanFeedKey = "r8control.externalMonitor.cleanFeed"
    static let extTallyKey = "r8control.externalMonitor.showTally"

    let gyroLogger: GyroLogger
    let liveViewOptimizer: LiveViewOptimizer
    var exportGuard = ExportGuard()
    let err70LogBuffer = ERR70LogBuffer(capacity: 200)
    var focusPullCurve: FocusPullCurve
    let intervalPowerSaver: IntervalPowerSaver
    var externalMonitorConfig: ExternalMonitorConfig
    let shotLogStore: ShotLogStore
    let captureBundlePacker: CaptureBundlePacker
    private(set) var lastGyroLogURL: URL?
    private(set) var lastBundleFolderURL: URL?

    private init() {
        let defaults = UserDefaults.standard
        let gyroEnabled = defaults.object(forKey: GyroLogger.enabledDefaultsKey) as? Bool ?? true
        if defaults.object(forKey: GyroLogger.enabledDefaultsKey) == nil {
            defaults.set(true, forKey: GyroLogger.enabledDefaultsKey)
        }
        let orientationRaw = defaults.string(forKey: Self.gyroOrientationKey) ?? GyroMountOrientation.hotShoeUpright.rawValue
        let orientation = GyroMountOrientation(rawValue: orientationRaw) ?? .hotShoeUpright

        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let gyroDir = docs.appendingPathComponent("GyroLogs", isDirectory: true)
        self.gyroLogger = GyroLogger(
            outputDirectory: gyroDir,
            orientation: orientation,
            isEnabled: gyroEnabled
        )

        let profile = LiveViewDeviceProfile.detect(physicalMemoryBytes: ProcessInfo.processInfo.physicalMemory)
        self.liveViewOptimizer = LiveViewOptimizer(profile: profile)

        let easingRaw = defaults.string(forKey: Self.focusEasingKey) ?? FocusPullEasing.easeInOut.rawValue
        let easing = FocusPullEasing(rawValue: easingRaw) ?? .easeInOut
        self.focusPullCurve = FocusPullCurve(easing: easing, durationSeconds: 2.0)

        let saverEnabled = defaults.object(forKey: Self.intervalPowerSaverKey) as? Bool ?? true
        self.intervalPowerSaver = IntervalPowerSaver(
            isEnabled: saverEnabled,
            dimAfterSeconds: 15,
            dimmedBrightness: 0.05
        )

        let cleanFeed = defaults.object(forKey: Self.extCleanFeedKey) as? Bool ?? true
        let showTally = defaults.object(forKey: Self.extTallyKey) as? Bool ?? true
        self.externalMonitorConfig = ExternalMonitorConfig(
            cleanFeedEnabled: cleanFeed,
            showRecordingTally: showTally,
            tallyBorderWidth: 6.0
        )

        let shotDir = docs.appendingPathComponent("ShotLogs", isDirectory: true)
        try? FileManager.default.createDirectory(at: shotDir, withIntermediateDirectories: true, attributes: nil)
        self.shotLogStore = ShotLogStore(storageURL: shotDir.appendingPathComponent("takes.json"))
        let bundleDir = docs.appendingPathComponent("CaptureBundles", isDirectory: true)
        try? FileManager.default.createDirectory(at: bundleDir, withIntermediateDirectories: true, attributes: nil)
        self.captureBundlePacker = CaptureBundlePacker(rootDirectory: bundleDir)
        prepareGyroLogsDirectory()
        err70LogBuffer.append(category: .state, message: "R8FeatureHub ready (gyro=\(gyroEnabled ? "on" : "off"), \(orientation.rawValue))")
    }

    var gyroLogsDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("GyroLogs", isDirectory: true)
    }

    func prepareGyroLogsDirectory() {
        try? FileManager.default.createDirectory(at: gyroLogsDirectory, withIntermediateDirectories: true, attributes: nil)
    }

    func setGyroEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: GyroLogger.enabledDefaultsKey)
        gyroLogger.isEnabled = enabled
        err70LogBuffer.append(category: .state, message: "GyroLogger enabled=\(enabled)")
    }

    func setGyroOrientation(_ orientation: GyroMountOrientation) {
        UserDefaults.standard.set(orientation.rawValue, forKey: Self.gyroOrientationKey)
        gyroLogger.orientation = orientation
        err70LogBuffer.append(category: .state, message: "GyroLogger orientation=\(orientation.rawValue)")
    }

    func setFocusEasing(_ easing: FocusPullEasing) {
        UserDefaults.standard.set(easing.rawValue, forKey: Self.focusEasingKey)
        focusPullCurve.easing = easing
        err70LogBuffer.append(category: .state, message: "FocusPull easing=\(easing.rawValue)")
    }

    func setIntervalPowerSaverEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: Self.intervalPowerSaverKey)
        intervalPowerSaver.isEnabled = enabled
        err70LogBuffer.append(category: .state, message: "IntervalPowerSaver enabled=\(enabled)")
    }

    func setExternalCleanFeed(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: Self.extCleanFeedKey)
        externalMonitorConfig.cleanFeedEnabled = enabled
    }

    func setExternalTally(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: Self.extTallyKey)
        externalMonitorConfig.showRecordingTally = enabled
    }

    func handleRecordingState(isRecording: Bool, videoFileName: String? = nil, movieDigitalISEnabled: Bool = false) {
        if isRecording {
            prepareGyroLogsDirectory()
            exportGuard.recordingStarted(activeClipName: videoFileName)
            shotLogStore.startTake(note: videoFileName ?? "")
            WebMonitorServer.shared.updateRecordingState(isRecording: true)
            err70LogBuffer.append(category: .state, message: "REC START \(videoFileName ?? "")")
        } else {
            exportGuard.recordingStopped()
            let finishedTake = shotLogStore.stopActiveTake()
            WebMonitorServer.shared.updateRecordingState(isRecording: false)
            err70LogBuffer.append(category: .state, message: "REC STOP \(videoFileName ?? "")")
            if let finished = finishedTake {
                let gyroBytes = lastGyroLogURL.flatMap { try? Data(contentsOf: $0) }
                let packed = try? captureBundlePacker.pack(
                    take: finished,
                    gyroData: gyroBytes,
                    shotLogCSV: shotLogStore.exportCSV(),
                    shotLogJSON: try? shotLogStore.exportJSON(),
                    guardState: exportGuard
                )
                lastBundleFolderURL = packed?.folder
            }
        }
        if gyroLogger.isEnabled {
            if isRecording {
                gyroLogger.start(videoFileName: videoFileName, movieDigitalISEnabled: movieDigitalISEnabled)
            } else {
                if let url = gyroLogger.stop(videoFileName: videoFileName) {
                    lastGyroLogURL = url
                    err70LogBuffer.append(category: .state, message: "GyroLog saved: \(url.lastPathComponent)")
                }
            }
        }
    }

    func listGyroLogURLs() -> [URL] {
        prepareGyroLogsDirectory()
        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(
            at: gyroLogsDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        let gcsv = items.filter { $0.pathExtension.lowercased() == "gcsv" }
        return gcsv.sorted { lhs, rhs in
            let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast
            let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast
            return lDate > rDate
        }
    }

    func latestGyroLogURL() -> URL? {
        if let saved = lastGyroLogURL, FileManager.default.fileExists(atPath: saved.path) {
            return saved
        }
        return listGyroLogURLs().first
    }

    func runQuickTestGyroLog(duration: TimeInterval = 2.0, completion: @escaping (URL?) -> Void) {
        prepareGyroLogsDirectory()
        let wasEnabled = gyroLogger.isEnabled
        gyroLogger.isEnabled = true
        let stamp = Int(Date().timeIntervalSince1970)
        gyroLogger.start(videoFileName: "TEST_\(stamp).MP4", movieDigitalISEnabled: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self = self else { completion(nil); return }
            let url = self.gyroLogger.stop(videoFileName: "TEST_\(stamp).MP4")
            self.gyroLogger.isEnabled = wasEnabled
            if let url = url {
                self.lastGyroLogURL = url
                self.err70LogBuffer.append(category: .state, message: "Test GyroLog saved: \(url.lastPathComponent)")
            }
            completion(url)
        }
    }

    func buildERR70Report(trigger: String = "Manual") -> String {
        let device = UIDevice.current
        let memGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0
        let summary = String(format: "%@ · iOS %@ · %.1f GB RAM", device.model, device.systemVersion, memGB)
        return err70LogBuffer.formatReport(
            trigger: trigger,
            appVersion: "hud-mode",
            commit: "wired",
            deviceSummary: summary
        )
    }

    func liveViewStatusSummary() -> String {
        let d = liveViewOptimizer.currentDecision()
        let prof = liveViewOptimizer.profile.isLowMemoryDevice ? "LowMem" : "Std"
        return "\(d.targetFPS.rawValue) fps · \(Int((d.downscaleFactor * 100).rounded()))% · \(prof)"
    }
}
