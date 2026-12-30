import UIKit

struct SettingsRow {
    let title: String
    let hint: String
    let value: String
    let locked: String?
    let action: ((UIViewController, UIView) -> Void)?
}

struct SettingsSection {
    let title: String
    let rows: [SettingsRow]
}

final class SettingsViewController: UITableViewController, UISearchBarDelegate {
    private let source: () -> [SettingsSection]
    private var sections: [SettingsSection] = []
    private var query = ""
    private let amber = R8Theme.amber

    private let searchable: Bool
    private static let pinKey = "r8.pinned"
    private static let maxPins = 6
    private var pinned: [String] {
        get { return UserDefaults.standard.stringArray(forKey: SettingsViewController.pinKey) ?? ["Shutter Speed", "Aperture", "ISO", "White Balance"] }
        set { UserDefaults.standard.set(newValue, forKey: SettingsViewController.pinKey) }
    }

    static var showHints: Bool { return UserDefaults.standard.object(forKey: "r8.hints") as? Bool ?? true }

    init(title: String = "Settings", searchable: Bool = true, source: @escaping () -> [SettingsSection]) {
        self.source = source
        self.searchable = searchable
        if #available(iOS 13.0, *) { super.init(style: .insetGrouped) } else { super.init(style: .grouped) }
        self.title = title
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationController?.navigationBar.barStyle = .black
        navigationController?.navigationBar.tintColor = amber
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(close))
        tableView.backgroundColor = R8Theme.canvas
        tableView.separatorColor = R8Theme.border
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 64
        let search = UISearchBar(frame: CGRect(x: 0, y: 0, width: 0, height: 52))
        search.barStyle = .black
        search.placeholder = "Search settings"
        search.delegate = self
        if searchable {
            tableView.tableHeaderView = search
            tableView.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(togglePin(_:))))
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reload()
    }

    private func reload() {
        sections = source().compactMap { section in
            let rows = section.rows.filter {
                query.isEmpty || "\($0.title) \($0.hint)".localizedCaseInsensitiveContains(query)
            }
            return rows.isEmpty ? nil : SettingsSection(title: section.title, rows: rows)
        }
        // Quick Access repeats the pinned rows at the top, in the order they were pinned.
        if searchable && query.isEmpty {
            let all = sections.flatMap { $0.rows }
            let rows = pinned.compactMap { name in all.first(where: { $0.title == name }) }
            if !rows.isEmpty { sections.insert(SettingsSection(title: "Quick Access", rows: rows), at: 0) }
        }
        tableView.reloadData()
    }

    @objc private func togglePin(_ press: UILongPressGestureRecognizer) {
        guard press.state == .began,
              let path = tableView.indexPathForRow(at: press.location(in: tableView)) else { return }
        let name = sections[path.section].rows[path.row].title
        var pins = pinned
        if let i = pins.firstIndex(of: name) {
            pins.remove(at: i)
        } else {
            pins.append(name)
            if pins.count > SettingsViewController.maxPins { pins.removeFirst() }
        }
        pinned = pins
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        reload()
    }

    @objc private func close() { dismiss(animated: true) }

    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        query = searchText
        reload()
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) { searchBar.resignFirstResponder() }

    override func numberOfSections(in tableView: UITableView) -> Int { return sections.count }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return sections[section].rows.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        return sections[section].title
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let row = sections[indexPath.section].rows[indexPath.row]
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        cell.backgroundColor = R8Theme.surface
        let text = NSMutableAttributedString(string: row.title, attributes: [
            .font: UIFont.systemFont(ofSize: 16, weight: .semibold), .foregroundColor: UIColor.white])
        if let note = row.locked ?? (SettingsViewController.showHints ? row.hint : nil) {
            text.append(NSAttributedString(string: "\n" + note, attributes: [
                .font: UIFont.systemFont(ofSize: 12), .foregroundColor: UIColor(white: 0.6, alpha: 1)]))
        }
        cell.textLabel?.attributedText = text
        cell.textLabel?.numberOfLines = 0
        // Current value as an amber pill; grey with a lock when it cannot be changed here.
        let pill = UILabel()
        pill.text = row.locked == nil ? row.value : "🔒 " + row.value
        pill.font = UIFont.monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
        pill.textAlignment = .center
        pill.textColor = row.locked == nil ? amber : .gray
        pill.backgroundColor = (row.locked == nil ? amber : UIColor.gray).withAlphaComponent(0.14)
        pill.frame = CGRect(x: 0, y: 0, width: min(168, max(36, ceil(pill.intrinsicContentSize.width) + 20)), height: 28)
        pill.layer.cornerRadius = 14
        pill.clipsToBounds = true
        cell.accessoryView = pill
        cell.selectionStyle = row.locked == nil ? .default : .none
        return cell
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard searchable, query.isEmpty, section == 0, SettingsViewController.showHints else { return nil }
        return "Touch and hold any setting to pin or unpin it (up to 6)."
    }

    override func tableView(_ tableView: UITableView, willDisplayHeaderView view: UIView, forSection section: Int) {
        (view as? UITableViewHeaderFooterView)?.textLabel?.textColor = amber
    }

    override func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat { return UITableView.automaticDimension }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let row = sections[indexPath.section].rows[indexPath.row]
        guard row.locked == nil, let cell = tableView.cellForRow(at: indexPath) else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        row.action?(self, cell)
        // The camera confirms a change a moment later.
        for delay in [0.1, 1.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.reload() }
        }
    }

    override func tableView(_ tableView: UITableView, didHighlightRowAt indexPath: IndexPath) {
        let row = sections[indexPath.section].rows[indexPath.row]
        guard row.locked == nil, let cell = tableView.cellForRow(at: indexPath) else { return }
        UIView.animate(withDuration: 0.10, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState], animations: {
            cell.transform = CGAffineTransform(scaleX: 0.975, y: 0.975)
            cell.backgroundColor = R8Theme.surfaceElevated
        }, completion: nil)
    }

    override func tableView(_ tableView: UITableView, didUnhighlightRowAt indexPath: IndexPath) {
        guard let cell = tableView.cellForRow(at: indexPath) else { return }
        UIView.animate(withDuration: 0.18, delay: 0, usingSpringWithDamping: 0.72, initialSpringVelocity: 0.6,
                       options: [.allowUserInteraction, .beginFromCurrentState], animations: {
            cell.transform = .identity
            cell.backgroundColor = R8Theme.surface
        }, completion: nil)
    }
}
