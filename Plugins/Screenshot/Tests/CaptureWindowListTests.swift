import AppKit
import XCTest
@testable import ScreenshotPlugin

final class CaptureWindowListTests: XCTestCase {
    func testWindowClippingPreservesGlobalCoordinatesAndFrontToBackOrder() throws {
        for origin in [CGPoint(x: -800, y: 0), CGPoint(x: 800, y: -600), CGPoint(x: 0, y: 600)] {
            let displayFrame = CGRect(origin: origin, size: CGSize(width: 800, height: 600))
            let display = CaptureDisplay(id: 1, frame: displayFrame, captureRect: displayFrame, scale: 2)
            let front = CGRect(x: origin.x - 80, y: origin.y + 20, width: 180, height: 70)
            let back = CGRect(x: origin.x + 50, y: origin.y + 10, width: 90, height: 150)
            let offscreen = CGRect(x: origin.x + 850, y: origin.y, width: 100, height: 100)
            let windows = [front, back, offscreen].enumerated().map {
                metadata(for: $0.element, id: UInt32($0.offset + 1), primaryHeight: 600)
            }
            let candidates = CaptureWindowList.frames(from: windows, primaryHeight: 600, scope: .selection)
            XCTAssertEqual(candidates.compactMap(\.id), [1, 2, 3])
            let visible = candidates.compactMap { $0.localFrame(on: display) }
            XCTAssertEqual(visible, [front, back].map {
                $0.intersection(displayFrame).offsetBy(dx: -origin.x, dy: -origin.y)
            })
        }
    }

    func testRecordingOnlyKeepsVisibleOrdinaryWindowsFromOtherProcesses() {
        let frame = CGRect(x: 100, y: 100, width: 200, height: 150)
        let windows = [
            metadata(for: frame, id: 1, primaryHeight: 600, pid: 12),
            metadata(for: frame, id: 2, primaryHeight: 600, pid: 13),
            metadata(for: frame, id: 3, primaryHeight: 600, pid: 13, layer: Int(CGWindowLevelForKey(.floatingWindow))),
            metadata(for: frame, id: 4, primaryHeight: 600, pid: 13, alpha: 0),
            metadata(for: CGRect(x: 10, y: 10, width: 1, height: 150), id: 5, primaryHeight: 600, pid: 13),
            metadata(for: frame, id: 6, primaryHeight: 600, pid: 14),
        ]
        XCTAssertEqual(CaptureWindowList.frames(from: windows, primaryHeight: 600, scope: .recording(excluding: 12))
            .compactMap(\.id), [2, 6])
        XCTAssertEqual(CaptureWindowList.frames(from: windows, primaryHeight: 600, scope: .selection)
            .compactMap(\.id), [1, 2, 3, 6])
    }

    func testNonfiniteWindowBoundsCannotMaskAFiniteWindow() {
        let ordinary = CGRect(x: 100, y: 40, width: 200, height: 80)
        let unbounded = CGRect(x: 25, y: 40, width: CGFloat.infinity, height: 80)
        let windows = [metadata(for: unbounded, id: 1, primaryHeight: 600),
                       metadata(for: ordinary, id: 2, primaryHeight: 600)]
        for scope in [CaptureWindowList.Scope.selection, .recording(excluding: -1)] {
            let candidates = CaptureWindowList.frames(from: windows, primaryHeight: 600, scope: scope)
            XCTAssertEqual(candidates.compactMap(\.id), [2])
            XCTAssertEqual(candidates.first?.frame, ordinary)
        }
    }

    private func metadata(for frame: CGRect, id: UInt32, primaryHeight: CGFloat,
                          pid: Int32 = 2, layer: Int = 0, alpha: Double = 1) -> [String: Any] {
        let quartz = CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
        return [
            kCGWindowBounds as String: quartz.dictionaryRepresentation,
            kCGWindowNumber as String: NSNumber(value: id),
            kCGWindowOwnerPID as String: NSNumber(value: pid),
            kCGWindowLayer as String: layer,
            kCGWindowAlpha as String: alpha,
        ]
    }
}
