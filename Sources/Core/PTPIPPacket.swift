import Foundation

/// PTP/IP packet building, free of any socket so it can be tested.
enum PTPIPPacket {
    static func frame(_ type: UInt32, _ body: Data) -> Data {
        var packet = Data()
        packet.appendLE(UInt32(8 + body.count))
        packet.appendLE(type)
        packet.append(body)
        return packet
    }

    /// `container` is the USB-style command block: length, type, code, transaction, parameters.
    static func operationRequest(_ container: Data, hasDataOut: Bool) -> Data {
        var body = Data()
        body.appendLE(hasDataOut ? 2 : 1)
        body.appendLE16(container.le16(6))
        body.appendLE(container.le32(8))
        body.append(Data(container.dropFirst(12)))
        return body
    }

    /// Why an Init Fail packet (type 5) refused us.
    static func initFailMessage(_ body: Data) -> String {
        let reason = body.count >= 4 ? body.le32(0) : 0
        switch reason {
        case 1: return "Camera refused this device. It may be paired with another one: add a new connection on the camera, then retry."
        case 2: return "Camera is busy with another connection. Close it there, then retry."
        default: return "Camera refused the connection (reason \(reason)). Check the camera's Wi-Fi screen."
        }
    }

    /// Turns a response packet body into the USB-style response container, or nil
    /// when it is short or belongs to another transaction.
    static func response(from body: Data, transaction: UInt32) -> Data? {
        guard body.count >= 6, body.le32(2) == transaction else { return nil }
        var response = Data()
        response.appendLE(12)
        response.appendLE16(3)
        response.appendLE16(body.le16(0))
        response.appendLE(transaction)
        return response
    }
}
