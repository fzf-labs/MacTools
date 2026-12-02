import Foundation

struct SavedPrompt: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var title: String
    var body: String
    var isFavorite = false
    var editedAt = Date.now
    var usedAt: Date?
    var usageScore: Double?

    private static let usageHalfLife: TimeInterval = 30 * 24 * 60 * 60

    var summary: String {
        String(body.prefix(240)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    mutating func recordUse(at date: Date) {
        usageScore = decayedUsageScore(at: date) + 1
        usedAt = date
    }

    func decayedUsageScore(at date: Date) -> Double {
        guard let usageScore, usageScore > 0, let usedAt else { return 0 }
        let elapsed = max(0, date.timeIntervalSince(usedAt))
        return usageScore * pow(0.5, elapsed / Self.usageHalfLife)
    }

    static func search(
        _ prompts: [Self], query: String, locale: Locale, usageScores: [UUID: Double]
    ) -> [Self] {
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
            let lhsScore = usageScores[lhs.prompt.id, default: 0]
            let rhsScore = usageScores[rhs.prompt.id, default: 0]
            if lhsScore != rhsScore { return lhsScore > rhsScore }
            let lhsDate = lhs.prompt.editedAt
            let rhsDate = rhs.prompt.editedAt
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
    enum StorageError: Error, Equatable {
        case directoryUnavailable
        case unreadable
        case invalid
    }

    static let maximumBytes = 20 * 1024 * 1024
    static let maximumCount = 20_000
    private static let importMaximumBytes = 5 * 1024 * 1024

    private struct Document: Codable {
        var version = 1
        var prompts: [SavedPrompt]
    }

    private let file: URL?

    init(directory: URL?) {
        file = directory?.appendingPathComponent("prompts.json")
    }

    func load(examples: [SavedPrompt]) throws -> [SavedPrompt] {
        guard let data = try contents() else {
            try save(examples)
            return examples
        }
        do {
            return try Self.prompts(from: data, maximumBytes: Self.maximumBytes)
        } catch {
            throw StorageError.invalid
        }
    }

    func save(_ prompts: [SavedPrompt]) throws {
        guard let file else { throw StorageError.directoryUnavailable }
        let directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Self.exportData(prompts).write(to: file, options: .atomic)
    }

    /// Moves a damaged library aside and saves an empty one. The moved file keeps its bytes.
    func quarantineAndStartEmpty() throws -> [SavedPrompt] {
        try quarantineIfPresent()
        try save([])
        return []
    }

    func prompts(at url: URL) throws -> [SavedPrompt] {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw StorageError.unreadable
        }
        return try Self.prompts(from: data, maximumBytes: Self.importMaximumBytes)
    }

    func quarantineIfPresent() throws {
        guard let file else { throw StorageError.directoryUnavailable }
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        let directory = file.deletingLastPathComponent()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        var destination = directory.appendingPathComponent("prompts-unreadable-\(stamp).json")
        var suffix = 2
        while FileManager.default.fileExists(atPath: destination.path) {
            destination = directory.appendingPathComponent("prompts-unreadable-\(stamp)-\(suffix).json")
            suffix += 1
        }
        try FileManager.default.moveItem(at: file, to: destination)
    }

    static func exportData(_ prompts: [SavedPrompt]) throws -> Data {
        try JSONEncoder().encode(Document(prompts: prompts))
    }

    static func prompts(from data: Data, maximumBytes: Int = importMaximumBytes) throws -> [SavedPrompt] {
        guard data.count <= maximumBytes else { throw StorageError.invalid }
        let document: Document
        do {
            document = try JSONDecoder().decode(Document.self, from: data)
        } catch {
            throw StorageError.invalid
        }
        guard document.version == 1,
              document.prompts.count <= maximumCount,
              Set(document.prompts.map(\.id)).count == document.prompts.count else {
            throw StorageError.invalid
        }
        return document.prompts
    }

    static func merging(existing: [SavedPrompt], imported: [SavedPrompt]) -> (prompts: [SavedPrompt], changed: Int)? {
        var prompts = existing
        var indexByID = Dictionary(uniqueKeysWithValues: prompts.enumerated().map { ($1.id, $0) })
        var changed = 0
        for prompt in imported {
            if let index = indexByID[prompt.id] {
                guard prompts[index] != prompt else { continue }
                prompts[index] = prompt
            } else {
                indexByID[prompt.id] = prompts.count
                prompts.append(prompt)
            }
            changed += 1
        }
        guard prompts.count <= maximumCount else { return nil }
        return (prompts, changed)
    }

    static func copiedTitle(_ title: String, suffix: String, taken: Set<String>) -> String {
        let base = "\(title) \(suffix)"
        if !taken.contains(base) { return base }
        var index = 2
        while taken.contains("\(base) \(index)") { index += 1 }
        return "\(base) \(index)"
    }

    private func contents() throws -> Data? {
        guard let file else { throw StorageError.directoryUnavailable }
        do {
            return try Data(contentsOf: file)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        } catch {
            throw StorageError.unreadable
        }
    }
}
