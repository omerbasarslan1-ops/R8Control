import CoreBluetooth

/// Acts like Canon's BR-E1 remote: shutter and record only, no picture.
final class BluetoothCamera: NSObject, Camera, CBCentralManagerDelegate, CBPeripheralDelegate {
    weak var delegate: CameraDelegate?
    var onCardMediaUpdated: (() -> Void)?
    private let service = CBUUID(string: "00050000-0000-1000-0000-D8492FFFA821")
    private let pairing = CBUUID(string: "00050002-0000-1000-0000-D8492FFFA821")
    private let control = CBUUID(string: "00050003-0000-1000-0000-D8492FFFA821")
    private var central: CBCentralManager?
    private var device: CBPeripheral?
    private var controlChar: CBCharacteristic?
    private var recording = false
    private var writeType: CBCharacteristicWriteType = .withoutResponse

    func connect() {
        recording = false
        delegate?.cameraRecording(false)
        delegate?.cameraStatus("Bluetooth: set camera to pair a wireless remote")
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func disconnect() {
        central?.stopScan()
        if let p = device { central?.cancelPeripheralConnection(p) }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central.state == .poweredOn else { delegate?.cameraStatus("Turn Bluetooth on and allow access"); return }
        // A camera iOS is already connected to does not advertise, so look for it first.
        if let known = central.retrieveConnectedPeripherals(withServices: [service]).first { attach(known); return }
        DebugLog.shared.add("BT: scanning")
        central.scanForPeripherals(withServices: [service], options: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self = self, self.device == nil, self.central === central else { return }
            self.delegate?.cameraStatus("No camera found. On the R8, start wireless remote pairing")
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        attach(peripheral)
    }

    private func attach(_ peripheral: CBPeripheral) {
        device = peripheral
        peripheral.delegate = self
        central?.stopScan()
        DebugLog.shared.add("BT: connecting to \(peripheral.name ?? "camera")")
        central?.connect(peripheral, options: nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        DebugLog.shared.add("BT: connect failed \(error?.localizedDescription ?? "")")
        delegate?.cameraStatus("Bluetooth connect failed. Forget the camera in iOS Settings and pair again")
        device = nil
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error = error {
            DebugLog.shared.add("BT: write failed \(error.localizedDescription)")
            delegate?.cameraStatus("Bluetooth: \(error.localizedDescription)")
        } else if characteristic.uuid == pairing {
            delegate?.cameraStatus("Bluetooth remote paired (no picture)")
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([service])
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        delegate?.cameraStatus("Bluetooth disconnected")
        controlChar = nil
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        for s in peripheral.services ?? [] { peripheral.discoverCharacteristics([pairing, control], for: s) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for c in service.characteristics ?? [] {
            if c.uuid == pairing {
                var data = Data([0x03])
                data.append(contentsOf: Array("R8Control".utf8))
                peripheral.writeValue(data, for: c, type: .withResponse)
            }
            if c.uuid == control {
                controlChar = c
                writeType = c.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
                DebugLog.shared.add("BT: control properties \(c.properties.rawValue)")
            }
        }
    }

    private func press(_ down: UInt8, _ up: UInt8) {
        guard let p = device, let c = controlChar else { delegate?.cameraStatus("Not paired yet"); return }
        let type = writeType
        p.writeValue(Data([down]), for: c, type: type)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { p.writeValue(Data([up]), for: c, type: type) }
    }

    func takePhoto() { press(0x8C, 0x0C) }
    func setRecording(_ on: Bool) {
        guard controlChar != nil else { delegate?.cameraStatus("Not paired yet"); return }
        press(0x88, 0x08)
        recording = on
        delegate?.cameraRecording(on)
    }
    func autofocus() { press(0x4C, 0x0C) }
    func set(_ setting: Setting, to option: String) {}
    func focus(step: Int) { delegate?.cameraStatus("Focus steps need USB or Wi-Fi") }
}
