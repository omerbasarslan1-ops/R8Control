import XCTest
@testable import R8Core

final class FramingAndLUTTests: XCTestCase {
    func testAnamorphicDesqueezeFactorsAndCycle() {
        XCTAssertEqual(AnamorphicDesqueeze.off.factor, 1.0, accuracy: 0.001)
        XCTAssertEqual(AnamorphicDesqueeze.x133.factor, 1.33, accuracy: 0.001)
        XCTAssertEqual(AnamorphicDesqueeze.x15.factor, 1.5, accuracy: 0.001)
        XCTAssertEqual(AnamorphicDesqueeze.x18.factor, 1.8, accuracy: 0.001)
        XCTAssertEqual(AnamorphicDesqueeze.x20.factor, 2.0, accuracy: 0.001)

        XCTAssertEqual(AnamorphicDesqueeze.off.next(), .x133)
        XCTAssertEqual(AnamorphicDesqueeze.x20.next(), .off)
    }

    func testAnamorphicDisplaySize() {
        let src = R8Size(width: 1920, height: 1080)
        let stretched = AnamorphicDesqueeze.x15.displaySize(for: src)
        XCTAssertEqual(stretched.width, 2880, accuracy: 0.01)
        XCTAssertEqual(stretched.height, 1080, accuracy: 0.01)

        let zero = AnamorphicDesqueeze.x20.displaySize(for: R8Size(width: 0, height: 1080))
        XCTAssertEqual(zero, R8Size(width: 0, height: 0))
    }

    func testFrameGuideLetterboxIn3x2Container() {
        let frame = R8Rect(x: 0, y: 0, width: 300, height: 200)
        let rect = FrameGuide.scope239.guideRect(in: frame)
        XCTAssertNotNil(rect)
        XCTAssertEqual(rect!.x, 0, accuracy: 0.01)
        XCTAssertEqual(rect!.width, 300, accuracy: 0.01)
        XCTAssertEqual(rect!.height, 300.0 / 2.39, accuracy: 0.01)
        XCTAssertEqual(rect!.y, (200.0 - rect!.height) / 2.0, accuracy: 0.01)
    }

    func testFrameGuidePillarboxVerticalInLandscape() {
        let frame = R8Rect(x: 10, y: 20, width: 1600, height: 900)
        let rect = FrameGuide.vertical.guideRect(in: frame)
        XCTAssertNotNil(rect)
        XCTAssertEqual(rect!.y, 20, accuracy: 0.01)
        XCTAssertEqual(rect!.height, 900, accuracy: 0.01)
        XCTAssertEqual(rect!.width, 900.0 * (9.0 / 16.0), accuracy: 0.01)
        XCTAssertEqual(rect!.x, 10 + (1600.0 - rect!.width) / 2.0, accuracy: 0.01)
    }

    func testFrameGuideOffAndInvalidBounds() {
        let frame = R8Rect(x: 0, y: 0, width: 1920, height: 1080)
        XCTAssertNil(FrameGuide.off.guideRect(in: frame))
        XCTAssertNil(FrameGuide.widescreen.guideRect(in: R8Rect(x: 0, y: 0, width: 0, height: 100)))
        XCTAssertNil(FrameGuide.square.guideRect(in: R8Rect(x: 0, y: 0, width: 100, height: -1)))
    }
}
