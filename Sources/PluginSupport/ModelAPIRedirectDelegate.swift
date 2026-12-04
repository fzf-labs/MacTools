import Foundation

final class ModelAPIRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        // Redirected requests carry user text and custom API-key headers.
        // Permit path changes only within the originally configured origin.
        guard let original = task.originalRequest, let origin = original.url,
              let target = request.url,
              target.user == nil, target.password == nil,
              target.scheme?.lowercased() == origin.scheme?.lowercased(),
              target.host?.lowercased() == origin.host?.lowercased(),
              effectivePort(target) == effectivePort(origin) else {
            completionHandler(nil)
            return
        }
        // URL loading can strip authentication even on a same-origin redirect.
        var redirect = request
        for header in ["Authorization", "api-key", "x-api-key", "anthropic-version", "x-goog-api-key"] {
            redirect.setValue(original.value(forHTTPHeaderField: header), forHTTPHeaderField: header)
        }
        completionHandler(redirect)
    }

    private func effectivePort(_ url: URL) -> Int {
        url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 80)
    }
}
