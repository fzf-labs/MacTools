import Foundation

/// Keeps one recording start in flight and drops a completion that arrives after cancellation.
@MainActor
final class RecordingStartGate {
    private var task: Task<Void, Never>?
    private var generation: UInt64 = 0
    var isPreparing: Bool { task != nil }

    func start(_ request: RecordingRequest,
               completion: @escaping @MainActor (Result<RecordingRequest, Error>) -> Void) {
        guard task == nil else { return }
        generation &+= 1
        let token = generation
        task = Task { [weak self] in
            await Task.yield()
            guard let self, generation == token, !Task.isCancelled else { return }
            task = nil
            completion(.success(request))
        }
    }

    func cancel() { generation &+= 1; task?.cancel(); task = nil }
}
