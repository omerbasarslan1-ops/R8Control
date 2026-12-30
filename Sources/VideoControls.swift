import UIKit

// MARK: - Movie Format (4K / FHD / FPS) & IS Helpers

struct VideoFormatInfo {
    let raw: String
    let resolution: String
    let fps: String
    let fpsValue: Double?
    let shortLabel: String
}

enum VideoFormatHelper {
    static func parse(_ raw: String) -> VideoFormatInfo {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()

        let resolution: String
        if lower.contains("8k") {
            resolution = "8K"
        } else if lower.contains("4k") || lower.contains("uhd") || lower.contains("dci") {
            resolution = "4K"
        } else if lower.contains("fhd") || lower.contains("1080") {
            resolution = "FHD"
        } else if lower.contains("hd") || lower.contains("720") {
            resolution = "HD"
        } else if lower.contains("raw") {
            resolution = "RAW"
        } else {
            resolution = ""
        }

        var fpsNum: Double?
        if let regex = try? NSRegularExpression(pattern: "(\\d{2,3}(?:\\.\\d{1,3})?)\\s*p\\b", options: [.caseInsensitive]),
           let match = regex.firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)),
           let r = Range(match.range(at: 1), in: lower) {
            fpsNum = Double(lower[r])
        } else if let regex = try? NSRegularExpression(pattern: "\\b(2398|2400|2500|2997|3000|5000|5994|6000|10000|11988|12000|15000|18000)\\b"),
                  let match = regex.firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)),
                  let r = Range(match.range(at: 1), in: lower),
                  let scaled = Double(lower[r]) {
            fpsNum = scaled / 100.0
        }

        let fpsStr: String
        if let n = fpsNum {
            let rounded = Int(round(n))
            fpsStr = "\(rounded)p"
        } else {
            fpsStr = ""
        }

        let short: String
        if !resolution.isEmpty && !fpsStr.isEmpty {
            short = "\(resolution) \(fpsStr)"
        } else if !resolution.isEmpty {
            short = resolution
        } else if !fpsStr.isEmpty {
            short = fpsStr
        } else {
            short = trimmed
        }

        return VideoFormatInfo(raw: raw, resolution: resolution, fps: fpsStr, fpsValue: fpsNum, shortLabel: short)
    }

    static func availableResolutions(in options: [String]) -> [String] {
        var found: [String] = []
        let preferred = ["8K", "4K", "FHD", "HD", "RAW"]
        let parsed = options.map { parse($0) }
        for res in preferred where parsed.contains(where: { $0.resolution == res }) {
            found.append(res)
        }
        return found
    }

    static func availableFPS(in options: [String], resolution: String? = nil) -> [String] {
        var parsed = options.map { parse($0) }
        if let res = resolution, !res.isEmpty {
            let filtered = parsed.filter { $0.resolution == res }
            if !filtered.isEmpty { parsed = filtered }
        }
        var seen = Set<String>()
        var pairs: [(String, Double)] = []
        for item in parsed where !item.fps.isEmpty {
            if seen.insert(item.fps).inserted {
                pairs.append((item.fps, item.fpsValue ?? 0))
            }
        }
        return pairs.sorted { $0.1 < $1.1 }.map { $0.0 }
    }

    static func matchingOption(options: [String], targetResolution: String?, targetFPS: String?, current: String?) -> String? {
        guard !options.isEmpty else { return nil }
        let parsed = options.map { parse($0) }
        let curInfo = current.map { parse($0) }
        let wantedRes = targetResolution ?? (curInfo?.resolution.isEmpty == false ? curInfo?.resolution : nil)
        let wantedFPS = targetFPS ?? (curInfo?.fps.isEmpty == false ? curInfo?.fps : nil)

        if let wr = wantedRes, let wf = wantedFPS {
            let exact = parsed.filter { $0.resolution == wr && $0.fps == wf }
            if let best = exact.first(where: { !$0.raw.lowercased().contains("light") }) ?? exact.first {
                return best.raw
            }
        }
        if let wf = targetFPS {
            let byFPS = parsed.filter { $0.fps == wf }
            if let best = byFPS.first(where: { $0.resolution == wantedRes }) ?? byFPS.first {
                return best.raw
            }
        }
        if let wr = targetResolution {
            let byRes = parsed.filter { $0.resolution == wr }
            if !byRes.isEmpty {
                if let cf = curInfo?.fpsValue {
                    return byRes.min { abs(($0.fpsValue ?? 0) - cf) < abs(($1.fpsValue ?? 0) - cf) }?.raw
                }
                return byRes.first?.raw
            }
        }
        return nil
    }

    static func normalizeIS(_ raw: String) -> String {
        let l = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if l == "off" || l == "disable" || l == "disabled" || l == "0" || l == "none" { return "OFF" }
        if l == "on" || l == "enable" || l == "enabled" || l == "1" { return "ON" }
        if l == "enh" || l == "enhanced" || l == "high" || l == "2" { return "ENH" }
        return raw.uppercased()
    }

    static func shutter180Label(for fps: Double) -> String {
        let targetDenom = max(4.0, fps * 2.0)
        let canonSteps = [4, 5, 6, 8, 10, 13, 15, 20, 25, 30, 40, 50, 60, 80, 100, 125, 160, 200, 250, 320, 400, 500, 640, 800, 1000]
        let nearest = canonSteps.min { abs(log(Double($0) / targetDenom)) < abs(log(Double($1) / targetDenom)) } ?? Int(round(targetDenom))
        return "1/\(nearest)"
    }

    static func shutter180Option(for fps: Double, available: [String]) -> String? {
        guard fps > 0 else { return nil }
        let ideal = shutter180Label(for: fps)
        if available.isEmpty { return ideal }
        if let exact = available.first(where: { $0 == ideal }) { return exact }
        let targetSec = 1.0 / (fps * 2.0)
        var best: (opt: String, err: Double)?
        for opt in available {
            let trimmed = opt.trimmingCharacters(in: .whitespacesAndNewlines)
            var sec: Double?
            if trimmed.hasPrefix("1/"), let d = Double(trimmed.dropFirst(2)), d > 0 {
                sec = 1.0 / d
            } else if trimmed.hasSuffix("\""), let d = Double(trimmed.dropLast()) {
                sec = d
            }
            if let s = sec {
                let err = abs(log(s / targetSec))
                if best == nil || err < best!.err { best = (opt, err) }
            }
        }
        return best?.opt ?? ideal
    }

    static func matchOption(desired: String, setting: Setting, options: [String]) -> String? {
        if options.contains(desired) { return desired }
        let lower = desired.lowercased()
        if let ci = options.first(where: { $0.lowercased() == lower }) { return ci }

        switch setting {
        case .framerate:
            let d = parse(desired)
            return matchingOption(
                options: options,
                targetResolution: d.resolution.isEmpty ? nil : d.resolution,
                targetFPS: d.fps.isEmpty ? nil : d.fps,
                current: nil
            )
        case .stabilization:
            let dNorm = normalizeIS(desired)
            return options.first { normalizeIS($0) == dNorm }
        case .aperture:
            let clean = lower.replacingOccurrences(of: "f", with: "").replacingOccurrences(of: "/", with: "")
            return options.first {
                let c = $0.lowercased().replacingOccurrences(of: "f", with: "").replacingOccurrences(of: "/", with: "")
                if c == clean { return true }
                if let dv = Double(clean), let cv = Double(c) { return abs(cv - dv) < 0.05 }
                return false
            }
        case .kelvin:
            let digits = desired.filter { $0 >= "0" && $0 <= "9" }
            return options.first { $0.filter { $0 >= "0" && $0 <= "9" } == digits }
        default:
            return nil
        }
    }
}

