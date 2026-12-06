import CryptoKit
import Foundation
import SQLite3

final class IncrementalEncryptedClipboardSavedLibraryStore:
    ClipboardSavedLibraryPersisting,
    @unchecked Sendable
{
    struct StoredMetadata: Codable, Equatable, Sendable {
        var id: UUID
        var title: String
        var tags: [String]
        var keyword: String?
        var savedKind: ClipboardSavedItemKind
        var createdAt: Date
        var updatedAt: Date
        var lastUsedAt: Date?
        var sourceApplication: ClipboardSourceApplication?
        var contentKind: ClipboardHistoryContentKind
        var payloadByteCount: Int
        var fileURLs: [String]
        var fileReferenceCount: Int
        var linkURLs: [String]
        var representationTypeIdentifiers: [String]
        var payloadDigest: Data
        var templateSearchText: String?
        var hasDynamicTemplateContent: Bool?
        var clipSearchText: String?
        var imageSearchText: String?

        init(item: ClipboardSavedItem) {
            id = item.id
            title = item.title
            tags = item.tags
            keyword = item.keyword
            savedKind = item.savedKind
            createdAt = item.createdAt
            updatedAt = item.updatedAt
            lastUsedAt = item.lastUsedAt
            sourceApplication = item.sourceApplication
            contentKind = item.contentKind
            payloadByteCount = item.payloadByteCount
            fileURLs = item.fileURLs.map(\.absoluteString)
            fileReferenceCount = item.fileReferenceCount
            linkURLs = item.linkURLs.map(\.absoluteString)
            representationTypeIdentifiers = item.representationTypeIdentifiers
            payloadDigest = item.payloadDigest
            templateSearchText = item.templateSearchText
            hasDynamicTemplateContent = item.hasDynamicTemplateContent
            clipSearchText = item.clipSearchText
            imageSearchText = item.imageSearchText
        }
    }

    private static let metadataMagic = Data([0x4D, 0x54, 0x53, 0x4D, 0x31]) // MTSM1
    private static let payloadMagic = Data([0x4D, 0x54, 0x53, 0x50, 0x31]) // MTSP1
    private static let minimumFreeDiskReserve = 512 * 1_024 * 1_024

    let databaseURL: URL
    private let keyStore: any ClipboardHistoryKeyStoring
    private let fileManager: FileManager
    private let databaseAccess: ClipboardDatabaseAccessCoordinator
    private let lock = NSLock()
    private var isInvalidated = false

    init(
        databaseURL: URL,
        keyStore: any ClipboardHistoryKeyStoring,
        fileManager: FileManager = .default,
        databaseAccess: ClipboardDatabaseAccessCoordinator = ClipboardDatabaseAccessCoordinator()
    ) {
        self.databaseURL = databaseURL
        self.keyStore = keyStore
        self.fileManager = fileManager
        self.databaseAccess = databaseAccess
    }

    func prepare() throws {
        try databaseAccess.withActiveAccess { try lock.withLock {
            guard !isInvalidated else { return }
            _ = try prepareLocked()
        } }
    }

    /// Uninstall permanently retires this instance, including escaped lazy payload loaders.
    func invalidate() {
        databaseAccess.withExclusiveAccess { lock.withLock { isInvalidated = true } }
    }

    func load() throws -> [ClipboardSavedItem] {
        try databaseAccess.withActiveAccess { try lock.withLock {
            guard !isInvalidated else { return [] }
            let (database, key) = try prepareLocked()
            let statement = try database.prepareStatement(
                "SELECT id, metadata FROM saved_items"
            )
            defer { sqlite3_finalize(statement) }

            var items: [ClipboardSavedItem] = []
            var stepResult = sqlite3_step(statement)
            while stepResult == SQLITE_ROW {
                guard let identifierText = sqlite3_column_text(statement, 0),
                      let id = UUID(uuidString: String(cString: identifierText)) else {
                    throw ClipboardHistoryStoreError.invalidEnvelope
                }
                let encryptedMetadata = try database.columnData(statement, index: 1)
                let metadataData = try Self.open(
                    encryptedMetadata,
                    magic: Self.metadataMagic,
                    key: key,
                    authenticatedID: id
                )
                let metadata: StoredMetadata
                do {
                    metadata = try JSONDecoder().decode(StoredMetadata.self, from: metadataData)
                } catch {
                    throw ClipboardHistoryStoreError.invalidEnvelope
                }
                guard metadata.id == id else {
                    throw ClipboardHistoryStoreError.invalidEnvelope
                }
                items.append(makeItem(metadata: metadata))
                stepResult = sqlite3_step(statement)
            }
            guard stepResult == SQLITE_DONE else { throw database.error }
            return items
        } }
    }

    func save(_ item: ClipboardSavedItem, payloadChanged: Bool) throws {
        try databaseAccess.withActiveAccess { try lock.withLock {
            guard !isInvalidated else { throw ClipboardHistoryStoreError.unavailableStorage }
            let (database, key) = try prepareLocked()
            let metadata = try JSONEncoder().encode(StoredMetadata(item: item))
            let encryptedMetadata = try Self.seal(
                metadata,
                magic: Self.metadataMagic,
                key: key,
                authenticatedID: item.id
            )
            let exists = try contains(id: item.id, database: database)

            if !exists || payloadChanged {
                let payload = try item.loadPayload()
                let encoder = PropertyListEncoder()
                encoder.outputFormat = .binary
                let encodedPayload = try encoder.encode(payload)
                try requireAvailableDiskCapacity(
                    forAdditionalBytes: encodedPayload.count + encryptedMetadata.count + 128
                )
                let encryptedPayload = try Self.seal(
                    encodedPayload,
                    magic: Self.payloadMagic,
                    key: key,
                    authenticatedID: item.id
                )
                try upsert(
                    id: item.id,
                    metadata: encryptedMetadata,
                    payload: encryptedPayload,
                    database: database
                )
            } else {
                try updateMetadata(
                    id: item.id,
                    metadata: encryptedMetadata,
                    database: database
                )
            }
        } }
    }

    func updateLastUsedAt(id: UUID, date: Date) throws {
        try databaseAccess.withActiveAccess { try lock.withLock {
            guard !isInvalidated else { throw ClipboardHistoryStoreError.unavailableStorage }
            let (database, key) = try prepareLocked()
            let statement = try database.prepareStatement(
                "SELECT metadata FROM saved_items WHERE id = ?1"
            )
            defer { sqlite3_finalize(statement) }
            try database.bind(id.uuidString, index: 1, statement: statement)
            let result = sqlite3_step(statement)
            guard result == SQLITE_ROW else {
                if result == SQLITE_DONE { return }
                throw database.error
            }

            let encryptedMetadata = try database.columnData(statement, index: 0)
            let metadataData = try Self.open(
                encryptedMetadata,
                magic: Self.metadataMagic,
                key: key,
                authenticatedID: id
            )
            var metadata: StoredMetadata
            do {
                metadata = try JSONDecoder().decode(StoredMetadata.self, from: metadataData)
            } catch {
                throw ClipboardHistoryStoreError.invalidEnvelope
            }
            guard metadata.id == id else { throw ClipboardHistoryStoreError.invalidEnvelope }
            metadata.lastUsedAt = date
            let updatedMetadata = try JSONEncoder().encode(metadata)
            let encryptedUpdatedMetadata = try Self.seal(
                updatedMetadata,
                magic: Self.metadataMagic,
                key: key,
                authenticatedID: id
            )
            try updateMetadata(
                id: id,
                metadata: encryptedUpdatedMetadata,
                database: database
            )
        } }
    }

    func delete(id: UUID) throws {
        try delete(ids: [id])
    }

    func delete(ids: Set<UUID>) throws {
        guard !ids.isEmpty else { return }
        try databaseAccess.withActiveAccess { try lock.withLock {
            guard !isInvalidated else { return }
            let (database, _) = try prepareLocked()
            try database.transaction {
                for id in ids {
                    try database.write("DELETE FROM saved_items WHERE id = ?1") {
                        try database.bind(id.uuidString, index: 1, statement: $0)
                    }
                }
            }
        } }
    }

    func removeAll() throws {
        try databaseAccess.withActiveAccess { try lock.withLock {
            guard !isInvalidated,
                  fileManager.fileExists(atPath: databaseURL.path) else { return }
            let database = try ClipboardStoreDatabase(url: databaseURL)
            try database.execute("DELETE FROM saved_items")
            try database.execute("PRAGMA incremental_vacuum")
        } }
    }

    private func makeItem(metadata: StoredMetadata) -> ClipboardSavedItem {
        ClipboardSavedItem(
            id: metadata.id,
            title: metadata.title,
            tags: metadata.tags,
            keyword: metadata.keyword,
            savedKind: metadata.savedKind,
            createdAt: metadata.createdAt,
            updatedAt: metadata.updatedAt,
            lastUsedAt: metadata.lastUsedAt,
            sourceApplication: metadata.sourceApplication,
            contentKind: metadata.contentKind,
            payloadByteCount: metadata.payloadByteCount,
            fileURLs: metadata.fileURLs.compactMap(URL.init(string:)),
            fileReferenceCount: metadata.fileReferenceCount,
            linkURLs: metadata.linkURLs.compactMap(URL.init(string:)),
            representationTypeIdentifiers: metadata.representationTypeIdentifiers,
            payloadDigest: metadata.payloadDigest,
            templateSearchText: metadata.templateSearchText,
            hasDynamicTemplateContent: metadata.hasDynamicTemplateContent
                ?? ClipboardSnippetTemplateEngine.containsDynamicContent(
                    metadata.templateSearchText ?? ""
                ),
            clipSearchText: metadata.clipSearchText,
            imageSearchText: metadata.imageSearchText,
            payloadLoader: { [weak self] in
                guard let self else { throw ClipboardHistoryPayloadAccessError.unavailable }
                return try self.loadPayload(id: metadata.id)
            }
        )
    }

    func loadPayload(id: UUID) throws -> ClipboardHistoryPayload {
        try databaseAccess.withActiveAccess { try lock.withLock {
            guard !isInvalidated else { throw ClipboardHistoryPayloadAccessError.unavailable }
            let key = try ClipboardStoreDatabase.readKey(from: keyStore)
            let database = try ClipboardStoreDatabase(url: databaseURL)
            let statement = try database.prepareStatement(
                "SELECT payload FROM saved_items WHERE id = ?1"
            )
            defer { sqlite3_finalize(statement) }
            try database.bind(id.uuidString, index: 1, statement: statement)
            guard sqlite3_step(statement) == SQLITE_ROW else {
                throw ClipboardHistoryPayloadAccessError.unavailable
            }
            let encryptedPayload = try database.columnData(statement, index: 0)
            let payloadData = try Self.open(
                encryptedPayload,
                magic: Self.payloadMagic,
                key: key,
                authenticatedID: id
            )
            do {
                return try PropertyListDecoder().decode(ClipboardHistoryPayload.self, from: payloadData)
            } catch {
                throw ClipboardHistoryStoreError.invalidEnvelope
            }
        } }
    }

    private func prepareLocked() throws -> (ClipboardStoreDatabase, SymmetricKey) {
        try ClipboardStoreDatabase.prepare(url: databaseURL, keyStore: keyStore, fileManager: fileManager) { database in
            try database.execute(
                "CREATE TABLE IF NOT EXISTS saved_items (id TEXT PRIMARY KEY NOT NULL, metadata BLOB NOT NULL, payload BLOB NOT NULL)"
            )
        }
    }

    private func contains(id: UUID, database: ClipboardStoreDatabase) throws -> Bool {
        let statement = try database.prepareStatement(
            "SELECT 1 FROM saved_items WHERE id = ?1 LIMIT 1"
        )
        defer { sqlite3_finalize(statement) }
        try database.bind(id.uuidString, index: 1, statement: statement)
        let result = sqlite3_step(statement)
        guard result == SQLITE_ROW || result == SQLITE_DONE else { throw database.error }
        return result == SQLITE_ROW
    }

    private func upsert(
        id: UUID,
        metadata: Data,
        payload: Data,
        database: ClipboardStoreDatabase
    ) throws {
        let sql = "INSERT INTO saved_items (id, metadata, payload) VALUES (?1, ?2, ?3) "
            + "ON CONFLICT(id) DO UPDATE SET metadata = excluded.metadata, payload = excluded.payload"
        try database.write(sql) { statement in
            try database.bind(id.uuidString, index: 1, statement: statement)
            try database.bind(metadata, index: 2, statement: statement)
            try database.bind(payload, index: 3, statement: statement)
        }
    }

    private func updateMetadata(id: UUID, metadata: Data, database: ClipboardStoreDatabase) throws {
        try database.write("UPDATE saved_items SET metadata = ?1 WHERE id = ?2") { statement in
            try database.bind(metadata, index: 1, statement: statement)
            try database.bind(id.uuidString, index: 2, statement: statement)
        }
    }

    private static func seal(
        _ plaintext: Data,
        magic: Data,
        key: SymmetricKey,
        authenticatedID: UUID
    ) throws -> Data {
        let sealed = try AES.GCM.seal(
            plaintext,
            using: key,
            authenticating: Data(authenticatedID.uuidString.utf8)
        )
        guard let combined = sealed.combined else {
            throw ClipboardHistoryStoreError.invalidEnvelope
        }
        return magic + combined
    }

    private static func open(
        _ storedData: Data,
        magic: Data,
        key: SymmetricKey,
        authenticatedID: UUID
    ) throws -> Data {
        guard storedData.starts(with: magic) else {
            throw ClipboardHistoryStoreError.invalidEnvelope
        }
        do {
            let sealedBox = try AES.GCM.SealedBox(combined: Data(storedData.dropFirst(magic.count)))
            return try AES.GCM.open(
                sealedBox,
                using: key,
                authenticating: Data(authenticatedID.uuidString.utf8)
            )
        } catch {
            throw ClipboardHistoryStoreError.authenticationFailed
        }
    }



    private func requireAvailableDiskCapacity(forAdditionalBytes count: Int) throws {
        let values = try databaseURL.deletingLastPathComponent().resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey,
        ])
        guard let available = values.volumeAvailableCapacityForImportantUsage else { return }
        guard available - Int64(count) >= Int64(Self.minimumFreeDiskReserve) else {
            throw ClipboardHistoryStoreError.insufficientDiskSpace
        }
    }
}
