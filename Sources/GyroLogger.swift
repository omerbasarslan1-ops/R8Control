import Foundation
#if canImport(CoreMotion)
import CoreMotion
#endif

public final class GyroLogger {
    public static let enabledDefaultsKey = "r8control.gyroLogger.enabled"
    public static let digitalISWarningText = "Movie Digital IS acik: Gyroflow stabilizasyonu ile cakisma riski."

    public var isEnabled: Bool {
        didSet {
            if !isEnabled && isLogging {
                _ = stop(videoFileName: nil)
            }
        }
    }

    public var orientation: GyroMountOrientation
    /// Istenen ornekleme hizi (100...200 Hz araligina sinirlanir; CoreMotion donanima gore dusurebilir).
    public var preferredRateHz: Int {
        didSet {
            preferredRateHz = max(100, min(200, preferredRateHz))
        }
    }
    public var fallbackRateHz: Int = 100
    public var onWarningChanged: ((String?) -> Void)?

    public private(set) var isLogging: Bool = false
    public private(set) var hasMovieDigitalISWarning: Bool = false
    public private(set) var activeRateHz: Int = 0
    public private(set) var lastSavedURL: URL?

    private let outputDirectory: URL
    private let queue: OperationQueue
    private let lock = NSLock()
    private var formatter: GyroLogFormatter
    private var fileHandle: FileHandle?
    private var currentTempURL: URL?
    private var pendingClipName: String?
    private var lineBuffer: [String] = []
    private let flushThreshold = 50

    #if canImport(CoreMotion)
    private let motionManager = CMMotionManager()
    #endif

    public init(
        outputDirectory: URL? = nil,
        orientation: GyroMountOrientation = .hotShoeUpright,
        preferredRateHz: Int = 200,
        isEnabled: Bool = true
    ) {
        if let dir = outputDirectory {
            self.outputDirectory = dir
        } else {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            self.outputDirectory = docs.appendingPathComponent("GyroLogs", isDirectory: true)
        }
        self.orientation = orientation
        self.preferredRateHz = max(100, min(200, preferredRateHz))
        self.isEnabled = isEnabled
        self.formatter = GyroLogFormatter(orientation: orientation)

        let opQueue = OperationQueue()
        opQueue.name = "com.r8control.gyrologger"
        opQueue.maxConcurrentOperationCount = 1
        opQueue.qualityOfService = .userInitiated
        self.queue = opQueue
    }

    deinit {
        _ = stop(videoFileName: nil)
    }

    /// Kamera kayit durumu degistiginde cagir; otomatik baslar / durur.
    public func updateRecordingState(
        isRecording: Bool,
        videoFileName: String? = nil,
        movieDigitalISEnabled: Bool = false
    ) {
        updateDigitalISWarning(movieDigitalISEnabled)
        guard isEnabled else {
            if isLogging {
                _ = stop(videoFileName: videoFileName)
            }
            return
        }

        if isRecording {
            if !isLogging {
                start(videoFileName: videoFileName, movieDigitalISEnabled: movieDigitalISEnabled)
            } else if let name = videoFileName, !name.isEmpty {
                lock.lock()
                pendingClipName = name
                lock.unlock()
            }
        } else if isLogging {
            _ = stop(videoFileName: videoFileName)
        }
    }

    public func start(videoFileName: String? = nil, movieDigitalISEnabled: Bool = false) {
        #if canImport(CoreMotion)
        updateDigitalISWarning(movieDigitalISEnabled)
        guard isEnabled, !isLogging else {
            return
        }
        guard motionManager.isGyroAvailable else {
            return
        }

        do {
            try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true, attributes: nil)
        } catch {
            return
        }

        let startDate = Date()
        let fileName = GyroLogFormatter.sidecarFileNameOrFallback(for: videoFileName, at: startDate)
        let targetURL = uniqueURL(in: outputDirectory, fileName: fileName)
        let headerName = videoFileName ?? fileName

        formatter = GyroLogFormatter(orientation: orientation)
        let fused = motionManager.isDeviceMotionAvailable
        let header = formatter.makeHeader(
            videoFileName: headerName,
            recordedAt: startDate,
            movieDigitalISEnabled: movieDigitalISEnabled,
            includeAccel: fused
        )

        guard FileManager.default.createFile(atPath: targetURL.path, contents: header.data(using: .utf8), attributes: nil),
              let handle = try? FileHandle(forWritingTo: targetURL) else {
            return
        }
        handle.seekToEndOfFile()

        lock.lock()
        fileHandle = handle
        currentTempURL = targetURL
        pendingClipName = videoFileName
        lineBuffer.removeAll(keepingCapacity: true)
        isLogging = true
        lock.unlock()

