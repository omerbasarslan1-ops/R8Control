import XCTest
@testable import R8Core

final class InitFailTests: XCTestCase {
    func testReasonCodesAreExplained() {
        XCTAssertTrue(PTPIPPacket.initFailMessage(Data([1, 0, 0, 0])).contains("paired"))
        XCTAssertTrue(PTPIPPacket.initFailMessage(Data([2, 0, 0, 0])).contains("busy"))
        XCTAssertTrue(PTPIPPacket.initFailMessage(Data()).contains("reason 0"))
    }
}

final class GyroAccelTests: XCTestCase {
    func testAccelColumnsAndScale() {
        var formatter = GyroLogFormatter(orientation: .hotShoeUpright)
        let header = formatter.makeHeader(videoFileName: "A.MP4", includeAccel: true)
        XCTAssertTrue(header.contains("ascale,0.0001"))
        XCTAssertTrue(header.hasSuffix("t,gx,gy,gz,ax,ay,az\n"))
        XCTAssertFalse(header.contains("frame_readout_time"))
        let row = formatter.formatSample(GyroSample(timestamp: 1, gx: 0, gy: 0, gz: 0, accel: [0, 0, 1]))
        XCTAssertEqual(row, "0,0,0,0,0,0,10000\n")
    }
}
