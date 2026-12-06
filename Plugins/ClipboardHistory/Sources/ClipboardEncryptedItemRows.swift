import CryptoKit
import Foundation
import SQLite3

enum ClipboardItemTable: String, Codable, CaseIterable, Sendable {
    case items, saved_items

    var metadataEnvelope: ClipboardRowEnvelope { self == .items ? .historyMetadata : .savedMetadata }
    var payloadEnvelope: ClipboardRowEnvelope { self == .items ? .historyPayload : .savedPayload }
    var identityMismatch: ClipboardHistoryStoreError { self == .items ? .authenticationFailed : .invalidEnvelope }

    var createSQL: String {
        "CREATE TABLE IF NOT EXISTS \(rawValue) (id TEXT PRIMARY KEY NOT NULL, metadata BLOB NOT NULL, payload BLOB NOT NULL)"
    }
}

struct ClipboardRowEnvelope: Sendable {
    static let historyMetadata = Self("MTHM1")
    static let historyPayload = Self("MTHP1")
    static let savedMetadata = Self("MTSM1")
    static let savedPayload = Self("MTSP1")
    static let sequentialSession = Self("MTQS1")
    static let missingReference = Self("MTBF1")

    private let magic: Data

    private init(_ magic: String) { self.magic = Data(magic.utf8) }

    func seal(_ plaintext: Data, key: SymmetricKey, id: String) throws -> Data {
        let sealed = try AES.GCM.seal(plaintext, using: key, authenticating: Data(id.utf8))
        guard let combined = sealed.combined else { throw ClipboardHistoryStoreError.invalidEnvelope }
        return magic + combined
    }

    func open(
        _ stored: Data, key: SymmetricKey, id: String,
        malformedCiphertext: ClipboardHistoryStoreError = .invalidEnvelope
    ) throws -> Data {
        guard stored.starts(with: magic) else { throw ClipboardHistoryStoreError.invalidEnvelope }
        let sealed: AES.GCM.SealedBox
        do { sealed = try AES.GCM.SealedBox(combined: stored.dropFirst(magic.count)) }
        catch { throw malformedCiphertext }
        do { return try AES.GCM.open(sealed, using: key, authenticating: Data(id.utf8)) }
        catch { throw ClipboardHistoryStoreError.authenticationFailed }
    }
}

protocol ClipboardStoredMetadata: Codable {
    var id: UUID { get }
}

/// Operations on an already-open store connection. The caller owns serialization and commits.
struct ClipboardEncryptedItemRows {
    enum Write { case insert, update, upsert }

    private struct Queries {
        let allMetadata: String
        let metadata: String
        let payload: String
        let contains: String
        let insert: String
        let update: String
        let upsert: String
        let updateMetadata: String
        let delete: String

        init(_ table: ClipboardItemTable) {
            let name = table.rawValue
            allMetadata = "SELECT id, metadata FROM \(name)"
            metadata = "SELECT metadata FROM \(name) WHERE id = ?1"
            payload = "SELECT payload FROM \(name) WHERE id = ?1"
            contains = "SELECT 1 FROM \(name) WHERE id = ?1 LIMIT 1"
            insert = "INSERT INTO \(name) (id, metadata, payload) VALUES (?1, ?2, ?3)"
            update = "UPDATE \(name) SET metadata = ?2, payload = ?3 WHERE id = ?1"
            upsert = insert + " ON CONFLICT(id) DO UPDATE SET metadata = excluded.metadata, payload = excluded.payload"
            updateMetadata = "UPDATE \(name) SET metadata = ?2 WHERE id = ?1"
            delete = "DELETE FROM \(name) WHERE id = ?1"
        }
    }

    private static let historyQueries = Queries(.items)
    private static let savedQueries = Queries(.saved_items)
    private let database: ClipboardStoreDatabase
    private let key: SymmetricKey
    private let table: ClipboardItemTable
    private let queries: Queries
    private let encoder = JSONEncoder()

    init(database: ClipboardStoreDatabase, key: SymmetricKey, table: ClipboardItemTable) {
        self.database = database
        self.key = key
        self.table = table
        queries = table == .items ? Self.historyQueries : Self.savedQueries
    }

