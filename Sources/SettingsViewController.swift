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
    private let amber = UIColor(red: 1.0, green: 0.62, blue: 0.16, alpha: 1)

    init(source: @escaping () -> [SettingsSection]) {
        self.source = source
        super.init(style: .grouped)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Settings"
        navigationController?.navigationBar.barStyle = .black
        navigationController?.navigationBar.tintColor = amber
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(close))
        tableView.backgroundColor = UIColor(white: 0.05, alpha: 1)
        tableView.separatorColor = UIColor(white: 1, alpha: 0.12)
        let search = UISearchBar(frame: CGRect(x: 0, y: 0, width: 0, height: 52))
        search.barStyle = .black
        search.placeholder = "Search settings"
        search.delegate = self
        tableView.tableHeaderView = search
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
        tableView.reloadData()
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
        cell.backgroundColor = UIColor(white: 0.11, alpha: 1)
        let text = NSMutableAttributedString(string: row.title, attributes: [
            .font: UIFont.systemFont(ofSize: 16, weight: .semibold), .foregroundColor: UIColor.white])
        text.append(NSAttributedString(string: "\n" + (row.locked ?? row.hint), attributes: [
            .font: UIFont.systemFont(ofSize: 12), .foregroundColor: UIColor(white: 0.6, alpha: 1)]))
        cell.textLabel?.attributedText = text
        cell.textLabel?.numberOfLines = 0
        cell.detailTextLabel?.text = row.locked == nil ? row.value : "🔒 " + row.value
        cell.detailTextLabel?.textColor = row.locked == nil ? amber : .gray
        cell.detailTextLabel?.font = UIFont.monospacedDigitSystemFont(ofSize: 15, weight: .medium)
        cell.selectionStyle = row.locked == nil ? .default : .none
        return cell
    }

    override func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat { return 56 }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let row = sections[indexPath.section].rows[indexPath.row]
        guard row.locked == nil, let cell = tableView.cellForRow(at: indexPath) else { return }
        row.action?(self, cell)
        // The camera confirms a change a moment later.
        for delay in [0.1, 1.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.reload() }
        }
    }
}
