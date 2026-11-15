enum TranslatorModelAPIFormat: String, CaseIterable, Codable, Sendable {
    case chatCompletions
    case responses
    case claudeMessages
    case geminiGenerateContent

    var title: String {
        switch self {
        case .chatCompletions: "Chat Completions"
        case .responses: "OpenAI Responses"
        case .claudeMessages: "Claude Messages"
        case .geminiGenerateContent: "Gemini GenerateContent"
        }
    }
}
