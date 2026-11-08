import XCTest
@testable import ProgrammingPlugin

final class SQLFormatterTests: XCTestCase {
    func testFormatsQueriesWithoutChangingTokensOrLiterals() throws {
        let cases: [(SQLFormatter.Dialect, String)] = [
            (.mysql, "select a,b,count(*) from `users` left join t on t.id=users.id where a='from where' and b>=2 order by a;"),
            (.mysql, "SELECT 1e-3, _utf8'hi', x'FF', 'it\\'s' /* keep */ FROM t # note\nWHERE id IN (1,2);"),
            (.postgresql, "WITH x AS (select id from t) select x.id::text, $1, E'it\\'s', $$from; 'test'$$ from x -- note\nwhere id->>'name'='x';"),
            (.postgresql, "select $tag$begin; (from)$tag$, B'0101', U&'d\\0061t' /* outer /* nested */ done */ from t;"),
            (.postgresql, "select 'a'\n'b';"),
        ]
        for (dialect, source) in cases {
            let formatted = try SQLFormatter.format(source, dialect: dialect)
            XCTAssertEqual(try SQLFormatter.tokenize(formatted, dialect: dialect).map(\.text), try SQLFormatter.tokenize(source, dialect: dialect).map(\.text), source)
            XCTAssertEqual(try SQLFormatter.format(formatted, dialect: dialect), formatted)
        }
        XCTAssertTrue(try SQLFormatter.format("select a from t where b=1", dialect: .mysql).contains("\nfrom"))
    }

    func testCommentsCannotConsumeFollowingStatements() throws {
        let output = try SQLFormatter.format("select 1 -- comment\nfrom t; select 2;", dialect: .postgresql)
        XCTAssertTrue(output.contains("-- comment\n"))
        let literals = try SQLFormatter.tokenize(SQLFormatter.format("select 'a'\n'b';", dialect: .postgresql), dialect: .postgresql)
        XCTAssertTrue(literals[2].newlineBefore)
    }

    func testRejectsUnclosedTokensAndUnbalancedParentheses() {
        for source in ["select 'oops", "select /*oops", "select (1", "select 1)", "select $tag$oops"] {
            XCTAssertThrowsError(try SQLFormatter.format(source, dialect: .postgresql), source)
        }
        XCTAssertThrowsError(try SQLFormatter.format(String(repeating: "a", count: 1_048_577), dialect: .mysql))
    }
}