    func all<Metadata: ClipboardStoredMetadata, Item>(
        _ type: Metadata.Type, transform: (Metadata) -> Item
    ) throws -> (ordered: [Item], byID: [UUID: Item]) {
        let statement = try database.prepareStatement(queries.allMetadata)
        defer { sqlite3_finalize(statement) }
        let decoder = JSONDecoder()
        var items: [Item] = []
        var indexed: [UUID: Item] = [:]
        var result = sqlite3_step(statement)
        while result == SQLITE_ROW {
            guard let text = sqlite3_column_text(statement, 0), let id = UUID(uuidString: String(cString: text)),
                  indexed[id] == nil else { throw ClipboardHistoryStoreError.invalidEnvelope }
            let data = try database.columnData(statement, index: 1)
            let item = transform(try decodeMetadata(type, data: data, for: id, decoder: decoder))
            indexed[id] = item
            items.append(item)
            result = sqlite3_step(statement)
        }
        guard result == SQLITE_DONE else { throw database.error }
        return (items, indexed)
    }

    func metadata<Metadata: ClipboardStoredMetadata>(_ type: Metadata.Type, for id: UUID) throws -> Metadata? {
        guard let encrypted = try readColumn(queries.metadata, for: id) else { return nil }
        return try decodeMetadata(type, data: encrypted, for: id, decoder: JSONDecoder())
    }

    private func decodeMetadata<Metadata: ClipboardStoredMetadata>(
        _ type: Metadata.Type, data: Data, for id: UUID, decoder: JSONDecoder
    ) throws -> Metadata {
        let decoded = try table.metadataEnvelope.open(data, key: key, id: id.uuidString,
                                                       malformedCiphertext: malformedCiphertext)
        let metadata: Metadata
        do { metadata = try decoder.decode(type, from: decoded) }
        catch { throw ClipboardHistoryStoreError.invalidEnvelope }
        guard metadata.id == id else { throw table.identityMismatch }
        return metadata
    }

    func encryptedMetadata(_ metadata: some ClipboardStoredMetadata) throws -> Data {
        try table.metadataEnvelope.seal(encoder.encode(metadata), key: key, id: metadata.id.uuidString)
    }

    func payload(for id: UUID) throws -> ClipboardHistoryPayload {
        guard let encrypted = try readColumn(queries.payload, for: id, onReadFailure: .unavailable) else {
            throw ClipboardHistoryPayloadAccessError.unavailable
        }
        let data = try table.payloadEnvelope.open(encrypted, key: key, id: id.uuidString,
                                                  malformedCiphertext: malformedCiphertext)
        do { return try PropertyListDecoder().decode(ClipboardHistoryPayload.self, from: data) }
        catch { throw ClipboardHistoryStoreError.invalidEnvelope }
    }

    static func encodePayload(_ payload: ClipboardHistoryPayload) throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(payload)
    }

    func encryptedPayload(_ data: Data, for id: UUID) throws -> Data {
        try table.payloadEnvelope.seal(data, key: key, id: id.uuidString)
    }

    func contains(_ id: UUID) throws -> Bool {
        let statement = try database.prepareStatement(queries.contains)
        defer { sqlite3_finalize(statement) }
        try database.bind(id.uuidString, index: 1, statement: statement)
        let result = sqlite3_step(statement)
        guard result == SQLITE_ROW || result == SQLITE_DONE else { throw database.error }
        return result == SQLITE_ROW
    }

    func write(id: UUID, metadata: Data, payload: Data, mode: Write) throws {
        let sql = switch mode {
        case .insert: queries.insert
        case .update: queries.update
        case .upsert: queries.upsert
        }
        try database.write(sql) {
            try database.bind(id.uuidString, index: 1, statement: $0)
            try database.bind(metadata, index: 2, statement: $0)
            try database.bind(payload, index: 3, statement: $0)
        }
    }

    func updateMetadata(id: UUID, encrypted: Data) throws {
        try database.write(queries.updateMetadata) {
            try database.bind(id.uuidString, index: 1, statement: $0)
            try database.bind(encrypted, index: 2, statement: $0)
        }
    }

    func delete(_ ids: Set<UUID>) throws {
        for id in ids {
            try database.write(queries.delete) { try database.bind(id.uuidString, index: 1, statement: $0) }
        }
    }

    private var malformedCiphertext: ClipboardHistoryStoreError {
        table == .items ? .invalidEnvelope : .authenticationFailed
    }

    private func readColumn(
        _ sql: String, for id: UUID, onReadFailure: ClipboardHistoryPayloadAccessError? = nil
    ) throws -> Data? {
        let statement = try database.prepareStatement(sql)
        defer { sqlite3_finalize(statement) }
        try database.bind(id.uuidString, index: 1, statement: statement)
        switch sqlite3_step(statement) {
        case SQLITE_ROW: return try database.columnData(statement, index: 0)
        case SQLITE_DONE: return nil
        default:
            if let onReadFailure { throw onReadFailure }
            throw database.error
        }
    }
}
