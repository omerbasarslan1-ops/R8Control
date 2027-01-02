import AVFoundation
import MobileCoreServices
import Photos
import UIKit
import ImageIO
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

extension MainViewController {
    // MARK: Card Browser & Presets
    func presentCardBrowser() {
        guard let cam = camera else { return }
        if intervalRunning { stopIntervalCapture(message: "Interval stopped — opening card browser") }
        let vc = CardBrowserViewController(camera: cam)
        vc.isRecordingProvider = { [weak self] in self?.recording ?? false }
        vc.modalPresentationStyle = .fullScreen
        present(vc, animated: true)
    }

    func presentPresets() {
        let vc = PresetsViewController()
        vc.onApply = { [weak self] preset in self?.applyPreset(preset) }
        vc.onSaveCurrent = { [weak self] name, category in self?.saveCurrentPreset(name: name, category: category) }
        if #available(iOS 13.0, *) {
            vc.modalPresentationStyle = .pageSheet
        }
        present(vc, animated: true)
    }

    func saveCurrentPreset(name: String, category: PresetCategory) {
        var camSettings: [String: String] = [:]
        for s in Setting.allCases {
            if let val = states[s]?.current, val != "--" { camSettings[s.rawValue] = val }
        }
        let preset = CameraPreset(
            id: UUID().uuidString,
            name: name,
            category: category,
            isBuiltIn: false,
            cameraSettings: camSettings,
            squeeze: Double(squeeze),
            guideRatio: Double(guideRatio),
            grid: overlay.grid,
            crosshair: overlay.cross,
            zebra: assists.zebra,
            peaking: assists.peaking,
            falseColor: assists.falseColor,
            mono: assists.mono,
            histogram: assists.histogram,
            waveform: assists.waveform,
            lutName: assists.lutName,
            lutIntensity: assists.lutIntensity
        )
        PresetStore.shared.save(preset)
        status.text = "Saved preset: \(name)"
    }

    func applyPreset(_ preset: CameraPreset) {
        squeeze = CGFloat(preset.squeeze)
        view.setNeedsLayout()
        guideRatio = CGFloat(preset.guideRatio)
        overlay.ratio = guideRatio
        overlay.grid = preset.grid
        overlay.cross = preset.crosshair
        assists.zebra = preset.zebra
        assists.peaking = preset.peaking
        assists.falseColor = preset.falseColor
        assists.mono = preset.mono
        assists.histogram = preset.histogram
        assists.waveform = preset.waveform
        assists.waveformMode = preset.waveform ? .luma : .off
        assists.lutIntensity = preset.lutIntensity
        selectLUT(preset.lutName)
        setAnimatedVisibility(histogram, visible: assists.histogram)
        setAnimatedVisibility(waveform, visible: assists.activeWaveform != .off)

        for (rawKey, val) in preset.cameraSettings {
            if let setting = Setting(rawValue: rawKey) {
                camera?.set(setting, to: val)
            }
        }
        UIView.animate(withDuration: 0.28, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0.4, options: [.allowUserInteraction], animations: {
            self.layoutPicture()
        }, completion: nil)
        status.text = "Applied: \(preset.name)"
    }
}