// MARK: - Live Canon EOS Movie/IS PTP Property Discovery & Binding

struct CanonPropRecord {
    let propID: UInt32
    var currentValue: UInt32?
    var previousValue: UInt32?
    var availableValues: [UInt32] = []
    var changeCount: Int = 0
    var lastChangedAt: Date?
    var lastSeenAt: Date = Date()
}

final class CanonMovieRegistry {
    static let shared = CanonMovieRegistry()

    static let defaultFramerateProp: UInt32 = 0xD1BB
    private static let bindISKey = "r8.prop.bind.stabilization"
    private static let bindFPSKey = "r8.prop.bind.framerate"
    private static let labelMapKey = "r8.prop.customLabels.v1"

    private let lock = NSLock()
    private var records: [UInt32: CanonPropRecord] = [:]
    private var customLabels: [String: String] = [:]

    var onBindingChanged: (() -> Void)?
    var onRecordsChanged: (() -> Void)?

    private init() {
        if let saved = UserDefaults.standard.dictionary(forKey: CanonMovieRegistry.labelMapKey) as? [String: String] {
            customLabels = saved
        }
    }

    func boundProp(for setting: Setting) -> UInt32? {
        switch setting {
        case .stabilization:
            let v = UserDefaults.standard.integer(forKey: CanonMovieRegistry.bindISKey)
            return v > 0 ? UInt32(v) : nil
        case .framerate:
            let v = UserDefaults.standard.integer(forKey: CanonMovieRegistry.bindFPSKey)
            return v > 0 ? UInt32(v) : CanonMovieRegistry.defaultFramerateProp
        default:
            return nil
        }
    }

