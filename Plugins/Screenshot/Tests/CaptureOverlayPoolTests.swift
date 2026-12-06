import AppKit
import XCTest
@testable import ScreenshotPlugin

@MainActor
final class CaptureOverlayPoolTests: XCTestCase {
    func testInactiveSpaceOnlyReplacesAffectedDisplayUntilTopologyChanges() throws {
        for count in [1, 2, 4] {
            for inactive in 0..<count {
                var displays = (1...count).map { display(id: CGDirectDisplayID($0)) }
                let pool = CaptureOverlayPool<Surface>(snapshot: {
                    (displays, displays.map { display in
                        .init(id: display.id, makeWindow: { Surface() })
                    })
                })
                pool.prepare()
                let original = try displays.map { try XCTUnwrap(pool.window(for: $0)) }
                original[inactive].isOnActiveSpace = false
                pool.prepare()
                let second = try displays.map { try XCTUnwrap(pool.window(for: $0)) }
                for index in original.indices {
                    XCTAssertEqual(second[index] === original[index], index != inactive)
                    XCTAssertEqual(original[index].dismissals, index == inactive ? 1 : 0)
                    XCTAssertEqual(original[index].closures, index == inactive ? 1 : 0)
                }

                displays[0] = display(id: displays[0].id, scale: 2)
                pool.prepare()
                let third = try displays.map { try XCTUnwrap(pool.window(for: $0)) }
                for index in second.indices {
                    XCTAssertFalse(third[index] === second[index])
                    XCTAssertEqual(second[index].dismissals, 1)
                    XCTAssertEqual(second[index].closures, 1)
                }
                pool.release()
                pool.release()
                XCTAssertTrue(third.allSatisfy { $0.dismissals == 1 && $0.closures == 1 })
                XCTAssertTrue(displays.allSatisfy { pool.window(for: $0) == nil })
            }
        }
    }

    private func display(id: CGDirectDisplayID, scale: CGFloat = 1) -> CaptureDisplay {
        let frame = CGRect(x: CGFloat(id) * 100, y: 0, width: 100, height: 100)
        return CaptureDisplay(id: id, frame: frame, captureRect: frame, scale: scale)
    }

    private final class Surface: CaptureOverlaySurface {
        var isOnActiveSpace = true
        private(set) var dismissals = 0
        private(set) var closures = 0

        func dismiss() { dismissals += 1 }
        func close() { closures += 1 }
    }
}
