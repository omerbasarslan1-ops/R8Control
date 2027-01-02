import Foundation

public enum ERR70LogCategory: String, Equatable {
    case ptpCommand = "PTP_CMD"
    case ptpResponse = "PTP_RSP"
    case liveView = "LV"
    case state = "STATE"
    case error = "ERR"
}

public struct ERR70LogEntry: Equatable {
    public let sequence: UInt64
    public let timestamp: Date
    public let category: ERR70LogCategory
    public let message: String
    public let code: UInt16?
}

public final class ERR70LogBuffer {
    public let capacity: Int

    private let lock = NSLock()
    private var storage: [ERR70LogEntry?]
    private var writeIndex: Int = 0
    private var storedCount: Int = 0
    private var nextSequence: UInt64 = 1

    public init(capacity: Int = 200) {
        let safeCap = max(1, capacity)
        self.capacity = safeCap
        self.storage = Array(repeating: nil, count: safeCap)
    }

    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return storedCount
    }

    public func append(
        category: ERR70LogCategory,
        message: String,
        code: UInt16? = nil,
        timestamp: Date = Date()
    ) {
        lock.lock()
        let entry = ERR70LogEntry(
            sequence: nextSequence,
            timestamp: timestamp,
            category: category,
            message: message,
            code: code
        )
        nextSequence += 1
        storage[writeIndex] = entry
        writeIndex = (writeIndex + 1) % capacity
        if storedCount < capacity {
            storedCount += 1
        }
        lock.unlock()
    }

    public func recordPTPCommand(opCode: UInt16, detail: String = "", timestamp: Date = Date()) {
        let text = detail.isEmpty ? "PTP op" : detail
        append(category: .ptpCommand, message: text, code: opCode, timestamp: timestamp)
    }

    public func recordError(_ message: String, code: UInt16? = nil, timestamp: Date = Date()) {
        append(category: .error, message: message, code: code, timestamp: timestamp)
    }

    public func clear() {
        lock.lock()
        storage = Array(repeating: nil, count: capacity)
        writeIndex = 0
        storedCount = 0
        lock.unlock()
    }

    /// Kayitlari kronolojik (eskiden yeniye) dondurur.
    public func snapshot() -> [ERR70LogEntry] {
        lock.lock()
        defer { lock.unlock() }

        var result: [ERR70LogEntry] = []
        result.reserveCapacity(storedCount)
        if storedCount < capacity {
            for idx in 0..<storedCount {
                if let entry = storage[idx] {
                    result.append(entry)
                }
            }
        } else {
            for offset in 0..<capacity {
                let idx = (writeIndex + offset) % capacity
                if let entry = storage[idx] {
                    result.append(entry)
                }
            }
        }
        return result
    }

    public func formatReport(
        trigger: String = "Manual",
        appVersion: String = "hud-mode",
        commit: String = "b3e560a",
        deviceSummary: String = "unknown",
        generatedAt: Date = Date()
    ) -> String {
        let entries = snapshot()
        let isoFormatter = DateFormatter()
        isoFormatter.locale = Locale(identifier: "en_US_POSIX")
        isoFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        isoFormatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'"

        let timeFormatter = DateFormatter()
        timeFormatter.locale = Locale(identifier: "en_US_POSIX")
        timeFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        timeFormatter.dateFormat = "HH:mm:ss.SSS"

        var lines: [String] = [
            "=== R8Control ERR70 Black-Box Report ===",
            "Trigger: \(trigger)",
            "GeneratedUTC: \(isoFormatter.string(from: generatedAt))",
            "App: \(appVersion) (\(commit))",
            "Device: \(deviceSummary)",
            "Entries: \(entries.count)/\(capacity)",
            "---"
        ]

        for entry in entries {
            let codeText: String
            if let code = entry.code {
                codeText = String(format: " (0x%04X)", code)
            } else {
                codeText = ""
            }
            lines.append("[\(entry.sequence)] \(timeFormatter.string(from: entry.timestamp)) [\(entry.category.rawValue)]\(codeText) \(entry.message)")
        }

        return lines.joined(separator: "\n")
    }

    public static func containsERR70Marker(_ text: String) -> Bool {
        let normalized = text.uppercased()
        return normalized.contains("ERR70") || normalized.contains("ERR 70")
    }
}
