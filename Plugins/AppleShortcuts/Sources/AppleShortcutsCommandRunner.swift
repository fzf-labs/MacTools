import Foundation

struct AppleShortcutsCommandResult: Equatable, Sendable {
    let exitCode: Int32
    let standardOutput: String
    let standardError: String
    let outputWasTruncated: Bool
}

enum AppleShortcutsCommandError: Error, Equatable {
    case executableUnavailable
    case timedOut
    case malformedOutput
    case launchFailed(Int32)
    case nonzeroExit(AppleShortcutsCommandResult)
}

protocol AppleShortcutsCommandRunning: Sendable {
    var isExecutableAvailable: Bool { get }
    func listShortcuts() async throws -> [AppleShortcutItem]
    func listFolders() async throws -> [AppleShortcutFolder]
    func listShortcuts(inFolder id: UUID) async throws -> [AppleShortcutItem]
    func runShortcut(id: UUID) async throws -> AppleShortcutsCommandResult
    func viewShortcut(name: String) async throws
}

struct ProcessAppleShortcutsCommandRunner: AppleShortcutsCommandRunning {
    static let executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
    static let maximumCapturedByteCount = 64 * 1_024
    static let discoveryTimeout: TimeInterval = 15
    static let runTimeout: TimeInterval = 300
    static let actionExecutionTimeoutGraceSeconds: TimeInterval = 1

    private let commandURL: URL
    private let discoveryDeadline: TimeInterval
    private let runDeadline: TimeInterval
    private let maximumCapturedByteCount: Int
    private let beforeProcessLaunch: (@Sendable () -> Void)?

    init(
        commandURL: URL = Self.executableURL,
        discoveryTimeout: TimeInterval = Self.discoveryTimeout,
        runTimeout: TimeInterval = Self.runTimeout,
        maximumCapturedByteCount: Int = Self.maximumCapturedByteCount,
        beforeProcessLaunch: (@Sendable () -> Void)? = nil
    ) {
        self.commandURL = commandURL
        discoveryDeadline = discoveryTimeout
        runDeadline = runTimeout
        self.maximumCapturedByteCount = maximumCapturedByteCount
        self.beforeProcessLaunch = beforeProcessLaunch
    }

    var isExecutableAvailable: Bool {
        FileManager.default.isExecutableFile(atPath: commandURL.path)
    }

    func listShortcuts() async throws -> [AppleShortcutItem] {
        let result = try await execute(["list", "--show-identifiers"], timeout: discoveryDeadline)
        return try parsedShortcuts(result)
    }

    func listFolders() async throws -> [AppleShortcutFolder] {
        let result = try await execute(
            ["list", "--folders", "--show-identifiers"],
            timeout: discoveryDeadline
        )
        guard !result.outputWasTruncated else {
            throw AppleShortcutsCommandError.malformedOutput
        }
        let folders: [AppleShortcutFolder]
        do {
            folders = try AppleShortcutsListParser.parseFolders(result.standardOutput)
        } catch {
            throw AppleShortcutsCommandError.malformedOutput
        }
        guard result.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !folders.isEmpty else {
            throw AppleShortcutsCommandError.malformedOutput
        }
        return folders
    }

    func listShortcuts(inFolder id: UUID) async throws -> [AppleShortcutItem] {
        let result = try await execute(
            ["list", "--folder-name", id.uuidString, "--show-identifiers"],
            timeout: discoveryDeadline
        )
        return try parsedShortcuts(result)
    }

    func runShortcut(id: UUID) async throws -> AppleShortcutsCommandResult {
        try await execute(["run", id.uuidString], timeout: runDeadline)
    }

    func viewShortcut(name: String) async throws {
        _ = try await execute(["view", "--", name], timeout: discoveryDeadline)
    }

    private func parsedShortcuts(_ result: AppleShortcutsCommandResult) throws -> [AppleShortcutItem] {
        guard !result.outputWasTruncated else {
            throw AppleShortcutsCommandError.malformedOutput
        }
        let shortcuts: [AppleShortcutItem]
        do {
            shortcuts = try AppleShortcutsListParser.parse(result.standardOutput)
        } catch {
            throw AppleShortcutsCommandError.malformedOutput
        }
        guard result.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !shortcuts.isEmpty else {
            throw AppleShortcutsCommandError.malformedOutput
        }
        return shortcuts
    }

    private func execute(
        _ arguments: [String],
        timeout: TimeInterval
    ) async throws -> AppleShortcutsCommandResult {
        try Task.checkCancellation()
        guard FileManager.default.isExecutableFile(atPath: commandURL.path) else {
            throw AppleShortcutsCommandError.executableUnavailable
        }
        let output: PluginCommandOutput
        do {
            output = try await PluginCommandRunner.run(
                PluginCommand(
                    executable: commandURL.path,
                    arguments: arguments,
                    environment: safeEnvironment(),
                    timeout: timeout,
                    maximumCapturedByteCount: maximumCapturedByteCount,
                    terminateDescendantsAfterExit: true
                ),
                beforeLaunch: beforeProcessLaunch
            )
        } catch let error as POSIXError {
            throw AppleShortcutsCommandError.launchFailed(error.code.rawValue)
        }

        if output.timedOut { throw AppleShortcutsCommandError.timedOut }
        guard let exitCode = output.exitCode else { throw POSIXError(.ECHILD) }
        let result = AppleShortcutsCommandResult(
            exitCode: exitCode,
            standardOutput: output.standardOutput,
            standardError: output.standardError,
            outputWasTruncated: output.outputWasTruncated
        )
        guard result.exitCode == 0 else {
            throw AppleShortcutsCommandError.nonzeroExit(result)
        }
        return result
    }

    private func safeEnvironment() -> [String: String] {
        var environment = [
            "HOME": NSHomeDirectory(),
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "TMPDIR": NSTemporaryDirectory(),
        ]
        let inherited = ProcessInfo.processInfo.environment
        for key in ["LANG", "LC_ALL", "USER", "LOGNAME"] {
            if let value = inherited[key] { environment[key] = value }
        }
        return environment
    }
}
