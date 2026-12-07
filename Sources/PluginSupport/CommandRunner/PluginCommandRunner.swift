import Darwin
import Foundation
import MacToolsPluginKit

struct PluginCommand: Sendable {
    let executable: String
    let arguments: [String]
    let environment: [String: String]
    let timeout: TimeInterval
    var workingDirectory: String?
    var maximumCapturedByteCount: Int?
    var terminateDescendantsAfterExit = false
}

struct PluginCommandOutput: Sendable {
    let standardOutput: String
    let standardError: String
    let outputWasTruncated: Bool
    let waitStatus: Int32?
    let timedOut: Bool

    var signal: Int32? {
        guard let waitStatus else { return nil }
        let signal = waitStatus & 0x7f
        return signal == 0 ? nil : signal
    }

    var exitCode: Int32? {
        guard let waitStatus else { return nil }
        if let signal { return 128 + signal }
        return (waitStatus >> 8) & 0xff
    }
}

enum PluginCommandRunner {
    static func run(
        _ command: PluginCommand,
        beforeLaunch: (@Sendable () -> Void)? = nil
    ) async throws -> PluginCommandOutput {
        try Task.checkCancellation()
        let execution = PluginCommandExecution(command: command)
        let output = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                beforeLaunch?()
                execution.start(continuation: continuation, cancelled: Task.isCancelled)
            }
        } onCancel: {
            execution.cancel()
        }
        try Task.checkCancellation()
        return output
    }
}

private final class PluginCommandExecution: @unchecked Sendable {
    private typealias Continuation = CheckedContinuation<PluginCommandOutput, Error>

    private let command: PluginCommand
    private let controlQueue = DispatchQueue(label: "cc.ggbond.mactools.plugin-command.control", qos: .utility)
    private let ioQueue = DispatchQueue(label: "cc.ggbond.mactools.plugin-command.io", qos: .utility)

    // Only controlQueue accesses these properties.
    private var continuation: Continuation?
    private var lease: PluginProcessGroupLease?
    private var standardOutput: PluginCommandReadPipe?
    private var standardError: PluginCommandReadPipe?
    private var timeoutWork: DispatchWorkItem?
    private var killWork: DispatchWorkItem?
    private var drainWork: DispatchWorkItem?
    private var cancelled = false
    private var timedOut = false
    private var leaderExited = false
    private var waitingForGroupCleanup = false
    private var forceKillSent = false
    private var closedPipes = 0

    init(command: PluginCommand) {
        self.command = command
    }

