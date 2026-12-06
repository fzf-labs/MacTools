import AppKit
import XCTest
@testable import ScreenshotPlugin

@MainActor
final class CaptureOverlayPanelTests: XCTestCase {
    func testClosingAndHidingACompletedOverlayReleaseTheFrozenFrameAndCallbacks() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8,
                                            bytesPerRow: 8, space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(bitmap.makeImage())

        for close in [false, true] {
            let view = CaptureOverlayView(frame: NSRect(origin: .zero, size: screen.frame.size))
            let panel = CaptureOverlayPanel(screen: screen, view: view)
            view.cgImage = image
            view.onPointerActivity = {}
            view.onSelectionClaim = {}
            if close { panel.close() } else { panel.dismiss() }

            XCTAssertNil(view.cgImage)
            XCTAssertNil(view.onPointerActivity)
            XCTAssertNil(view.onSelectionClaim)
            XCTAssertFalse(panel.isVisible)
        }
    }
}
