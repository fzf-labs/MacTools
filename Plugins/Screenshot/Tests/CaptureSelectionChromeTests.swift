import AppKit
import XCTest
@testable import ScreenshotPlugin

@MainActor
final class CaptureSelectionChromeTests: XCTestCase {
    func testHandlesKeepTheirIdentityAndFollowSelectionAfterClear() throws {
        let chrome = CaptureSelectionChrome(parent: CALayer())
        let bounds = CGRect(x: 0, y: 0, width: 900, height: 700)
        let selections = [CGRect(x: 60, y: 70, width: 250, height: 150),
                          CGRect(x: 390, y: 97, width: 270, height: 112),
                          CGRect(x: 102.25, y: 131.75, width: 400.5, height: 197.25)]
        var handles: [ObjectIdentifier]?
        for selection in selections {
            chrome.update(bounds: bounds, selection: selection, radius: 0, shadowSize: 0,
                          shadowColor: .clear, scale: 2, showsHandles: true)
            let layer = try XCTUnwrap(chrome.root.sublayers?.last)
            let dots = try XCTUnwrap(layer.sublayers)
            let current = dots.map(ObjectIdentifier.init)
            XCTAssertEqual(current, handles ?? current)
            XCTAssertEqual(dots.map(\.position), CaptureSelectionHandles.points(for: selection))
            XCTAssertFalse(layer.isHidden)
            handles = current
            chrome.clear()
            XCTAssertTrue(layer.isHidden)
        }
    }
}
