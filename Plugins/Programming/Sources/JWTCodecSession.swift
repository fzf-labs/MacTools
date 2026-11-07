import Combine
import Foundation

struct JWTInspection: Sendable {
    let header: JWTJSONDocument
    let payload: JWTJSONDocument

    var algorithm: String { header.field("alg")?.value ?? "" }

    static func decode(_ input: String) throws -> JWTInspection {
        let decoded = try JWTCodec.decode(input)
        try Task.checkCancellation()
        return try JWTInspection(
            header: JWTJSONDocument(validatedSource: decoded.header),
            payload: JWTJSONDocument(validatedSource: decoded.payload)
        )
    }
}

@MainActor
final class JWTCodecSession: ObservableObject {
    enum State {
        case empty
        case decoding
        case decoded(JWTInspection)
        case failed(JWTCodec.Failure)
    }

    @Published var token: String {
        didSet { scheduleDecode() }
    }
    @Published private(set) var state: State = .empty
    private var decodeTask: Task<Void, Never>?

    init(token: String = "") {
        self.token = token
        scheduleDecode()
    }

    deinit {
        decodeTask?.cancel()
    }

    func reset() {
        token = ""
    }

    private func scheduleDecode() {
        decodeTask?.cancel()
        guard !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            state = .empty
            return
        }
        state = .decoding
        let input = token
        decodeTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(180))
                let worker = Task.detached(priority: .userInitiated) { try JWTInspection.decode(input) }
                let inspection = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: {
                    worker.cancel()
                }
                guard !Task.isCancelled else { return }
                self?.state = .decoded(inspection)
            } catch {
                guard !Task.isCancelled else { return }
                self?.state = .failed(error as? JWTCodec.Failure ?? .invalidToken)
            }
        }
    }
}
