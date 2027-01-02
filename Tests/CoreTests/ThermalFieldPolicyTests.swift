import XCTest
@testable import R8Core

final class ThermalFieldPolicyTests: XCTestCase {
    func testNominalStatePreservesBrightness() {
        let rec = ThermalFieldPolicy.evaluate(
            FieldModeSnapshot(
                thermalState: .nominal,
                phoneBatteryLevel: 0.85,
                isRecording: false,
                currentBrightness: 0.9
            )
        )
        XCTAssertEqual(rec.severity, .normal)
        XCTAssertFalse(rec.shouldDimPhoneScreen)
        XCTAssertEqual(rec.phoneScreenBrightness, 0.9, accuracy: 0.001)
        XCTAssertEqual(rec.recommendedLiveViewFPS, .high)
        XCTAssertNil(rec.warningMessage)
    }

    func testSeriousThermalCapsAt30FPSAndDimsDuringRecording() {
        let rec = ThermalFieldPolicy.evaluate(
            FieldModeSnapshot(
                thermalState: .serious,
                phoneBatteryLevel: 0.60,
                isRecording: true,
                isTouchLocked: true,
                currentBrightness: 0.8
            )
        )
        XCTAssertEqual(rec.severity, .caution)
        XCTAssertTrue(rec.shouldDimPhoneScreen)
        XCTAssertEqual(rec.phoneScreenBrightness, 0.25, accuracy: 0.001)
        XCTAssertEqual(rec.recommendedLiveViewFPS, .balanced)
        XCTAssertTrue(rec.controlsLocked)
        XCTAssertNotNil(rec.warningMessage)
    }

    func testCriticalBatteryThrottlesTo10FPS() {
        let rec = ThermalFieldPolicy.evaluate(
            FieldModeSnapshot(
                thermalState: .nominal,
                phoneBatteryLevel: 0.08,
                currentBrightness: 0.7
            )
        )
        XCTAssertEqual(rec.severity, .critical)
        XCTAssertTrue(rec.shouldDimPhoneScreen)
        XCTAssertEqual(rec.phoneScreenBrightness, ThermalFieldPolicy.dimmedBrightness, accuracy: 0.001)
        XCTAssertEqual(rec.recommendedLiveViewFPS, .fallback)
        XCTAssertNotNil(rec.warningMessage)
    }

    func testUnknownBatteryDoesNotTriggerWarning() {
        let rec = ThermalFieldPolicy.evaluate(
            FieldModeSnapshot(
                thermalState: .nominal,
                phoneBatteryLevel: -1.0,
                currentBrightness: 0.5
            )
        )
        XCTAssertEqual(rec.severity, .normal)
        XCTAssertNil(rec.warningMessage)
    }
}
