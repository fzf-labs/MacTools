import Foundation

struct RegexCapture: Equatable, Sendable {
    let index: Int
    let text: String?
}

struct RegexHit: Equatable, Identifiable, Sendable {
    let id: Int
    let text: String
    let captures: [RegexCapture]
}

struct RegexEvaluation: Equatable, Sendable {
    let hits: [RegexHit]
    let truncated: Bool
    let replacement: String?
}

enum RegexOutcome: Equatable, Sendable {
    case emptyPattern
    case emptySubject
    case tooLarge
    case invalidPattern
    case value(RegexEvaluation)
}

struct RegexRequest: Equatable, Sendable {
    var pattern: String
    var subject: String
    var replacement: String?
    var caseInsensitive = false
    var dotMatchesLineSeparators = false
}

enum RegexTester {
    static let maximumSubjectBytes = 65_536
    static let maximumPatternBytes = 4_096
    static let maximumMatches = 100

    static func evaluate(_ request: RegexRequest) -> RegexOutcome {
        guard !request.pattern.isEmpty else { return .emptyPattern }
        guard request.pattern.utf8.count <= maximumPatternBytes else { return .invalidPattern }
        guard !request.subject.isEmpty else { return .emptySubject }
        guard request.subject.utf8.count <= maximumSubjectBytes else { return .tooLarge }

        var options: NSRegularExpression.Options = []
        if request.caseInsensitive { options.insert(.caseInsensitive) }
        if request.dotMatchesLineSeparators { options.insert(.dotMatchesLineSeparators) }
        let expression: NSRegularExpression
        do {
            expression = try NSRegularExpression(pattern: request.pattern, options: options)
        } catch {
            return .invalidPattern
        }

        let subject = request.subject as NSString
        let full = NSRange(location: 0, length: subject.length)
        var hits: [RegexHit] = []
        var truncated = false
        expression.enumerateMatches(in: request.subject, range: full) { result, _, stop in
            guard let result else { return }
            if hits.count >= maximumMatches {
                truncated = true
                stop.pointee = true
                return
            }
            var captures: [RegexCapture] = []
            if result.numberOfRanges > 1 {
                for index in 1..<result.numberOfRanges {
                    let range = result.range(at: index)
                    let text = range.location == NSNotFound ? nil : subject.substring(with: range)
                    captures.append(RegexCapture(index: index, text: text))
                }
            }
            hits.append(RegexHit(id: hits.count, text: subject.substring(with: result.range), captures: captures))
        }

        let replacement: String?
        if let template = request.replacement, !truncated {
            replacement = expression.stringByReplacingMatches(
                in: request.subject,
                range: full,
                withTemplate: template
            )
        } else {
            replacement = nil
        }
        return .value(RegexEvaluation(hits: hits, truncated: truncated, replacement: replacement))
    }
}
