import CoreGraphics
import Foundation
import MacToolsPluginKit

enum DisplayWriteResult: Equatable, Sendable {
    case succeeded
    case failed(message: String)
}

struct DisplayLevelWrite: Sendable {
    let id: UInt64
    let value: Double
    let needsReadback: Bool
}

@MainActor
final class DisplayWriteLifecycle<Backend> {
    enum Interruption { case timedOut, cancelled }
    enum RetiredResolution { case actualOutcome, invalidated }

    struct RetiredWrite {
        let backend: Backend
        var resolution: RetiredResolution
    }

    private struct Waiter {
        let displayID: CGDirectDisplayID
        let continuation: CheckedContinuation<DisplayWriteResult, Never>
        var timeout: Task<Void, Never>?
    }

    private(set) var latestID: UInt64 = 0
    private var waiters: [UInt64: Waiter] = [:]
    private var retired: [UInt64: RetiredWrite] = [:]
    private var invalidated: Set<UInt64> = []

    var timeoutCount: Int { waiters.values.lazy.filter { $0.timeout != nil }.count }

    func nextID() -> UInt64 {
        latestID &+= 1
        return latestID
    }

    func wait(
        for displayID: CGDirectDisplayID,
        timeout: Duration,
        start: (UInt64) -> Void,
        onInterruption: @escaping @MainActor @Sendable (UInt64, Interruption) -> Void
    ) async -> DisplayWriteResult {
        let id = nextID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(returning: .failed(message: PluginKitLocalization.actionUnavailable))
                    return
                }
                let task = Task { @MainActor in
                    do { try await Task.sleep(for: timeout) } catch { return }
                    onInterruption(id, .timedOut)
                }
                waiters[id] = Waiter(displayID: displayID, continuation: continuation, timeout: task)
                start(id)
            }
        } onCancel: {
            Task { @MainActor in onInterruption(id, .cancelled) }
        }
    }

    func displayID(for id: UInt64) -> CGDirectDisplayID? { waiters[id]?.displayID }

    func resolve(_ id: UInt64, with result: DisplayWriteResult) {
        guard let waiter = waiters.removeValue(forKey: id) else { return }
        waiter.timeout?.cancel()
        waiter.continuation.resume(returning: result)
    }

    func deferInterruptionIfRetired(_ id: UInt64, invalidating: Bool) -> Bool {
        guard retired[id] != nil else { return false }
        if invalidating { retired[id]?.resolution = .invalidated }
        stopTimeout(id)
        return true
    }

    func deferInterruptionForDispatchedWrite(_ id: UInt64, invalidating: Bool) {
        if invalidating { invalidated.insert(id) }
        stopTimeout(id)
    }

    func retire(_ id: UInt64, backend: Backend) {
        stopTimeout(id)
        let resolution: RetiredResolution = takeInvalidation(id) ? .invalidated : .actualOutcome
        retired[id] = RetiredWrite(backend: backend, resolution: resolution)
    }

    func takeRetired(_ id: UInt64) -> RetiredWrite? { retired.removeValue(forKey: id) }
    func takeInvalidation(_ id: UInt64) -> Bool { invalidated.remove(id) != nil }

    func finishAll(cleanup: (Backend) -> Void) {
        for write in retired.values { cleanup(write.backend) }
        retired.removeAll()
        invalidated.removeAll()
        for id in Array(waiters.keys) { resolve(id, with: .failed(message: PluginKitLocalization.actionUnavailable)) }
    }

    private func stopTimeout(_ id: UInt64) {
        waiters[id]?.timeout?.cancel()
        waiters[id]?.timeout = nil
    }
}

struct DisplayWriteDeadlines {
    private var next: [CGDirectDisplayID: ContinuousClock.Instant] = [:]

    mutating func reserve(for displayID: CGDirectDisplayID, now: ContinuousClock.Instant, interval: Duration) -> Duration {
        let start = max(now, next[displayID] ?? now)
        next[displayID] = start.advanced(by: interval)
        return now.duration(to: start)
    }
}

final class DisplayWriteWorker: @unchecked Sendable {
    private let lock = NSLock()
    private var deadlines = DisplayWriteDeadlines()

    func submit(
        for displayID: CGDirectDisplayID,
        minimumInterval: TimeInterval,
        write: @escaping @Sendable () throws -> Double?,
        completion: @escaping @MainActor @Sendable (Result<Double?, Error>) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async {
            let delay = self.lock.withLock {
                self.deadlines.reserve(for: displayID, now: .now, interval: .seconds(minimumInterval))
            }
            if delay > .zero {
                let parts = delay.components
                Thread.sleep(forTimeInterval: Double(parts.seconds) + Double(parts.attoseconds) / 1e18)
            }
            let result = Result(catching: write)
            DispatchQueue.main.async { completion(result) }
        }
    }
}
