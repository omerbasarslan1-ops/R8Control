import Foundation

public enum CaptureBundleFileKind: String, Codable, CaseIterable {
    case gyro
    case proxy
    case shotLogCSV
    case shotLogJSON
    case note

    public var suffix: String {
        switch self {
        case .gyro: return ".gcsv"
        case .proxy: return "_proxy.mp4"
        case .shotLogCSV: return "_slate.csv"
        case .shotLogJSON: return "_slate.json"
        case .note: return "_note.txt"
        }
    }
}

public struct CaptureBundleManifest: Codable, Equatable {
    public let takeID: String
    public let createdAt: Date
    public let files: [String: String]
    public let iso: String
    public let shutter: String
    public let aperture: String
    public let fps: String
    public let lutName: String
    public let isCircleTake: Bool

    public init(
        takeID: String,
        createdAt: Date,
        files: [String: String],
        take: ShotTake? = nil
    ) {
        self.takeID = takeID
        self.createdAt = createdAt
        self.files = files
        self.iso = take?.iso ?? ""
        self.shutter = take?.shutter ?? ""
        self.aperture = take?.aperture ?? ""
        self.fps = take?.fps ?? ""
        self.lutName = take?.lutName ?? ""
        self.isCircleTake = take?.isCircleTake ?? false
    }
}

public enum CaptureBundleError: Error, Equatable {
    case exportBlocked(ExportGuardError)
    case emptyTakeID
}

/// Coordinates matching filenames and folder packaging for Gyroflow (.gcsv), proxy video, and ShotLog metadata.
public struct CaptureBundlePacker {
    public let rootDirectory: URL

    public init(rootDirectory: URL) {
        self.rootDirectory = rootDirectory
    }

    public static func sanitizeTakeID(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        let cleaned = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        return String(cleaned).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
    }

    public func folderURL(for takeID: String) -> URL {
        return rootDirectory.appendingPathComponent(CaptureBundlePacker.sanitizeTakeID(takeID), isDirectory: true)
    }

    public func fileURL(for takeID: String, kind: CaptureBundleFileKind) -> URL {
        let safeID = CaptureBundlePacker.sanitizeTakeID(takeID)
        return folderURL(for: safeID).appendingPathComponent(safeID + kind.suffix)
    }

    @discardableResult
    public func pack(
        take: ShotTake,
        gyroData: Data? = nil,
        proxySourceURL: URL? = nil,
        shotLogCSV: String? = nil,
        shotLogJSON: Data? = nil,
        guardState: ExportGuard? = nil
    ) throws -> (folder: URL, manifest: CaptureBundleManifest) {
        let safeID = CaptureBundlePacker.sanitizeTakeID(take.id)
        guard !safeID.isEmpty else { throw CaptureBundleError.emptyTakeID }

        if let guardState = guardState {
            if case .failure(let guardError) = guardState.canExport(clipName: safeID, isFileFinalized: take.endTime != nil) {
                throw CaptureBundleError.exportBlocked(guardError)
            }
        }

        let fm = FileManager.default
        let dir = folderURL(for: safeID)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        var files: [String: String] = [:]

        if let gyroData = gyroData {
            let dst = fileURL(for: safeID, kind: .gyro)
            try gyroData.write(to: dst, options: .atomic)
            files[CaptureBundleFileKind.gyro.rawValue] = dst.lastPathComponent
        }

        if let proxySrc = proxySourceURL, fm.fileExists(atPath: proxySrc.path) {
            let dst = fileURL(for: safeID, kind: .proxy)
            if fm.fileExists(atPath: dst.path) {
                try fm.removeItem(at: dst)
            }
            try fm.copyItem(at: proxySrc, to: dst)
            files[CaptureBundleFileKind.proxy.rawValue] = dst.lastPathComponent
        }

        if let csv = shotLogCSV, let data = csv.data(using: .utf8) {
            let dst = fileURL(for: safeID, kind: .shotLogCSV)
            try data.write(to: dst, options: .atomic)
            files[CaptureBundleFileKind.shotLogCSV.rawValue] = dst.lastPathComponent
        }

        if let json = shotLogJSON {
            let dst = fileURL(for: safeID, kind: .shotLogJSON)
            try json.write(to: dst, options: .atomic)
            files[CaptureBundleFileKind.shotLogJSON.rawValue] = dst.lastPathComponent
        }

        if !take.note.isEmpty, let noteData = take.note.data(using: .utf8) {
            let dst = fileURL(for: safeID, kind: .note)
            try noteData.write(to: dst, options: .atomic)
            files[CaptureBundleFileKind.note.rawValue] = dst.lastPathComponent
        }

        let manifest = CaptureBundleManifest(
            takeID: safeID,
            createdAt: take.startTime,
            files: files,
            take: take
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let manifestURL = dir.appendingPathComponent("manifest.json")
        try encoder.encode(manifest).write(to: manifestURL, options: .atomic)

        return (dir, manifest)
    }
}
