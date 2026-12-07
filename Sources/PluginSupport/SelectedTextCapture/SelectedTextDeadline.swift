import Foundation

/// Bounds a capture whose native call may keep running after its caller has moved on.
@MainActor
final class SelectedTextDeadline<Value: Sendable> {
    private var continuation: CheckedContinuation<Value, Error>?
    private var worker: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?

    static func run(
        timeout: Duration,
        timeoutError: Error,
        operation: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        let race = SelectedTextDeadline()
        let deadline = ContinuousClock.now + timeout
        let value = try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                race.continuation = continuation
                race.worker = Task.detached(priority: .userInitiated) { [weak race] in
                    do {
                        try Task.checkCancellation()
                        let value = try await operation()
                        await race?.finish(.success(value))
                    } catch {
                        await race?.finish(.failure(error))
                    }
                }
                race.watchdog = Task { @MainActor [weak race] in
                    do { try await ContinuousClock().sleep(until: deadline) } catch { return }
                    race?.finish(.failure(timeoutError))
                }
            }
        } onCancel: {
            Task { @MainActor in race.finish(.failure(CancellationError())) }
        }
        try Task.checkCancellation()
        return value
    }

    private func finish(_ result: Result<Value, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        watchdog?.cancel()
        watchdog = nil
        worker?.cancel()
        worker = nil
        continuation.resume(with: result)
    }
}