        // shortcut: CoreMotion max ornekleme hizi donanimda 100 Hz ile sinirlanabilir; gercek cihazda hz olcumuyle teyit edilir.
        let targetHz = selectSafeSampleRateHz()
        activeRateHz = targetHz
        if fused {
            // Device motion is bias-corrected by sensor fusion (raw gyro drifts) and carries gravity.
            motionManager.deviceMotionUpdateInterval = 1.0 / Double(targetHz)
            motionManager.startDeviceMotionUpdates(to: queue) { [weak self] motion, _ in
                guard let m = motion else { return }
                let g = m.gravity, u = m.userAcceleration, r = m.rotationRate
                // CoreMotion reads -1 g upward at rest; Gyroflow wants +1.
                self?.append(GyroSample(timestamp: m.timestamp, gx: r.x, gy: r.y, gz: r.z,
                                        accel: [-(g.x + u.x), -(g.y + u.y), -(g.z + u.z)]))
            }
        } else {
            motionManager.gyroUpdateInterval = 1.0 / Double(targetHz)
            motionManager.startGyroUpdates(to: queue) { [weak self] data, _ in
                guard let gyro = data else { return }
                self?.append(GyroSample(timestamp: gyro.timestamp, gx: gyro.rotationRate.x,
                                        gy: gyro.rotationRate.y, gz: gyro.rotationRate.z))
            }
        }
        #endif
    }

    @discardableResult
    public func stop(videoFileName: String? = nil) -> URL? {
        #if canImport(CoreMotion)
        if motionManager.isGyroActive {
            motionManager.stopGyroUpdates()
        }
        if motionManager.isDeviceMotionActive { motionManager.stopDeviceMotionUpdates() }
        #endif

        var savedURL: URL?
        lock.lock()
        let hadSession = isLogging
        isLogging = false
        activeRateHz = 0

        if let handle = fileHandle {
            flushBufferLocked(to: handle)
            handle.closeFile()
        }
        fileHandle = nil

        let tempURL = currentTempURL
        currentTempURL = nil
        let resolvedClip = videoFileName ?? pendingClipName
        pendingClipName = nil
        lock.unlock()

        guard hadSession, let sourceURL = tempURL else {
            return nil
        }

        if let clip = resolvedClip, let sidecarName = GyroLogFormatter.sidecarFileName(for: clip) {
            let expectedURL = outputDirectory.appendingPathComponent(sidecarName)
            if sourceURL.lastPathComponent != expectedURL.lastPathComponent {
                let finalURL = uniqueURL(in: outputDirectory, fileName: sidecarName)
                do {
                    try FileManager.default.moveItem(at: sourceURL, to: finalURL)
                    savedURL = finalURL
                } catch {
                    savedURL = sourceURL
                }
            } else {
                savedURL = sourceURL
            }
        } else {
            savedURL = sourceURL
        }

        lastSavedURL = savedURL
        return savedURL
    }

    private func selectSafeSampleRateHz() -> Int {
        // iPad mini 2 sinifi (<1.5 GB RAM) cihazlarda guvenli 100 Hz fallback kullan.
        let isLowMemory = ProcessInfo.processInfo.physicalMemory <= 1_610_612_736
        if isLowMemory {
            return max(100, min(fallbackRateHz, 100))
        }
        return max(100, min(preferredRateHz, 200))
    }

    private func updateDigitalISWarning(_ enabled: Bool) {
        guard hasMovieDigitalISWarning != enabled else {
            return
        }
        hasMovieDigitalISWarning = enabled
        onWarningChanged?(enabled ? GyroLogger.digitalISWarningText : nil)
    }

    private func append(_ sample: GyroSample) {
        lock.lock()
        guard isLogging, let handle = fileHandle else {
            lock.unlock()
            return
        }
        guard let line = formatter.formatSample(sample) else {
            lock.unlock()
            return
        }
        lineBuffer.append(line)
        if lineBuffer.count >= flushThreshold {
            flushBufferLocked(to: handle)
        }
        lock.unlock()
    }

    private func flushBufferLocked(to handle: FileHandle) {
        guard !lineBuffer.isEmpty else {
            return
        }
        let chunk = lineBuffer.joined()
        lineBuffer.removeAll(keepingCapacity: true)
        if let data = chunk.data(using: .utf8) {
            handle.write(data)
        }
    }

    private func uniqueURL(in directory: URL, fileName: String) -> URL {
        let candidate = directory.appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: candidate.path) else {
            return candidate
        }
        let dotParts = fileName.split(separator: ".", omittingEmptySubsequences: false)
        let stem = dotParts.count > 1 ? dotParts.dropLast().joined(separator: ".") : fileName
        let suffix = Int64(Date().timeIntervalSince1970)
        return directory.appendingPathComponent("\(stem)_\(suffix).gcsv")
    }
}
