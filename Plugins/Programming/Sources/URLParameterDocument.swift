import Foundation

struct URLParameterDocument: Hashable, Sendable {
    struct Parameter: Identifiable, Hashable, Sendable {
        var id = UUID()
        var name: String
        var value: String
        var hasEquals: Bool
    }

    var prefix = ""
    var fragment = ""
    var parameters: [Parameter] = []
    var hadQuery = false
    var isAddress = false

    static func parse(_ source: String, form: Bool) throws -> Self {
        try ProgrammingFailure.checkSize(source)
        guard URLCodec.decode(source, mode: .uri) != nil, !source.contains(where: { $0 == "\n" || $0 == "\r" }) else {
            throw ProgrammingFailure.invalidURL
        }
        var result = Self()
        let source = source[...]
        let fragmentIndex = source.firstIndex(of: "#") ?? source.endIndex
        result.fragment = String(source[fragmentIndex...])
        let body = source[..<fragmentIndex]
        let query: Substring
        if body.contains("://") {
            guard let components = URLComponents(string: String(body)), components.scheme != nil,
                  let host = components.host, !host.isEmpty else { throw ProgrammingFailure.invalidURL }
            result.isAddress = true
            if let mark = body.firstIndex(of: "?") {
                result.prefix = String(body[..<mark])
                result.hadQuery = true
                query = body[body.index(after: mark)...]
            } else {
                result.prefix = String(body)
                query = ""
            }
        } else {
            result.hadQuery = body.hasPrefix("?")
            query = result.hadQuery ? body.dropFirst() : body
        }
        if query.isEmpty { return result }
        let mode: URLCodecMode = form ? .form : .component
        for pair in query.split(separator: "&", omittingEmptySubsequences: false) {
            guard result.parameters.count < 1000 else { throw ProgrammingFailure.tooManyResults }
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let name = URLCodec.decode(String(parts[0]), mode: mode),
                  let value = URLCodec.decode(parts.count == 2 ? String(parts[1]) : "", mode: mode) else {
                throw ProgrammingFailure.invalidURL
            }
            result.parameters.append(Parameter(name: name, value: value, hasEquals: parts.count == 2))
        }
        return result
    }

    func rendered(form: Bool) throws -> String {
        guard parameters.count <= 1000 else { throw ProgrammingFailure.tooManyResults }
        let mode: URLCodecMode = form ? .form : .component
        var parts: [String] = [], bytes = 0
        for parameter in parameters {
            try Task.checkCancellation()
            try ProgrammingFailure.checkSize(parameter.name)
            try ProgrammingFailure.checkSize(parameter.value)
            // A value cannot be represented by a bare flag; entering one adds '='.
            let pair = URLCodec.encode(parameter.name, mode: mode) +
                (parameter.hasEquals || !parameter.value.isEmpty ? "=" + URLCodec.encode(parameter.value, mode: mode) : "")
            bytes += pair.utf8.count + 1
            guard bytes <= 6 * 1_048_576 else { throw ProgrammingFailure.tooLarge }
            parts.append(pair)
        }
        let query = parts.joined(separator: "&")
        let mark = (isAddress ? hadQuery || !parameters.isEmpty : hadQuery) ? "?" : ""
        let output = prefix + mark + query + fragment
        try ProgrammingFailure.checkSize(output, maximum: 6 * 1_048_576)
        return output
    }
}
