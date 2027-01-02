import UIKit

/// Per-camera correction learned by the AF test: camera position = a * sent + b, per axis.
enum AFCalibration {
    static var bypass = false
    private static let key = "r8.af.cal"

    static func apply(_ p: CGPoint) -> CGPoint {
        guard !bypass, let c = UserDefaults.standard.array(forKey: key) as? [Double], c.count == 4 else { return p }
        let x = (Double(p.x) - c[1]) / c[0]
        let y = (Double(p.y) - c[3]) / c[2]
        return CGPoint(x: min(1, max(0, x)), y: min(1, max(0, y)))
    }
    static func save(_ c: [Double]) { UserDefaults.standard.set(c, forKey: key) }
    static func reset() { UserDefaults.standard.removeObject(forKey: key) }

    /// Least-squares line; nil when the data cannot be a sensible mapping.
    static func fit(_ pairs: [(Double, Double)]) -> (Double, Double)? {
        let n = Double(pairs.count)
        guard n >= 3 else { return nil }
        let mx = pairs.reduce(0) { $0 + $1.0 } / n
        let my = pairs.reduce(0) { $0 + $1.1 } / n
        let sxx = pairs.reduce(0) { $0 + ($1.0 - mx) * ($1.0 - mx) }
        guard sxx > 0.001 else { return nil }
        let sxy = pairs.reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) }
        let a = sxy / sxx
        guard abs(a) > 0.3, abs(a) < 3 else { return nil }
        return (a, my - a * mx)
    }
}

extension MainViewController {
    /// Draws the AF box that the camera itself reports.
    func cameraAFBox(_ rect: CGRect) {
        pro.lastAFBox = rect
        if pro.afBox.superlayer == nil {
            pro.afBox.fillColor = UIColor.clear.cgColor
            pro.afBox.strokeColor = UIColor.green.cgColor
            pro.afBox.lineWidth = 1.5
            picture.layer.addSublayer(pro.afBox)
        }
        let b = picture.bounds
        let r = CGRect(x: rect.minX * b.width, y: rect.minY * b.height, width: rect.width * b.width, height: rect.height * b.height)
        pro.afBox.path = UIBezierPath(rect: r).cgPath
    }

    /// Sends five known positions and compares them with where the camera says its box went.
    func runAFTest() {
        let points = [CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.3, y: 0.3), CGPoint(x: 0.7, y: 0.3),
                      CGPoint(x: 0.7, y: 0.7), CGPoint(x: 0.3, y: 0.7)]
        var results: [(CGPoint, CGPoint)] = []
        AFCalibration.bypass = true
        func step(_ i: Int) {
            guard i < points.count else {
                AFCalibration.bypass = false
                finishAFTest(results)
                return
            }
            status.text = "AF test \(i + 1)/\(points.count)…"
            pro.lastAFBox = nil
            camera?.autofocus(at: points[i])
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                guard let self = self else { return }
                if let box = self.pro.lastAFBox { results.append((points[i], CGPoint(x: box.midX, y: box.midY))) }
                step(i + 1)
            }
        }
        step(0)
    }

    private func finishAFTest(_ results: [(CGPoint, CGPoint)]) {
        var lines = results.map { String(format: "sent %.2f,%.2f -> camera %.2f,%.2f", $0.0.x, $0.0.y, $0.1.x, $0.1.y) }
        let fx = AFCalibration.fit(results.map { (Double($0.0.x), Double($0.1.x)) })
        let fy = AFCalibration.fit(results.map { (Double($0.0.y), Double($0.1.y)) })
        let verdict: String
        if results.isEmpty {
            verdict = "The camera did not report an AF box. Send me this report."
        } else if let x = fx, let y = fy {
            AFCalibration.save([x.0, x.1, y.0, y.1])
            verdict = "Calibration saved. Tap the picture to try it."
        } else {
            verdict = "The box did not follow the positions. Set AF area to 1-point AF, turn subject detection off, run again."
        }
        lines.append(verdict)
        DebugLog.shared.add("AF TEST\n" + lines.joined(separator: "\n"))
        showMessage("AF test", lines.joined(separator: "\n"))
    }

    func showMessage(_ title: String, _ text: String) {
        let a = UIAlertController(title: title, message: text, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default))
        present(a, animated: true)
    }
}
