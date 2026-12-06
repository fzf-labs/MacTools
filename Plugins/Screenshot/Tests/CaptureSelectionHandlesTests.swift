import AppKit
import XCTest
@testable import ScreenshotPlugin

final class CaptureSelectionHandlesTests: XCTestCase {
    func testHitOrderPreservesClosestEdgeToleranceAndOverlappingHandles() {
        for rect in [NSRect(x: -44, y: 23, width: 20, height: 30),
                     NSRect(x: 50.5, y: -80.25, width: 6, height: 9),
                     NSRect(x: 1, y: 40, width: 300, height: 150)] {
            let centers = CaptureSelectionHandles.points(for: rect)
            for center in centers {
                for dx in [-9.5, -8, -6, 0, 6, 8, 9.5] {
                    for dy in [-9.5, -8, -6, 0, 6, 8, 9.5] {
                        let point = NSPoint(x: center.x + dx, y: center.y + dy)
                        let expected = centers.firstIndex { hypot($0.x - point.x, $0.y - point.y) <= 8 }
                        XCTAssertEqual(CaptureSelectionHandles.index(at: point, in: rect), expected)
                    }
                }
            }
        }
    }

    func testResizingKeepsOppositeEdgesWhenThePointerCrossesThem() {
        let rect = NSRect(x: 30, y: -15, width: 20, height: 30)
        let centers = CaptureSelectionHandles.points(for: rect)
        for (index, center) in centers.enumerated() {
            for dx in [-65.0, 9, 80] {
                for dy in [-70.0, -14, 90] {
                    let moved = CaptureSelectionHandles.resized(rect, handle: index, dx: dx, dy: dy)
                    if center.x == rect.midX {
                        XCTAssertEqual(moved.minX, rect.minX)
                        XCTAssertEqual(moved.maxX, rect.maxX)
                    } else {
                        let fixedEdge = center.x == rect.minX ? rect.maxX : rect.minX
                        XCTAssertEqual(Set([moved.minX, moved.maxX]), Set([fixedEdge, center.x + dx]))
                    }
                    if center.y == rect.midY {
                        XCTAssertEqual(moved.minY, rect.minY)
                        XCTAssertEqual(moved.maxY, rect.maxY)
                    } else {
                        let fixedEdge = center.y == rect.minY ? rect.maxY : rect.minY
                        XCTAssertEqual(Set([moved.minY, moved.maxY]), Set([fixedEdge, center.y + dy]))
                    }
                }
            }
        }
    }
}
