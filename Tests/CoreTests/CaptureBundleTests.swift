import XCTest
@testable import R8Core

final class CaptureBundleTests: XCTestCase {
    func testSanitizeAndFileNaming() {
        let root = URL(fileURLWithPath: "/tmp/r8_bundles")
        let packer = CaptureBundlePacker(rootDirectory: root)
        let clean = CaptureBundlePacker.sanitizeTakeID("take 2027/01/02:001")
        XCTAssertEqual(clean, "take_2027_01_02_001")
        XCTAssertEqual(
            packer.fileURL(for: clean, kind: .gyro).lastPathComponent,
            "take_2027_01_02_001.gcsv"
        )
        XCTAssertEqual(
            packer.fileURL(for: clean, kind: .proxy).lastPathComponent,
            "take_2027_01_02_001_proxy.mp4"
        )
    }

    func testPackWritesGyroMetadataProxyAndManifest() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("bundle_test_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let proxySrc = tmp.appendingPathComponent("raw_proxy.mp4")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        try Data("proxy-bytes".utf8).write(to: proxySrc)

        let store = ShotLogStore()
        let start = Date(timeIntervalSince1970: 1_700_000_500)
        let take = store.startTake(
            at: start,
            iso: "800",
            shutter: "1/50",
            aperture: "f/2.8",
            fps: "25",
            lutName: "CanonLog3",
            note: "Hero shot"
        )
        store.toggleCircleTake(id: take.id)
        let finished = store.stopActiveTake(at: start.addingTimeInterval(6.0))!

        let packer = CaptureBundlePacker(rootDirectory: tmp.appendingPathComponent("out", isDirectory: true))
        let result = try packer.pack(
            take: finished,
            gyroData: Data("GYROFLOW IMU LOG\n".utf8),
            proxySourceURL: proxySrc,
            shotLogCSV: store.exportCSV(),
            shotLogJSON: try store.exportJSON(),
            guardState: ExportGuard()
        )

        let fm = FileManager.default
        XCTAssertTrue(fm.fileExists(atPath: result.folder.appendingPathComponent("manifest.json").path))
        XCTAssertEqual(result.manifest.files.count, 5)
        XCTAssertTrue(result.manifest.isCircleTake)
        XCTAssertEqual(result.manifest.iso, "800")
        XCTAssertTrue(fm.fileExists(atPath: result.folder.appendingPathComponent(result.manifest.files["gyro"]!).path))
        XCTAssertTrue(fm.fileExists(atPath: result.folder.appendingPathComponent(result.manifest.files["proxy"]!).path))
    }

    func testPackBlockedWhileRecordingOrUnfinished() {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("bundle_block_\(UUID().uuidString)", isDirectory: true)
        let packer = CaptureBundlePacker(rootDirectory: tmp)

        let openTake = ShotTake(id: "take_active_001", takeNumber: 1, startTime: Date())
        XCTAssertThrowsError(try packer.pack(take: openTake, guardState: ExportGuard())) { error in
            guard case CaptureBundleError.exportBlocked(.activeClipUnfinished("take_active_001")) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }

        let start = Date(timeIntervalSince1970: 1_700_000_600)
        let finalizedTake = ShotTake(id: "take_done_001", takeNumber: 1, startTime: start, endTime: start.addingTimeInterval(4.0))
        var guardState = ExportGuard()
        guardState.recordingStarted(activeClipName: "take_other_002")

        XCTAssertThrowsError(try packer.pack(take: finalizedTake, guardState: guardState)) { error in
            guard case CaptureBundleError.exportBlocked(.cameraRecordingInProgress) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }
}
