import Foundation

enum TextBatchProcessor {
    enum Separator: String, CaseIterable, Sendable { case lines, comma, tab }
    enum Sort: String, CaseIterable, Sendable { case none, ascending, descending }
    enum Output: String, CaseIterable, Sendable { case lines, comma, sql }

    struct Options: Hashable, Sendable {
        var separator: Separator = .lines
        var trim = true
        var removeEmpty = true
        var unique = true
        var sort: Sort = .none
        var output: Output = .lines
        var prefix = ""
        var suffix = ""
    }

    static func process(_ input: String, options: Options) throws -> String {
        try ProgrammingFailure.checkSize(input)
        try ProgrammingFailure.checkSize(options.prefix)
        try ProgrammingFailure.checkSize(options.suffix)
        guard !input.isEmpty else { return "" }
        let normalized = input.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let separator = switch options.separator { case .lines: "\n"; case .comma: ","; case .tab: "\t" }
        var seen = Set<Data>()
        var lines: [String] = []
        for (index, part) in normalized.components(separatedBy: separator).enumerated() {
            if index.isMultiple(of: 1024) { try Task.checkCancellation() }
            let value = options.trim ? part.trimmingCharacters(in: .whitespaces) : part
            if options.removeEmpty && value.isEmpty { continue }
            if options.unique && !seen.insert(Data(value.utf8)).inserted { continue }
            lines.append(value)
        }
        if options.sort != .none {
            lines.sort { options.sort == .ascending ? $0.utf8.lexicographicallyPrecedes($1.utf8) : $1.utf8.lexicographicallyPrecedes($0.utf8) }
        }
        guard !lines.isEmpty else { return "" }
        var output = options.output == .sql ? "(" : ""
        var outputBytes = output.utf8.count
        for (index, line) in lines.enumerated() {
            if index.isMultiple(of: 1024) { try Task.checkCancellation() }
            let separator = index > 0 ? (options.output == .lines ? "\n" : ", ") : ""
            let value = options.prefix + line + options.suffix
            let rendered = options.output == .sql ? "'" + value.replacingOccurrences(of: "'", with: "''") + "'" : value
            outputBytes += separator.utf8.count + rendered.utf8.count
            guard outputBytes <= 5 * 1_048_576 else { throw ProgrammingFailure.tooLarge }
            output += separator + rendered
        }
        if options.output == .sql { output += ")" }
        try ProgrammingFailure.checkSize(output, maximum: 5 * 1_048_576)
        return output
    }
}
