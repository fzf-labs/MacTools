import XCTest
@testable import ProgrammingPlugin

final class TextBatchProcessorTests: XCTestCase {
    func testNormalizesListsAndPreservesFirstOccurrenceOrder() throws {
        var options = TextBatchProcessor.Options()
        XCTAssertEqual(try TextBatchProcessor.process(" b \r\na\r\nb\r\n\r\n", options: options), "b\na")
        options.sort = .ascending
        options.output = .comma
        XCTAssertEqual(try TextBatchProcessor.process("b\na", options: options), "a, b")
        options.sort = .descending
        XCTAssertEqual(try TextBatchProcessor.process("b\na", options: options), "b, a")
    }

    func testSQLListEscapesQuotesAndAppliesAffixes() throws {
        var options = TextBatchProcessor.Options()
        options.separator = .comma; options.output = .sql; options.prefix = "id:"
        XCTAssertEqual(try TextBatchProcessor.process("O'Brien, 42,O'Brien", options: options), "('id:O''Brien', 'id:42')")
        XCTAssertEqual(try TextBatchProcessor.process("", options: options), "")
    }

    func testCanKeepWhitespaceEmptyItemsAndDuplicates() throws {
        var options = TextBatchProcessor.Options()
        options.trim = false; options.removeEmpty = false; options.unique = false
        XCTAssertEqual(try TextBatchProcessor.process(" a \n\na\na\n", options: options), " a \n\na\na\n")
        XCTAssertThrowsError(try TextBatchProcessor.process(String(repeating: "a", count: 1_048_577), options: options))
    }
}
