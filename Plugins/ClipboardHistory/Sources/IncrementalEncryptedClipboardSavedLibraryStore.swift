import CryptoKit
import Foundation

final class IncrementalEncryptedClipboardSavedLibraryStore:
    ClipboardSavedLibraryPersisting,
    @unchecked Sendable
{
    struct StoredMetadata: ClipboardStoredMetadata, Equatable, Sendable {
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
            let rows = ClipboardEncryptedItemRows(database: database, key: key, table: .saved_items)
            return try rows.all(StoredMetadata.self, transform: makeItem(metadata:)).ordered
        } }
    }

    func save(_ item: ClipboardSavedItem, payloadChanged: Bool) throws {
        try databaseAccess.withActiveAccess { try lock.withLock {
            guard !isInvalidated else { throw ClipboardHistoryStoreError.unavailableStorage }
            let (database, key) = try prepareLocked()
            let rows = ClipboardEncryptedItemRows(database: database, key: key, table: .saved_items)
            let metadata = try rows.encryptedMetadata(StoredMetadata(item: item))
            if !payloadChanged, try rows.contains(item.id) {
                try rows.updateMetadata(id: item.id, encrypted: metadata)
                return
            }
            let data = try ClipboardEncryptedItemRows.encodePayload(item.loadPayload())
            try ClipboardStoreDatabase.requireAvailableDiskCapacity(
                at: databaseURL, additionalBytes: data.count + metadata.count + 128
            )
            let payload = try rows.encryptedPayload(data, for: item.id)
            try rows.write(id: item.id, metadata: metadata, payload: payload, mode: .upsert)
        } }
    }

    func updateLastUsedAt(id: UUID, date: Date) throws {
        try databaseAccess.withActiveAccess { try lock.withLock {
            guard !isInvalidated else { throw ClipboardHistoryStoreError.unavailableStorage }
            let (database, key) = try prepareLocked()
            let rows = ClipboardEncryptedItemRows(database: database, key: key, table: .saved_items)
            guard var metadata = try rows.metadata(StoredMetadata.self, for: id) else { return }
            metadata.lastUsedAt = date
            try rows.updateMetadata(id: id, encrypted: rows.encryptedMetadata(metadata))
        } }
    }

    func delete(id: UUID) throws {
        try delete(ids: [id])
    }

    func delete(ids: Set<UUID>) throws {
        guard !ids.isEmpty else { return }
        try databaseAccess.withActiveAccess { try lock.withLock {
            guard !isInvalidated else { return }
            let (database, key) = try prepareLocked()
            let rows = ClipboardEncryptedItemRows(database: database, key: key, table: .saved_items)
            try database.transaction { try rows.delete(ids) }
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
            let database = try ClipboardStoreDatabase(url: databaseURL, create: false)
            return try ClipboardEncryptedItemRows(database: database, key: key, table: .saved_items).payload(for: id)
        } }
    }

    private func prepareLocked() throws -> (ClipboardStoreDatabase, SymmetricKey) {
        try ClipboardStoreDatabase.prepare(url: databaseURL, keyStore: keyStore, fileManager: fileManager) { database in
            try database.execute(ClipboardItemTable.saved_items.createSQL)
        }
    }
}
