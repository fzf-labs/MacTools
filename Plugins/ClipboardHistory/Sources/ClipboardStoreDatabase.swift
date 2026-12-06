import CryptoKit
import Foundation
import SQLite3

/// A connection held only for one serialized storage operation.
final class ClipboardStoreDatabase {
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private let handle: OpaquePointer
    private let reportsDiskFull: Bool
    private var writeStatements: [String: OpaquePointer] = [:]

    init(url: URL, create: Bool = true, reportsDiskFull: Bool = true) throws {
        var database: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX | (create ? SQLITE_OPEN_CREATE : 0)
        guard sqlite3_open_v2(url.path, &database, flags, nil) == SQLITE_OK, let database else {
            if let database { sqlite3_close_v2(database) }
            throw ClipboardHistoryStoreError.unavailableStorage
        }
        handle = database
        self.reportsDiskFull = reportsDiskFull
        sqlite3_busy_timeout(database, 5_000)
    }

    deinit {
        for statement in writeStatements.values { sqlite3_finalize(statement) }
        sqlite3_close_v2(handle)
    }

    static func prepare(
        url: URL,
        keyStore: any ClipboardHistoryKeyStoring,
        fileManager: FileManager,
        reportsDiskFull: Bool = true,
        configure: (ClipboardStoreDatabase) throws -> Void
    ) throws -> (database: ClipboardStoreDatabase, key: SymmetricKey) {
        do {
            try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch {
            throw ClipboardHistoryStoreError.unavailableStorage
        }
        let key = try ClipboardHistoryKeyInitializationLock.shared.withLock {
            if let data = try keyStore.loadKey() { return try encryptionKey(data) }
            guard !fileManager.fileExists(atPath: url.path) else {
                throw ClipboardHistoryStoreError.missingEncryptionKey
            }
            try keyStore.saveKey(EncryptedClipboardHistoryStore.makeRandomKey())
            // A failed key publication must leave the database absent so the next attempt can retry.
            guard let published = try keyStore.loadKey(),
                  published.count == EncryptedClipboardHistoryStore.keyByteCount else {
                throw ClipboardHistoryStoreError.missingEncryptionKey
            }
            return SymmetricKey(data: published)
        }
        let database = try ClipboardStoreDatabase(url: url, reportsDiskFull: reportsDiskFull)
        try configure(database)
        try? fileManager.setAttributes([.posixPermissions: NSNumber(value: Int16(0o600))], ofItemAtPath: url.path)
        return (database, key)
    }

    static func readKey(from keyStore: any ClipboardHistoryKeyStoring) throws -> SymmetricKey {
        guard let data = try keyStore.loadKey() else { throw ClipboardHistoryStoreError.missingEncryptionKey }
        return try encryptionKey(data)
    }

    static func requireAvailableDiskCapacity(at url: URL, additionalBytes: Int) throws {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey]
        let values = try url.deletingLastPathComponent().resourceValues(forKeys: keys)
        guard let available = values.volumeAvailableCapacityForImportantUsage else { return }
        let reserve: Int64 = 512 * 1_024 * 1_024
        guard available - Int64(additionalBytes) >= reserve else {
            throw ClipboardHistoryStoreError.insufficientDiskSpace
        }
    }

    private static func encryptionKey(_ data: Data) throws -> SymmetricKey {
        guard data.count == EncryptedClipboardHistoryStore.keyByteCount else {
            throw ClipboardHistoryStoreError.invalidEncryptionKey
        }
        return SymmetricKey(data: data)
    }

    func prepareStatement(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw error }
        return statement
    }

    func execute(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw error }
    }

    func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE TRANSACTION")
        do {
            try body()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    func write(_ sql: String, bindValues: (OpaquePointer) throws -> Void) throws {
        let statement: OpaquePointer
        if let prepared = writeStatements[sql] {
            statement = prepared
        } else {
            statement = try prepareStatement(sql)
            writeStatements[sql] = statement
        }
        defer {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
        }
        try bindValues(statement)
        guard sqlite3_step(statement) == SQLITE_DONE else { throw error }
    }

    func bind(_ value: String, index: Int32, statement: OpaquePointer) throws {
        guard sqlite3_bind_text(statement, index, value, -1, Self.transient) == SQLITE_OK else { throw error }
    }

    func bind(_ value: Data, index: Int32, statement: OpaquePointer) throws {
        guard let count = Int32(exactly: value.count) else { throw ClipboardHistoryStoreError.historyTooLarge }
        let result = value.withUnsafeBytes {
            sqlite3_bind_blob(statement, index, $0.baseAddress, count, Self.transient)
        }
        guard result == SQLITE_OK else { throw error }
    }

    func columnData(_ statement: OpaquePointer, index: Int32) throws -> Data {
        let count = Int(sqlite3_column_bytes(statement, index))
        if count == 0 { return Data() }
        guard let bytes = sqlite3_column_blob(statement, index) else {
            throw ClipboardHistoryStoreError.invalidEnvelope
        }
        return Data(bytes: bytes, count: count)
    }

    var error: ClipboardHistoryStoreError {
        if reportsDiskFull, sqlite3_errcode(handle) == SQLITE_FULL { return .insufficientDiskSpace }
        return .unavailableStorage
    }
}
