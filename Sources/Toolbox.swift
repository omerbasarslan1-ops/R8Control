import UIKit

struct ToolItem {
    let title: String
    let subtitle: String
    let run: () -> Void
}

/// Animated list of extra tools.
final class ToolboxViewController: UITableViewController {
    private let items: [ToolItem]
    private var shown = Set<Int>()

    init(items: [ToolItem]) {
        self.items = items
        super.init(style: .plain)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Tools"
        navigationController?.navigationBar.tintColor = R8Theme.amber
        tableView.backgroundColor = R8Theme.canvas
        tableView.separatorColor = R8Theme.border
        tableView.rowHeight = 60
        navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(close))
    }
    @objc private func close() { dismiss(animated: true) }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { return items.count }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.backgroundColor = R8Theme.surface
        cell.textLabel?.text = items[indexPath.row].title
        cell.textLabel?.textColor = R8Theme.textPrimary
        cell.textLabel?.font = UIFont.systemFont(ofSize: 16, weight: .semibold)
        cell.detailTextLabel?.text = items[indexPath.row].subtitle
        cell.detailTextLabel?.textColor = R8Theme.textSecondary
        return cell
    }

    override func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        guard shown.insert(indexPath.row).inserted else { return }
        cell.alpha = 0
        cell.transform = CGAffineTransform(translationX: 60, y: 0)
        UIView.animate(withDuration: 0.35, delay: 0.04 * Double(min(indexPath.row, 10)), options: .curveEaseOut, animations: {
            cell.alpha = 1
            cell.transform = .identity
        })
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        UISelectionFeedbackGenerator().selectionChanged()
        let item = items[indexPath.row]
        dismiss(animated: true) { item.run() }
    }
}

final class TouchLockView: UIView {
    private let label = UILabel()
    override init(frame: CGRect) {
        super.init(frame: frame)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        label.text = "🔒 Hold to unlock"
        label.textColor = .white
        label.textAlignment = .center
        label.backgroundColor = R8Theme.surface.withAlphaComponent(0.88)
        label.layer.borderWidth = 1.0 / UIScreen.main.scale
        label.layer.borderColor = R8Theme.amber.withAlphaComponent(0.6).cgColor
        label.layer.cornerRadius = 16
        label.clipsToBounds = true
        addSubview(label)
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(unlock(_:)))
        hold.minimumPressDuration = 1.2
        addGestureRecognizer(hold)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = CGRect(x: bounds.midX - 90, y: bounds.maxY - 56, width: 180, height: 32)
    }
    @objc private func unlock(_ g: UILongPressGestureRecognizer) {
        if g.state == .began { removeFromSuperview() }
    }
}
