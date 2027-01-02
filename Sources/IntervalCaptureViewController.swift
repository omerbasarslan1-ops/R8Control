import UIKit

/// App-side interval capture. Each shot is a normal remote shutter trigger;
/// this does not configure the camera's built-in interval timer.
final class IntervalCaptureViewController: UIViewController {
    var onStart: ((TimeInterval, TimeInterval, Int?) -> Void)?

    private let titleLabel = UILabel()
    private let noteLabel = UILabel()
    private let delayLabel = UILabel()
    private let intervalLabel = UILabel()
    private let countLabel = UILabel()
    private let delayControl = UISegmentedControl(items: ["Now", "3 sec", "10 sec"])
    private let intervalControl = UISegmentedControl(items: ["2 sec", "5 sec", "10 sec", "30 sec", "60 sec"])
    private let countControl = UISegmentedControl(items: ["5", "10", "25", "50", "100", "∞"])
    private let startButton = ActionButton("START") {}
    private let cancelButton = ActionButton("CANCEL") {}

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = R8Theme.canvas
        preferredContentSize = CGSize(width: 440, height: 390)

        titleLabel.text = "INTERVAL CAPTURE"
        titleLabel.textColor = R8Theme.textPrimary
        titleLabel.font = UIFont.systemFont(ofSize: 17, weight: .bold)

        noteLabel.text = "Phone-scheduled shutter triggers. The R8's internal interval timer is not being changed."
        noteLabel.textColor = R8Theme.textSecondary
        noteLabel.font = UIFont.systemFont(ofSize: 12, weight: .medium)
        noteLabel.numberOfLines = 2

        configureLabel(delayLabel, "START DELAY")
        configureLabel(intervalLabel, "SHOT INTERVAL")
        configureLabel(countLabel, "SHOT COUNT")
        [delayControl, intervalControl, countControl].forEach(R8Theme.styleSegment)
        delayControl.selectedSegmentIndex = 0
        intervalControl.selectedSegmentIndex = 1
        countControl.selectedSegmentIndex = 1

        startButton.onTap = { [weak self] in
            guard let self = self else { return }
            let delays: [TimeInterval] = [0, 3, 10]
            let intervals: [TimeInterval] = [2, 5, 10, 30, 60]
            let counts: [Int?] = [5, 10, 25, 50, 100, nil]
            let delay = delays[self.delayControl.selectedSegmentIndex]
            let every = intervals[self.intervalControl.selectedSegmentIndex]
            let shots = counts[self.countControl.selectedSegmentIndex]
            self.dismiss(animated: true) { self.onStart?(delay, every, shots) }
        }
        cancelButton.onTap = { [weak self] in self?.dismiss(animated: true) }

        [titleLabel, noteLabel, delayLabel, intervalLabel, countLabel,
         delayControl, intervalControl, countControl, startButton, cancelButton].forEach {
            view.addSubview($0)
        }
        startButton.backgroundColor = R8Theme.amber
        startButton.setTitleColor(.black, for: .normal)
        startButton.titleLabel?.font = UIFont.systemFont(ofSize: 12, weight: .bold)
        cancelButton.titleLabel?.font = UIFont.systemFont(ofSize: 12, weight: .bold)
    }

    private func configureLabel(_ label: UILabel, _ text: String) {
        label.text = text
        label.textColor = R8Theme.textSecondary
        label.font = UIFont.systemFont(ofSize: 10, weight: .bold)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let area = view.bounds.inset(by: view.safeAreaInsets)
        let left: CGFloat = area.minX + 18
        let width = max(180, area.width - 36)
        titleLabel.frame = CGRect(x: left, y: area.minY + 14, width: width, height: 24)
        noteLabel.frame = CGRect(x: left, y: titleLabel.frame.maxY + 4, width: width, height: 34)

        delayLabel.frame = CGRect(x: left, y: noteLabel.frame.maxY + 10, width: width, height: 14)
        delayControl.frame = CGRect(x: left, y: delayLabel.frame.maxY + 3, width: width, height: 32)
        intervalLabel.frame = CGRect(x: left, y: delayControl.frame.maxY + 12, width: width, height: 14)
        intervalControl.frame = CGRect(x: left, y: intervalLabel.frame.maxY + 3, width: width, height: 32)
        countLabel.frame = CGRect(x: left, y: intervalControl.frame.maxY + 12, width: width, height: 14)
        countControl.frame = CGRect(x: left, y: countLabel.frame.maxY + 3, width: width, height: 32)

        let buttonY = area.maxY - 48
        let buttonGap: CGFloat = 10
        let buttonWidth = (width - buttonGap) / 2
        cancelButton.frame = CGRect(x: left, y: buttonY, width: buttonWidth, height: 38)
        startButton.frame = CGRect(x: left + buttonWidth + buttonGap, y: buttonY, width: buttonWidth, height: 38)
    }
}
