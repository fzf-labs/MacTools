import Foundation

enum ModelAPIExchange {
    enum Failure: Error {
        case requestFailed
        case parseFailed
        case emptyResponse
    }

    struct Output {
        var text: String
        var reasoning: String?
    }

    static func authorize(_ request: inout URLRequest, format: ModelAPIFormat, apiKey: String) {
        switch format {
        case .chatCompletions:
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            request.setValue(apiKey, forHTTPHeaderField: "api-key")
        case .responses:
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        case .claudeMessages:
            if request.url?.host?.lowercased() == "api.anthropic.com" {
                request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
                request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
            } else {
                request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
                request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            }
        case .geminiGenerateContent:
            request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        }
    }

    static func configure(
        _ request: inout URLRequest, format: ModelAPIFormat, model: String, prompt: String,
        systemPrompt: String? = nil, temperature: Double = 0.2, reasoningRequested: Bool? = nil,
        apiKey: String
    ) throws {
        authorize(&request, format: format, apiKey: apiKey)
        let encoder = JSONEncoder()
        let message = Message(role: "user", content: prompt)
        let instructions = systemPrompt.flatMap {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0
        }
        switch format {
        case .chatCompletions:
            let system = instructions.map { [Message(role: "system", content: $0)] } ?? []
            request.httpBody = try encoder.encode(ChatRequest(
                model: model, messages: system + [message], temperature: temperature, reasoning: reasoningRequested
            ))
        case .responses:
            request.httpBody = try encoder.encode(ResponsesRequest(model: model, input: prompt, instructions: instructions))
        case .claudeMessages:
            request.httpBody = try encoder.encode(ClaudeRequest(model: model, messages: [message], system: instructions))
        case .geminiGenerateContent:
            request.httpBody = try encoder.encode(GeminiRequest(
                contents: [.init(text: prompt)], systemInstruction: instructions.map(GeminiRequest.Content.init(text:))
            ))
        }
    }

    static func output(from data: Data, format: ModelAPIFormat) throws -> Output {
        let decoder = JSONDecoder()
        let parts: [String]
        var reasoning: [String] = []
        do {
            switch format {
            case .chatCompletions:
                let response = try decoder.decode(ChatResult.self, from: data)
                guard let message = response.choices.first?.message else { throw Failure.parseFailed }
                parts = [message.content]
                reasoning = [message.reasoning_content].compactMap { $0 }
            case .responses:
                let response = try decoder.decode(ResponsesResult.self, from: data)
                guard response.status == nil || response.status == "completed" else { throw Failure.requestFailed }
                parts = response.output.filter { $0.type == "message" }
                    .flatMap { $0.content ?? [] }.filter { $0.type == "output_text" }.compactMap(\.text)
                reasoning = response.output.filter { $0.type == "reasoning" }
                    .flatMap { $0.summary ?? [] }.filter { $0.type == "summary_text" }.compactMap(\.text)
            case .claudeMessages:
                let response = try decoder.decode(ClaudeResult.self, from: data)
                guard !["max_tokens", "model_context_window_exceeded", "refusal"].contains(response.stop_reason ?? "") else {
                    throw Failure.requestFailed
                }
                parts = response.content.filter { $0.type == "text" }.compactMap(\.text)
                reasoning = response.content.filter { $0.type == "thinking" }.compactMap(\.thinking)
            case .geminiGenerateContent:
                let response = try decoder.decode(GeminiResult.self, from: data)
                let candidate = response.candidates?.first
                guard candidate?.finishReason == nil || candidate?.finishReason == "STOP" else { throw Failure.requestFailed }
                let responseParts = candidate?.content?.parts ?? []
                parts = responseParts.filter { $0.thought != true }.compactMap(\.text)
                reasoning = responseParts.filter { $0.thought == true }.compactMap(\.text)
            }
        } catch let error as Failure {
            throw error
        } catch {
            throw Failure.parseFailed
        }

        guard let text = trimmed(parts) else { throw Failure.emptyResponse }
        return Output(text: text, reasoning: trimmed(reasoning))
    }

    private static func trimmed(_ parts: [String]) -> String? {
        let value = parts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private struct Message: Encodable {
        let role: String
        let content: String
    }

    private struct ChatRequest: Encodable {
        let model: String
        let messages: [Message]
        let temperature: Double
        let reasoning: Bool?
        let stream = false
    }

    private struct ChatResult: Decodable {
        struct Message: Decodable {
            let content: String
            let reasoning_content: String?
        }

        struct Choice: Decodable {
            let message: Message
        }

        let choices: [Choice]
    }

    private struct ResponsesRequest: Encodable {
        let model: String
        let input: String
        let instructions: String?
        let store = false
    }

    private struct ClaudeRequest: Encodable {
        let model: String
        let messages: [Message]
        let system: String?
        let max_tokens = 8_192
    }

    private struct GeminiRequest: Encodable {
        let contents: [Content]
        let systemInstruction: Content?

        struct Content: Encodable {
            let parts: [Part]

            init(text: String) {
                parts = [Part(text: text)]
            }
        }

        struct Part: Encodable {
            let text: String
        }
    }

    private struct TextBlock: Decodable {
        let type: String
        let text: String?
        let thinking: String?
    }

    private struct ResponsesResult: Decodable {
        let status: String?
        let output: [Item]

        struct Item: Decodable {
            let type: String
            let content: [TextBlock]?
            let summary: [TextBlock]?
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
