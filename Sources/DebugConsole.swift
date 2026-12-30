import UIKit

/// Circular in-memory debug logger for live USB PTP, Touch AF coordinates, MovSize enums, and CCAPI status codes.
final class DebugLog {
    static let shared = DebugLog()
    private let lock = NSLock()
    private var entries: [String] = []
    private let maxEntries = 600
    /// Recent messages, so polling noise is counted instead of repeated.
    private var recent: [(message: String, line: String, count: Int, time: Date)] = []
    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    var onUpdate: (() -> Void)?

    func add(_ message: String) {
        let line = "[\(formatter.string(from: Date()))] \(message)"
        lock.lock()
        let now = Date()
        recent.removeAll { now.timeIntervalSince($0.time) > 10 }
        if let r = recent.firstIndex(where: { $0.message == message }),
           let e = entries.lastIndex(where: { $0.hasPrefix(recent[r].line) }) {
            recent[r].count += 1
            entries[e] = "\(recent[r].line)  (×\(recent[r].count), last \(formatter.string(from: now)))"
        } else {
            entries.append(line)
            recent.append((message, line, 1, now))
            if recent.count > 8 { recent.removeFirst() }
            if entries.count > maxEntries {
                entries.removeFirst(entries.count - maxEntries)
            }
        }
        lock.unlock()
        DispatchQueue.main.async { [weak self] in
            self?.onUpdate?()
        }
    }

    func allText() -> String {
        lock.lock()
        defer { lock.unlock() }
        return entries.joined(separator: "\n")
    }

    func clear() {
        lock.lock()
        entries.removeAll()
        recent.removeAll()
        lock.unlock()
        DispatchQueue.main.async { [weak self] in
            self?.onUpdate?()
        }
    }
}

final class DebugLogViewController: UIViewController {
    private let textView = UITextView()
    private let header = UIView()
    private let titleLabel = UILabel()
    private let filterBtn = ActionButton("ALL") {}
    private let shareBtn = ActionButton("SHARE") {}
    private let copyBtn = ActionButton("COPY") {}
    private let clearBtn = ActionButton("CLEAR") {}
    private let closeBtn = ActionButton("CLOSE") {}
    private var errorsOnly = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = R8Theme.canvas

        titleLabel.text = "DEBUG LOG"
        titleLabel.font = UIFont.systemFont(ofSize: 14, weight: .bold)
        titleLabel.textColor = R8Theme.textPrimary
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.7

        copyBtn.onTap = { [weak self] in
            UIPasteboard.general.string = DebugLog.shared.allText()
            self?.titleLabel.text = "COPIED!"
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                self?.titleLabel.text = "DEBUG LOG"
            }
        }
        filterBtn.onTap = { [weak self] in
            guard let self = self else { return }
            self.errorsOnly.toggle()
            self.filterBtn.isOn = self.errorsOnly
            self.filterBtn.setTitle(self.errorsOnly ? "ERR" : "ALL", for: .normal)
            UISelectionFeedbackGenerator().selectionChanged()
            self.reload()
        }
        shareBtn.onTap = { [weak self] in
            guard let self = self else { return }
            let raw = DebugLog.shared.allText()
            guard !raw.isEmpty else { return }
            let dev = UIDevice.current
            let header = "R8 Control build \(UpdateChecker.build) (\(dev.model), iOS \(dev.systemVersion))\n\n"
            let ac = UIActivityViewController(activityItems: [header + raw], applicationActivities: nil)
            ac.popoverPresentationController?.sourceView = self.shareBtn
            ac.popoverPresentationController?.sourceRect = self.shareBtn.bounds
            self.present(ac, animated: true)
        }
        clearBtn.onTap = { DebugLog.shared.clear() }
        closeBtn.onTap = { [weak self] in self?.dismiss(animated: true) }

        textView.backgroundColor = R8Theme.surface
        textView.layer.cornerRadius = 10
        textView.layer.borderWidth = 1.0 / UIScreen.main.scale
        textView.layer.borderColor = R8Theme.border.cgColor
        textView.textColor = R8Theme.okGreen
        textView.font = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        textView.isEditable = false
        textView.alwaysBounceVertical = true

        [titleLabel, filterBtn, shareBtn, copyBtn, clearBtn, closeBtn].forEach { header.addSubview($0) }
        view.addSubview(header)
        view.addSubview(textView)

        DebugLog.shared.onUpdate = { [weak self] in self?.reload() }
        reload()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        DebugLog.shared.onUpdate = { [weak self] in self?.reload() }
        reload()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        DebugLog.shared.onUpdate = nil
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let area = view.bounds.inset(by: view.safeAreaInsets)
        header.frame = CGRect(x: area.minX, y: area.minY + 6, width: area.width, height: 40)
        closeBtn.frame = CGRect(x: area.width - 66, y: 3, width: 58, height: 34)
        clearBtn.frame = CGRect(x: closeBtn.frame.minX - 62, y: 3, width: 58, height: 34)
        copyBtn.frame = CGRect(x: clearBtn.frame.minX - 58, y: 3, width: 54, height: 34)
        shareBtn.frame = CGRect(x: copyBtn.frame.minX - 62, y: 3, width: 58, height: 34)
        filterBtn.frame = CGRect(x: shareBtn.frame.minX - 52, y: 3, width: 48, height: 34)
        titleLabel.frame = CGRect(x: 12, y: 0, width: max(60, filterBtn.frame.minX - 14), height: 40)
        textView.frame = CGRect(x: area.minX + 8, y: header.frame.maxY + 6, width: area.width - 16, height: area.height - 56)
    }

    private func reload() {
        let raw = DebugLog.shared.allText()
        let txt: String
        if errorsOnly && !raw.isEmpty {
            let keys = ["error", "fail", "crash", "busy", "0x2019", "timeout", "disconnect", "refused", "rejected", "stalled", "503", "404", "unsupported", "low battery", "below 15%", "overheat"]
            let filtered = raw.components(separatedBy: "\n").filter { line in
                let lc = line.lowercased()
                return keys.contains { lc.contains($0) }
            }
            txt = filtered.isEmpty ? "No errors or warnings found in current log." : filtered.joined(separator: "\n")
        } else {
            txt = raw
        }
        textView.text = txt.isEmpty ? "No events logged yet. Connect camera via USB or Wi-Fi and tap Touch AF / REC / settings." : txt
        if !txt.isEmpty {
            let range = NSRange(location: max(0, (textView.text as NSString).length - 1), length: 1)
            textView.scrollRangeToVisible(range)
        }
    }
}

/// Captures uncaught NSExceptions so hardware crashes (e.g. Card Browser) appear in Live Debug Log on next launch.
enum CrashLogger {
    private static let key = "r8.lastCrash"

    static func install() {
        if let prev = UserDefaults.standard.string(forKey: key), !prev.isEmpty {
            DebugLog.shared.add("PREVIOUS CRASH:\n" + prev)
            UserDefaults.standard.removeObject(forKey: key) // report each crash once
        }
        NSSetUncaughtExceptionHandler { ex in
            let summary = "\(ex.name.rawValue): \(ex.reason ?? "no reason")\n" + ex.callStackSymbols.prefix(12).joined(separator: "\n")
            UserDefaults.standard.set(summary, forKey: "r8.lastCrash")
            UserDefaults.standard.synchronize()
        }
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}
