import Foundation

enum PTPIPPacket {
    static func frame(_ type: UInt32, _ body: Data) -> Data { return Data() }
    static func operationRequest(_ container: Data, hasDataOut: Bool) -> Data { return Data() }
    static func response(from body: Data, transaction: UInt32) -> Data? { return nil }
}
