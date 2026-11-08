import XCTest
@testable import ProgrammingPlugin

final class ProgrammingComputationTests: XCTestCase {
    @MainActor
    func testPublishesOnlyCompletedResultsAndClearsOutputOnFailure() async {
        let computation = ProgrammingComputation()
        await computation.update(id: "first") { "ready" }
        XCTAssertEqual(computation.completedID, AnyHashable("first"))
        XCTAssertEqual(computation.output, "ready")
        await computation.update(id: "invalid") { throw ProgrammingFailure.invalidEscape }
        XCTAssertEqual(computation.completedID, AnyHashable("invalid"))
        XCTAssertEqual(computation.failure, .invalidEscape)
        XCTAssertEqual(computation.output, "")
    }

    @MainActor
    func testCancelledWorkCannotReplaceTheLatestOutput() async {
        let computation = ProgrammingComputation()
        let old = Task { await computation.update(id: "old") { "obsolete" } }
        old.cancel()
        await computation.update(id: "new") { "latest" }
        await old.value
        XCTAssertEqual(computation.completedID, AnyHashable("new"))
        XCTAssertEqual(computation.output, "latest")
        XCTAssertNil(computation.failure)
    }
}
