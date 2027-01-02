import XCTest
@testable import R8Core

final class ShotLogStoreTests: XCTestCase {
    func testStartStopLifecycleAndDuration() {
        let store = ShotLogStore()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let end = start.addingTimeInterval(12.5)

        let started = store.startTake(
            at: start,
            iso: "800",
            shutter: "1/50",
            aperture: "f/2.8",
            fps: "25",
            lutName: "CanonLog3_709"
        )
        XCTAssertTrue(store.isRecordingTake)
        XCTAssertEqual(started.takeNumber, 1)
        XCTAssertNil(started.endTime)

        let stopped = store.stopActiveTake(at: end)
        XCTAssertFalse(store.isRecordingTake)
        XCTAssertNotNil(stopped)
        XCTAssertEqual(stopped!.durationSeconds, 12.5, accuracy: 0.01)
        XCTAssertEqual(store.takes.count, 1)
    }

    func testCircleTakeToggleAndNoteUpdate() {
        let store = ShotLogStore()
        let take = store.startTake(at: Date(timeIntervalSince1970: 1_700_000_100))
        XCTAssertEqual(store.toggleCircleTake(id: take.id), true)
        XCTAssertEqual(store.toggleCircleTake(id: take.id), false)
        XCTAssertTrue(store.updateNote(id: take.id, note: "Wide shot, clean audio"))
        XCTAssertEqual(store.takes.first?.note, "Wide shot, clean audio")
        XCTAssertNil(store.toggleCircleTake(id: "missing"))
    }

    func testCSVExportEscapesCommasAndQuotes() {
        let store = ShotLogStore()
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let take = store.startTake(
            at: start,
            iso: "400",
            shutter: "1/100",
            aperture: "f/4",
            fps: "50",
            lutName: "Film,Warm",
            note: "Director said \"keep\""
        )
        store.toggleCircleTake(id: take.id)
        store.stopActiveTake(at: start.addingTimeInterval(5.0))

        let csv = store.exportCSV()
        let lines = csv.split(separator: "\n")
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[0].hasPrefix("take_id,take_number,start_time"))
        XCTAssertTrue(lines[1].contains("\"Film,Warm\""))
        XCTAssertTrue(lines[1].contains("\"Director said \"\"keep\"\"\""))
        XCTAssertTrue(lines[1].contains(",1,"))
    }

    func testJSONExportRoundTripAndPersistence() throws {
        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("shotlog_test_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        let store = ShotLogStore(storageURL: tmpURL)
        let start = Date(timeIntervalSince1970: 1_700_000_200)
        let take = store.startTake(at: start, iso: "1600", fps: "24", lutName: "Neutral")
        store.stopActiveTake(at: start.addingTimeInterval(8.0))

        let data = try store.exportJSON()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode([ShotTake].self, from: data)
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded[0].id, take.id)
        XCTAssertEqual(decoded[0].iso, "1600")

        let reloaded = ShotLogStore(storageURL: tmpURL)
        XCTAssertEqual(reloaded.takes.count, 1)
        XCTAssertEqual(reloaded.takes[0].id, take.id)
    }

    func testDeleteActiveTakeClearsRecordingFlag() {
        let store = ShotLogStore()
        let take = store.startTake(at: Date(timeIntervalSince1970: 1_700_000_300))
        XCTAssertTrue(store.isRecordingTake)
        store.deleteTake(id: take.id)
        XCTAssertFalse(store.isRecordingTake)
        XCTAssertTrue(store.takes.isEmpty)
    }
}
