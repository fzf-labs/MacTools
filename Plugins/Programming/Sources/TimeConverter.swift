import Foundation

/// How a pasted programming time value was recognized.
enum TimeInputKind: Equatable {
    case unixSeconds
    case unixMilliseconds
    case unixMicroseconds
    case unixNanoseconds
    case iso8601
    case localDateTime
    case localDate
}

/// One instant rendered in the formats a programming time tool copies.
struct TimeConversion: Equatable {
    var date: Date
    var kind: TimeInputKind
    var timeZone: TimeZone
    var clockTime: String
    var localDateTime: String
    var localDate: String
    var unixSeconds: String
    var unixMilliseconds: String
    var utcDateTime: String
    var iso8601: String
    var offsetLabel: String
    var timeZoneName: String
}

enum TimeParseOutcome: Equatable {
    case empty
    case invalid
    case value(TimeConversion)
}

/// Parses timestamps and calendar dates into stable, copyable time formats.
///
/// Whole numbers are classified by significant digit length: 1–10 seconds,
/// 11–13 milliseconds, 14–16 microseconds, and 17–19 nanoseconds. A decimal
/// point always means seconds. Dates without a zone use the supplied time zone.
enum TimeConverter {
    static func parse(
        _ raw: String,
        timeZone: TimeZone = .current,
        locale: Locale = .current
    ) -> TimeParseOutcome {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .empty }
        guard text.count <= 80, let parsed = parseInstant(text, timeZone: timeZone) else {
            return .invalid
        }
        guard let conversion = conversion(from: parsed.date, kind: parsed.kind, timeZone: timeZone, locale: locale) else {
            return .invalid
        }
        return .value(conversion)
    }

    static func currentUnixSeconds(now: Date = .now) -> String {
        String(Int64(now.timeIntervalSince1970))
    }

    private static func parseInstant(_ text: String, timeZone: TimeZone) -> (date: Date, kind: TimeInputKind)? {
        if looksNumeric(text) {
            return parseUnix(text)
        }
        if hasTimeZoneDesignator(text), let date = parseISO(text) {
            return (date, .iso8601)
        }
        let localText = text.replacingOccurrences(of: "T", with: " ")
        return parseLocal(localText, timeZone: timeZone)
    }

    private static func looksNumeric(_ text: String) -> Bool {
        let body = text.hasPrefix("-") ? String(text.dropFirst()) : text
        let pieces = body.split(separator: ".", omittingEmptySubsequences: false)
        guard pieces.count == 1 || pieces.count == 2 else { return false }
        return pieces.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
    }

    private static func parseUnix(_ text: String) -> (date: Date, kind: TimeInputKind)? {
        let negative = text.hasPrefix("-")
        let body = negative ? String(text.dropFirst()) : text
        let pieces = body.split(separator: ".", omittingEmptySubsequences: false)
        guard let whole = pieces.first else { return nil }
        let fraction = pieces.count == 2 ? String(pieces[1]) : nil
        if fraction != nil {
            guard let date = dateFromSeconds(whole: String(whole), fraction: fraction ?? "", negative: negative) else {
                return nil
            }
            return (date, .unixSeconds)
        }

        let significant = whole.drop(while: { $0 == "0" })
        let length = significant.isEmpty ? 1 : significant.count
        guard length <= 19, let magnitude = Int64(significant.isEmpty ? "0" : String(significant)) else {
            return nil
        }
        let signed = negative ? -magnitude : magnitude
        let divisor: Int64
        let kind: TimeInputKind
        switch length {
        case 1...10:
            divisor = 1
            kind = .unixSeconds
        case 11...13:
            divisor = 1_000
            kind = .unixMilliseconds
        case 14...16:
            divisor = 1_000_000
            kind = .unixMicroseconds
        default:
            divisor = 1_000_000_000
            kind = .unixNanoseconds
        }
        guard let date = date(fromScaled: signed, divisor: divisor) else { return nil }
        return (date, kind)
    }

    private static func dateFromSeconds(whole: String, fraction: String, negative: Bool) -> Date? {
        let significant = whole.drop(while: { $0 == "0" })
        guard (significant.isEmpty ? 1 : significant.count) <= 18 else { return nil }
        guard var seconds = Int64(significant.isEmpty ? "0" : String(significant)) else { return nil }
        let digits = String(fraction.prefix(9))
        let padded = digits.padding(toLength: 9, withPad: "0", startingAt: 0)
        guard var nanos = Int64(padded) else { return nil }
        if fraction.count > 9, let next = fraction.dropFirst(9).first, next >= "5" {
            nanos += 1
        }
        if nanos >= 1_000_000_000 {
            let carried = seconds.addingReportingOverflow(1)
            guard !carried.overflow else { return nil }
            seconds = carried.partialValue
            nanos -= 1_000_000_000
        }
        let scaled = seconds.multipliedReportingOverflow(by: 1_000_000_000)
        guard !scaled.overflow else { return nil }
        let total = scaled.partialValue.addingReportingOverflow(nanos)
        guard !total.overflow else { return nil }
        let signed: Int64
        if negative {
            let negated = total.partialValue.multipliedReportingOverflow(by: -1)
            guard !negated.overflow else { return nil }
            signed = negated.partialValue
        } else {
            signed = total.partialValue
        }
        return date(fromScaled: signed, divisor: 1_000_000_000)
    }

    /// ISO 8601 is accepted only when the text names a zone. A bare `T` time is local.
    private static func hasTimeZoneDesignator(_ text: String) -> Bool {
        guard let last = text.last else { return false }
        if last == "Z" || last == "z" { return true }
        return text.suffix(6).range(of: #"^[+-]\d{2}:\d{2}$"#, options: .regularExpression) != nil
            || text.suffix(5).range(of: #"^[+-]\d{4}$"#, options: .regularExpression) != nil
    }

    private static func date(fromScaled value: Int64, divisor: Int64) -> Date? {
        let seconds = value / divisor
        let remainder = value % divisor
        let interval = Double(seconds) + Double(remainder) / Double(divisor)
        guard interval.isFinite else { return nil }
        let date = Date(timeIntervalSince1970: interval)
        guard isRepresentable(date) else { return nil }
        return date
    }

    private static func parseISO(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text), isRepresentable(date) {
            return date
        }
        formatter.formatOptions = [.withInternetDateTime]
        guard let date = formatter.date(from: text), isRepresentable(date) else { return nil }
        return date
    }

    private static func parseLocal(_ text: String, timeZone: TimeZone) -> (date: Date, kind: TimeInputKind)? {
        let formats: [(String, TimeInputKind)] = [
            ("yyyy-MM-dd HH:mm:ss.SSS", .localDateTime),
            ("yyyy-MM-dd HH:mm:ss", .localDateTime),
            ("yyyy-MM-dd HH:mm", .localDateTime),
            ("yyyy/MM/dd HH:mm:ss", .localDateTime),
            ("yyyy/MM/dd HH:mm", .localDateTime),
            ("yyyy-MM-dd", .localDate),
            ("yyyy/MM/dd", .localDate),
        ]
        for (format, kind) in formats {
            let formatter = DateFormatter()
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = timeZone
            formatter.isLenient = false
            formatter.dateFormat = format
            guard let date = formatter.date(from: text), formatter.string(from: date) == text else {
                continue
            }
            guard isRepresentable(date) else { return nil }
            return (date, kind)
        }
        return nil
    }

    private static func isRepresentable(_ date: Date) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let year = calendar.component(.year, from: date)
        return (1...9999).contains(year)
    }

    private static func conversion(
        from date: Date,
        kind: TimeInputKind,
        timeZone: TimeZone,
        locale: Locale
    ) -> TimeConversion? {
        let milliseconds = (date.timeIntervalSince1970 * 1000).rounded()
        guard milliseconds >= Double(Int64.min), milliseconds <= Double(Int64.max) else { return nil }
        let ms = Int64(milliseconds)
        let instant = Date(timeIntervalSince1970: Double(ms) / 1000)
        let fractional = ms % 1000 != 0
        let name = timeZone.localizedName(for: .generic, locale: locale)
            ?? timeZone.localizedName(for: .standard, locale: locale)
            ?? timeZone.identifier
        return TimeConversion(
            date: instant,
            kind: kind,
            timeZone: timeZone,
            clockTime: formatClock(instant, timeZone: timeZone, fractional: fractional),
            localDateTime: formatDateTime(instant, timeZone: timeZone, fractional: fractional),
            localDate: formatDate(instant, timeZone: timeZone),
            unixSeconds: secondsString(ms),
            unixMilliseconds: String(ms),
            utcDateTime: formatDateTime(instant, timeZone: TimeZone(secondsFromGMT: 0) ?? .gmt, fractional: fractional),
            iso8601: formatISO(instant, fractional: fractional),
            offsetLabel: offsetLabel(timeZone: timeZone, date: instant),
            timeZoneName: name
        )
    }

    private static func secondsString(_ milliseconds: Int64) -> String {
        if milliseconds % 1000 == 0 {
            return String(milliseconds / 1000)
        }
        let sign = milliseconds < 0 ? "-" : ""
        let absolute = abs(milliseconds)
        let seconds = absolute / 1000
        var fraction = String(format: "%03d", absolute % 1000)
        while fraction.last == "0" {
            fraction.removeLast()
        }
        return "\(sign)\(seconds).\(fraction)"
    }

    private static func formatDateTime(_ date: Date, timeZone: TimeZone, fractional: Bool) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = fractional ? "yyyy-MM-dd HH:mm:ss.SSS" : "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }

    private static func formatDate(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private static func formatClock(_ date: Date, timeZone: TimeZone, fractional: Bool) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = fractional ? "HH:mm:ss.SSS" : "HH:mm:ss"
        return formatter.string(from: date)
    }

    private static func formatISO(_ date: Date, fractional: Bool) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.formatOptions = fractional
            ? [.withInternetDateTime, .withFractionalSeconds]
            : [.withInternetDateTime]
        return formatter.string(from: date)
    }

    static func offsetLabel(timeZone: TimeZone, date: Date) -> String {
        let seconds = timeZone.secondsFromGMT(for: date)
        if seconds == 0 { return "UTC" }
        let sign = seconds > 0 ? "+" : "-"
        let absolute = abs(seconds)
        let hours = absolute / 3600
        let minutes = (absolute % 3600) / 60
        if minutes == 0 {
            return "UTC\(sign)\(hours)"
        }
        return String(format: "UTC%@%d:%02d", sign, hours, minutes)
    }
}
