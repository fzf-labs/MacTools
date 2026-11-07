import XCTest
@testable import ProgrammingPlugin

final class TimeConverterTests: XCTestCase {
    private let shanghai = TimeZone(identifier: "Asia/Shanghai")!
    private let locale = Locale(identifier: "zh_Hans")

    func testUnixSecondsMatchLocalUTCAndMillisecondForms() throws {
        let outcome = TimeConverter.parse("1794024225", timeZone: shanghai, locale: locale)
        let conversion = try value(outcome)
        XCTAssertEqual(conversion.kind, .unixSeconds)
        XCTAssertEqual(conversion.clockTime, "12:03:45")
        XCTAssertEqual(conversion.localDateTime, "2026-11-07 12:03:45")
        XCTAssertEqual(conversion.localDate, "2026-11-07")
        XCTAssertEqual(conversion.unixSeconds, "1794024225")
        XCTAssertEqual(conversion.unixMilliseconds, "1794024225000")
        XCTAssertEqual(conversion.utcDateTime, "2026-11-07 04:03:45")
        XCTAssertEqual(conversion.iso8601, "2026-11-07T04:03:45Z")
        XCTAssertEqual(conversion.offsetLabel, "UTC+8")
        XCTAssertEqual(conversion.timeZoneName, "中国标准时间")
    }

    func testMillisecondMicrosecondAndISOInputsShareTheInstant() throws {
        let expected = "2026-11-07 12:03:45"
        let inputs: [(String, TimeInputKind)] = [
            ("1794024225000", .unixMilliseconds),
            ("1794024225000000", .unixMicroseconds),
            ("1794024225000000000", .unixNanoseconds),
            ("2026-11-07T04:03:45Z", .iso8601),
            ("2026-11-07T12:03:45+08:00", .iso8601),
            ("2026-11-07 12:03:45", .localDateTime),
            ("2026/11/07 12:03:45", .localDateTime),
            ("0001794024225", .unixSeconds),
        ]
        for (input, kind) in inputs {
            let conversion = try value(TimeConverter.parse(input, timeZone: shanghai, locale: locale))
            XCTAssertEqual(conversion.kind, kind, input)
            XCTAssertEqual(conversion.localDateTime, expected, input)
            XCTAssertEqual(conversion.unixMilliseconds, "1794024225000", input)
        }
    }

    func testDateOnlyUsesTheStartOfTheLocalDay() throws {
        let conversion = try value(TimeConverter.parse("2026-11-07", timeZone: shanghai, locale: locale))
        XCTAssertEqual(conversion.kind, .localDate)
        XCTAssertEqual(conversion.localDateTime, "2026-11-07 00:00:00")
        XCTAssertEqual(conversion.utcDateTime, "2026-11-06 16:00:00")
        XCTAssertEqual(conversion.localDate, "2026-11-07")
    }

    func testFractionalSecondsAndNonHourOffsets() throws {
        let kolkata = try XCTUnwrap(TimeZone(identifier: "Asia/Kolkata"))
        let conversion = try value(TimeConverter.parse("1794024225.5", timeZone: kolkata, locale: locale))
        XCTAssertEqual(conversion.kind, .unixSeconds)
        XCTAssertEqual(conversion.unixSeconds, "1794024225.5")
        XCTAssertEqual(conversion.unixMilliseconds, "1794024225500")
        XCTAssertEqual(conversion.offsetLabel, "UTC+5:30")
        XCTAssertEqual(conversion.localDateTime, "2026-11-07 09:33:45.500")
        XCTAssertEqual(conversion.iso8601, "2026-11-07T04:03:45.500Z")
    }

    func testOffsetFollowsDaylightSaving() throws {
        let newYork = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let winter = try value(TimeConverter.parse("2026-01-15 12:00:00", timeZone: newYork, locale: locale))
        let summer = try value(TimeConverter.parse("2026-07-15 12:00:00", timeZone: newYork, locale: locale))
        XCTAssertEqual(winter.offsetLabel, "UTC-5")
        XCTAssertEqual(winter.utcDateTime, "2026-01-15 17:00:00")
        XCTAssertEqual(summer.offsetLabel, "UTC-4")
        XCTAssertEqual(summer.utcDateTime, "2026-07-15 16:00:00")
    }

    func testBlankAndUnreadableInput() {
        XCTAssertEqual(TimeConverter.parse("  \n"), .empty)
        XCTAssertEqual(TimeConverter.parse("not-a-time", timeZone: shanghai, locale: locale), .invalid)
        XCTAssertEqual(TimeConverter.parse("2026-13-01", timeZone: shanghai, locale: locale), .invalid)
        XCTAssertEqual(TimeConverter.parse("11/07/2026", timeZone: shanghai, locale: locale), .invalid)
    }

    private func value(_ outcome: TimeParseOutcome) throws -> TimeConversion {
        guard case .value(let conversion) = outcome else {
            XCTFail("Expected a parsed time, got \(outcome)")
            throw ParseFailure.unexpected
        }
        return conversion
    }

    private enum ParseFailure: Error {
        case unexpected
    }
}
