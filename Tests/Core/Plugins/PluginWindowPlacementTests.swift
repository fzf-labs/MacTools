import CoreGraphics
import MacToolsPluginKit
import XCTest

final class PluginWindowPlacementTests: XCTestCase {
    private let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let secondary = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
    private let secondaryVisible = CGRect(x: 1440, y: 40, width: 1920, height: 1000)

    func testRememberedFrameOnAnotherDisplayUsesThePointerDisplayAnchor() {
        let remembered = CGRect(x: 904, y: 692, width: 520, height: 192)

        let frame = PluginWindowPlacement.presentationFrame(
            remembered: remembered,
            size: CGSize(width: 520, height: 192),
            screenFrame: secondary,
            visibleFrame: secondaryVisible,
            anchor: .topTrailing(16)
        )

        XCTAssertEqual(frame, CGRect(x: 2824, y: 832, width: 520, height: 192))
    }

    func testRememberedFrameOnTheSameDisplayStaysPut() {
        let remembered = CGRect(x: 2000, y: 700, width: 400, height: 200)

        let frame = PluginWindowPlacement.presentationFrame(
            remembered: remembered,
            size: remembered.size,
            screenFrame: secondary,
            visibleFrame: secondaryVisible,
            anchor: .topTrailing(16)
        )

        XCTAssertEqual(frame, remembered)
    }

    func testRememberedFrameOutsideTheVisibleAreaIsClamped() {
        let remembered = CGRect(x: 1440, y: -100, width: 400, height: 200)

        let frame = PluginWindowPlacement.presentationFrame(
            remembered: remembered,
            size: remembered.size,
            screenFrame: secondary,
            visibleFrame: secondaryVisible,
            anchor: .topTrailing(16)
        )

        XCTAssertEqual(frame, CGRect(x: 1440, y: 40, width: 400, height: 200))
    }

    func testAnchorBelowASecondaryDisplayStatusItemStaysOnThatDisplay() {
        let anchor = CGRect(x: 1450, y: 1040, width: 20, height: 24)

        let frame = PluginWindowPlacement.presentationFrame(
            remembered: nil,
            size: CGSize(width: 360, height: 460),
            screenFrame: secondary,
            visibleFrame: secondaryVisible,
            anchor: .belowAnchor(anchor, gap: 4, margin: 8)
        )

        XCTAssertGreaterThanOrEqual(frame.minX, secondaryVisible.minX)
        XCTAssertLessThan(frame.maxX, secondaryVisible.maxX)
        XCTAssertEqual(frame.minX, secondaryVisible.minX + 8)
        XCTAssertEqual(frame.width, 360)
        XCTAssertEqual(frame.height, 460)
    }

    func testStackedDisplayDoesNotReuseTheLowerDisplayFrame() {
        let lower = CGRect(x: 0, y: 0, width: 1800, height: 1169)
        let upper = CGRect(x: 0, y: 1169, width: 1920, height: 1080)
        let remembered = CGRect(x: 1264, y: 922, width: 520, height: 192)

        let frame = PluginWindowPlacement.presentationFrame(
            remembered: remembered,
            size: remembered.size,
            screenFrame: upper,
            visibleFrame: upper,
            anchor: .topTrailing(16)
        )

        XCTAssertGreaterThanOrEqual(frame.minY, upper.minY)
        XCTAssertEqual(frame.maxX, upper.maxX - 16, accuracy: 0.1)
        XCTAssertFalse(lower.intersects(frame))
    }

    func testMissingMemoryUsesTheRequestedAnchor() {
        let visible = primary

        let frame = PluginWindowPlacement.presentationFrame(
            remembered: nil,
            size: CGSize(width: 460, height: 150),
            screenFrame: primary,
            visibleFrame: visible,
            anchor: .center
        )

        XCTAssertEqual(frame.midX, visible.midX, accuracy: 0.1)
        XCTAssertEqual(frame.midY, visible.midY, accuracy: 0.1)
    }
}
