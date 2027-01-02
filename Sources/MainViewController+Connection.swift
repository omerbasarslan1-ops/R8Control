import AVFoundation
import MobileCoreServices
import Photos
import UIKit
import ImageIO
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

extension MainViewController {
    // MARK: Connection
    func use(_ next: Camera) {
        stopFocusPull()
        personDetector.resetState()
        camera?.disconnect()
        pro.afBox.path = nil
        states = [:]
        openSetting = nil
        cameraRecording(false)
        rebuildSettings()
        rebuildPicker()
        camera = next
        if !(next is RemoteRelayCamera) { CameraRelayServer.shared.hostCamera = next }
        next.delegate = self
        picture.image = nil
        connectView.detail = "Switch it on and use the USB cable. Connecting is automatic."
        connectView.title = (next as? USBCamera)?.isWiFi == true ? "Connecting over Wi-Fi" : "Plug in your R8"
        if (next as? USBCamera)?.isWiFi == true { connectView.detail = "Keep the camera's Wi-Fi screen open." }
        connectView.setShown(next is USBCamera)
        next.connect()
        camZoom = 1
        refreshHUDRailLabels()
    }

    func chooseConnection() {
        let vc = SettingsViewController(title: "Connect", searchable: false) { [weak self] in self?.connectionSections() ?? [] }
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .formSheet
        present(nav, animated: true)
    }

    func connectionSections() -> [SettingsSection] {
        func row(_ name: String, _ hint: String, _ action: @escaping (MainViewController) -> Void) -> SettingsRow {
            return SettingsRow(title: name, hint: hint, value: "›", locked: nil) { [weak self] host, _ in
                host.dismiss(animated: true) { if let s = self { action(s) } }
            }
        }
        return [
            SettingsSection(title: "Cable", rows: [
                row("USB (PTP)", "Plug in the camera and switch it on. Full control and card access") { s in
                    if #available(iOS 15.2, *) { s.use(USBCamera()) }
                    else { s.status.text = "USB needs iOS 15.2 or later. Use Wi-Fi." }
                }]),
            SettingsSection(title: "Wi-Fi", rows: [
                row("Same network", "Camera and phone on one router, then enter the camera's IP") { $0.askPTPIPAddress() },
                row("Camera access point", "Join the camera's Wi-Fi in iOS Settings first, then enter its IP") { $0.askPTPIPAddress() },
                row("CCAPI", "Only for cameras with CCAPI switched on") { $0.askAddress() }]),
            SettingsSection(title: "App-to-App Relay (iPad iOS 12)", rows: [
                row(
                    CameraRelayServer.shared.isRunning ? "Stop Sharing Camera (Verici)" : "Share Camera (Verici)",
                    CameraRelayServer.shared.endpointString.map { "Sharing on \($0) — open Receive on iPad" } ?? "Stream 30 fps Live View + full control to another R8Control device"
                ) { s in
                    if CameraRelayServer.shared.isRunning {
                        CameraRelayServer.shared.stop()
                        s.status.text = "Relay sharing stopped"
                    } else {
                        let ok = CameraRelayServer.shared.start(camera: s.camera)
                        if ok, let ep = CameraRelayServer.shared.endpointString {
                            s.status.text = "Sharing camera at \(ep)"
                        } else {
                            s.status.text = "Could not start relay server"
                        }
                    }
                },
                row(
                    "Receive Camera (Alıcı)",
                    "Connect this iPad (iOS 12+) to the host iPhone's IP on port 9090"
                ) { $0.askRelayAddress() }]),
            SettingsSection(title: "Other", rows: [
                row("Bluetooth remote", "Start remote pairing on the camera. No picture") { $0.use(BluetoothCamera()) },
                row("Demo", "Try the app without a camera") { $0.use(DemoCamera()) },
                row("Live Debug Log", "Connection steps and errors") { s in
                    let vc = DebugLogViewController()
                    vc.modalPresentationStyle = .fullScreen
                    s.present(vc, animated: true)
                }])
        ]
    }

    func askRelayAddress() {
        let alert = UIAlertController(
            title: "Host iPhone IP (Relay)",
            message: "On the iPhone connected to the R8, tap Connect → Share Camera (Verici) and enter the shown IP address.",
            preferredStyle: .alert
        )
        alert.addTextField {
            $0.text = UserDefaults.standard.string(forKey: "relay.ip") ?? "192.168.1.10"
            $0.keyboardType = .numbersAndPunctuation
        }
        alert.addAction(UIAlertAction(title: "Connect", style: .default) { [weak self, weak alert] _ in
            let ip = (alert?.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespaces)
            guard !ip.isEmpty else { return }
            UserDefaults.standard.set(ip, forKey: "relay.ip")
            self?.use(RemoteRelayCamera(host: ip))
        })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        present(alert, animated: true)
    }

    func askPTPIPAddress() {
        let alert = UIAlertController(title: "Camera IP address",
                                      message: "Join the same Wi-Fi as the camera, or the camera's own access point, then enter the IP shown on the camera.",
                                      preferredStyle: .alert)
        alert.addTextField {
            $0.text = UserDefaults.standard.string(forKey: "ptpip.ip") ?? "192.168.1.2"
            $0.keyboardType = .numbersAndPunctuation
        }
        alert.addAction(UIAlertAction(title: "Connect", style: .default) { [weak self, weak alert] _ in
            let ip = (alert?.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespaces)
            UserDefaults.standard.set(ip, forKey: "ptpip.ip")
            self?.use(USBCamera(transport: PTPIPTransport(host: ip)))
        })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        present(alert, animated: true)
    }

    func askAddress() {
        let alert = UIAlertController(title: "Camera IP address", message: "Shown on the camera's CCAPI screen", preferredStyle: .alert)
        alert.addTextField {
            $0.text = UserDefaults.standard.string(forKey: "ip") ?? "192.168.1.2"
            $0.keyboardType = .numbersAndPunctuation
        }
        alert.addAction(UIAlertAction(title: "Connect", style: .default) { [weak self, weak alert] _ in
            let ip = (alert?.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespaces)
            UserDefaults.standard.set(ip, forKey: "ip")
            self?.use(WiFiCamera(address: ip))
        })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        present(alert, animated: true)
    }
}
