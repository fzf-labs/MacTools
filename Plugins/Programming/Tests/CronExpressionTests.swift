import XCTest
@testable import ProgrammingPlugin

final class CronExpressionTests: XCTestCase {
    private let shanghai = TimeZone(identifier: "Asia/Shanghai")!
    private let zh = Locale(identifier: "zh_Hans")
    private let en = Locale(identifier: "en_US")

    func testWeekdayMorningSummaryAndNextRuns() throws {
        // Saturday 2026-11-07 12:00 Asia/Shanghai → next is Monday 08:30.
        let now = date("2026-11-07 12:00:00")
        let outcome = CronExpression.parse(
            "30 8 * * 1-5",
            now: now,
            timeZone: shanghai,
            locale: zh
        )
        let explanation = try value(outcome)
        XCTAssertEqual(explanation.summary, "工作日 08:30")
        XCTAssertEqual(explanation.fieldCount, 5)
        XCTAssertEqual(explanation.expression, "30 8 * * 1-5")
        XCTAssertEqual(explanation.nextRuns.count, CronExpression.nextRunLimit)
        XCTAssertEqual(format(explanation.nextRuns[0]), "2026-11-09 08:30:00")
        XCTAssertEqual(format(explanation.nextRuns[1]), "2026-11-10 08:30:00")
    }

    func testFiveFieldAliasesAndEnglishSummary() throws {
        let now = date("2026-11-07 12:00:00")
        let everyFive = try value(
            CronExpression.parse("*/5 * * * *", now: now, timeZone: shanghai, locale: zh)
        )
        XCTAssertEqual(everyFive.summary, "每 5 分钟")
        XCTAssertEqual(format(everyFive.nextRuns[0]), "2026-11-07 12:05:00")

        let daily = try value(
            CronExpression.parse("0 9 * * *", now: now, timeZone: shanghai, locale: en)
        )
        XCTAssertEqual(daily.summary, "Every day at 09:00")
        XCTAssertEqual(format(daily.nextRuns[0]), "2026-11-08 09:00:00")
    }

    func testSixFieldSecondsAndNamedTokens() throws {
        let now = date("2026-11-07 12:00:00")
        let everyTenSeconds = try value(
            CronExpression.parse("*/10 * * * * *", now: now, timeZone: shanghai, locale: zh)
        )
        XCTAssertEqual(everyTenSeconds.fieldCount, 6)
        XCTAssertEqual(everyTenSeconds.summary, "每 10 秒")
        XCTAssertEqual(format(everyTenSeconds.nextRuns[0]), "2026-11-07 12:00:10")

        let named = try value(
            CronExpression.parse("0 0 1 JAN MON", now: now, timeZone: shanghai, locale: en)
        )
        XCTAssertFalse(named.nextRuns.isEmpty)
        // First Monday on/after Jan 1 that matches day-of-month OR weekday (Vixie).
        XCTAssertEqual(named.fields.map(\.raw), ["0", "0", "1", "JAN", "MON"])
    }

    func testVixieOrBetweenDayOfMonthAndWeekday() throws {
        let now = date("2026-11-01 00:00:00") // Sunday
        // Fires on the 1st or on Mondays.
        let explanation = try value(
            CronExpression.parse("0 12 1 * 1", now: now, timeZone: shanghai, locale: zh)
        )
        let stamps = explanation.nextRuns.prefix(3).map(format)
        XCTAssertEqual(stamps[0], "2026-11-01 12:00:00") // 1st
        XCTAssertEqual(stamps[1], "2026-11-02 12:00:00") // Monday
        XCTAssertEqual(stamps[2], "2026-11-09 12:00:00") // Monday
        XCTAssertTrue(explanation.nextRuns.contains(date("2026-12-01 12:00:00")))
    }

    func testBlankMalformedAndUnsupported() {
        XCTAssertEqual(CronExpression.parse("  \n"), .empty)
        XCTAssertEqual(
            CronExpression.parse("not cron", timeZone: shanghai, locale: zh),
            .invalid(.malformed)
        )
        XCTAssertEqual(
            CronExpression.parse("0 0 1W * *", timeZone: shanghai, locale: zh),
            .invalid(.unsupported)
        )
        XCTAssertEqual(
            CronExpression.parse("0 0 1 * * * 2026", timeZone: shanghai, locale: zh),
            .invalid(.unsupported)
        )
        XCTAssertEqual(
            CronExpression.parse("@daily", timeZone: shanghai, locale: zh),
            .invalid(.unsupported)
        )
        // July must still parse — "JUL" contains "L" but is a month name.
        let july = CronExpression.parse("0 0 1 JUL *", timeZone: shanghai, locale: en)
        guard case .value = july else {
            return XCTFail("JUL month name should parse")
        }
    }

    func testImpossibleScheduleReportsNoRuns() throws {
        let explanation = try value(
            CronExpression.parse(
                "0 0 31 2 *",
                now: date("2026-11-07 12:00:00"),
                timeZone: shanghai,
                locale: zh
            )
        )
        XCTAssertTrue(explanation.nextRuns.isEmpty)
    }

    func testExtremeStepsAndEmptyListMembers() throws {
        let explanation = try value(CronExpression.parse(
            "0 0 1/\(Int.max) * *",
            now: date("2026-11-07 12:00:00"),
            timeZone: shanghai,
            locale: en
        ))
        XCTAssertEqual(format(try XCTUnwrap(explanation.nextRuns.first)), "2026-12-01 00:00:00")
        for expression in [",0 * * * *", "0, * * * *", "0,,1 * * * *"] {
            XCTAssertEqual(CronExpression.parse(expression), .invalid(.malformed))
        }
    }

    func testNonexistentDaylightSavingTimeIsSkipped() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let formatter = ISO8601DateFormatter()
        let now = try XCTUnwrap(formatter.date(from: "2026-03-08T05:00:00Z"))
        let explanation = try value(CronExpression.parse("30 2 * * *", now: now, timeZone: zone, locale: en))
        XCTAssertEqual(explanation.nextRuns.first, formatter.date(from: "2026-03-09T06:30:00Z"))
    }

    private func value(_ outcome: CronParseOutcome) throws -> CronExplanation {
        guard case .value(let explanation) = outcome else {
            XCTFail("Expected a parsed cron, got \(outcome)")
            throw ParseFailure.unexpected
        }
        return explanation
    }

    private func date(_ text: String) -> Date {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = shanghai
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.date(from: text)!
    }

    private func format(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = shanghai
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }

    private enum ParseFailure: Error {
        case unexpected
    }
}
