import Darwin
import Foundation

struct SavedScriptProcessResult: Equatable, Sendable {
    let exitCode: Int32
    let standardOutput: String
    let standardError: String
    let outputWasTruncated: Bool
}

enum SavedScriptProcessError: Error, Equatable {
    case executableUnavailable
    case invalidWorkingDirectory
    case timedOut
}

protocol SavedScriptRunning: Sendable {
    func run(_ script: SavedScript) async throws -> SavedScriptProcessResult
}

struct ProcessSavedScriptRunner: SavedScriptRunning {
    static let maximumCapturedByteCount = 64 * 1_024
    static let runDirectoryPrefix = "run-"
    /// Allows bounded pipe draining and process-group cleanup after the script's own deadline.
    static let actionExecutionTimeoutGraceSeconds: TimeInterval = 1
    /// Script timeouts are capped at five minutes. Keeping abandoned source for at most
    /// fifteen minutes leaves generous teardown headroom while also handling PID reuse.
    static let maximumRunDirectoryLifetime: TimeInterval = 15 * 60

    private let temporaryDirectory: URL

    init(temporaryDirectory: URL = FileManager.default.temporaryDirectory) {
        self.temporaryDirectory = temporaryDirectory
        Self.removeAbandonedRunDirectories(in: temporaryDirectory)
    }

    func run(_ script: SavedScript) async throws -> SavedScriptProcessResult {
        try Task.checkCancellation()
        guard FileManager.default.isExecutableFile(atPath: script.kind.executableURL.path) else {
            throw SavedScriptProcessError.executableUnavailable
        }

        let workingDirectory = try resolvedWorkingDirectory(script.workingDirectory)
        let runDirectory = try makeRunDirectory()
        defer { try? FileManager.default.removeItem(at: runDirectory) }
        let sourceURL = try writeTemporarySource(for: script, in: runDirectory)

        let output = try await PluginCommandRunner.run(PluginCommand(
            executable: script.kind.executableURL.path,
            arguments: [sourceURL.path],
            environment: safeEnvironment(),
            timeout: TimeInterval(script.timeoutSeconds),
            workingDirectory: workingDirectory.path,
            maximumCapturedByteCount: Self.maximumCapturedByteCount,
            terminateDescendantsAfterExit: true
        ))
        if output.timedOut { throw SavedScriptProcessError.timedOut }
        guard let exitCode = output.exitCode else { throw POSIXError(.ECHILD) }
        return SavedScriptProcessResult(
            exitCode: exitCode,
            standardOutput: output.standardOutput,
            standardError: output.standardError,
            outputWasTruncated: output.outputWasTruncated
        )
    }

    private func resolvedWorkingDirectory(_ rawPath: String) throws -> URL {
        guard !rawPath.isEmpty else {
            return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        }
        let expanded = (rawPath as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            throw SavedScriptProcessError.invalidWorkingDirectory
        }
        return url
    }

    private func makeRunDirectory() throws -> URL {
        let parent = temporaryDirectory.appendingPathComponent("SavedScripts", isDirectory: true)
        try FileManager.default.createDirectory(
            at: parent,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let directory = parent.appendingPathComponent(
            "\(Self.runDirectoryPrefix)\(getpid())-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700]
        )
        return directory
    }

    private func writeTemporarySource(for script: SavedScript, in directory: URL) throws -> URL {
        let url = directory
            .appendingPathComponent("source")
            .appendingPathExtension(script.kind.fileExtension)
        try Data(script.source.utf8).write(to: url, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return url
    }

    private func safeEnvironment() -> [String: String] {
        var environment = [
            "HOME": NSHomeDirectory(),
            "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            "TMPDIR": NSTemporaryDirectory(),
        ]
        let inherited = ProcessInfo.processInfo.environment
        for key in ["LANG", "LC_ALL", "USER", "LOGNAME"] {
            if let value = inherited[key] { environment[key] = value }
        }
        return environment
    }

    static func removeAbandonedRunDirectories(in temporaryDirectory: URL) {
        let parent = temporaryDirectory.appendingPathComponent("SavedScripts", isDirectory: true)
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: parent,
            includingPropertiesForKeys: [
                .isDirectoryKey,
                .isSymbolicLinkKey,
                .contentModificationDateKey,
            ],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        for child in children {
            guard let values = try? child.resourceValues(
                forKeys: [
                    .isDirectoryKey,
                    .isSymbolicLinkKey,
                    .contentModificationDateKey,
                ]
            ), values.isSymbolicLink != true else {
                continue
            }
            if values.isDirectory == true,
               let ownerPID = ownerPID(from: child.lastPathComponent) {
                let isExpired = values.contentModificationDate.map {
                    Date().timeIntervalSince($0) > maximumRunDirectoryLifetime
                } ?? false
                if isExpired || !processIsAlive(ownerPID) {
                    try? FileManager.default.removeItem(at: child)
                }
            } else if values.isDirectory != true, isLegacySourceFile(child) {
                // Remove plaintext files written by runner versions before per-run directories.
                try? FileManager.default.removeItem(at: child)
            }
        }
    }

    private static func isLegacySourceFile(_ url: URL) -> Bool {
        let supportedExtensions = Set(SavedScriptKind.allCases.map(\.fileExtension))
        guard supportedExtensions.contains(url.pathExtension.lowercased()) else { return false }
        return UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil
    }

    private static func ownerPID(from name: String) -> pid_t? {
        guard name.hasPrefix(runDirectoryPrefix) else { return nil }
        let suffix = name.dropFirst(runDirectoryPrefix.count)
        guard let separator = suffix.firstIndex(of: "-"),
              let pid = Int32(suffix[..<separator]), pid > 0 else {
            return nil
        }
        return pid
    }

    private static func processIsAlive(_ pid: pid_t) -> Bool {
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }
}
