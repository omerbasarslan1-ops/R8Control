import XCTest
@testable import R8Core

final class WebMonitorProtocolTests: XCTestCase {
    func testParseRequestPathAndRouting() {
        XCTAssertEqual(WebMonitorProtocol.parseRequestPath(from: "GET / HTTP/1.1\r\nHost: 192.168.1.5\r\n\r\n"), "/")
        XCTAssertEqual(WebMonitorProtocol.parseRequestPath(from: "GET /stream.mjpeg?t=123 HTTP/1.1\r\n\r\n"), "/stream.mjpeg")
        XCTAssertNil(WebMonitorProtocol.parseRequestPath(from: "POST /status.json HTTP/1.1\r\n\r\n"))
        XCTAssertNil(WebMonitorProtocol.parseRequestPath(from: "GET /../secret HTTP/1.1\r\n\r\n"))

        XCTAssertEqual(WebMonitorProtocol.route(path: "/"), .index)
        XCTAssertEqual(WebMonitorProtocol.route(path: "/stream.mjpeg"), .stream)
        XCTAssertEqual(WebMonitorProtocol.route(path: "/status.json"), .status)
        XCTAssertEqual(WebMonitorProtocol.route(path: "/nope"), .notFound)
    }

    func testMJPEGHeaderAndFramePacket() {
        let header = String(data: WebMonitorProtocol.mjpegStreamHeader(), encoding: .utf8)!
        XCTAssertTrue(header.contains("multipart/x-mixed-replace; boundary=r8control_frame"))

        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xD9])
        let packet = WebMonitorProtocol.mjpegFramePacket(jpegData: jpeg)
        let headerBytes = packet.prefix(packet.count - jpeg.count - 2)
        let partHeader = String(data: headerBytes, encoding: .utf8) ?? ""
        XCTAssertTrue(partHeader.contains("--r8control_frame"))
        XCTAssertTrue(partHeader.contains("Content-Length: 4"))
        let bodyAndTail = packet.suffix(jpeg.count + 2)
        XCTAssertEqual(bodyAndTail, jpeg + Data("\r\n".utf8))
    }

    func testStatusJSONResponse() throws {
        let status = WebMonitorStatus(
            isRecording: true,
            elapsedSeconds: 95,
            iso: "800",
            shutter: "1/50",
            aperture: "f/2.8",
            fps: "25",
            lutName: "CanonLog3",
            batteryPercent: 72
        )
        let raw = String(data: try WebMonitorProtocol.statusJSONResponse(status), encoding: .utf8)!
        XCTAssertTrue(raw.contains("HTTP/1.1 200 OK"))
        XCTAssertTrue(raw.contains("\"isRecording\":true"))
        XCTAssertTrue(raw.contains("\"elapsedSeconds\":95"))
        XCTAssertTrue(raw.contains("\"lutName\":\"CanonLog3\""))
    }

    func testIndexHTMLContainsStreamAndTally() {
        let raw = String(data: WebMonitorProtocol.indexHTMLResponse(), encoding: .utf8)!
        XCTAssertTrue(raw.contains("HTTP/1.1 200 OK"))
        XCTAssertTrue(raw.contains("/stream.mjpeg"))
        XCTAssertTrue(raw.contains("/status.json"))
        XCTAssertTrue(raw.contains("STBY"))
    }
}
