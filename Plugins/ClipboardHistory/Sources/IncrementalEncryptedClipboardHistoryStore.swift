import CryptoKit
import Foundation
import SQLite3

final class IncrementalEncryptedClipboardHistoryStore:
    ClipboardHistoryPersisting,
    ClipboardUnifiedDeletionPersisting,
    @unchecked Sendable
{
    struct StoredMetadata: Codable, Equatable, Sendable {
        var id: UUID
        var text: String
        var capturedAt: Date
        var sourceApplication: ClipboardSourceApplication?
        var source: ClipboardHistorySource?
        var kind: ClipboardHistoryContentKind
        var payloadByteCount: Int
        var filterContentKinds: [ClipboardHistoryContentKind]?
        var fileURLs: [String]?
        var fileReferenceCount: Int?
        var linkURLs: [String]?
        var representationTypeIdentifiers: [String]?
        var hasSinglePlainTextRepresentation: Bool?
        var payloadDigest: Data
        // These summary fields were added while the incremental store was already in use by
        // development builds. Keep them optional so older encrypted rows remain decodable.
        var allowsRichTextImport: Bool?
        var textCharacterCount: Int?
        var textLineCount: Int?
        var isSearchTextTruncated: Bool?
        var lastUsedAt: Date?
        var imageSearchText: String?
        var hasCompletedImageTextIndexing: Bool?
        var isInHistory: Bool?
        var savedMetadata: ClipboardHistorySavedMetadata?

        init(item: ClipboardHistoryItem) {
            id = item.id
            text = item.text
            capturedAt = item.capturedAt
            sourceApplication = item.sourceApplication
            source = item.source.storageOverride
            kind = item.kind
            payloadByteCount = item.payloadByteCount
            filterContentKinds = item.filterContentKinds.sorted { $0.rawValue < $1.rawValue }
            fileURLs = item.fileURLs.map(\.absoluteString)
            fileReferenceCount = item.fileReferenceCount
            linkURLs = item.linkURLs.map(\.absoluteString)
            representationTypeIdentifiers = item.representationTypeIdentifiers
            hasSinglePlainTextRepresentation = item.hasSinglePlainTextRepresentation
            payloadDigest = item.payloadDigest
            allowsRichTextImport = item.allowsRichTextImport
            textCharacterCount = item.textCharacterCount
            textLineCount = item.textLineCount
            isSearchTextTruncated = item.isSearchTextTruncated
            lastUsedAt = item.lastUsedAt
            imageSearchText = item.imageSearchText
            hasCompletedImageTextIndexing = item.hasCompletedImageTextIndexing
            isInHistory = item.isInHistory
            savedMetadata = item.savedMetadata
        }
    }

    private static let metadataMagic = Data([0x4D, 0x54, 0x48, 0x4D, 0x31]) // MTHM1
    private static let payloadMagic = Data([0x4D, 0x54, 0x48, 0x50, 0x31]) // MTHP1
    private static let schemaVersion = 1
    private static let minimumFreeDiskReserve = 512 * 1_024 * 1_024

    let databaseURL: URL

    private let keyStore: any ClipboardHistoryKeyStoring
    private let fileManager: FileManager
    private let databaseAccess: ClipboardDatabaseAccessCoordinator
    private let postCommitMaintenance: (@Sendable () throws -> Void)?
    private let lock = NSLock()
    private var cachedItems: [UUID: ClipboardHistoryItem] = [:]
    private var isInvalidated = false

    init(
        databaseURL: URL,
        keyStore: any ClipboardHistoryKeyStoring,
        fileManager: FileManager = .default,
        databaseAccess: ClipboardDatabaseAccessCoordinator = ClipboardDatabaseAccessCoordinator(),
        postCommitMaintenance: (@Sendable () throws -> Void)? = nil
    ) {
        self.databaseURL = databaseURL
        self.keyStore = keyStore
        self.fileManager = fileManager
        self.databaseAccess = databaseAccess
        self.postCommitMaintenance = postCommitMaintenance
    }

    func backupService(maximumItemBytes: Int) -> ClipboardBackupService {
        ClipboardBackupService(databaseURL: databaseURL, keyStore: keyStore,
                               access: databaseAccess, maximumItemBytes: maximumItemBytes)
    }

    func prepare() throws {
        try databaseAccess.withActiveAccess { try lock.withLock {
            guard !isInvalidated else { return }
            _ = try prepareLocked()
        } }
    }

    func load() throws -> [ClipboardHistoryItem] {
        try databaseAccess.withActiveAccess { try lock.withLock {
            guard !isInvalidated else { return [] }
            let (database, key) = try prepareLocked()

            let statement = try database.prepareStatement(
                "SELECT id, metadata FROM items"
            )
            defer { sqlite3_finalize(statement) }

            var loaded: [ClipboardHistoryItem] = []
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
                    throw ClipboardHistoryStoreError.authenticationFailed
                }
                let item = makeItem(metadata: metadata)
                loaded.append(item)
                stepResult = sqlite3_step(statement)
            }
            guard stepResult == SQLITE_DONE else {
                throw database.error
            }
            loaded.sort { $0.capturedAt > $1.capturedAt }
            cachedItems = Dictionary(uniqueKeysWithValues: loaded.map { ($0.id, $0) })
            return loaded
        } }
    }

    func save(_ items: [ClipboardHistoryItem]) throws {
        try databaseAccess.withActiveAccess { try lock.withLock { try saveLocked(items) } }
    }

    func saveChanges(
        _: [ClipboardHistoryItem],
        applying mutation: ClipboardHistoryMutation
    ) throws {
        try databaseAccess.withActiveAccess {
            try lock.withLock {
                try saveChangesLocked(applying: mutation, deletingSavedItemIDs: [])
            }
        }
    }

    func saveChanges(
        _: [ClipboardHistoryItem],
        applying mutation: ClipboardHistoryMutation,
        deletingSavedItemIDs: Set<UUID>
    ) throws {
        try databaseAccess.withActiveAccess {
            try lock.withLock {
                try saveChangesLocked(
                    applying: mutation,
                    deletingSavedItemIDs: deletingSavedItemIDs
                )
            }
        }
    }

    private func saveLocked(_ items: [ClipboardHistoryItem]) throws {
        guard !isInvalidated else { return }
        let (database, key) = try prepareLocked()

        var removedIDs: Set<UUID> = []
        try database.transaction {
            let requestedIDs = Set(items.map(\.id))
            let existingIDs = try itemIDs(database: database)
            removedIDs = existingIDs.subtracting(requestedIDs)
            let additionalPayloadBytes = items.reduce(into: 0) { total, item in
                if !existingIDs.contains(item.id) || cachedItems[item.id]?.payloadDigest != item.payloadDigest {
                    total += item.payloadByteCount + 64
                }
            }
            if additionalPayloadBytes > 0 {
                try requireAvailableDiskCapacity(forAdditionalBytes: additionalPayloadBytes)
            }
            for id in removedIDs {
                try database.write("DELETE FROM items WHERE id = ?1") {
                    try database.bind(id.uuidString, index: 1, statement: $0)
                }
            }
            for item in items {
                try persist(item, previous: cachedItems[item.id], exists: existingIDs.contains(item.id),
                            key: key, database: database)
            }
        }
        maintainStorage(afterRemoving: removedIDs, database: database)
        // Recaptured references must remain evictable even when the durable payload is unchanged.
        for item in items { configureLoader(for: item) }
        cachedItems = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
    }

    private func saveChangesLocked(
        applying mutation: ClipboardHistoryMutation,
        deletingSavedItemIDs: Set<UUID>
    ) throws {
        guard !isInvalidated,
              !mutation.changes.isEmpty || !deletingSavedItemIDs.isEmpty else { return }
        let (database, key) = try prepareLocked()

        var affectedItemsByID: [UUID: ClipboardHistoryItem] = [:]
        var removedIDs = Set<UUID>()
        var originallyPresentIDs = Set<UUID>()
        for change in mutation.changes {
            let id = change.id
            let original = cachedItems[id]
            if original != nil { originallyPresentIDs.insert(id) }
            let current = removedIDs.contains(id) ? nil : affectedItemsByID[id] ?? original
            if let updated = change.applying(to: current) {
                affectedItemsByID[id] = updated
                removedIDs.remove(id)
            } else {
                affectedItemsByID.removeValue(forKey: id)
                removedIDs.insert(id)
            }
        }
        removedIDs.formIntersection(originallyPresentIDs)
        let affectedItems = Array(affectedItemsByID.values)
        let additionalPayloadBytes = affectedItems.reduce(into: 0) { total, item in
            if cachedItems[item.id]?.payloadDigest != item.payloadDigest {
                total += item.payloadByteCount + 64
            }
        }
        if additionalPayloadBytes > 0 {
            try requireAvailableDiskCapacity(forAdditionalBytes: additionalPayloadBytes)
        }

        try database.transaction {
            for id in removedIDs {
                try database.write("DELETE FROM items WHERE id = ?1") {
                    try database.bind(id.uuidString, index: 1, statement: $0)
                }
            }
            for id in deletingSavedItemIDs {
                try database.write("DELETE FROM saved_items WHERE id = ?1") {
                    try database.bind(id.uuidString, index: 1, statement: $0)
                }
            }
            for item in affectedItems {
                let previous = cachedItems[item.id]
                try persist(item, previous: previous, exists: previous != nil, key: key, database: database)
            }
        }
        maintainStorage(afterRemoving: removedIDs, database: database)
        for id in removedIDs { cachedItems.removeValue(forKey: id) }
        for item in affectedItems {
            configureLoader(for: item)
            cachedItems[item.id] = item
        }
    }

    private func maintainStorage(afterRemoving removedIDs: Set<UUID>, database: ClipboardStoreDatabase) {
        guard !removedIDs.isEmpty else { return }
        // The durable transaction has already committed. Housekeeping must not roll it back.
        try? database.execute("PRAGMA incremental_vacuum")
        try? postCommitMaintenance?()
    }

    func reset() throws {
        try databaseAccess.withExclusiveAccess { try lock.withLock {
            // Delete the key first so a partially completed reset can never leave an empty store
            // that silently continues using the pre-reset encryption key.
            try keyStore.deleteKey()
            try removeDatabaseFilesLocked()
            cachedItems = [:]
            isInvalidated = false
        } }
    }

    func removeAll() throws {
        try databaseAccess.withExclusiveAccess { try lock.withLock {
            isInvalidated = true
            var firstError: Error?
            do {
                try removeDatabaseFilesLocked()
            } catch {
                firstError = error
            }
            do {
                try keyStore.deleteKey()
            } catch {
                firstError = firstError ?? error
            }
            cachedItems = [:]
            if let firstError {
                throw firstError
            }
        } }
    }

    private func makeItem(metadata: StoredMetadata) -> ClipboardHistoryItem {
        let decodedFileURLs = metadata.fileURLs?.compactMap(URL.init(string:)) ?? []
        let boundedFileURLs = Array(decodedFileURLs.prefix(
            ClipboardHistoryPayload.maximumMetadataFileURLCount
        ))
        let boundedLinkURLs = Array(
            (metadata.linkURLs?.compactMap(URL.init(string:)) ?? []).prefix(
                ClipboardHistoryPayload.maximumMetadataLinkURLCount
            )
        )
        let boundedRepresentationTypes = Array(
            (metadata.representationTypeIdentifiers ?? [])
                .prefix(ClipboardHistoryPayload.maximumMetadataRepresentationTypeCount)
                .map {
                    String($0.prefix(
                        ClipboardHistoryPayload.maximumMetadataRepresentationTypeCharacterCount
                    ))
                }
        )
        return ClipboardHistoryItem(
            id: metadata.id,
            text: metadata.text,
            capturedAt: metadata.capturedAt,
            sourceApplication: metadata.sourceApplication,
            kind: metadata.kind,
            payloadByteCount: metadata.payloadByteCount,
            filterContentKinds: Set(metadata.filterContentKinds ?? [metadata.kind]),
            fileURLs: boundedFileURLs,
            fileReferenceCount: metadata.fileReferenceCount ?? decodedFileURLs.count,
            linkURLs: boundedLinkURLs,
            representationTypeIdentifiers: boundedRepresentationTypes,
            hasSinglePlainTextRepresentation: metadata.hasSinglePlainTextRepresentation,
            payloadDigest: metadata.payloadDigest,
            allowsRichTextImport: metadata.allowsRichTextImport ?? false,
            textCharacterCount: metadata.textCharacterCount ?? metadata.text.count,
            textLineCount: metadata.textLineCount ?? Self.lineCount(metadata.text),
            isSearchTextTruncated: metadata.isSearchTextTruncated ?? false,
            isPinned: false,
            lastUsedAt: metadata.lastUsedAt,
            imageSearchText: metadata.imageSearchText,
            hasCompletedImageTextIndexing: metadata.hasCompletedImageTextIndexing ?? false,
            isInHistory: metadata.isInHistory ?? true,
            savedMetadata: metadata.savedMetadata,
            source: metadata.source,
            payloadLoader: { [weak self] in
                guard let self else {
                    throw ClipboardHistoryPayloadAccessError.unavailable
                }
                return try self.loadPayload(id: metadata.id)
            }
        )
    }

    private static func lineCount(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        return text.reduce(into: 1) { count, character in
            if character == "\n" {
                count += 1
            }
        }
    }

    private func loadPayload(id: UUID) throws -> ClipboardHistoryPayload {
        try databaseAccess.withActiveAccess { try lock.withLock {
            guard !isInvalidated else {
                throw ClipboardHistoryPayloadAccessError.unavailable
            }
            let key = try ClipboardStoreDatabase.readKey(from: keyStore)
            let database = try ClipboardStoreDatabase(url: databaseURL)
            let statement = try database.prepareStatement(
                "SELECT payload FROM items WHERE id = ?1"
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
            let version = try integerPragma("user_version", database: database)
            guard version <= Self.schemaVersion else { throw ClipboardHistoryStoreError.invalidEnvelope }
            if version == 0 {
                try database.execute("PRAGMA auto_vacuum = INCREMENTAL")
                try database.execute("VACUUM")
            }
            try database.execute(
                "CREATE TABLE IF NOT EXISTS items (id TEXT PRIMARY KEY NOT NULL, metadata BLOB NOT NULL, payload BLOB NOT NULL)"
            )
            if version < Self.schemaVersion {
                try database.execute("PRAGMA user_version = \(Self.schemaVersion)")
            }
        }
    }

    private func encryptedPayloadData(
        _ payload: ClipboardHistoryPayload,
        id: UUID,
        key: SymmetricKey
    ) throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let encoded = try encoder.encode(payload)
        return try Self.seal(
            encoded,
            magic: Self.payloadMagic,
            key: key,
            authenticatedID: id
        )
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
        let sealedBox: AES.GCM.SealedBox
        do {
            sealedBox = try AES.GCM.SealedBox(combined: Data(storedData.dropFirst(magic.count)))
        } catch {
            throw ClipboardHistoryStoreError.invalidEnvelope
        }
        do {
            return try AES.GCM.open(
                sealedBox,
                using: key,
                authenticating: Data(authenticatedID.uuidString.utf8)
            )
        } catch {
            throw ClipboardHistoryStoreError.authenticationFailed
        }
    }



    private func requireAvailableDiskCapacity(forAdditionalBytes byteCount: Int) throws {
        let values = try databaseURL.deletingLastPathComponent().resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey,
        ])
        guard let available = values.volumeAvailableCapacityForImportantUsage else { return }
        guard available - Int64(byteCount) >= Int64(Self.minimumFreeDiskReserve) else {
            throw ClipboardHistoryStoreError.insufficientDiskSpace
        }
    }

    private func itemIDs(database: ClipboardStoreDatabase) throws -> Set<UUID> {
        let statement = try database.prepareStatement("SELECT id FROM items")
        defer { sqlite3_finalize(statement) }
        var result = Set<UUID>()
        var stepResult = sqlite3_step(statement)
        while stepResult == SQLITE_ROW {
            if let text = sqlite3_column_text(statement, 0),
               let id = UUID(uuidString: String(cString: text)) {
                result.insert(id)
            }
            stepResult = sqlite3_step(statement)
        }
        guard stepResult == SQLITE_DONE else { throw database.error }
        return result
    }

    private func integerPragma(_ name: String, database: ClipboardStoreDatabase) throws -> Int {
        let statement = try database.prepareStatement("PRAGMA \(name)")
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { throw database.error }
        return Int(sqlite3_column_int64(statement, 0))
    }

    private func persist(
        _ item: ClipboardHistoryItem,
        previous: ClipboardHistoryItem?,
        exists: Bool,
        key: SymmetricKey,
        database: ClipboardStoreDatabase
    ) throws {
        guard previous != item else { return }
        let metadata = try JSONEncoder().encode(StoredMetadata(item: item))
        let encryptedMetadata = try Self.seal(metadata, magic: Self.metadataMagic, key: key, authenticatedID: item.id)
        if exists, previous?.payloadDigest == item.payloadDigest {
            try database.write("UPDATE items SET metadata = ?2 WHERE id = ?1") { statement in
                try database.bind(item.id.uuidString, index: 1, statement: statement)
                try database.bind(encryptedMetadata, index: 2, statement: statement)
            }
        } else {
            let payload = try encryptedPayloadData(item.loadPayload(), id: item.id, key: key)
            let sql = exists ? "UPDATE items SET metadata = ?2, payload = ?3 WHERE id = ?1"
                : "INSERT INTO items (id, metadata, payload) VALUES (?1, ?2, ?3)"
            try database.write(sql) { statement in
                try database.bind(item.id.uuidString, index: 1, statement: statement)
                try database.bind(encryptedMetadata, index: 2, statement: statement)
                try database.bind(payload, index: 3, statement: statement)
            }
        }
    }

    private func configureLoader(for item: ClipboardHistoryItem) {
        let id = item.id
        item.configurePayloadLoader({ [weak self] in
            guard let self else { throw ClipboardHistoryPayloadAccessError.unavailable }
            return try self.loadPayload(id: id)
        }, discardCachedPayload: true)
    }

    private func removeDatabaseFilesLocked() throws {
        for url in [
            databaseURL,
            URL(fileURLWithPath: databaseURL.path + "-journal"),
            URL(fileURLWithPath: databaseURL.path + "-wal"),
            URL(fileURLWithPath: databaseURL.path + "-shm"),
        ] where fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
        }
    }
}
