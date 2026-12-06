import XCTest
@testable import ScreenshotPlugin

@MainActor
final class CaptureOverlayCursorTests: XCTestCase {
    func testSuspendingResumingAndDismissingPreserveTheUnderlyingCursor() {
        for cycles in 0...3 {
            for repetitions in 1...4 {
                var cursor = CaptureOverlayCursor()
                var cursorStack = ["underlying"]
                cursor.release { cursorStack.removeLast() }
                for _ in 0...cycles {
                    for _ in 0..<repetitions { cursor.acquire { cursorStack.append("capture") } }
                    XCTAssertEqual(cursorStack, ["underlying", "capture"])
                    for _ in 0..<repetitions { cursor.release { cursorStack.removeLast() } }
                    XCTAssertEqual(cursorStack, ["underlying"])
                }
            }
        }
    }
}
