import Foundation

public struct ShotTake: Codable, Equatable {
    public let id: String
    public let takeNumber: Int
    public let startTime: Date
    public var endTime: Date?
    public var iso: String
    public var shutter: String
    public var aperture: String
    public var fps: String
    public var lutName: String
    public var isCircleTake: Bool
    public var note: String

    public init(
        id: String,
        takeNumber: Int,
        startTime: Date,
        endTime: Date? = nil,
        iso: String = "",
        shutter: String = "",
        aperture: String = "",
        fps: String = "",
        lutName: String = "",
        isCircleTake: Bool = false,
        note: String = ""
    ) {
        self.id = id
        self.takeNumber = takeNumber
        self.startTime = startTime
        self.endTime = endTime
        self.iso = iso
        self.shutter = shutter
        self.aperture = aperture
        self.fps = fps
        self.lutName = lutName
        self.isCircleTake = isCircleTake
        self.note = note
    }

    public var durationSeconds: TimeInterval {
        guard let end = endTime else { return 0 }
        return max(0, end.timeIntervalSince(startTime))
    }
}

/// Thread-safe take/slate metadata store exporting RFC-4180 CSV and JSON.
public final class ShotLogStore {
    private let queue = DispatchQueue(label: "com.r8control.shotlog")
    private var storedTakes: [ShotTake] = []
    private var activeTakeIndex: Int?
    private let storageURL: URL?

    public init(storageURL: URL? = nil) {
        self.storageURL = storageURL
        if let url = storageURL {
            load(from: url)
        }
    }

    public var takes: [ShotTake] {
        return queue.sync { storedTakes }
    }

    public var isRecordingTake: Bool {
        return queue.sync { activeTakeIndex != nil }
    }

    @discardableResult
    public func startTake(
        at date: Date = Date(),
        iso: String = "",
        shutter: String = "",
        aperture: String = "",
        fps: String = "",
        lutName: String = "",
        note: String = ""
    ) -> ShotTake {
        return queue.sync {
            if let active = activeTakeIndex {
                storedTakes[active].endTime = date
                activeTakeIndex = nil
            }
            let nextNumber = (storedTakes.last?.takeNumber ?? 0) + 1
            let takeID = ShotLogStore.makeTakeID(date: date, takeNumber: nextNumber)
            let take = ShotTake(
                id: takeID,
                takeNumber: nextNumber,
                startTime: date,
                endTime: nil,
                iso: iso,
                shutter: shutter,
                aperture: aperture,
                fps: fps,
                lutName: lutName,
                isCircleTake: false,
                note: note
            )
            storedTakes.append(take)
            activeTakeIndex = storedTakes.count - 1
            persistLocked()
            return take
        }
    }

    @discardableResult
    public func stopActiveTake(at date: Date = Date()) -> ShotTake? {
        return queue.sync {
            guard let active = activeTakeIndex else { return nil }
            storedTakes[active].endTime = date
            let finished = storedTakes[active]
            activeTakeIndex = nil
            persistLocked()
            return finished
        }
    }

    @discardableResult
    public func toggleCircleTake(id: String) -> Bool? {
        return queue.sync {
            guard let idx = storedTakes.firstIndex(where: { $0.id == id }) else { return nil }
            storedTakes[idx].isCircleTake.toggle()
            let newState = storedTakes[idx].isCircleTake
            persistLocked()
            return newState
        }
    }

    @discardableResult
    public func updateNote(id: String, note: String) -> Bool {
        return queue.sync {
            guard let idx = storedTakes.firstIndex(where: { $0.id == id }) else { return false }
            storedTakes[idx].note = note
            persistLocked()
            return true
        }
    }

    public func deleteTake(id: String) {
        queue.sync {
            guard let idx = storedTakes.firstIndex(where: { $0.id == id }) else { return }
            storedTakes.remove(at: idx)
            if let active = activeTakeIndex {
                if active == idx {
                    activeTakeIndex = nil
                } else if active > idx {
                    activeTakeIndex = active - 1
                }
            }
            persistLocked()
        }
    }

    public func clearAll() {
        queue.sync {
            storedTakes.removeAll()
            activeTakeIndex = nil
            persistLocked()
        }
    }

    public func exportCSV() -> String {
        let snapshot = takes
        let isoFmt = ShotLogStore.isoFormatter()
        var lines: [String] = [
            "take_id,take_number,start_time,end_time,duration_s,iso,shutter,aperture,fps,lut,circle_take,note"
        ]
        for t in snapshot {
            let startStr = isoFmt.string(from: t.startTime)
            let endStr = t.endTime.map { isoFmt.string(from: $0) } ?? ""
            let durStr = String(format: "%.2f", t.durationSeconds)
            let circleStr = t.isCircleTake ? "1" : "0"
            let fields = [
                t.id,
                String(t.takeNumber),
                startStr,
                endStr,
                durStr,
                t.iso,
                t.shutter,
                t.aperture,
                t.fps,
                t.lutName,
                circleStr,
                t.note
            ]
            lines.append(fields.map(ShotLogStore.csvEscape).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public func exportJSON() throws -> Data {
        let snapshot = takes
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(snapshot)
    }

    public static func makeTakeID(date: Date, takeNumber: Int) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(secondsFromGMT: 0)
        fmt.dateFormat = "yyyyMMdd_HHmmss"
        return String(format: "take_%@_%03d", fmt.string(from: date), takeNumber)
    }

    public static func csvEscape(_ value: String) -> String {
        let needsQuotes = value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r")
        guard needsQuotes else { return value }
        let escaped = value.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"" + escaped + "\""
    }

    private static func isoFormatter() -> ISO8601DateFormatter {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime]
        return fmt
    }

    private func persistLocked() {
        guard let url = storageURL else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(storedTakes) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private func load(from url: URL) {
        guard let data = try? Data(contentsOf: url) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let loaded = try? decoder.decode([ShotTake].self, from: data) {
            storedTakes = loaded
            activeTakeIndex = loaded.lastIndex(where: { $0.endTime == nil })
        }
    }
}
