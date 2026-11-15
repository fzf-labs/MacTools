import Foundation

enum ModelTranslationExchange {
    static func configure(
        _ request: inout URLRequest,
        format: TranslatorModelAPIFormat,
        model: String,
        prompt: String,
        apiKey: String
    ) throws {
        let encoder = JSONEncoder()
        switch format {
        case .chatCompletions:
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            request.setValue(apiKey, forHTTPHeaderField: "api-key")
            request.httpBody = try encoder.encode(OpenAIChatCompletionsRequest(
                model: model, messages: [.init(role: "user", content: prompt)], temperature: 0.2, stream: false
            ))
        case .responses:
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            request.httpBody = try encoder.encode(ResponsesRequest(model: model, input: prompt))
        case .claudeMessages:
            if request.url?.host?.lowercased() == "api.anthropic.com" {
                request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
                request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
            } else {
                request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
                request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            }
            request.httpBody = try encoder.encode(ClaudeRequest(
                model: model, messages: [.init(role: "user", content: prompt)]
            ))
        case .geminiGenerateContent:
            request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
            request.httpBody = try encoder.encode(GeminiRequest(contents: [.init(parts: [.init(text: prompt)])]))
        }
    }

    static func text(from data: Data, format: TranslatorModelAPIFormat) throws -> String {
        let decoder = JSONDecoder()
        let parts: [String]
        do {
            switch format {
            case .chatCompletions:
                let response = try decoder.decode(OpenAIChatCompletionsResponse.self, from: data)
                guard let content = response.choices.first?.message.content else {
                    throw OpenAICompatibleClientError.parseFailed
                }
                parts = [content]
            case .responses:
                let response = try decoder.decode(ResponsesResult.self, from: data)
                guard response.status == nil || response.status == "completed" else {
                    throw OpenAICompatibleClientError.requestFailed
                }
                parts = response.output.filter { $0.type == "message" }
                    .flatMap { $0.content ?? [] }.filter { $0.type == "output_text" }.compactMap(\.text)
            case .claudeMessages:
                let response = try decoder.decode(ClaudeResult.self, from: data)
                guard !["max_tokens", "model_context_window_exceeded", "refusal"].contains(response.stop_reason ?? "") else {
                    throw OpenAICompatibleClientError.requestFailed
                }
                parts = response.content.filter { $0.type == "text" }.compactMap(\.text)
            case .geminiGenerateContent:
                let response = try decoder.decode(GeminiResult.self, from: data)
                let candidate = response.candidates?.first
                guard candidate?.finishReason == nil || candidate?.finishReason == "STOP" else {
                    throw OpenAICompatibleClientError.requestFailed
                }
                parts = (candidate?.content?.parts ?? []).filter { $0.thought != true }.compactMap(\.text)
            }
        } catch let error as OpenAICompatibleClientError {
            throw error
        } catch {
            throw OpenAICompatibleClientError.parseFailed
        }

        let text = parts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw OpenAICompatibleClientError.emptyResponse }
        return text
    }

    private struct ResponsesRequest: Encodable {
        let model: String
        let input: String
        let store = false
    }

    private struct ClaudeRequest: Encodable {
        let model: String
        let messages: [OpenAIChatCompletionsRequest.Message]
        let max_tokens = 8_192
    }

    private struct GeminiRequest: Encodable {
        let contents: [Content]

        struct Content: Encodable {
            let parts: [Part]
        }

        struct Part: Encodable {
            let text: String
        }
    }

    private struct TextBlock: Decodable {
        let type: String
        let text: String?
    }

    private struct ResponsesResult: Decodable {
        let status: String?
        let output: [Item]

        struct Item: Decodable {
            let type: String
            let content: [TextBlock]?
        }
    }

    private struct ClaudeResult: Decodable {
        let content: [TextBlock]
        let stop_reason: String?
    }

    private struct GeminiResult: Decodable {
        let candidates: [Candidate]?

        struct Candidate: Decodable {
            let content: Content?
            let finishReason: String?
        }

        struct Content: Decodable {
            let parts: [Part]
        }

        struct Part: Decodable {
            let text: String?
            let thought: Bool?
        }
    }
}
