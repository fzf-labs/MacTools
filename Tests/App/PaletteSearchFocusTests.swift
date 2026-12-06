import AppKit
import XCTest
@testable import MacTools

@MainActor
final class PaletteSearchFocusTests: XCTestCase {
    func testAnAbandonedFieldCannotBlockTheReplacementForTheSameRequest() async {
        let claimed = expectation(description: "Replacement gains focus")
        let replacement = NSTextField()
        let focus = PaletteSearchFocus { field in
            XCTAssertTrue(field === replacement)
            claimed.fulfill()
            return true
        }

        var abandoned: NSTextField? = NSTextField()
        focus.request(abandoned!, id: 7)
        abandoned = nil
        focus.request(replacement, id: 7)
        await fulfillment(of: [claimed], timeout: 1)
    }

    func testSupersededFocusClaimCannotFinishTheReplacementRequest() async {
        let claimed = expectation(description: "Newer field gains focus")
        let first = NSTextField()
        let second = NSTextField()
        weak var coordinator: PaletteSearchFocus?
        let focus = PaletteSearchFocus { field in
            if field === first {
                coordinator?.request(second, id: 2)
            } else {
                XCTAssertTrue(field === second)
                claimed.fulfill()
            }
            return true
        }
        coordinator = focus

        focus.request(first, id: 1)
        await fulfillment(of: [claimed], timeout: 1)
    }
}
