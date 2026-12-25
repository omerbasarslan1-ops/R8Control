import UIKit

final class PresetsViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    var onApply: ((CameraPreset) -> Void)?
    var onSaveCurrent: ((String, PresetCategory) -> Void)?

    private let header = UIView()
    private let titleLabel = UILabel()
    private let saveButton = ActionButton("+ SAVE") {}
    private let closeButton = ActionButton("CLOSE") {}
    private let segment = UISegmentedControl(items: ["ALL", "VIDEO", "PHOTO", "ANAMORPHIC"])
    private let table = UITableView(frame: .zero, style: .plain)

    private var filtered: [CameraPreset] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(white: 0.06, alpha: 1)

        titleLabel.text = "SAVED PRESETS"
        titleLabel.font = UIFont.systemFont(ofSize: 15, weight: .bold)
        titleLabel.textColor = .white

        saveButton.isOn = true
        saveButton.onTap = { [weak self] in self?.promptSave() }
        closeButton.onTap = { [weak self] in self?.dismiss(animated: true) }

        segment.selectedSegmentIndex = 0
        segment.backgroundColor = UIColor(white: 0.16, alpha: 1)
        segment.tintColor = UIColor(red: 1.0, green: 0.56, blue: 0.10, alpha: 1)
        if #available(iOS 13.0, *) {
            segment.selectedSegmentTintColor = UIColor(red: 1.0, green: 0.56, blue: 0.10, alpha: 1)
        }
        segment.setTitleTextAttributes([.foregroundColor: UIColor.white], for: .normal)
        segment.setTitleTextAttributes([.foregroundColor: UIColor.black], for: .selected)
        segment.addTarget(self, action: #selector(filterChanged), for: .valueChanged)

        table.backgroundColor = .clear
        table.separatorColor = UIColor(white: 1, alpha: 0.10)
        table.dataSource = self
        table.delegate = self
        table.rowHeight = 64

        header.addSubview(titleLabel)
        header.addSubview(saveButton)
        header.addSubview(closeButton)
        [header, segment, table].forEach { view.addSubview($0) }
        reload()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let area = view.bounds.inset(by: view.safeAreaInsets)
        header.frame = CGRect(x: area.minX, y: area.minY + 6, width: area.width, height: 40)
        titleLabel.frame = CGRect(x: 14, y: 0, width: area.width - 170, height: 40)
        closeButton.frame = CGRect(x: area.width - 78, y: 3, width: 66, height: 34)
        saveButton.frame = CGRect(x: area.width - 156, y: 3, width: 72, height: 34)

        segment.frame = CGRect(x: area.minX + 12, y: header.frame.maxY + 8, width: area.width - 24, height: 32)
        let top = segment.frame.maxY + 8
        table.frame = CGRect(x: area.minX, y: top, width: area.width, height: area.maxY - top)
    }

    @objc private func filterChanged() { reload() }

    private func reload() {
        let cat: PresetCategory?
        switch segment.selectedSegmentIndex {
        case 1: cat = .video
        case 2: cat = .photo
        case 3: cat = .anamorphic
        default: cat = nil
        }
        filtered = PresetStore.shared.presets(in: cat)
        table.reloadData()
    }

    private func promptSave() {
        let alert = UIAlertController(title: "Save Current Setup", message: "Choose a name and category", preferredStyle: .alert)
        alert.addTextField { $0.placeholder = "e.g. Night Street 24p" }
        for cat in PresetCategory.allCases {
            alert.addAction(UIAlertAction(title: "Save to \(cat.title)", style: .default) { [weak self, weak alert] _ in
                let raw = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let name = raw.isEmpty ? "\(cat.title.capitalized) Setup" : raw
                self?.onSaveCurrent?(name, cat)
                self?.reload()
            })
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        present(alert, animated: true)
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return filtered.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "preset")
            ?? UITableViewCell(style: .subtitle, reuseIdentifier: "preset")
        let p = filtered[indexPath.row]
        cell.backgroundColor = UIColor(white: 0.10, alpha: 1)
        let bg = UIView()
        bg.backgroundColor = UIColor(white: 0.18, alpha: 1)
        cell.selectedBackgroundView = bg
        cell.textLabel?.textColor = .white
        cell.textLabel?.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
        cell.textLabel?.text = "\(p.name)   [\(p.category.title)]"
        var details: [String] = []
        if let fps = p.cameraSettings["framerate"] { details.append(fps) }
        if p.squeeze > 1.01 { details.append(String(format: "%.2gx", p.squeeze)) }
        if p.guideRatio > 0 { details.append(String(format: "%.2f:1", p.guideRatio)) }
        if p.lutName != LUTManager.offName { details.append("LUT: \(p.lutName)") }
        if p.zebra > 0 { details.append("Zebra \(p.zebra)%") }
        if p.peaking { details.append("Peaking") }
        cell.detailTextLabel?.textColor = UIColor(white: 0.70, alpha: 1)
        cell.detailTextLabel?.font = UIFont.systemFont(ofSize: 12, weight: .regular)
        cell.detailTextLabel?.text = details.isEmpty ? "Clean monitoring setup" : details.joined(separator: " • ")
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let p = filtered[indexPath.row]
        onApply?(p)
        dismiss(animated: true)
    }

    func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        return !filtered[indexPath.row].isBuiltIn
    }

    func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {
        if editingStyle == .delete {
            PresetStore.shared.delete(id: filtered[indexPath.row].id)
            reload()
        }
    }
}
