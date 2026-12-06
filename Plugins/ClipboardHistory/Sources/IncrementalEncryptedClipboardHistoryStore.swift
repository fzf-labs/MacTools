import CryptoKit
import Foundation
import SQLite3

final class IncrementalEncryptedClipboardHistoryStore:
    ClipboardHistoryPersisting,
    ClipboardUnifiedDeletionPersisting,
    @unchecked Sendable
{
    struct StoredMetadata: ClipboardStoredMetadata, Equatable, Sendable {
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

    private static let schemaVersion = 1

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

            let rows = ClipboardEncryptedItemRows(database: database, key: key, table: .items)
            let loaded = try rows.all(StoredMetadata.self, transform: makeItem(metadata:))
            cachedItems = loaded.byID
            return loaded.ordered.sorted { $0.capturedAt > $1.capturedAt }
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
        let requestedIDs = Set(items.map(\.id))
        guard requestedIDs.count == items.count else { throw ClipboardHistoryStoreError.invalidEnvelope }
        let (database, key) = try prepareLocked()
        let rows = ClipboardEncryptedItemRows(database: database, key: key, table: .items)

        var removedIDs: Set<UUID> = []
        try database.transaction {
            let existingIDs = try itemIDs(database: database)
            removedIDs = existingIDs.subtracting(requestedIDs)
            let additionalPayloadBytes = items.reduce(into: 0) { total, item in
                if !existingIDs.contains(item.id) || cachedItems[item.id]?.payloadDigest != item.payloadDigest {
                    total += item.payloadByteCount + 64
                }
            }
            if additionalPayloadBytes > 0 {
                try ClipboardStoreDatabase.requireAvailableDiskCapacity(at: databaseURL, additionalBytes: additionalPayloadBytes)
            }
            try rows.delete(removedIDs)
            for item in items {
                try persist(item, previous: cachedItems[item.id], exists: existingIDs.contains(item.id),
                            rows: rows)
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

        let rows = ClipboardEncryptedItemRows(database: database, key: key, table: .items)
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
            try ClipboardStoreDatabase.requireAvailableDiskCapacity(at: databaseURL, additionalBytes: additionalPayloadBytes)
        }

        try database.transaction {
            try rows.delete(removedIDs)
            if !deletingSavedItemIDs.isEmpty {
                try ClipboardEncryptedItemRows(database: database, key: key, table: .saved_items).delete(deletingSavedItemIDs)
            }
            for item in affectedItems {
                let previous = cachedItems[item.id]
                try persist(item, previous: previous, exists: previous != nil, rows: rows)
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
            let database = try ClipboardStoreDatabase(url: databaseURL, create: false)
            return try ClipboardEncryptedItemRows(database: database, key: key, table: .items).payload(for: id)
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
            try database.execute(ClipboardItemTable.items.createSQL)
            if version < Self.schemaVersion {
                try database.execute("PRAGMA user_version = \(Self.schemaVersion)")
            }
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
        rows: ClipboardEncryptedItemRows
    ) throws {
        guard previous != item else { return }
        let metadata = try rows.encryptedMetadata(StoredMetadata(item: item))
        if exists, previous?.payloadDigest == item.payloadDigest {
            try rows.updateMetadata(id: item.id, encrypted: metadata)
        } else {
            let data = try ClipboardEncryptedItemRows.encodePayload(item.loadPayload())
            let payload = try rows.encryptedPayload(data, for: item.id)
            try rows.write(id: item.id, metadata: metadata, payload: payload, mode: exists ? .update : .insert)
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
