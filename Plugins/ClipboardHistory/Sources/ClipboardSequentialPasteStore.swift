import CryptoKit
import Foundation
import SQLite3

actor EncryptedClipboardSequentialPasteStore: ClipboardSequentialPasteSessionPersisting {
    private static let rowID = "active"
    private static let envelopeMagic = Data([0x4D, 0x54, 0x51, 0x53, 0x31]) // MTQS1

    private let databaseURL: URL
    private let keyStore: any ClipboardHistoryKeyStoring
    private let fileManager: FileManager
    private let databaseAccess: ClipboardDatabaseAccessCoordinator

    init(
        databaseURL: URL,
        keyStore: any ClipboardHistoryKeyStoring,
        fileManager: FileManager = .default,
        databaseAccess: ClipboardDatabaseAccessCoordinator
    ) {
        self.databaseURL = databaseURL
        self.keyStore = keyStore
        self.fileManager = fileManager
        self.databaseAccess = databaseAccess
    }

    func loadExplicitSession() async throws -> ClipboardSequentialPasteSession? {
        try Task.checkCancellation()
        guard fileManager.fileExists(atPath: databaseURL.path) else { return nil }
        return try databaseAccess.withActiveAccess { () -> ClipboardSequentialPasteSession? in
            try Task.checkCancellation()
            let (database, key) = try prepare()
            let statement = try database.prepareStatement(
                "SELECT session FROM sequential_paste_session WHERE id = ?1"
            )
            defer { sqlite3_finalize(statement) }
            try database.bind(Self.rowID, index: 1, statement: statement)
            let result = sqlite3_step(statement)
            guard result == SQLITE_ROW else {
                guard result == SQLITE_DONE else { throw database.error }
                return nil
            }
            let encrypted = try database.columnData(statement, index: 0)
            let plaintext = try Self.open(encrypted, key: key)
            let session = try PropertyListDecoder().decode(
                ClipboardSequentialPasteSession.self,
                from: plaintext
            )
            guard session.source == .explicitQueue, !session.isComplete else {
                try deleteSession(database: database)
                return nil
            }
            return session
        }
    }

    func saveExplicitSession(_ session: ClipboardSequentialPasteSession?) async throws {
        try Task.checkCancellation()
        if session == nil, !fileManager.fileExists(atPath: databaseURL.path) {
            return
        }
        try databaseAccess.withActiveAccess {
            try Task.checkCancellation()
            let (database, key) = try prepare()
            guard let session, session.source == .explicitQueue, !session.isComplete else {
                try deleteSession(database: database)
                return
            }
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            let plaintext = try encoder.encode(session)
            let encrypted = try Self.seal(plaintext, key: key)
            let sql = "INSERT INTO sequential_paste_session (id, session) VALUES (?1, ?2) "
                + "ON CONFLICT(id) DO UPDATE SET session = excluded.session"
            try database.write(sql) { statement in
                try database.bind(Self.rowID, index: 1, statement: statement)
                try database.bind(encrypted, index: 2, statement: statement)
            }
        }
    }

    private func prepare() throws -> (ClipboardStoreDatabase, SymmetricKey) {
        try ClipboardStoreDatabase.prepare(url: databaseURL, keyStore: keyStore, fileManager: fileManager,
                                           reportsDiskFull: false) { database in
            try database.execute(
                "CREATE TABLE IF NOT EXISTS sequential_paste_session "
                    + "(id TEXT PRIMARY KEY NOT NULL, session BLOB NOT NULL)"
            )
        }
    }

    private static func seal(_ plaintext: Data, key: SymmetricKey) throws -> Data {
        let sealed = try AES.GCM.seal(
            plaintext,
            using: key,
            authenticating: Data(Self.rowID.utf8)
        )
        guard let combined = sealed.combined else {
            throw ClipboardHistoryStoreError.invalidEnvelope
        }
        return envelopeMagic + combined
    }

    private static func open(_ storedData: Data, key: SymmetricKey) throws -> Data {
        guard storedData.starts(with: envelopeMagic) else {
            throw ClipboardHistoryStoreError.invalidEnvelope
        }
        do {
            let sealed = try AES.GCM.SealedBox(combined: Data(storedData.dropFirst(envelopeMagic.count)))
            return try AES.GCM.open(
                sealed,
                using: key,
                authenticating: Data(Self.rowID.utf8)
            )
        } catch {
            throw ClipboardHistoryStoreError.authenticationFailed
        }
    }

    private func deleteSession(database: ClipboardStoreDatabase) throws {
        try database.write("DELETE FROM sequential_paste_session WHERE id = ?1") {
            try database.bind(Self.rowID, index: 1, statement: $0)
        }
    }
}
