import XCTest
@testable import MacTools

@MainActor
final class MenuBarAutoHideControllerTests: XCTestCase {
    func testControllerWritesBothComponentsForEveryMode() throws {
        for mode in MenuBarAutoHideMode.allCases {
            var desktop = false
            var fullScreenVisible = false
            let controller = MenuBarAutoHideController(access: .init(
                readDesktopAutoHide: { desktop },
                readVisibleInFullScreen: { fullScreenVisible },
                writeDesktopAutoHide: { desktop = $0 },
                writeVisibleInFullScreen: { fullScreenVisible = $0 }
            ))
            try controller.setMode(mode)
            XCTAssertEqual(try controller.read(), mode)
        }
    }

    func testControllerRestoresBothComponentsAfterPartialFailure() {
        var desktop = true
        var fullScreenVisible = true
        var shouldFailDesktopWrite = true
        let controller = MenuBarAutoHideController(access: .init(
            readDesktopAutoHide: { desktop },
            readVisibleInFullScreen: { fullScreenVisible },
            writeDesktopAutoHide: {
                if shouldFailDesktopWrite {
                    shouldFailDesktopWrite = false
                    throw NSError(domain: "test", code: 1)
                }
                desktop = $0
            },
            writeVisibleInFullScreen: { fullScreenVisible = $0 }
        ))
        XCTAssertThrowsError(try controller.setMode(.always))
        XCTAssertEqual(try controller.read(), .desktopOnly)
    }

    func testAutomationDenialRestoresFullScreenVisibilityAndPreservesTheError() {
        let denied = NSError(domain: NSOSStatusErrorDomain, code: -1743)
        var fullScreenVisible = true
        let controller = MenuBarAutoHideController(access: .init(
            readDesktopAutoHide: { false },
            readVisibleInFullScreen: { fullScreenVisible },
            writeDesktopAutoHide: { _ in throw denied },
            writeVisibleInFullScreen: { fullScreenVisible = $0 }
        ))

        XCTAssertThrowsError(try controller.setMode(.always)) { error in
            guard case let MenuBarAutoHideError.updateFailed(restored, cause) = error else {
                return XCTFail("Expected the menu bar update to fail")
            }
            XCTAssertTrue(restored)
            XCTAssertEqual(cause as? NSError, denied)
        }
        XCTAssertEqual(try controller.read(), .never)
    }
}
