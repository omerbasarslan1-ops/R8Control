import UIKit

/// Checks GitHub releases for a newer build. iOS does not let a sideloaded app install itself.
enum UpdateChecker {
    static var build: Int { return Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0 }

    static func check(from vc: UIViewController, silent: Bool) {
        guard let url = URL(string: "https://api.github.com/repos/omerbasarslan1-ops/R8Control/releases/latest") else { return }
        URLSession.shared.dataTask(with: url) { [weak vc] data, _, _ in
            let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
            let tag = json?["tag_name"] as? String ?? ""
            let latest = Int(tag.replacingOccurrences(of: "build-", with: ""))
            let page = (json?["html_url"] as? String).flatMap { URL(string: $0) }
            DispatchQueue.main.async {
                guard let vc = vc, vc.presentedViewController == nil else { return }
                let newer = latest.map { $0 > build } ?? false
                if silent && !newer { return }
                let text = newer ? "Build \(latest ?? 0) is ready. You have build \(build)."
                    : (latest == nil ? "Could not check. Is the phone online?" : "You have the newest build (\(build)).")
                let a = UIAlertController(title: newer ? "Update available" : "Updates", message: text, preferredStyle: .alert)
                if newer, let page = page {
                    a.addAction(UIAlertAction(title: "Open download page", style: .default) { _ in UIApplication.shared.open(page) })
                }
                a.addAction(UIAlertAction(title: newer ? "Later" : "OK", style: .cancel))
                vc.present(a, animated: true)
            }
        }.resume()
    }
}
