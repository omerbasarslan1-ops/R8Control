import XCTest
@testable import R8Core

final class LiveViewPolicyTests: XCTestCase {
    func testMovieAt50AndFasterForcesTopRate() {
        XCTAssertTrue(LiveViewPolicy.requiresTop(isStills: false, fps: 50))
        XCTAssertTrue(LiveViewPolicy.requiresTop(isStills: false, fps: 59.94))
    }

    func testSlowMovieStillsAndUnknownFormatDoNot() {
        XCTAssertFalse(LiveViewPolicy.requiresTop(isStills: false, fps: 29.97))
        XCTAssertFalse(LiveViewPolicy.requiresTop(isStills: true, fps: 59.94))
        XCTAssertFalse(LiveViewPolicy.requiresTop(isStills: false, fps: nil))
    }

    func testRate() {
        XCTAssertEqual(LiveViewPolicy.rate(prefersTop: true, requiresTop: false, transferring: false), 45)
        XCTAssertEqual(LiveViewPolicy.rate(prefersTop: false, requiresTop: false, transferring: false), 30)
        XCTAssertEqual(LiveViewPolicy.rate(prefersTop: false, requiresTop: true, transferring: false), 45)
        XCTAssertEqual(LiveViewPolicy.rate(prefersTop: true, requiresTop: true, transferring: true), 8)
    }
}

final class AFGateTests: XCTestCase {
    func testReleaseCancelsOnlyARunningDrive() {
        var gate = AFGate()
        XCTAssertFalse(gate.release())
        _ = gate.begin()
        XCTAssertTrue(gate.release())
        XCTAssertFalse(gate.release())
    }

    func testOldTimerDoesNotCancelANewerDrive() {
        var gate = AFGate()
        let first = gate.begin()
        let second = gate.begin()
        XCTAssertFalse(gate.expire(first))
        XCTAssertTrue(gate.expire(second))
    }

    func testResetForgetsTheDrive() {
        var gate = AFGate()
        _ = gate.begin()
        gate.reset()
        XCTAssertFalse(gate.release())
    }
}

final class PTPIPPacketTests: XCTestCase {
    /// USB-style command container: length, type 1, code, transaction, parameters.
    private func container(code: UInt16, tx: UInt32, params: [UInt32]) -> Data {
        var d = Data()
        d.appendLE(UInt32(12 + 4 * params.count))
        d.appendLE16(1)
        d.appendLE16(code)
        d.appendLE(tx)
        params.forEach { d.appendLE($0) }
        return d
    }

    func testFramePrefixesLengthAndType() {
        XCTAssertEqual(PTPIPPacket.frame(6, Data([0xAA])), Data([9, 0, 0, 0, 6, 0, 0, 0, 0xAA]))
    }

    func testOperationRequest() {
        let c = container(code: 0x9127, tx: 7, params: [0xD1B0])
        XCTAssertEqual(PTPIPPacket.operationRequest(c, hasDataOut: false),
                       Data([1, 0, 0, 0, 0x27, 0x91, 7, 0, 0, 0, 0xB0, 0xD1, 0, 0]))
        XCTAssertEqual(PTPIPPacket.operationRequest(c, hasDataOut: true).first, 2)
    }

    func testResponseBecomesUSBStyleContainer() {
        var body = Data()
        body.appendLE16(0x2001)
        body.appendLE(7)
        XCTAssertEqual(PTPIPPacket.response(from: body, transaction: 7),
                       Data([12, 0, 0, 0, 3, 0, 0x01, 0x20, 7, 0, 0, 0]))
        XCTAssertNil(PTPIPPacket.response(from: body, transaction: 8))
        XCTAssertNil(PTPIPPacket.response(from: Data([1, 2]), transaction: 7))
    }
}
