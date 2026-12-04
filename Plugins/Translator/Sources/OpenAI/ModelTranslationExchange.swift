import Foundation

enum ModelTranslationExchange {
    static func configure(
        _ request: inout URLRequest, format: TranslatorModelAPIFormat, model: String, prompt: String, apiKey: String
    ) throws {
        try ModelAPIExchange.configure(&request, format: format, model: model, prompt: prompt, apiKey: apiKey)
    }

    static func text(from data: Data, format: TranslatorModelAPIFormat) throws -> String {
        do {
            return try ModelAPIExchange.output(from: data, format: format).text
        } catch ModelAPIExchange.Failure.requestFailed {
            throw OpenAICompatibleClientError.requestFailed
        } catch ModelAPIExchange.Failure.emptyResponse {
            throw OpenAICompatibleClientError.emptyResponse
        } catch {
            throw OpenAICompatibleClientError.parseFailed
        }
    }
}