    func isExplicitlyBound(_ setting: Setting) -> Bool {
        switch setting {
        case .stabilization: return UserDefaults.standard.integer(forKey: CanonMovieRegistry.bindISKey) > 0
        case .framerate: return UserDefaults.standard.integer(forKey: CanonMovieRegistry.bindFPSKey) > 0
        default: return false
        }
    }

    func bind(_ setting: Setting, to propID: UInt32?) {
        let key: String
        switch setting {
        case .stabilization: key = CanonMovieRegistry.bindISKey
        case .framerate: key = CanonMovieRegistry.bindFPSKey
        default: return
        }
        if let pid = propID {
            UserDefaults.standard.set(Int(pid), forKey: key)
            DebugLog.shared.add(String(format: "PROP BIND %@ -> 0x%04X", setting.title, pid))
        } else {
            UserDefaults.standard.removeObject(forKey: key)
            DebugLog.shared.add("PROP UNBIND \(setting.title)")
        }
        DispatchQueue.main.async { [weak self] in
            self?.onBindingChanged?()
            self?.onRecordsChanged?()
        }
    }

    func customLabel(for setting: Setting, raw: UInt32) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return customLabels["\(setting.rawValue):\(raw)"]
    }

    func setCustomLabel(for setting: Setting, raw: UInt32, label: String) {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.lock()
        let k = "\(setting.rawValue):\(raw)"
        if trimmed.isEmpty {
            customLabels.removeValue(forKey: k)
        } else {
            customLabels[k] = trimmed
        }
        UserDefaults.standard.set(customLabels, forKey: CanonMovieRegistry.labelMapKey)
        lock.unlock()
        DispatchQueue.main.async { [weak self] in
            self?.onBindingChanged?()
            self?.onRecordsChanged?()
        }
    }

    func resetAll() {
        UserDefaults.standard.removeObject(forKey: CanonMovieRegistry.bindISKey)
        UserDefaults.standard.removeObject(forKey: CanonMovieRegistry.bindFPSKey)
        UserDefaults.standard.removeObject(forKey: CanonMovieRegistry.labelMapKey)
        lock.lock()
        customLabels.removeAll()
        lock.unlock()
        DebugLog.shared.add("PROP bindings & custom labels reset")
        DispatchQueue.main.async { [weak self] in
            self?.onBindingChanged?()
            self?.onRecordsChanged?()
        }
    }

    func recordValue(propID: UInt32, value: UInt32) {
        var didChange = false
        var prev: UInt32?
        var optsCount = 0
        lock.lock()
        var rec = records[propID] ?? CanonPropRecord(propID: propID)
        if let old = rec.currentValue, old != value {
            prev = old
            rec.previousValue = old
            rec.changeCount += 1
            rec.lastChangedAt = Date()
            didChange = true
        }
        rec.currentValue = value
        rec.lastSeenAt = Date()
        optsCount = rec.availableValues.count
        records[propID] = rec
        lock.unlock()

        if didChange, let old = prev {
            DebugLog.shared.add(String(format: "PROP CHANGED 0x%04X: 0x%X -> 0x%X (opts=%d)", propID, old, value, optsCount))
            DispatchQueue.main.async { [weak self] in self?.onRecordsChanged?() }
        }
    }

    func recordList(propID: UInt32, values: [UInt32]) {
        var firstTime = false
        lock.lock()
        var rec = records[propID] ?? CanonPropRecord(propID: propID)
        if rec.availableValues != values {
            firstTime = rec.availableValues.isEmpty
            rec.availableValues = values
            rec.lastSeenAt = Date()
            records[propID] = rec
        }
        lock.unlock()

        if firstTime && !values.isEmpty {
            let preview = values.prefix(8).map { String(format: "0x%X", $0) }.joined(separator: ",")
            DebugLog.shared.add(String(format: "PROP LIST 0x%04X count=%d [%@%@]", propID, values.count, preview, values.count > 8 ? ",…" : ""))
            DispatchQueue.main.async { [weak self] in self?.onRecordsChanged?() }
        }
    }

    func snapshot() -> [CanonPropRecord] {
        lock.lock()
        defer { lock.unlock() }
        return Array(records.values).sorted { lhs, rhs in
            if (lhs.changeCount > 0) != (rhs.changeCount > 0) { return lhs.changeCount > 0 }
            if let ld = lhs.lastChangedAt, let rd = rhs.lastChangedAt, ld != rd { return ld > rd }
            return lhs.propID < rhs.propID
        }
    }

    func record(for propID: UInt32) -> CanonPropRecord? {
        lock.lock()
        defer { lock.unlock() }
        return records[propID]
    }

    func summaryText() -> String {
        let isBind = boundProp(for: .stabilization).map { String(format: "0x%04X", $0) } ?? "unbound"
        let fpsBind = boundProp(for: .framerate).map { String(format: "0x%04X", $0) } ?? "unbound"
        var lines: [String] = [
            "R8Control Video Property Dump",
            "Bindings: IS=\(isBind), FPS/4K=\(fpsBind)",
            ""
        ]
        let list = snapshot()
        if list.isEmpty {
            lines.append("No 0xD1B0-0xD1FF video properties captured yet. Connect via USB/PTP-IP in Movie mode.")
        } else {
            for r in list {
                let cur = r.currentValue.map { String(format: "0x%X (%u)", $0, $0) } ?? "--"
                let chg = r.changeCount > 0 ? "  [CHANGED x\(r.changeCount)]" : ""
                let opts = r.availableValues.prefix(12).map { String(format: "0x%X", $0) }.joined(separator: ",")
                lines.append(String(format: "0x%04X = %@  opts(%d): [%@]%@", r.propID, cur, r.availableValues.count, opts, chg))
            }
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Unified 4K / FHD / FPS / IS Control Sheet

final class VideoFormatSheetViewController: UITableViewController {
    private let currentFramerate: () -> SettingState?
    private let currentIS: () -> SettingState?
    private let currentShutters: () -> [String]
    private let isUSBOrPTPIP: Bool
    private let onSelectFramerate: (String) -> Void
    private let onSelectIS: (String) -> Void
    private let onSelectShutter: (String) -> Void
    private let onOpenMapper: () -> Void

    private var rows: [[Row]] = []
    private var sectionTitles: [String] = []

    private struct Row {
        let title: String
        let subtitle: String?
        let badge: String
        let active: Bool
        let action: (() -> Void)?
    }

    init(isUSBOrPTPIP: Bool,
         currentFramerate: @escaping () -> SettingState?,
         currentIS: @escaping () -> SettingState?,
         currentShutters: @escaping () -> [String],
         onSelectFramerate: @escaping (String) -> Void,
         onSelectIS: @escaping (String) -> Void,
         onSelectShutter: @escaping (String) -> Void,
         onOpenMapper: @escaping () -> Void) {
        self.isUSBOrPTPIP = isUSBOrPTPIP
        self.currentFramerate = currentFramerate
        self.currentIS = currentIS
        self.currentShutters = currentShutters
        self.onSelectFramerate = onSelectFramerate
        self.onSelectIS = onSelectIS
        self.onSelectShutter = onSelectShutter
        self.onOpenMapper = onOpenMapper
        if #available(iOS 13.0, *) { super.init(style: .insetGrouped) } else { super.init(style: .grouped) }
        title = "4K / FPS / IS"
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationController?.navigationBar.barStyle = .black
        navigationController?.navigationBar.tintColor = R8Theme.amber
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(close))
        tableView.backgroundColor = R8Theme.canvas
        tableView.separatorColor = R8Theme.border
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 56
        rebuild()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        rebuild()
    }

    @objc private func close() { dismiss(animated: true) }

    private func rebuild() {
        rows.removeAll()
        sectionTitles.removeAll()

        let frState = currentFramerate()
        let frOptions = frState?.options ?? []
        let frCurrent = frState?.current ?? "--"
        let parsedCurrent = VideoFormatHelper.parse(frCurrent)

        // 1. Resolution (4K / FHD)
        var resRows: [Row] = []
        let resolutions = VideoFormatHelper.availableResolutions(in: frOptions)
        if !resolutions.isEmpty {
            for res in resolutions {
                let target = VideoFormatHelper.matchingOption(options: frOptions, targetResolution: res, targetFPS: nil, current: frCurrent)
                let isActive = parsedCurrent.resolution == res
                resRows.append(Row(
                    title: res == "4K" ? "4K Ultra HD" : (res == "FHD" ? "Full HD (1080p)" : res),
                    subtitle: target.map { "Switches to \($0)" },
                    badge: isActive ? "ACTIVE" : (target.map { VideoFormatHelper.parse($0).shortLabel } ?? "--"),
                    active: isActive,
                    action: target.map { opt in
                        return { [weak self] in
                            self?.onSelectFramerate(opt)
                            self?.refreshSoon()
                        }
                    }
                ))
            }
        } else {
            resRows.append(Row(
                title: "4K / FHD",
                subtitle: isUSBOrPTPIP ? "Switch camera to Movie mode or bind opcode in Auto-Map" : "Camera has not reported movie sizes yet",
                badge: frCurrent,
                active: false,
                action: nil
            ))
        }
        sectionTitles.append("Resolution (4K / FHD)")
        rows.append(resRows)

        // 2. Frame Rate (FPS) + 180° Shutter
        var fpsRows: [Row] = []
        let fpsList = VideoFormatHelper.availableFPS(in: frOptions)
        if !fpsList.isEmpty {
            for fps in fpsList {
                let target = VideoFormatHelper.matchingOption(options: frOptions, targetResolution: nil, targetFPS: fps, current: frCurrent)
                let isActive = parsedCurrent.fps == fps
                let targetLabel = target.map { VideoFormatHelper.parse($0).shortLabel } ?? fps
                fpsRows.append(Row(
                    title: fps,
                    subtitle: target.map { "Selects \($0)" },
                    badge: isActive ? "ACTIVE" : targetLabel,
                    active: isActive,
                    action: target.map { opt in
                        return { [weak self] in
                            self?.onSelectFramerate(opt)
                            self?.refreshSoon()
                        }
                    }
                ))
            }
            if let fpsVal = parsedCurrent.fpsValue,
               let targetShutter = VideoFormatHelper.shutter180Option(for: fpsVal, available: currentShutters()) {
                fpsRows.append(Row(
                    title: "Apply 180° Shutter",
                    subtitle: "Match shutter angle for \(parsedCurrent.shortLabel)",
                    badge: targetShutter,
                    active: false,
                    action: { [weak self] in
                        self?.onSelectShutter(targetShutter)
                        self?.refreshSoon()
                    }
                ))
            }
        } else {
            fpsRows.append(Row(
                title: "Frame Rate",
                subtitle: "No frame rate list reported yet",
                badge: "--",
                active: false,
                action: nil
            ))
        }
        sectionTitles.append("Frame Rate (FPS) & 180° Shutter")
        rows.append(fpsRows)

        // 3. Movie Digital IS
        var isRows: [Row] = []
        let isState = currentIS()
        let isOptions = isState?.options ?? []
        let isCurrent = isState?.current ?? "--"
        if !isOptions.isEmpty {
            for opt in isOptions {
                let active = opt == isCurrent
                let norm = VideoFormatHelper.normalizeIS(opt)
                let desc: String
                switch norm {
                case "OFF": desc = "No crop, optical lens IS only"
                case "ON": desc = "Mild electronic stabilization + light crop"
                case "ENH": desc = "Strongest crop stabilization for handheld"
                default: desc = "Camera reported option"
                }
                isRows.append(Row(
                    title: "IS \(norm)",
                    subtitle: desc,
                    badge: active ? "ACTIVE" : opt,
                    active: active,
                    action: { [weak self] in
                        self?.onSelectIS(opt)
                        self?.refreshSoon()
                    }
                ))
            }
        } else {
            isRows.append(Row(
                title: "Movie Digital IS",
                subtitle: isUSBOrPTPIP
                    ? "Not yet bound on USB/PTP-IP — tap Auto-Map, then toggle IS once on the R8 body"
                    : "Connect in Movie mode (or CCAPI ver110) to read Digital IS",
                badge: isCurrent,
                active: false,
                action: isUSBOrPTPIP ? { [weak self] in self?.openMapper() } : nil
            ))
        }
        sectionTitles.append("Image Stabilization (Movie Digital IS)")
        rows.append(isRows)

        // 4. All Camera Movie Sizes + Auto-Map
        var extraRows: [Row] = []
        for opt in frOptions {
            let info = VideoFormatHelper.parse(opt)
            extraRows.append(Row(
                title: info.shortLabel,
                subtitle: info.shortLabel == opt ? nil : opt,
                badge: opt == frCurrent ? "✓" : "SET",
                active: opt == frCurrent,
                action: { [weak self] in
                    self?.onSelectFramerate(opt)
                    self?.refreshSoon()
                }
            ))
        }
        if isUSBOrPTPIP {
            let bindIS = CanonMovieRegistry.shared.boundProp(for: .stabilization).map { String(format: "0x%04X", $0) } ?? "Unbound"
            let bindFPS = CanonMovieRegistry.shared.boundProp(for: .framerate).map { String(format: "0x%04X", $0) } ?? "Unbound"
            extraRows.append(Row(
                title: "IS / 4K / FPS Auto-Map (USB)",
                subtitle: "Live 0xD1xx event detector for EOS R8",
                badge: "IS:\(bindIS) FPS:\(bindFPS)",
                active: false,
                action: { [weak self] in self?.openMapper() }
            ))
        }
        sectionTitles.append("All Modes & Discovery")
        rows.append(extraRows)

        tableView.reloadData()
    }

    private func openMapper() {
        dismiss(animated: true) { [weak self] in self?.onOpenMapper() }
    }

    private func refreshSoon() {
        UISelectionFeedbackGenerator().selectionChanged()
        for delay in [0.12, 0.55] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.rebuild() }
        }
    }

    override func numberOfSections(in tableView: UITableView) -> Int { return rows.count }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { return rows[section].count }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? { return sectionTitles[section] }

    override func tableView(_ tableView: UITableView, willDisplayHeaderView view: UIView, forSection section: Int) {
        (view as? UITableViewHeaderFooterView)?.textLabel?.textColor = R8Theme.amber
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let row = rows[indexPath.section][indexPath.row]
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.backgroundColor = R8Theme.surface
        cell.textLabel?.text = row.title
        cell.textLabel?.textColor = R8Theme.textPrimary
        cell.textLabel?.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
        cell.detailTextLabel?.text = row.subtitle
        cell.detailTextLabel?.textColor = R8Theme.textSecondary
        cell.detailTextLabel?.numberOfLines = 0

        let pill = UILabel()
        pill.text = row.badge
        pill.font = R8Theme.mono(11, weight: .bold)
        pill.textAlignment = .center
        pill.textColor = row.active ? .black : R8Theme.amber
        pill.backgroundColor = row.active ? R8Theme.amber : R8Theme.amberSoft
        pill.frame = CGRect(x: 0, y: 0, width: min(176, max(44, ceil(pill.intrinsicContentSize.width) + 18)), height: 24)
        pill.layer.cornerRadius = 12
        pill.clipsToBounds = true
        cell.accessoryView = pill
        cell.selectionStyle = row.action == nil ? .none : .default
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        rows[indexPath.section][indexPath.row].action?()
    }
}

