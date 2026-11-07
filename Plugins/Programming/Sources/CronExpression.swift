import Foundation

/// Outcome of parsing a pasted Cron expression.
enum CronParseOutcome: Equatable {
    case empty
    case invalid(CronParseFailure)
    case value(CronExplanation)
}

enum CronParseFailure: Equatable {
    case malformed
    case unsupported
}

/// One human-readable field chip shown under the summary.
struct CronFieldDisplay: Equatable, Identifiable {
    var id: String { kind.rawValue }
    var kind: CronFieldKind
    var raw: String
    var detail: String
}

enum CronFieldKind: String, Equatable {
    case second
    case minute
    case hour
    case dayOfMonth
    case month
    case dayOfWeek
}

/// A parsed Cron schedule with a plain-language summary and upcoming fires.
struct CronExplanation: Equatable {
    var expression: String
    var fieldCount: Int
    var summary: String
    var fields: [CronFieldDisplay]
    var nextRuns: [Date]
    var timeZone: TimeZone
}

/// Parses 5-field Unix Cron and optional leading-seconds 6-field expressions.
///
/// Supported tokens: `*`, `?` (as any), lists, ranges, and steps. Month and
/// weekday names are accepted. Quartz-only markers (`L`, `W`, `#`, years) are
/// rejected with a clear failure. When both day-of-month and day-of-week are
/// constrained, a run matches if either field matches (Vixie Cron).
enum CronExpression {
    static let nextRunLimit = 8
    private static let searchHorizonYears = 4

