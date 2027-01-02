import AVFoundation
import MobileCoreServices
import Photos
import UIKit
import ImageIO
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

private enum LUTPrefsKeys {
    static let name = "r8.lutName"
    static let intensity = "r8.lutIntensity"
}

extension MainViewController {
    // MARK: LUT Loading & Persistence
    func restorePersistedLUT() {
        LUTManager.shared.reloadList()
        let savedName = UserDefaults.standard.string(forKey: LUTPrefsKeys.name) ?? LUTManager.offName
        let validName = LUTManager.shared.availableLUTs.contains(savedName) ? savedName : LUTManager.offName
        let savedIntensity: Float
        if UserDefaults.standard.object(forKey: LUTPrefsKeys.intensity) != nil {
            savedIntensity = max(0, min(1, UserDefaults.standard.float(forKey: LUTPrefsKeys.intensity)))
        } else {
            savedIntensity = assists.lutIntensity
        }
        assists.lutIntensity = savedIntensity
        selectLUT(validName)
    }

    func persistLUTIntensity(_ value: Float) {
        let clamped = max(0, min(1, value))
        assists.lutIntensity = clamped
        UserDefaults.standard.set(clamped, forKey: LUTPrefsKeys.intensity)
    }

    func presentLUTMenu() {
        let vc = LUTStudioViewController(
            selected: assists.lutName,
            intensity: assists.lutIntensity,
            splitEnabled: lutSplitEnabled,
            sampleImage: lastImage
        )
        vc.onSelect = { [weak self] name in
            self?.selectLUT(name)
            self?.refreshHUDRailLabels()
        }
        vc.onIntensityChange = { [weak self] val in
            self?.persistLUTIntensity(val)
        }
        vc.onSplitToggle = { [weak self] on in
            self?.lutSplitEnabled = on
            self?.lutSplitLine.isHidden = !on
        }
        vc.onImportTap = { [weak self] in self?.openLUTPicker() }\n        vc.onDeleteTap = { [weak self] name in
            LUTManager.shared.deleteCustomLUT(named: name)
            self?.selectLUT(LUTManager.offName)
        }
        if #available(iOS 13.0, *) { vc.modalPresentationStyle = .pageSheet }
        present(vc, animated: true)
    }

    func presentLegacyLUTMenu() {
        LUTManager.shared.reloadList()
        let sheet = UIAlertController(title: "C-Log3 / Preview LUT", message: "Active: \(assists.lutName) (\(Int(assists.lutIntensity * 100))%)", preferredStyle: .actionSheet)
        for name in LUTManager.shared.availableLUTs {
            let prefix = name == assists.lutName ? "✓ " : ""
            sheet.addAction(UIAlertAction(title: "\(prefix)\(name)", style: .default) { [weak self] _ in
                self?.selectLUT(name)
            })
        }
        sheet.addAction(UIAlertAction(title: "Import .cube LUT…", style: .default) { [weak self] _ in
            self?.openLUTPicker()
        })
        sheet.addAction(UIAlertAction(title: "LUT Intensity (\(Int(assists.lutIntensity * 100))%)…", style: .default) { [weak self] _ in
            self?.promptLUTIntensity()
        })
        if LUTManager.shared.isCustomLUT(assists.lutName) {
            sheet.addAction(UIAlertAction(title: "Delete '\(assists.lutName)'", style: .destructive) { [weak self] _ in
                guard let self = self else { return }
                LUTManager.shared.deleteCustomLUT(named: self.assists.lutName)
                self.selectLUT(LUTManager.offName)
            })
        }
        sheet.addAction(UIAlertAction(title: "Reset Button Layout", style: .destructive) { [weak self] _ in self?.resetButtonOrders() })
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = lutButton
            pop.sourceRect = lutButton.bounds
        }
        present(sheet, animated: true)
    }

    func selectLUT(_ name: String) {
        assists.lutName = name
        UserDefaults.standard.set(name, forKey: LUTPrefsKeys.name)
        let short = name.count > 8 ? String(name.prefix(8)) : name
        lutButton.setTitle("LUT\n\(short)", for: .normal)
        lutButton.isOn = name != LUTManager.offName
        status.text = name == LUTManager.offName ? "LUT off" : "LUT: \(name)"
    }

    func promptLUTIntensity() {
        let alert = UIAlertController(title: "LUT Intensity", message: "Choose strength", preferredStyle: .alert)
        for pct in [25, 50, 75, 100] {
            alert.addAction(UIAlertAction(title: "\(pct)%", style: .default) { [weak self] _ in
                self?.persistLUTIntensity(Float(pct) / 100.0)
                self?.status.text = "LUT intensity: \(pct)%"
            })
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        present(alert, animated: true)
    }

    func openLUTPicker() {
        let pickerVC: UIDocumentPickerViewController
        if #available(iOS 14.0, *) {
            var types: [UTType] = [.data]
            if let cubeType = UTType(filenameExtension: "cube") { types.insert(cubeType, at: 0) }
            pickerVC = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        } else {
            pickerVC = UIDocumentPickerViewController(documentTypes: [String(kUTTypeData), String(kUTTypeText)], in: .import)
        }
        pickerVC.delegate = self
        present(pickerVC, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        switch LUTManager.shared.importCube(from: url) {
        case .success(let name):
            selectLUT(name)
            status.text = "Imported LUT: \(name)"
        case .failure(let error):
            let a = UIAlertController(title: "LUT Import Failed", message: error.localizedDescription, preferredStyle: .alert)
            a.addAction(UIAlertAction(title: "OK", style: .default))
            present(a, animated: true)
        }
    }
}
