import XCTest
@testable import ProgrammingPlugin

final class TextDiffTests: XCTestCase {
    func testEmptySameAndSingleLineChanges() throws {
        XCTAssertEqual(TextDiff.compare("", ""), .empty)
        XCTAssertEqual(TextDiff.compare("a\n", "a"), .same)
        let inserted = try result(TextDiff.compare("a\nc", "a\nb\nc"))
        XCTAssertEqual(inserted.added, 1)
        XCTAssertEqual(inserted.removed, 0)
        XCTAssertEqual(kinds(inserted), [.context, .added, .context])
        XCTAssertEqual(texts(inserted, kind: .added), ["b"])

        let removed = try result(TextDiff.compare("a\nb\nc", "a\nc"))
        XCTAssertEqual(removed.removed, 1)
        XCTAssertEqual(texts(removed, kind: .removed), ["b"])

        let replaced = try result(TextDiff.compare("a\nb\nc", "a\nx\nc"))
        XCTAssertEqual(texts(replaced, kind: .removed), ["b"])
        XCTAssertEqual(texts(replaced, kind: .added), ["x"])
        XCTAssertFalse(replaced.truncated)
    }

    func testLargeUnrelatedInputsStayBounded() throws {
        let left = (0..<801).map(String.init).joined(separator: "\n")
        let right = (1000..<1801).map(String.init).joined(separator: "\n")
        let diff = try result(TextDiff.compare(left, right))
        XCTAssertEqual(diff.removed, 801)
        XCTAssertEqual(diff.added, 801)
        XCTAssertEqual(texts(diff, kind: .removed).first, "0")
        XCTAssertEqual(texts(diff, kind: .added).first, "1000")
    }

    func testRejectsOversizedInput() {
        let oversized = String(repeating: "a", count: TextDiff.maximumBytes + 1)
        XCTAssertEqual(TextDiff.compare(oversized, "a"), .tooLarge)
        XCTAssertEqual(TextDiff.compare("a", oversized), .tooLarge)
    }

    private func result(_ outcome: TextDiffOutcome) throws -> TextDiffResult {
        guard case .value(let result) = outcome else {
            XCTFail("Expected a diff")
            throw CancellationError()
        }
        return result
    }

    private func kinds(_ result: TextDiffResult) -> [TextDiffRow.Kind] {
        result.hunks.flatMap(\.lines).map(\.kind)
    }

    private func texts(_ result: TextDiffResult, kind: TextDiffRow.Kind) -> [String] {
        result.hunks.flatMap(\.lines).filter { $0.kind == kind }.map(\.text)
    }
}