    func start(
        continuation: CheckedContinuation<PluginCommandOutput, Error>,
        cancelled: Bool
    ) {
        controlQueue.async { [self] in
            guard !cancelled, !self.cancelled else {
                continuation.resume(throwing: CancellationError())
                return
            }

            do {
                let process = try command.spawn()
                let lease = PluginProcessGroupLease(processID: process.pid)
                self.continuation = continuation
                self.lease = lease
                readPipes(output: process.outputDescriptor, error: process.errorDescriptor)
                scheduleTimeout()
                DispatchQueue.global(qos: .utility).async { [self] in
                    let observedExit = lease.waitForLeaderExit()
                    controlQueue.async { [self] in processExited(observedExit: observedExit) }
                }
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    func cancel() {
        controlQueue.async { [self] in
            cancelled = true
            guard continuation != nil else { return }
            timeoutWork?.cancel()
            drainWork?.cancel()
            if leaderExited {
                cleanUpGroupAfterExit()
            } else {
                terminateGroup()
            }
        }
    }

    private func readPipes(output: Int32, error: Int32) {
        let outputPipe = PluginCommandReadPipe(descriptor: output, byteLimit: command.maximumCapturedByteCount)
        let errorPipe = PluginCommandReadPipe(descriptor: error, byteLimit: command.maximumCapturedByteCount)
        standardOutput = outputPipe
        standardError = errorPipe
        let didClose: @Sendable () -> Void = { [self] in
            controlQueue.async { [self] in
                closedPipes += 1
                finishIfReady()
            }
        }
        ioQueue.async { [self] in
            outputPipe.start(on: ioQueue, didClose: didClose)
            errorPipe.start(on: ioQueue, didClose: didClose)
        }
    }

    private func scheduleTimeout() {
        guard command.timeout.isFinite else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, continuation != nil, !leaderExited, !cancelled else { return }
            timedOut = true
            terminateGroup()
        }
        timeoutWork = work
        controlQueue.asyncAfter(deadline: .now() + max(0, command.timeout), execute: work)
    }

    private func terminateGroup() {
        guard killWork == nil, !forceKillSent else { return }
        lease?.signal(SIGTERM)
        let work = DispatchWorkItem { [weak self] in self?.forceKillGroup() }
        killWork = work
        controlQueue.asyncAfter(deadline: .now() + .milliseconds(250), execute: work)
    }

    private func forceKillGroup() {
        guard continuation != nil, !forceKillSent else { return }
        lease?.signal(SIGKILL)
        forceKillSent = true
        if leaderExited { closePipesAfterDraining() }
    }

    private func processExited(observedExit: Bool) {
        guard continuation != nil else { return }
        leaderExited = true
        timeoutWork?.cancel()

        if !observedExit {
            closePipesAfterDraining()
        } else if command.terminateDescendantsAfterExit || timedOut || cancelled {
            cleanUpGroupAfterExit()
        } else if closedPipes == 2 {
            finishIfReady()
        } else {
            // Descendants may retain inherited writers after the leader exits.
            let work = DispatchWorkItem { [weak self] in self?.forceKillGroup() }
            drainWork = work
            controlQueue.asyncAfter(deadline: .now() + .milliseconds(200), execute: work)
        }
    }

    private func cleanUpGroupAfterExit() {
        // The unreaped leader keeps the group ID reserved. A failed census
        // falls back to the same escalation used when a descendant is present.
        if forceKillSent || lease?.remainingMemberPIDs()?.isEmpty == true {
            closePipesAfterDraining()
        } else {
            waitingForGroupCleanup = true
            terminateGroup()
        }
    }

    private func closePipesAfterDraining() {
        guard let standardOutput, let standardError else { return }
        waitingForGroupCleanup = false
        ioQueue.async {
            standardOutput.drain()
            standardError.drain()
            standardOutput.close()
            standardError.close()
        }
        finishIfReady()
    }

    private func finishIfReady() {
        guard let continuation, leaderExited, !waitingForGroupCleanup, closedPipes == 2,
              let standardOutput, let standardError
        else { return }

        self.continuation = nil
        timeoutWork?.cancel()
        killWork?.cancel()
        drainWork?.cancel()
        timeoutWork = nil
        killWork = nil
        drainWork = nil
        let waitStatus = lease?.reapLeader()
        lease = nil
        if cancelled {
            continuation.resume(throwing: CancellationError())
            return
        }
        let timedOut = timedOut
        let output = ioQueue.sync {
            PluginCommandOutput(
                standardOutput: standardOutput.text,
                standardError: standardError.text,
                outputWasTruncated: standardOutput.truncated || standardError.truncated,
                waitStatus: waitStatus,
                timedOut: timedOut
            )
        }
        continuation.resume(returning: output)
    }
}

/// All reads and source mutations are serialized on the command's I/O queue.
private final class PluginCommandReadPipe: @unchecked Sendable {
    private let descriptor: Int32
    private let byteLimit: Int?
    private var source: DispatchSourceRead?
    private var data = Data()
    private(set) var truncated = false

    var text: String { String(decoding: data, as: UTF8.self) }

    init(descriptor: Int32, byteLimit: Int?) {
        self.descriptor = descriptor
        self.byteLimit = byteLimit.map { max(0, $0) }
    }

    func start(on queue: DispatchQueue, didClose: @escaping @Sendable () -> Void) {
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source.setEventHandler { [weak self] in self?.drain() }
        source.setCancelHandler { [descriptor] in
            Darwin.close(descriptor)
            didClose()
        }
        self.source = source
        source.resume()
    }

    func close() {
        source?.cancel()
        source = nil
    }

    func drain() {
        guard source != nil else { return }
        withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 16 * 1_024) { buffer in
            let bytes = buffer.baseAddress!
            // Yield between bounded batches so sustained output cannot delay cleanup.
            for _ in 0..<16 {
                let count = Darwin.read(descriptor, bytes, buffer.count)
                if count > 0 {
                    let captured = byteLimit.map { min(count, $0 - data.count) } ?? count
                    truncated = truncated || captured < count
                    data.append(bytes, count: captured)
                } else {
                    if count < 0, errno == EINTR { continue }
                    if count == 0 || errno != EAGAIN { close() }
                    return
                }
            }
        }
    }
}
