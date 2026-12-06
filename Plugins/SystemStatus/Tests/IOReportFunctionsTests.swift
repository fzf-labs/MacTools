import XCTest
@testable import SystemStatusPlugin

final class IOReportFunctionsTests: XCTestCase {
    func testChannelTraversalSkipsMalformedElementsWithoutDroppingValidChannels() {
        let malformed: [Any] = [NSNull(), "invalid", NSNumber(value: 42), ["invalid"]]
        let first = ["name": "DIE_0_CPU Energy"]
        let second = ["name": "DIE_1_CPU Energy"]

        for element: Any in [NSNull(), "invalid", NSNumber(value: 42), ["invalid": true]] {
            let invalid: [String: Any] = ["IOReportChannels": element]
            XCTAssertFalse(IOReportFunctions.visitChannels(in: invalid as CFDictionary) { _ in
                XCTFail("Only arrays contain channels")
            })
        }

        for offset in 0...malformed.count {
            var elements = malformed
            elements.insert(contentsOf: [first, second], at: offset)
            let report = ["IOReportChannels": elements]
            var visited: [String] = []
            XCTAssertTrue(IOReportFunctions.visitChannels(in: report as CFDictionary) { channel in
                if let name = (channel as NSDictionary)["name"] as? String { visited.append(name) }
            })
            XCTAssertEqual(visited, ["DIE_0_CPU Energy", "DIE_1_CPU Energy"])
        }
    }
}
