import Foundation

struct SavedPrompt: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var title: String
    var body: String
    var isFavorite = false
    var editedAt = Date.now
    var usedAt: Date?

    var summary: String {
        String(body.prefix(240)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func search(_ prompts: [Self], query: String, locale: Locale) -> [Self] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        return prompts.compactMap { prompt -> (prompt: Self, rank: Int)? in
            if query.isEmpty || prompt.title.range(of: query, options: options, locale: locale) != nil {
                return (prompt, 0)
            }
            if prompt.body.range(of: query, options: options, locale: locale) != nil { return (prompt, 1) }
            return nil
        }.sorted { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            if lhs.prompt.isFavorite != rhs.prompt.isFavorite { return lhs.prompt.isFavorite }
            let lhsDate = lhs.prompt.usedAt ?? lhs.prompt.editedAt
            let rhsDate = rhs.prompt.usedAt ?? rhs.prompt.editedAt
            if lhsDate != rhsDate { return lhsDate > rhsDate }
            return lhs.prompt.id.uuidString < rhs.prompt.id.uuidString
        }.map(\.prompt)
    }
}

struct PromptTemplate {
    private let placeholder = /\{\{([\p{L}\p{N}_][\p{L}\p{M}\p{N}_ ]*)\}\}/

    let body: String
    let fields: [String]

    init(_ body: String) {
        self.body = body
        var seen = Set<String>()
        fields = body.matches(of: placeholder).compactMap { match in
            let name = Self.name(match.output.1)
            return seen.insert(name).inserted ? name : nil
        }
    }

    func render(_ values: [String: String]) -> String {
        body.replacing(placeholder) { match in
            values[Self.name(match.output.1)] ?? String(match.output.0)
        }
    }

    private static func name(_ value: Substring) -> String {
        value.trimmingCharacters(in: .whitespaces)
    }
}

actor PromptLibrary {
    enum StorageError: Error {
        case directoryUnavailable
        case invalidLibrary
    }

    private struct Document: Codable {
        var version = 1
        var prompts: [SavedPrompt]
    }

    private let file: URL?

    init(directory: URL?) {
        file = directory?.appendingPathComponent("prompts.json")
    }

    func load(examples: [SavedPrompt]) throws -> [SavedPrompt] {
        guard let file else { throw StorageError.directoryUnavailable }
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            try save(examples)
            return examples
        }
        let document = try JSONDecoder().decode(Document.self, from: data)
        guard document.version == 1, Set(document.prompts.map(\.id)).count == document.prompts.count else {
            throw StorageError.invalidLibrary
        }
        return document.prompts
    }

    func save(_ prompts: [SavedPrompt]) throws {
        guard let file else { throw StorageError.directoryUnavailable }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(Document(prompts: prompts)).write(to: file, options: .atomic)
    }
}
