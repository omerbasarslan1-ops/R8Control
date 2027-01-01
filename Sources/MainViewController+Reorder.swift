import AVFoundation
import MobileCoreServices
import Photos
import UIKit
import ImageIO
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

extension MainViewController {
    // MARK: Jiggle Reorder Mode & Persistence
    func wireReorderableStrips() {
        settingsBar.reorderEnabled = true
        tools.reorderEnabled = true
        actions.reorderEnabled = true

        settingsBar.onEnterEditMode = { [weak self] in self?.setEditingLayout(true) }
        tools.onEnterEditMode = { [weak self] in self?.setEditingLayout(true) }
        actions.onEnterEditMode = { [weak self] in self?.setEditingLayout(true) }

        settingsBar.onOrderChanged = { ids in UserDefaults.standard.set(ids, forKey: "r8.order.settings") }
        tools.onOrderChanged = { ids in UserDefaults.standard.set(ids, forKey: "r8.order.tools") }
        actions.onOrderChanged = { ids in UserDefaults.standard.set(ids, forKey: "r8.order.actions") }
    }

    func setEditingLayout(_ on: Bool) {
        guard on != editingLayout else { return }
        editingLayout = on
        settingsBar.isEditingOrder = on
        tools.isEditingOrder = on
        actions.isEditingOrder = on
        doneEditButton.layer.removeAllAnimations()
        if on && !hidden {
            doneEditButton.transform = .identity
            doneEditButton.alpha = 1
            doneEditButton.isHidden = false
            haptic.impactOccurred()
            status.text = "Drag buttons anywhere • Tap DONE when finished"
        } else {
            doneEditButton.alpha = 0
            doneEditButton.isHidden = true
            doneEditButton.transform = .identity
            status.text = "Layout saved"
        }
        view.setNeedsLayout()
    }

    func orderedSettings() -> [Setting] {
        guard let saved = UserDefaults.standard.stringArray(forKey: "r8.order.settings"), !saved.isEmpty else {
            return Setting.quickAccessCases
        }
        var result: [Setting] = []
        for raw in saved {
            if let s = Setting(rawValue: raw), !result.contains(s) { result.append(s) }
        }
        for s in Setting.quickAccessCases where !result.contains(s) { result.append(s) }
        return result
    }

    func assignDefaultIDs(_ buttons: [ActionButton], prefix: String) {
        for (i, b) in buttons.enumerated() {
            let label = (b.currentTitle ?? "\(i)").replacingOccurrences(of: "\n", with: "_")
            b.itemID = "\(prefix)_\(label)"
        }
    }

    func applySavedOrder(_ buttons: [ActionButton], key: String) -> [ActionButton] {
        guard let saved = UserDefaults.standard.stringArray(forKey: key), !saved.isEmpty else {
            return buttons
        }
        var byId: [String: ActionButton] = [:]
        for b in buttons { byId[b.itemID] = b }
        var ordered: [ActionButton] = []
        for id in saved {
            if let b = byId.removeValue(forKey: id) { ordered.append(b) }
        }
        for b in buttons where byId[b.itemID] != nil { ordered.append(b) }
        return ordered
    }

    func resetButtonOrders() {
        UserDefaults.standard.removeObject(forKey: "r8.order.settings")
        UserDefaults.standard.removeObject(forKey: "r8.order.tools")
        UserDefaults.standard.removeObject(forKey: "r8.order.actions")
        setEditingLayout(false)
        buildButtons()
        status.text = "Button layout reset to default"
    }
}
