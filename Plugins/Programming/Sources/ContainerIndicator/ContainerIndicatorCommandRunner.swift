import Foundation

public struct ContainerCommandResult: Equatable, Sendable {
    public let exitCode: Int32
    public let standardOutput: String
    public let standardError: String

    public init(exitCode: Int32, standardOutput: String, standardError: String) {
        self.exitCode = exitCode
        self.standardOutput = standardOutput
        self.standardError = standardError
    }
}

public enum ContainerCommandError: LocalizedError, Sendable {
    case timedOut

    public var errorDescription: String? {
        switch self {
        case .timedOut:
            return "The container command did not finish in time."
        }
    }
}

public protocol ContainerCommandRunning: Sendable {
    func run(
        executable: String,
        arguments: [String]
    ) async throws -> ContainerCommandResult
}

/// Finds the `container` command-line tool without trusting the caller's PATH.
public enum ContainerExecutableLocator {
    public static let standardPaths = [
        "/opt/homebrew/bin/container",
        "/usr/local/bin/container",
        "/usr/bin/container",
        "\(NSHomeDirectory())/.local/bin/container",
    ]

    public static func locate(
        fileManager: FileManager = .default,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String? {
        for path in standardPaths where isValidExecutable(at: path, fileManager: fileManager) {
            return path
        }

        for entry in (environment["PATH"] ?? "").split(separator: ":") {
            let candidate = URL(fileURLWithPath: String(entry))
                .appendingPathComponent("container").path
            if isValidExecutable(at: candidate, fileManager: fileManager) {
                return candidate
            }
        }

        return nil
    }

    public static func isValidExecutable(
        at rawPath: String,
        fileManager: FileManager = .default
    ) -> Bool {
        let url = URL(fileURLWithPath: rawPath).standardizedFileURL
        guard url.lastPathComponent == "container" else { return false }

        var isDirectory: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory)
            && !isDirectory.boolValue
            && fileManager.isExecutableFile(atPath: url.path)
    }
}

public struct ContainerCommandRunner: ContainerCommandRunning {
    public static let defaultTimeout: TimeInterval = 120
    private static let environmentPathDirectories = [
        "/opt/homebrew/bin",
        "/usr/local/bin",
        "/usr/bin",
        "/bin",
        "/usr/sbin",
        "/sbin",
        "\(NSHomeDirectory())/.local/bin",
    ]

    private let timeout: TimeInterval

    public init(timeout: TimeInterval = ContainerCommandRunner.defaultTimeout) {
        self.timeout = timeout
    }

    public func run(
        executable: String,
        arguments: [String]
    ) async throws -> ContainerCommandResult {
        let output = try await PluginCommandRunner.run(PluginCommand(
            executable: executable,
            arguments: arguments,
            environment: Self.environment(environment: ProcessInfo.processInfo.environment),
            timeout: max(1, timeout)
        ))
        if output.timedOut { throw ContainerCommandError.timedOut }
        return ContainerCommandResult(
            exitCode: output.exitCode ?? 1,
            standardOutput: output.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines),
            standardError: output.standardError.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private static func environment(
        environment: [String: String]
    ) -> [String: String] {
        var resolved = environment
        var components = (environment["PATH"] ?? "").components(separatedBy: ":")
        for directory in environmentPathDirectories where !components.contains(directory) {
            components.insert(directory, at: 0)
        }
        resolved["PATH"] = components.joined(separator: ":")
        return resolved
    }
}
