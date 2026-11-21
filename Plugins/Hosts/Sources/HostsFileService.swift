import Darwin
import Foundation
import OSLog

protocol HostsFileIO: Sendable {
    func read(path: String) throws -> String
    func write(content: String, to path: String) async throws
}

struct DirectHostsFileIO: HostsFileIO {
    func read(path: String) throws -> String {
        try HostsPathCheck.requireRegularFile(path)
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        guard let text = String(data: data, encoding: .utf8), !text.contains("\0") else {
            throw HostsFileError.unreadable
        }
        return text
    }

    func write(content: String, to path: String) async throws {
        try HostsPathCheck.requireRegularFile(path)
        guard !content.contains("\0") else { throw HostsFileError.tooLarge }
        try Data(content.utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
    }
}

struct SystemHostsFileIO: HostsFileIO {
    static let hostsPath = "/etc/hosts"

    func read(path: String) throws -> String {
        guard path == Self.hostsPath else { throw HostsFileError.unsupportedDestination }
        return try DirectHostsFileIO().read(path: path)
    }

    func write(content: String, to path: String) async throws {
        guard path == Self.hostsPath else { throw HostsFileError.unsupportedDestination }
        try HostsPathCheck.requireRegularFile(path)
        try await PrivilegedHostsWriter.write(content: content, to: path)
    }
}

enum HostsPathCheck {
    static func requireRegularFile(_ path: String) throws {
        guard !path.isEmpty, !path.contains("\n"), !path.contains("\0") else {
            throw HostsFileError.unsupportedDestination
        }
        var info = stat()
        guard lstat(path, &info) == 0 else { throw HostsFileError.unreadable }
        guard info.st_mode & S_IFMT == S_IFREG else { throw HostsFileError.notRegularFile }
    }
}

enum PrivilegedHostsWriter {
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "cc.ggbond.mactools",
        category: "Hosts"
    )

    static func grantScript(user: String, path: String) -> String {
        let entryLiteral = appleScriptString("user:\(user) allow read,write,append")
        let pathLiteral = appleScriptString(path)
        return """
        do shell script "/bin/chmod +a " & quoted form of \(entryLiteral) & " " & quoted form of \(pathLiteral) with administrator privileges
        """
    }

    static func write(content: String, to path: String) async throws {
        guard path == SystemHostsFileIO.hostsPath else { throw HostsFileError.unsupportedDestination }
        try await Task.detached(priority: .userInitiated) {
            try perform(content: content, path: path)
        }.value
    }

    private static func perform(content: String, path: String) throws {
        guard !content.contains("\0") else { throw HostsFileError.tooLarge }
        if !isWritable(path) {
            let user = NSUserName()
            guard !user.isEmpty, !user.contains(where: { $0.isNewline || $0 == "\0" }) else {
                throw HostsFileError.writeFailed
            }
            try runAppleScript(grantScript(user: user, path: path))
            guard isWritable(path) else { throw HostsFileError.writeFailed }
        }
        do {
            try writeInPlace(content: content, to: path)
        } catch {
            throw HostsFileError.writeFailed
        }
    }

    private static func isWritable(_ path: String) -> Bool {
        access(path, W_OK) == 0
    }

    private static func writeInPlace(content: String, to path: String) throws {
        let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
        do {
            try handle.truncate(atOffset: 0)
            try handle.write(contentsOf: Data(content.utf8))
            try handle.synchronize()
            try handle.close()
        } catch {
            try? handle.close()
            throw error
        }
    }

    private static func runAppleScript(_ source: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", source]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        process.waitUntilExit()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let message = String(data: data, encoding: .utf8) ?? ""
        guard process.terminationStatus == 0 else {
            logger.error("Hosts write failed with status \(process.terminationStatus, privacy: .public)")
            if message.contains("(-128)") {
                throw HostsFileError.cancelled
            }
            throw HostsFileError.writeFailed
        }
    }

    private static func appleScriptString(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}

struct HostsApplyCoordinator: Sendable {
    var hostsPath: String
    var backupDirectory: URL
    var fileIO: any HostsFileIO
    var maximumBackups = 20