    static func parse(
        _ raw: String,
        now: Date = .now,
        timeZone: TimeZone = .current,
        locale: Locale = .current
    ) -> CronParseOutcome {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .empty }
        guard text.count <= 120 else { return .invalid(.malformed) }
        let flattened = text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
        let tokens = flattened.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let schedule = Schedule.parse(tokens) else {
            if tokens.count >= 7 || tokens.contains(where: isUnsupportedToken) {
                return .invalid(.unsupported)
            }
            return .invalid(.malformed)
        }
        let language = SummaryLanguage(locale: locale)
        let summary = summarize(schedule, language: language)
        let fields = fieldDisplays(schedule, language: language)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let nextRuns = schedule.nextDates(after: now, count: nextRunLimit, calendar: calendar)
        return .value(
            CronExplanation(
                expression: tokens.joined(separator: " "),
                fieldCount: schedule.fieldCount,
                summary: summary,
                fields: fields,
                nextRuns: nextRuns,
                timeZone: timeZone
            )
        )
    }

    static let presets: [(expression: String, summaryKey: String, summaryDefault: String)] = [
        ("*/5 * * * *", "cron.preset.every5m", "每 5 分钟"),
        ("0 * * * *", "cron.preset.hourly", "每小时"),
        ("0 9 * * *", "cron.preset.daily9", "每天 09:00"),
        ("0 9 * * 1-5", "cron.preset.weekdays9", "工作日 09:00"),
        ("0 0 * * 0", "cron.preset.sunday", "每周日 00:00"),
        ("0 0 1 * *", "cron.preset.monthly", "每月 1 日"),
        ("0 0 1 1 *", "cron.preset.yearly", "每年 1 月 1 日"),
        ("30 8 * * 1-5", "cron.preset.weekdayMorning", "工作日 08:30"),
    ]

    // MARK: - Schedule

    fileprivate struct Schedule: Equatable {
        var seconds: Field
        var minutes: Field
        var hours: Field
        var daysOfMonth: Field
        var months: Field
        var daysOfWeek: Field
        var includesSeconds: Bool

        var fieldCount: Int { includesSeconds ? 6 : 5 }

        static func parse(_ tokens: [String]) -> Schedule? {
            let fields: [String]
            let includesSeconds: Bool
            switch tokens.count {
            case 5:
                fields = ["0"] + tokens
                includesSeconds = false
            case 6:
                fields = tokens
                includesSeconds = true
            default:
                return nil
            }
            guard !fields.contains(where: isUnsupportedToken) else { return nil }
            guard
                let seconds = Field.parse(fields[0], kind: .second),
                let minutes = Field.parse(fields[1], kind: .minute),
                let hours = Field.parse(fields[2], kind: .hour),
                let daysOfMonth = Field.parse(fields[3], kind: .dayOfMonth),
                let months = Field.parse(fields[4], kind: .month),
                let daysOfWeek = Field.parse(fields[5], kind: .dayOfWeek)
            else {
                return nil
            }
            return Schedule(
                seconds: seconds,
                minutes: minutes,
                hours: hours,
                daysOfMonth: daysOfMonth,
                months: months,
                daysOfWeek: daysOfWeek,
                includesSeconds: includesSeconds
            )
        }

        func nextDates(after date: Date, count: Int, calendar: Calendar) -> [Date] {
            guard count > 0 else { return [] }
            guard let horizon = calendar.date(byAdding: .year, value: CronExpression.searchHorizonYears, to: date) else {
                return []
            }
            var results: [Date] = []
            var dayStart = calendar.startOfDay(for: date)
            // Include the current day so late fires after `date` are still found.
            while dayStart <= horizon, results.count < count {
                if matchesDay(dayStart, calendar: calendar) {
                    appendMatches(
                        on: dayStart,
                        after: date,
                        calendar: calendar,
                        into: &results,
                        limit: count
                    )
                }
                guard let nextDay = calendar.date(byAdding: .day, value: 1, to: dayStart) else { break }
                dayStart = nextDay
            }
            return results
        }

        private func matchesDay(_ dayStart: Date, calendar: Calendar) -> Bool {
            let month = calendar.component(.month, from: dayStart)
            guard months.contains(month) else { return false }
            let day = calendar.component(.day, from: dayStart)
            let weekday = calendar.component(.weekday, from: dayStart) // 1=Sunday ... 7=Saturday
            let cronWeekday = weekday - 1 // 0=Sunday
            let domMatch = daysOfMonth.contains(day)
            let dowMatch = daysOfWeek.contains(cronWeekday) || (cronWeekday == 0 && daysOfWeek.contains(7))
            if daysOfMonth.isAny || daysOfWeek.isAny {
                // Unrestricted side acts as wildcard; both any → every day.
                if daysOfMonth.isAny && daysOfWeek.isAny { return true }
                if daysOfMonth.isAny { return dowMatch }
                return domMatch
            }
            // Vixie: either field may match when both are constrained.
            return domMatch || dowMatch
        }

        private func appendMatches(
            on dayStart: Date,
            after date: Date,
            calendar: Calendar,
            into results: inout [Date],
            limit: Int
        ) {
            let secondValues = includesSeconds ? seconds.sortedValues : [0]
            for hour in hours.sortedValues {
                for minute in minutes.sortedValues {
                    for second in secondValues {
                        var components = calendar.dateComponents([.year, .month, .day], from: dayStart)
                        components.hour = hour
                        components.minute = minute
                        components.second = second
                        components.nanosecond = 0
                        guard let candidate = calendar.date(from: components) else { continue }
                        // Calendar normalizes nonexistent wall times during a DST jump.
                        // Only report instants whose wall time still matches the schedule.
                        let resolved = calendar.dateComponents([.hour, .minute, .second], from: candidate)
                        guard calendar.isDate(candidate, inSameDayAs: dayStart),
                              resolved.hour == hour, resolved.minute == minute, resolved.second == second
                        else { continue }
                        guard candidate > date else { continue }
                        results.append(candidate)
                        if results.count >= limit { return }
                    }
                }
            }
        }
    }

    fileprivate struct Field: Equatable {
        var values: Set<Int>
        var raw: String
        var isAny: Bool

        var sortedValues: [Int] { values.sorted() }

        func contains(_ value: Int) -> Bool { values.contains(value) }

        static func parse(_ raw: String, kind: CronFieldKind) -> Field? {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let bounds = kind.bounds
            if trimmed == "*" || trimmed == "?" {
                return Field(values: Set(bounds), raw: trimmed, isAny: true)
            }
            var values = Set<Int>()
            for piece in trimmed.split(separator: ",", omittingEmptySubsequences: false) {
                guard let part = parsePart(String(piece), kind: kind, bounds: bounds) else {
                    return nil
                }
                values.formUnion(part)
            }
            guard !values.isEmpty, values.isSubset(of: Set(bounds)) else { return nil }
            return Field(values: values, raw: trimmed, isAny: values.count == bounds.count)
        }

        private static func parsePart(_ text: String, kind: CronFieldKind, bounds: ClosedRange<Int>) -> Set<Int>? {
            let stepSplit = text.split(separator: "/", omittingEmptySubsequences: false)
            guard stepSplit.count == 1 || stepSplit.count == 2 else { return nil }
            let step: Int
            if stepSplit.count == 2 {
                guard let value = Int(stepSplit[1]), value > 0 else { return nil }
                step = value
            } else {
                step = 1
            }
            let base = String(stepSplit[0])
            let range: ClosedRange<Int>
            if base == "*" || base == "?" {
                range = bounds
            } else if base.contains("-") {
                let ends = base.split(separator: "-", omittingEmptySubsequences: false)
                guard ends.count == 2,
                      let lower = resolve(String(ends[0]), kind: kind),
                      let upper = resolve(String(ends[1]), kind: kind),
                      lower <= upper,
                      bounds.contains(lower),
                      bounds.contains(upper)
                else {
                    return nil
                }
                range = lower...upper
            } else {
                guard let value = resolve(base, kind: kind), bounds.contains(value) else { return nil }
                if stepSplit.count == 1 {
                    return [value]
                }
                // `n/step` means n, n+step, ... within the field bounds (common cron extension).
                range = value...bounds.upperBound
            }
            var values = Set<Int>()
            var cursor = range.lowerBound
            while cursor <= range.upperBound {
                values.insert(cursor)
                guard step <= range.upperBound - cursor else { break }
                cursor += step
            }
            return values
        }

        private static func resolve(_ text: String, kind: CronFieldKind) -> Int? {
            if let number = Int(text) { return number }
            let upper = text.uppercased()
            switch kind {
            case .month:
                return monthNames[upper]
            case .dayOfWeek:
                return weekdayNames[upper]
            default:
                return nil
            }
        }
    }

    // MARK: - Summary

    private enum SummaryLanguage {
        case english
        case simplifiedChinese
        case traditionalChinese

        init(locale: Locale) {
            let code = locale.language.languageCode?.identifier ?? "en"
            switch code {
            case "zh":
                if locale.language.script?.identifier == "Hant" {
                    self = .traditionalChinese
                } else {
                    self = .simplifiedChinese
                }
            default:
                self = .english
            }
        }
    }

    private static func summarize(_ schedule: Schedule, language: SummaryLanguage) -> String {
        if let special = specialSummary(schedule, language: language) {
            return special
        }
        return fallbackSummary(schedule, language: language)
    }

    private static func specialSummary(_ schedule: Schedule, language: SummaryLanguage) -> String? {
        let everyDay = schedule.daysOfMonth.isAny && schedule.daysOfWeek.isAny && schedule.months.isAny
        // Treat a schedule as minute-grained when seconds are omitted or fixed at 0.
        let secondsZero = !schedule.includesSeconds || schedule.seconds.values == Set([0])

        if schedule.includesSeconds,
           everyDay,
           schedule.hours.isAny,
           schedule.minutes.isAny,
           schedule.seconds.isAny
        {
            return phrase(language, en: "Every second", zh: "每秒", zhHant: "每秒")
        }

        if schedule.includesSeconds,
           everyDay,
           schedule.hours.isAny,
           schedule.minutes.isAny,
           let step = soleStep(schedule.seconds, within: 0...59)
        {
            return phrase(
                language,
                en: "Every \(step) seconds",
                zh: "每 \(step) 秒",
                zhHant: "每 \(step) 秒"
            )
        }

        if everyDay && schedule.hours.isAny && schedule.minutes.isAny && secondsZero {
            return phrase(language, en: "Every minute", zh: "每分钟", zhHant: "每分鐘")
        }

        if everyDay && schedule.hours.isAny,
           let step = soleStep(schedule.minutes, within: 0...59),
           secondsZero
        {
            return phrase(
                language,
                en: "Every \(step) minutes",
                zh: "每 \(step) 分钟",
                zhHant: "每 \(step) 分鐘"
            )
        }

        if everyDay && schedule.hours.isAny,
           schedule.minutes.values.count == 1,
           let minute = schedule.minutes.values.first,
           secondsZero
        {
            return phrase(
                language,
                en: "Every hour at minute \(pad2(minute))",
                zh: "每小时的 \(pad2(minute)) 分",
                zhHant: "每小時的 \(pad2(minute)) 分"
            )
        }

        if schedule.hours.values.count == 1,
           schedule.minutes.values.count == 1,
           let hour = schedule.hours.values.first,
           let minute = schedule.minutes.values.first,
           secondsZero
        {
            let clock = "\(pad2(hour)):\(pad2(minute))"
            if everyDay {
                return phrase(language, en: "Every day at \(clock)", zh: "每天 \(clock)", zhHant: "每天 \(clock)")
            }
            if schedule.months.isAny, schedule.daysOfMonth.isAny, schedule.daysOfWeek.values == Set([1, 2, 3, 4, 5]) {
                return phrase(
                    language,
                    en: "Weekdays at \(clock)",
                    zh: "工作日 \(clock)",
                    zhHant: "工作日 \(clock)"
                )
            }
            if schedule.months.isAny,
               schedule.daysOfMonth.isAny,
               schedule.daysOfWeek.values == Set([0, 6]) || schedule.daysOfWeek.values == Set([0, 6, 7])
            {
                return phrase(
                    language,
                    en: "Weekends at \(clock)",
                    zh: "周末 \(clock)",
                    zhHant: "週末 \(clock)"
                )
            }
            if schedule.months.isAny, schedule.daysOfMonth.isAny, schedule.daysOfWeek.values.count == 1,
               let dow = schedule.daysOfWeek.values.first
            {
                let day = weekdayLabel(dow, language: language)
                return phrase(
                    language,
                    en: "Every \(day) at \(clock)",
                    zh: "每\(day) \(clock)",
                    zhHant: "每\(day) \(clock)"
                )
            }
            if schedule.months.isAny, schedule.daysOfWeek.isAny, schedule.daysOfMonth.values.count == 1,
               let day = schedule.daysOfMonth.values.first
            {
                return phrase(
                    language,
                    en: "Day \(day) of every month at \(clock)",
                    zh: "每月 \(day) 日 \(clock)",
                    zhHant: "每月 \(day) 日 \(clock)"
                )
            }
            if schedule.daysOfWeek.isAny,
               schedule.daysOfMonth.values.count == 1,
               let day = schedule.daysOfMonth.values.first,
               schedule.months.values.count == 1,
               let month = schedule.months.values.first
            {
                return phrase(
                    language,
                    en: "Every \(monthLabel(month, language: language)) \(day) at \(clock)",
                    zh: "每年 \(month) 月 \(day) 日 \(clock)",
                    zhHant: "每年 \(month) 月 \(day) 日 \(clock)"
                )
            }
        }

        return nil
    }

    private static func fallbackSummary(_ schedule: Schedule, language: SummaryLanguage) -> String {
        var parts: [String] = []
        if schedule.includesSeconds {
            parts.append(describeField(schedule.seconds, kind: .second, language: language))
        }
        parts.append(describeField(schedule.minutes, kind: .minute, language: language))
        parts.append(describeField(schedule.hours, kind: .hour, language: language))
        parts.append(describeField(schedule.daysOfMonth, kind: .dayOfMonth, language: language))
        parts.append(describeField(schedule.months, kind: .month, language: language))
        parts.append(describeField(schedule.daysOfWeek, kind: .dayOfWeek, language: language))
        let separator = language == .english ? "; " : "；"
        return parts.joined(separator: separator)
    }

    private static func fieldDisplays(_ schedule: Schedule, language: SummaryLanguage) -> [CronFieldDisplay] {
        var rows: [CronFieldDisplay] = []
        if schedule.includesSeconds {
            rows.append(
                CronFieldDisplay(
                    kind: .second,
                    raw: schedule.seconds.raw,
                    detail: describeField(schedule.seconds, kind: .second, language: language)
                )
            )
        }
        rows.append(contentsOf: [
            CronFieldDisplay(
                kind: .minute,
                raw: schedule.minutes.raw,
                detail: describeField(schedule.minutes, kind: .minute, language: language)
            ),
            CronFieldDisplay(
                kind: .hour,
                raw: schedule.hours.raw,
                detail: describeField(schedule.hours, kind: .hour, language: language)
            ),
            CronFieldDisplay(
                kind: .dayOfMonth,
                raw: schedule.daysOfMonth.raw,
                detail: describeField(schedule.daysOfMonth, kind: .dayOfMonth, language: language)
            ),
            CronFieldDisplay(
                kind: .month,
                raw: schedule.months.raw,
                detail: describeField(schedule.months, kind: .month, language: language)
            ),
            CronFieldDisplay(
                kind: .dayOfWeek,
                raw: schedule.daysOfWeek.raw,
                detail: describeField(schedule.daysOfWeek, kind: .dayOfWeek, language: language)
            ),
        ])
        return rows
    }

    private static func describeField(_ field: Field, kind: CronFieldKind, language: SummaryLanguage) -> String {
        if field.isAny || field.raw == "?" {
            switch kind {
            case .second: return phrase(language, en: "every second", zh: "每秒", zhHant: "每秒")
            case .minute: return phrase(language, en: "every minute", zh: "每分钟", zhHant: "每分鐘")
            case .hour: return phrase(language, en: "every hour", zh: "每小时", zhHant: "每小時")
            case .dayOfMonth: return phrase(language, en: "every day", zh: "每天", zhHant: "每天")
            case .month: return phrase(language, en: "every month", zh: "每月", zhHant: "每月")
            case .dayOfWeek: return phrase(language, en: "any weekday", zh: "任意星期", zhHant: "任意星期")
            }
        }
        if let step = soleStep(field, within: kind.bounds) {
            switch kind {
            case .second:
                return phrase(language, en: "every \(step)s", zh: "每 \(step) 秒", zhHant: "每 \(step) 秒")
            case .minute:
                return phrase(language, en: "every \(step)m", zh: "每 \(step) 分钟", zhHant: "每 \(step) 分鐘")
            case .hour:
                return phrase(language, en: "every \(step)h", zh: "每 \(step) 小时", zhHant: "每 \(step) 小時")
            case .dayOfMonth:
                return phrase(language, en: "every \(step) days", zh: "每 \(step) 天", zhHant: "每 \(step) 天")
            case .month:
                return phrase(language, en: "every \(step) months", zh: "每 \(step) 个月", zhHant: "每 \(step) 個月")
            case .dayOfWeek:
                return phrase(language, en: "every \(step) weekdays", zh: "每 \(step) 个星期值", zhHant: "每 \(step) 個星期值")
            }
        }
        let list = field.sortedValues.map { value -> String in
            switch kind {
            case .month: return monthLabel(value, language: language)
            case .dayOfWeek: return weekdayLabel(value, language: language)
            case .hour, .minute, .second: return pad2(value)
            case .dayOfMonth: return String(value)
            }
        }
        let joined = list.joined(separator: language == .english ? ", " : "、")
        switch kind {
        case .second: return phrase(language, en: "second \(joined)", zh: "第 \(joined) 秒", zhHant: "第 \(joined) 秒")
        case .minute: return phrase(language, en: "minute \(joined)", zh: "第 \(joined) 分", zhHant: "第 \(joined) 分")
        case .hour: return phrase(language, en: "hour \(joined)", zh: "\(joined) 时", zhHant: "\(joined) 時")
        case .dayOfMonth: return phrase(language, en: "day \(joined)", zh: "\(joined) 日", zhHant: "\(joined) 日")
        case .month: return phrase(language, en: joined, zh: joined, zhHant: joined)
        case .dayOfWeek: return phrase(language, en: joined, zh: joined, zhHant: joined)
        }
    }

    private static func soleStep(_ field: Field, within bounds: ClosedRange<Int>) -> Int? {
        guard !field.isAny, field.raw.contains("/") else { return nil }
        let values = field.sortedValues
        guard let first = values.first, values.count >= 2 else { return nil }
        let step = values[1] - first
        guard step > 0 else { return nil }
        // Accept classic `*/n` covering the full span, or `n/step` from an origin.
        let expected = stride(from: first, through: bounds.upperBound, by: step).map { $0 }
        guard values == expected || values == Array(stride(from: bounds.lowerBound, through: bounds.upperBound, by: step)) else {
            return nil
        }
        return step
    }

    private static func phrase(_ language: SummaryLanguage, en: String, zh: String, zhHant: String) -> String {
        switch language {
        case .english: return en
        case .simplifiedChinese: return zh
        case .traditionalChinese: return zhHant
        }
    }

    private static func pad2(_ value: Int) -> String {
        String(format: "%02d", value)
    }

    private static func weekdayLabel(_ value: Int, language: SummaryLanguage) -> String {
        let normalized = value == 7 ? 0 : value
        let en = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        let zh = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        let zhHant = ["週日", "週一", "週二", "週三", "週四", "週五", "週六"]
        guard (0...6).contains(normalized) else { return String(value) }
        switch language {
        case .english: return en[normalized]
        case .simplifiedChinese: return zh[normalized]
        case .traditionalChinese: return zhHant[normalized]
        }
    }

    private static func monthLabel(_ value: Int, language: SummaryLanguage) -> String {
        let en = [
            "January", "February", "March", "April", "May", "June",
            "July", "August", "September", "October", "November", "December",
        ]
        guard (1...12).contains(value) else { return String(value) }
        switch language {
        case .english: return en[value - 1]
        case .simplifiedChinese, .traditionalChinese: return "\(value) 月"
        }
    }

    private static let monthNames: [String: Int] = [
        "JAN": 1, "FEB": 2, "MAR": 3, "APR": 4, "MAY": 5, "JUN": 6,
        "JUL": 7, "AUG": 8, "SEP": 9, "OCT": 10, "NOV": 11, "DEC": 12,
    ]

    private static let weekdayNames: [String: Int] = [
        "SUN": 0, "MON": 1, "TUE": 2, "WED": 3, "THU": 4, "FRI": 5, "SAT": 6,
    ]

    private static func isUnsupportedToken(_ token: String) -> Bool {
        if token.hasPrefix("@") || token.contains("#") { return true }
        // Quartz day specials such as `L`, `LW`, `15W`, or `1L` — not month names like `JUL`.
        let upper = token.uppercased()
        return upper.range(of: #"^(\d*L|LW|\d+W)$"#, options: .regularExpression) != nil
    }
}

private extension CronFieldKind {
    var bounds: ClosedRange<Int> {
        switch self {
        case .second, .minute: return 0...59
        case .hour: return 0...23
        case .dayOfMonth: return 1...31
        case .month: return 1...12
        case .dayOfWeek: return 0...7
        }
    }
}
