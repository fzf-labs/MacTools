import Foundation

enum SystemStatusCommandCompletion: Equatable, Sendable {
    case completed
    case timedOut
}

struct SystemStatusCommandResult: Equatable, Sendable {
    let standardOutput: String
    let standardError: String
    let terminationStatus: Int32
    let completion: SystemStatusCommandCompletion
}

enum SystemStatusCommandRunner {
    static func run(
        path: String,
        arguments: [String],
        timeout: TimeInterval
    ) async -> SystemStatusCommandResult? {
        guard let output = try? await PluginCommandRunner.run(PluginCommand(
            executable: path,
            arguments: arguments,
            environment: ProcessInfo.processInfo.environment,
            timeout: timeout
        )) else { return nil }

        return SystemStatusCommandResult(
            standardOutput: output.standardOutput,
            standardError: output.standardError,
            terminationStatus: output.signal ?? output.exitCode ?? -1,
            completion: output.timedOut ? .timedOut : .completed
        )
    }
}
