import Darwin
import Foundation

struct LANShareFile: Equatable, Sendable, Identifiable {
    let id: String
    let selectionID: String
    let relativePath: String
    let fileURL: URL
    let byteCount: Int64
}

struct LANShareSelection: Equatable, Sendable, Identifiable {
    let id: String
    let name: String
    let sourcePath: String
    let isDirectory: Bool
    let files: [LANShareFile]

    var byteCount: Int64 { files.reduce(0) { $0 + $1.byteCount } }
}

enum LANShareImportError: Equatable, Error {
    case unreadable
    case filesOnly
    case tooManyFiles(limit: Int)
}

struct LANShareImportResult: Equatable, Sendable {
    var selections: [LANShareSelection]
    var error: LANShareImportError?
}

enum LANShareImporter {
    static let maximumFileCount = 2_000

    static func importURLs(
        _ urls: [URL],
        existingFileCount: Int = 0,
        maximumFileCount: Int = LANShareImporter.maximumFileCount
    ) -> LANShareImportResult {
        var remaining = maximumFileCount - existingFileCount
        guard remaining > 0 else {
            return LANShareImportResult(selections: [], error: .tooManyFiles(limit: maximumFileCount))
        }

        var selections: [LANShareSelection] = []
        var firstError: LANShareImportError?
        for url in urls {
            do {
                let selection = try importURL(url, fileLimit: remaining, maximumFileCount: maximumFileCount)
                remaining -= selection.files.count
                selections.append(selection)
            } catch let importError as LANShareImportError {
                firstError = firstError ?? importError
            } catch {
                firstError = firstError ?? .unreadable
            }
        }
        return LANShareImportResult(selections: selections, error: firstError)
    }

    static func importURL(_ url: URL, fileLimit: Int, maximumFileCount: Int = LANShareImporter.maximumFileCount) throws -> LANShareSelection {
        guard fileLimit > 0 else { throw LANShareImportError.tooManyFiles(limit: maximumFileCount) }
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        guard resolved.isFileURL, let info = fileInfo(at: resolved) else {
            throw LANShareImportError.unreadable
        }

        guard info.kind == .file else { throw LANShareImportError.filesOnly }
        let selectionID = UUID().uuidString
        let file = LANShareFile(
            id: UUID().uuidString,
            selectionID: selectionID,
            relativePath: resolved.lastPathComponent,
            fileURL: resolved,
            byteCount: info.byteCount
        )
        return LANShareSelection(
            id: selectionID,
            name: resolved.lastPathComponent,
            sourcePath: resolved.path,
            isDirectory: false,
            files: [file]
        )
    }

    private struct FileInfo {
        enum Kind { case file, directory }
        let kind: Kind
        let byteCount: Int64
    }

    private static func fileInfo(at url: URL) -> FileInfo? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        switch info.st_mode & S_IFMT {
        case S_IFREG:
            guard info.st_size >= 0 else { return nil }
            return FileInfo(kind: .file, byteCount: Int64(info.st_size))
        case S_IFDIR:
            return FileInfo(kind: .directory, byteCount: 0)
        default:
            return nil
        }
    }
}

/// Downloadable files currently exposed by the local server.
final class LANShareCatalog: @unchecked Sendable {
    private let lock = NSLock()
    private var files: [LANShareFile] = []

    func replace(with files: [LANShareFile]) {
        lock.withLock { self.files = files }
    }

    func snapshot() -> [LANShareFile] {
        lock.withLock { files }
    }
}
