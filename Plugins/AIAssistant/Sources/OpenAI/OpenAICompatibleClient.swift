import Foundation
import MacToolsPluginKit

/// Abstraction over text-processing backends so the coordinator can be tested
/// with a fake client instead of a live HTTP session.
protocol AIProcessing: Sendable {
    func complete(
        prompt: String,
        systemPrompt: String?,
        configuration: OpenAICompatibleConfiguration,
        apiKey: String
    ) async throws -> AIProcessResult
}

struct OpenAICompatibleClient: AIProcessing, Sendable {
    private let httpClient: any AIAssistantHTTPClient
    private let timeout: TimeInterval
    private let localization: PluginLocalization

    init(
        httpClient: any AIAssistantHTTPClient = URLSession.shared,
        timeout: TimeInterval = 30,
        localization: PluginLocalization = PluginLocalization(bundle: .main)
    ) {
        self.httpClient = httpClient
        self.timeout = timeout
        self.localization = localization
    }

    /// Processes arbitrary text through the given prompt and returns the model output,
    /// including an optional reasoning segment when the model provides one.
    func complete(
        prompt: String,
        systemPrompt: String?,
        configuration: OpenAICompatibleConfiguration,
        apiKey: String
    ) async throws -> AIProcessResult {
        var request = URLRequest(
            url: try configuration.endpointURL(),
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: timeout
        )
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        try ModelAPIExchange.configure(
            &request, format: configuration.apiFormat, model: configuration.normalizedModel,
            prompt: prompt, systemPrompt: systemPrompt, temperature: configuration.temperature,
            reasoningRequested: configuration.reasoningRequested, apiKey: apiKey
        )

        let data = try await execute(request)
        do {
            let output = try ModelAPIExchange.output(from: data, format: configuration.apiFormat)
            return AIProcessResult(
                providerTitle: localization.string("openAIClient.providerTitle", defaultValue: "AI 助手"),
                text: output.text,
                reasoningText: output.reasoning,
                sourceText: "",
                promptName: ""
            )
        } catch ModelAPIExchange.Failure.emptyResponse {
            throw OpenAICompatibleClientError.emptyResponse
        } catch ModelAPIExchange.Failure.requestFailed {
            throw OpenAICompatibleClientError.requestFailed
        } catch {
            throw OpenAICompatibleClientError.parseFailed
        }
    }

    func listModels(configuration: OpenAICompatibleConfiguration, apiKey: String) async throws -> [String] {
        var request = URLRequest(
            url: try configuration.modelsEndpointURL(),
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: timeout
        )
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        ModelAPIExchange.authorize(&request, format: configuration.apiFormat, apiKey: apiKey)
        let data = try await execute(request)
        let decoder = JSONDecoder()
        do {
            let ids: [String]
            if configuration.apiFormat == .geminiGenerateContent {
                let models = try decoder.decode(GeminiModelsResponse.self, from: data).models ?? []
                ids = models.filter { $0.supportedGenerationMethods?.contains("generateContent") ?? true }
                    .compactMap { ModelAPIFormat.geminiModelID($0.name) }
            } else {
                ids = try decoder.decode(OpenAIModelsResponse.self, from: data).data.map(\.id)
            }
            return ids.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        } catch {
            throw OpenAICompatibleClientError.parseFailed
        }
    }

    private func execute(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await httpClient.data(for: request)
        } catch let error as OpenAICompatibleClientError {
            throw error
        } catch {
            try Task.checkCancellation()
            AIAssistantLog.provider.error("Model request transport error")
            throw OpenAICompatibleClientError.requestFailed
        }

        guard (200 ... 299).contains(response.statusCode) else {
            let serverMessage = Self.extractErrorMessage(from: data)
            // Response bodies can contain user text. Log only the status.
            AIAssistantLog.provider.error("Model request failed with status \(response.statusCode, privacy: .private)")
            if response.statusCode == 401 || response.statusCode == 403 {
                throw OpenAICompatibleClientError.unauthorized(message: serverMessage)
            }
            throw OpenAICompatibleClientError.requestFailed(message: serverMessage ?? "HTTP \(response.statusCode)")
        }
        return data
    }

    /// Extracts a user-presentable error message from a non-2xx response body.
    /// For valid JSON (object or array) only an explicit message-like field is
    /// used; JSON payloads without such a field return `nil` so raw provider
    /// text (which can echo prompt content) is never surfaced. The trimmed
    /// raw-text fallback applies only to non-JSON bodies.
    private static func extractErrorMessage(from data: Data) -> String? {
        if let json = try? JSONSerialization.jsonObject(with: data) {
            guard let json = json as? [String: Any] else { return nil }
            if let errorObj = json["error"] as? [String: Any],
               let msg = errorObj["message"] as? String,
               !msg.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return msg.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let msg = json["message"] as? String,
               !msg.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return msg.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return nil
        }
        if let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty,
           text.count <= 400,
           !text.lowercased().contains("<html") {
            return text
        }
        return nil
    }

}

enum OpenAICompatibleClientError: Error, Equatable, Sendable {
    case invalidResponse
    case requestFailed(message: String?)
    case unauthorized(message: String?)
    case emptyResponse
    case parseFailed

    static var requestFailed: Self { .requestFailed(message: nil) }
    static var unauthorized: Self { .unauthorized(message: nil) }
}

extension OpenAICompatibleClientError: LocalizedError {
    var errorDescription: String? {
        errorDescription()
    }

    func errorDescription(localization: PluginLocalization = PluginLocalization(bundle: .main)) -> String {
        switch self {
        case let .requestFailed(message):
            if let message, !message.isEmpty {
                return message
            }
            return localization.string("openAIClient.error.requestFailed", defaultValue: "请求失败，请稍后重试")
        case let .unauthorized(message):
            if let message, !message.isEmpty {
                return message
            }
            return localization.string("openAIClient.error.unauthorized", defaultValue: "API Key 无效或无权限")
        case .invalidResponse:
            return localization.string("openAIClient.error.requestFailed", defaultValue: "请求失败，请稍后重试")
        case .emptyResponse:
            return localization.string("openAIClient.error.emptyResponse", defaultValue: "响应为空")
        case .parseFailed:
            return localization.string("openAIClient.error.parseFailed", defaultValue: "无法解析处理结果")
        }
    }
}

private struct OpenAIModelsResponse: Decodable {
    struct Model: Decodable {
        let id: String
    }

    let data: [Model]
}

private struct GeminiModelsResponse: Decodable {
    struct Model: Decodable {
        let name: String
        let supportedGenerationMethods: [String]?
    }

    let models: [Model]?
}
