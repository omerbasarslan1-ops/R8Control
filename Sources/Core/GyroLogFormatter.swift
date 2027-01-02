import Foundation

public enum GyroMountOrientation: String, CaseIterable, Equatable {
    /// Varsayilan hot-shoe / rig ekseni (Gyroflow'da kisa roll/pitch/yaw testi ile dogrulanmali).
    case hotShoeUpright = "XYZ"
    case landscapeLeft = "YxZ"
    case landscapeRight = "yXZ"
    case inverted = "xyZ"
    case facingShooter = "Xyz"
}

public struct GyroSample: Equatable {
    /// Monotonik zaman damgasi (saniye; ornek: CMGyroData.timestamp).
    public let timestamp: TimeInterval
    /// X ekseni acisal hizi (rad/s).
    public let gx: Double
    /// Y ekseni acisal hizi (rad/s).
    public let gy: Double
    /// Z ekseni acisal hizi (rad/s).
    public let gz: Double

    /// In g, +1 pointing up at rest (Gyroflow's convention). Nil logs gyro only.
    public let accel: [Double]?

    public init(timestamp: TimeInterval, gx: Double, gy: Double, gz: Double, accel: [Double]? = nil) {
        self.accel = accel
        self.timestamp = timestamp
        self.gx = gx
        self.gy = gy
        self.gz = gz
    }
}

public struct GyroLogFormatter {
    /// 1 tick = 1 mikrosaniye -> saniye.
    public static let tScale: Double = 0.000001
    /// 1 birim = 0.0001 rad/s (yaklasik 0.0057 deg/s cozunurluk).
    public static let gScale: Double = 0.0001
    private static let maxRadPerSec: Double = 35.0

    public let orientation: GyroMountOrientation
    public let id: String
    private var startTimestamp: TimeInterval?
    private var lastTick: Int64?

    public init(
        orientation: GyroMountOrientation = .hotShoeUpright,
        id: String = "R8Control"
    ) {
        self.orientation = orientation
        self.id = id
    }

    public mutating func reset() {
        startTimestamp = nil
        lastTick = nil
    }

    public func makeHeader(
        videoFileName: String,
        recordedAt: Date = Date(),
        movieDigitalISEnabled: Bool = false,
        includeAccel: Bool = false
    ) -> String {
        let unixSeconds = Int64(recordedAt.timeIntervalSince1970)
        let note = movieDigitalISEnabled
            ? "Movie Digital IS enabled - gyro stabilization conflict risk"
            : "Canon EOS R8 sidecar log"
        var lines = [
            "GYROFLOW IMU LOG",
            "version,1.3",
            "id,\(id)",
            "orientation,\(orientation.rawValue)",
            "note,\(note)",
            "fwversion,R8Control",
            "timestamp,\(unixSeconds)",
            "vendor,R8Control",
            "videofilename,\(videoFileName)",
            "tscale,0.000001",
            "gscale,0.0001",
        ]
        if includeAccel { lines.append("ascale,0.0001") }
        lines.append(includeAccel ? "t,gx,gy,gz,ax,ay,az" : "t,gx,gy,gz")
        return lines.joined(separator: "\n") + "\n"
    }

    /// Monotonik olmayan veya NaN/Inf iceren ornekleri atlar (`nil` doner).
    public mutating func formatSample(_ sample: GyroSample) -> String? {
        guard sample.timestamp.isFinite,
              sample.gx.isFinite,
              sample.gy.isFinite,
              sample.gz.isFinite else {
            return nil
        }

        let origin: TimeInterval
        if let existing = startTimestamp {
            origin = existing
        } else {
            startTimestamp = sample.timestamp
            origin = sample.timestamp
        }

        let delta = sample.timestamp - origin
        guard delta >= 0.0 else {
            return nil
        }

        let tick = Int64((delta / GyroLogFormatter.tScale).rounded())
        if let previous = lastTick, tick <= previous {
            return nil
        }
        lastTick = tick

        let gx = GyroLogFormatter.quantize(sample.gx)
        let gy = GyroLogFormatter.quantize(sample.gy)
        let gz = GyroLogFormatter.quantize(sample.gz)
        var row = "\(tick),\(gx),\(gy),\(gz)"
        if let accel = sample.accel, accel.count == 3, accel.allSatisfy({ $0.isFinite }) {
            for value in accel { row += ",\(Int32((max(-16, min(16, value)) / 0.0001).rounded()))" }
        }
        return row + "\n"
    }

    private static func quantize(_ radPerSec: Double) -> Int32 {
        let clamped = max(-maxRadPerSec, min(maxRadPerSec, radPerSec))
        return Int32((clamped / gScale).rounded())
    }

    /// `MVI_0123.MP4` veya `/DCIM/100CANON/MVI_0123.MOV` -> `MVI_0123.gcsv`.
    public static func sidecarFileName(for videoFileName: String) -> String? {
        let trimmed = videoFileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }

        let lastComponent: String
        if let slashIndex = trimmed.lastIndex(of: "/") {
            let nextIndex = trimmed.index(after: slashIndex)
            lastComponent = String(trimmed[nextIndex...])
        } else {
            lastComponent = trimmed
        }

        guard !lastComponent.isEmpty else {
            return nil
        }

        let baseName: String
        if let dotIndex = lastComponent.lastIndex(of: "."), dotIndex > lastComponent.startIndex {
            baseName = String(lastComponent[..<dotIndex])
        } else {
            baseName = lastComponent
        }

        return baseName.isEmpty ? nil : "\(baseName).gcsv"
    }

    public static func sidecarFileNameOrFallback(for videoFileName: String?, at date: Date = Date()) -> String {
        if let name = videoFileName, let sidecar = sidecarFileName(for: name) {
            return sidecar
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        return "R8_gyro_\(formatter.string(from: date)).gcsv"
    }
}
