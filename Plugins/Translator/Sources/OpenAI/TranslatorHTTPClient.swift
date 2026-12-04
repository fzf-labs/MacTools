import Foundation

protocol TranslatorHTTPClient: Sendable {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

extension URLSession: TranslatorHTTPClient {
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard request.url != nil else { throw OpenAICompatibleClientError.invalidResponse }
        let (data, response) = try await data(
            for: request,
            delegate: TranslatorRedirectDelegate()
        )

        guard let httpResponse = response as? HTTPURLResponse else {
            throw OpenAICompatibleClientError.invalidResponse
        }

        return (data, httpResponse)
    }
}

typealias TranslatorRedirectDelegate = ModelAPIRedirectDelegate