// MARK: - Live USB/PTP-IP Video Property Inspector (Auto-Map IS / 4K / FPS)

final class PropInspectorViewController: UITableViewController {
    private var records: [CanonPropRecord] = []

    init() {
        if #available(iOS 13.0, *) { super.init(style: .insetGrouped) } else { super.init(style: .grouped) }
        title = "IS / 4K / FPS Auto-Map"
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationController?.navigationBar.barStyle = .black
        navigationController?.navigationBar.tintColor = R8Theme.amber
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(close))
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "Share", style: .plain, target: self, action: #selector(shareDump))
        tableView.backgroundColor = R8Theme.canvas
        tableView.separatorColor = R8Theme.border
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 62
        reload()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        CanonMovieRegistry.shared.onRecordsChanged = { [weak self] in self?.reload() }
        reload()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        CanonMovieRegistry.shared.onRecordsChanged = nil
    }

    @objc private func close() { dismiss(animated: true) }

    @objc private func shareDump() {
        let dump = CanonMovieRegistry.shared.summaryText()
        let ac = UIActivityViewController(activityItems: [dump], applicationActivities: nil)
        ac.popoverPresentationController?.barButtonItem = navigationItem.leftBarButtonItem
        present(ac, animated: true)
    }

    private func reload() {
        records = CanonMovieRegistry.shared.snapshot()
        tableView.reloadData()
    }

    override func numberOfSections(in tableView: UITableView) -> Int { return 2 }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        return section == 0 ? "Active Bindings" : "Captured 0xD1B0–0xD1FF Properties (\(records.count))"
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        if section == 0 {
            return "Switch the R8 to Movie mode, then toggle Digital IS or Movie Rec Size on the camera screen. The changed opcode highlights below — tap it to bind permanently."
        }
        return nil
    }

    override func tableView(_ tableView: UITableView, willDisplayHeaderView view: UIView, forSection section: Int) {
        (view as? UITableViewHeaderFooterView)?.textLabel?.textColor = R8Theme.amber
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if section == 0 { return 3 }
        return max(1, records.count)
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.backgroundColor = R8Theme.surface
        cell.textLabel?.textColor = R8Theme.textPrimary
        cell.textLabel?.font = R8Theme.mono(13, weight: .semibold)
        cell.detailTextLabel?.textColor = R8Theme.textSecondary
        cell.detailTextLabel?.numberOfLines = 0

        if indexPath.section == 0 {
            switch indexPath.row {
            case 0:
                let p = CanonMovieRegistry.shared.boundProp(for: .stabilization)
                cell.textLabel?.text = "Movie Digital IS (IS)"
                cell.detailTextLabel?.text = p.map { String(format: "Bound to 0x%04X", $0) } ?? "Unbound — tap a changed property below"
            case 1:
                let p = CanonMovieRegistry.shared.boundProp(for: .framerate)
                let tag = CanonMovieRegistry.shared.isExplicitlyBound(.framerate) ? "custom" : "default"
                cell.textLabel?.text = "Movie Size (4K / FHD / FPS)"
                cell.detailTextLabel?.text = p.map { String(format: "Bound to 0x%04X (%@)", $0, tag) } ?? "Unbound"
            default:
                cell.textLabel?.text = "Reset Bindings & Labels"
                cell.textLabel?.textColor = R8Theme.tallyRed
                cell.detailTextLabel?.text = "Restore FPS/4K to 0xD1BB and clear IS binding"
            }
            return cell
        }

        if records.isEmpty {
            cell.textLabel?.text = "Waiting for camera events…"
            cell.textLabel?.font = UIFont.systemFont(ofSize: 14, weight: .medium)
            cell.detailTextLabel?.text = "Connect via USB or PTP/IP in Movie mode and change Digital IS or 4K/FPS on the R8."
            cell.selectionStyle = .none
            return cell
        }

        let r = records[indexPath.row]
        let curStr = r.currentValue.map { String(format: "0x%X (%u)", $0, $0) } ?? "--"
        var badges: [String] = []
        if CanonMovieRegistry.shared.boundProp(for: .stabilization) == r.propID { badges.append("IS") }
        if CanonMovieRegistry.shared.boundProp(for: .framerate) == r.propID { badges.append("FPS") }
        if r.changeCount > 0 { badges.append("Δ×\(r.changeCount)") }
        let suffix = badges.isEmpty ? "" : "  [" + badges.joined(separator: " ") + "]"
        cell.textLabel?.text = String(format: "0x%04X = %@%@", r.propID, curStr, suffix)
        cell.textLabel?.textColor = r.changeCount > 0 ? R8Theme.amber : R8Theme.textPrimary
        let preview = r.availableValues.prefix(8).map { String(format: "0x%X", $0) }.joined(separator: ", ")
        cell.detailTextLabel?.text = r.availableValues.isEmpty
            ? "No option list reported (read-only or pending)"
            : "Options (\(r.availableValues.count)): [\(preview)\(r.availableValues.count > 8 ? ", …" : "")]"
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 0 {
            if indexPath.row == 2 {
                CanonMovieRegistry.shared.resetAll()
                reload()
            }
            return
        }
        guard !records.isEmpty else { return }
        let r = records[indexPath.row]
        let sheet = UIAlertController(
            title: String(format: "Property 0x%04X", r.propID),
            message: r.currentValue.map { String(format: "Current: 0x%X (%u) • %d options", $0, $0, r.availableValues.count) },
            preferredStyle: .actionSheet
        )
        sheet.addAction(UIAlertAction(title: "Bind to Movie Digital IS (IS)", style: .default) { [weak self] _ in
            CanonMovieRegistry.shared.bind(.stabilization, to: r.propID)
            self?.reload()
        })
        sheet.addAction(UIAlertAction(title: "Bind to Movie Size (4K / FHD / FPS)", style: .default) { [weak self] _ in
            CanonMovieRegistry.shared.bind(.framerate, to: r.propID)
            self?.reload()
        })
        if let rawVal = r.currentValue {
            sheet.addAction(UIAlertAction(title: String(format: "Label 0x%X as custom FPS/4K…", rawVal), style: .default) { [weak self] _ in
                self?.promptLabel(setting: .framerate, raw: rawVal)
            })
            sheet.addAction(UIAlertAction(title: String(format: "Label 0x%X as custom IS…", rawVal), style: .default) { [weak self] _ in
                self?.promptLabel(setting: .stabilization, raw: rawVal)
            })
        }
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        if let pop = sheet.popoverPresentationController, let cell = tableView.cellForRow(at: indexPath) {
            pop.sourceView = cell
            pop.sourceRect = cell.bounds
        }
        present(sheet, animated: true)
    }

    private func promptLabel(setting: Setting, raw: UInt32) {
        let a = UIAlertController(
            title: String(format: "Rename %@ 0x%X", setting.title, raw),
            message: "e.g. 4K 24p, FHD 60p, OFF, ON, ENH",
            preferredStyle: .alert
        )
        a.addTextField { $0.text = CanonMovieRegistry.shared.customLabel(for: setting, raw: raw) }
        a.addAction(UIAlertAction(title: "Save", style: .default) { [weak self, weak a] _ in
            let txt = a?.textFields?.first?.text ?? ""
            CanonMovieRegistry.shared.setCustomLabel(for: setting, raw: raw, label: txt)
            self?.reload()
        })
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        present(a, animated: true)
    }
}