    func apply(schemes: [HostScheme]) async throws -> String {
        let original = try fileIO.read(path: hostsPath)
        guard !original.contains("\0"), original.utf8.count <= HostsDocument.maxFileBytes else {
            throw HostsFileError.tooLarge
        }
        let normalized = HostsDocument.normalize(original)
        let region = try HostsDocument.split(normalized)
        let next = try HostsDocument.compose(region: region, schemes: schemes)
        if next == normalized {
            return normalized
        }
        if next.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw HostsFileError.emptyResult
        }
        try saveBackup(original)
        try await fileIO.write(content: next, to: hostsPath)
        let verified = try fileIO.read(path: hostsPath)
        guard HostsDocument.normalize(verified) == next else {
            throw HostsFileError.verificationFailed
        }
        return next
    }

    func restore(fileName: String) async throws -> String {
        guard HostsBackupCatalog.isSafeName(fileName) else { throw HostsFileError.unsupportedDestination }
        let url = backupDirectory.appendingPathComponent(fileName, isDirectory: false)
        let directory = backupDirectory.standardizedFileURL
        guard url.deletingLastPathComponent().standardizedFileURL == directory else {
            throw HostsFileError.unsupportedDestination
        }
        try HostsPathCheck.requireRegularFile(url.path)
        let data = try Data(contentsOf: url)
        guard data.count <= HostsDocument.maxFileBytes else { throw HostsFileError.tooLarge }
        guard let text = String(data: data, encoding: .utf8), !text.contains("\0") else {
            throw HostsFileError.unreadable
        }
        let next = HostsDocument.normalize(text)
        if next.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw HostsFileError.emptyResult
        }
        let original = try fileIO.read(path: hostsPath)
        guard !original.contains("\0"), original.utf8.count <= HostsDocument.maxFileBytes else {
            throw HostsFileError.tooLarge
        }
        let normalized = HostsDocument.normalize(original)
        if next == normalized {
            return normalized
        }
        try saveBackup(original)
        try await fileIO.write(content: next, to: hostsPath)
        let verified = try fileIO.read(path: hostsPath)
        guard HostsDocument.normalize(verified) == next else {
            throw HostsFileError.verificationFailed
        }
        return next
    }

    private func saveBackup(_ original: String) throws {
        do {
            try FileManager.default.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let stamp = formatter.string(from: Date())
            let token = UUID().uuidString.prefix(4)
            let url = backupDirectory.appendingPathComponent("hosts-\(stamp)-\(token).hosts")
            try Data(original.utf8).write(to: url, options: .atomic)
            let files = try FileManager.default.contentsOfDirectory(
                at: backupDirectory,
                includingPropertiesForKeys: nil
            ).filter { $0.pathExtension == "hosts" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
            if files.count > maximumBackups {
                for extra in files.prefix(files.count - maximumBackups) {
                    try? FileManager.default.removeItem(at: extra)
                }
            }
        } catch {
            throw HostsFileError.backupFailed
        }
    }
}

struct HostsBackup: Equatable, Identifiable, Sendable {
    var name: String
    var date: Date

    var id: String { name }
}

enum HostsBackupCatalog {
    static func isSafeName(_ name: String) -> Bool {
        name.range(
            of: #"^hosts-[0-9]{8}-[0-9]{6}-[A-Za-z0-9]+\.hosts$"#,
            options: .regularExpression
        ) != nil
    }

    static func entries(in directory: URL) -> [HostsBackup] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
        return files.compactMap { url in
            let name = url.lastPathComponent
            guard isSafeName(name), let date = date(fromFileName: name) else { return nil }
            guard (try? HostsPathCheck.requireRegularFile(url.path)) != nil else { return nil }
            return HostsBackup(name: name, date: date)
        }
        .sorted { lhs, rhs in
            if lhs.date != rhs.date { return lhs.date > rhs.date }
            return lhs.name > rhs.name
        }
    }

    static func date(fromFileName name: String) -> Date? {
        guard isSafeName(name) else { return nil }
        let stem = name.dropFirst("hosts-".count).dropLast(".hosts".count)
        let parts = stem.split(separator: "-")
        guard parts.count >= 2 else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.date(from: "\(parts[0])-\(parts[1])")
    }
}
