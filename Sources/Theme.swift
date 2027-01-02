import UIKit

/// Unified cinema-grade dark obsidian & warm amber design system for R8Control (iOS 12+).
enum R8Theme {
    static let canvas = UIColor(red: 0.031, green: 0.035, blue: 0.043, alpha: 1.0)
    static let surface = UIColor(red: 0.075, green: 0.082, blue: 0.102, alpha: 1.0)
    static let surfaceElevated = UIColor(red: 0.114, green: 0.125, blue: 0.153, alpha: 1.0)
    static let border = UIColor(white: 1.0, alpha: 0.10)
    static let borderStrong = UIColor(white: 1.0, alpha: 0.20)
    static let amber = UIColor(red: 1.0, green: 0.62, blue: 0.16, alpha: 1.0)
    static let amberSoft = UIColor(red: 1.0, green: 0.62, blue: 0.16, alpha: 0.16)
    static let tallyRed = UIColor(red: 1.0, green: 0.23, blue: 0.19, alpha: 1.0)
    static let okGreen = UIColor(red: 0.30, green: 0.85, blue: 0.48, alpha: 1.0)
    static let textPrimary = UIColor(white: 0.96, alpha: 1.0)
    static let textSecondary = UIColor(white: 0.62, alpha: 1.0)

    static func mono(_ size: CGFloat, weight: UIFont.Weight = .semibold) -> UIFont {
        return UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
    }

    static func styleCard(_ view: UIView, radius: CGFloat = 14) {
        view.backgroundColor = surface
        view.layer.cornerRadius = radius
        view.layer.borderWidth = 1.0 / UIScreen.main.scale
        view.layer.borderColor = border.cgColor
        view.clipsToBounds = true
    }

    static func styleSegment(_ segment: UISegmentedControl) {
        segment.backgroundColor = surfaceElevated
        segment.tintColor = amber
        if #available(iOS 13.0, *) {
            segment.selectedSegmentTintColor = amber
        }
        segment.setTitleTextAttributes([
            .foregroundColor: textPrimary,
            .font: UIFont.systemFont(ofSize: 12, weight: .semibold)
        ], for: .normal)
        segment.setTitleTextAttributes([
            .foregroundColor: UIColor.black,
            .font: UIFont.systemFont(ofSize: 12, weight: .bold)
        ], for: .selected)
    }

    static func stylePill(_ label: UILabel, active: Bool) {
        label.font = mono(13, weight: .semibold)
        label.textAlignment = .center
        label.textColor = active ? amber : .gray
        label.backgroundColor = (active ? amber : UIColor.gray).withAlphaComponent(0.14)
        label.layer.cornerRadius = 14
        label.layer.borderWidth = 1.0 / UIScreen.main.scale
        label.layer.borderColor = (active ? amber : UIColor.gray).withAlphaComponent(0.28).cgColor
        label.clipsToBounds = true
    }

    static func makeDivider() -> UIView {
        let v = UIView()
        v.backgroundColor = border
        return v
    }
}

/// One place for the app's non-button vibrations (keys already tap on press).
enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}
