import AppKit
import XCTest
@testable import MacToolsPluginKit

final class WindowSnapDragStateTests: XCTestCase {
    func testReleaseRecomputesAgainstTheCurrentDisplayAndWindowSize() {
        let originalDisplay = CGRect(x: 0, y: 24, width: 1_600, height: 900)
        let original = WindowSnapGeometry.defaultFrame(
            contentSize: CGSize(width: 540, height: 280), visibleFrame: originalDisplay
        )

        for display in [originalDisplay, originalDisplay.offsetBy(dx: -1_600, dy: 0),
                        originalDisplay.offsetBy(dx: 0, dy: 900)] {
            for width in [360.0, 540, 700] {
                var drag = WindowSnapDragState()
                XCTAssertTrue(drag.resolve(windowFrame: original, visibleFrame: originalDisplay).isFullySnapped)
                let destination = WindowSnapGeometry.defaultFrame(
                    contentSize: CGSize(width: width, height: 280), visibleFrame: display
                )
                let released = drag.resolve(windowFrame: destination, visibleFrame: display)
                XCTAssertTrue(released.isFullySnapped)
                XCTAssertEqual(released.snappedFrame, destination)
            }
        }
    }

    func testHysteresisDoesNotCrossDisplayBoundariesOrNewDrags() {
        let display = CGRect(x: 0, y: 0, width: 1_200, height: 800)
        let centered = WindowSnapGeometry.defaultFrame(contentSize: CGSize(width: 380, height: 240), visibleFrame: display)
        for margin in [21.0, 23, 24] {
            var drag = WindowSnapDragState()
            let insideHysteresis = centered.offsetBy(dx: margin, dy: -margin)
            _ = drag.resolve(windowFrame: centered, visibleFrame: display)
            XCTAssertTrue(drag.resolve(windowFrame: insideHysteresis, visibleFrame: display).isFullySnapped)

            let nextDisplay = display.offsetBy(dx: -1_200, dy: 0)
            let nextFrame = insideHysteresis.offsetBy(dx: -1_200, dy: 0)
            let crossed = drag.resolve(windowFrame: nextFrame, visibleFrame: nextDisplay)
            XCTAssertFalse(crossed.isSnappingX)
            XCTAssertFalse(crossed.isSnappingY)
            XCTAssertEqual(crossed.snappedFrame, nextFrame)

            _ = drag.resolve(windowFrame: centered, visibleFrame: display)
            drag.reset()
            let restarted = drag.resolve(windowFrame: insideHysteresis, visibleFrame: display)
            XCTAssertEqual(restarted.snappedFrame, insideHysteresis)
        }
    }

    func testButtonHandoffAndBounceRequireAStableRelease() {
        for earlierPolls in [0, 1, 4] {
            for nonLeftMask in [0, 2, 8] {
                var release = WindowSnapDragRelease()
                for tick in 0..<earlierPolls {
                    XCTAssertFalse(release.observe(buttons: nonLeftMask, elapsed: .milliseconds(tick * 20)))
                }
                XCTAssertFalse(release.observe(buttons: nonLeftMask, elapsed: .milliseconds(120)))
                XCTAssertFalse(release.observe(buttons: nonLeftMask | 1, elapsed: .milliseconds(136)))
                XCTAssertFalse(release.observe(buttons: nonLeftMask, elapsed: .milliseconds(152)))
                XCTAssertTrue(release.observe(buttons: nonLeftMask, elapsed: .milliseconds(168)))
            }
        }
    }

    func testGuideReuseMatchesAFullCalculationThroughScaleAndSnapChanges() {
        let insets = NSEdgeInsets(top: 12, left: 10, bottom: 4, right: 20)
        var drag = WindowSnapDragState(referenceInsets: insets)
        let originalDisplay = CGRect(x: 0, y: 24, width: 1_440, height: 840)
        let distances = [50.0, 21, 20, 23, 26, 14, -18, -25]
        for display in [originalDisplay, originalDisplay.offsetBy(dx: -1_440, dy: 0)] {
            var previousX = false
            var previousY = false
            for size in [CGSize(width: 400, height: 280), CGSize(width: 560, height: 420)] {
                let center = WindowSnapGeometry.defaultFrame(contentSize: size, visibleFrame: display)
                for (index, x) in distances.enumerated() {
                    let frame = center.offsetBy(dx: x, dy: distances[distances.count - index - 1])
                    let expected = WindowSnapGeometry.calculate(
                        proposedFrame: frame, contentSize: size, visibleFrame: display, referenceInsets: insets,
                        currentlySnappingX: previousX, currentlySnappingY: previousY
                    )
                    XCTAssertEqual(drag.resolve(windowFrame: frame, visibleFrame: display), expected)
                    XCTAssertEqual(drag.resolve(windowFrame: frame, visibleFrame: display), expected)
                    previousX = expected.isSnappingX
                    previousY = expected.isSnappingY
                }
            }
        }
    }
}
