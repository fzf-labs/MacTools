import Foundation

/// Shared privately by plugins that call language model endpoints.
enum ModelAPIFormat: String, CaseIterable, Codable, Sendable {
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

    var defaultVersion: String { self == .geminiGenerateContent ? "v1beta" : "v1" }

    static func explicitFormat(in components: URLComponents) -> Self? {
        let path = components.path.lowercased().split(separator: "/")
        if path.suffix(2).elementsEqual(["chat", "completions"]) { return .chatCompletions }
        if path.last == "responses" { return .responses }
        if path.last == "messages" { return .claudeMessages }
        if path.dropLast().last == "models", path.last?.hasSuffix(":generatecontent") == true {
            return .geminiGenerateContent
        }
        return nil
    }

    static func geminiModelID(_ model: String) -> String? {
        let model = model.hasPrefix("models/") ? String(model.dropFirst(7)) : model
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")
        guard !model.isEmpty, model != ".", model != "..", model.unicodeScalars.allSatisfy(allowed.contains) else {
            return nil
        }
        return model
    }

    func completionURL(
        from base: URLComponents, model: String, preserveCustomChatBase: Bool = false
    ) -> URL? {
        let path = base.path.split(separator: "/").map(String.init)
        if let explicit = Self.explicitFormat(in: base) {
            guard explicit == self else { return nil }
            if self != .geminiGenerateContent {
                return url(base, path: path)
            }
        }

        let prefix = apiPrefix(base, preserveCustomChatBase: preserveCustomChatBase)
        let route: [String]
        switch self {
        case .chatCompletions: route = ["chat", "completions"]
        case .responses: route = ["responses"]
        case .claudeMessages: route = ["messages"]
        case .geminiGenerateContent:
            guard let model = Self.geminiModelID(model) else { return nil }
            route = ["models", "\(model):generateContent"]
        }
        return url(base, path: prefix + route)
    }

    func modelsURL(from base: URLComponents, preserveCustomChatBase: Bool = false) -> URL? {
        if Self.explicitFormat(in: base) == nil, base.path.lowercased().split(separator: "/").last == "models" {
            return url(base, path: base.path.split(separator: "/").map(String.init))
        }
        return url(base, path: apiPrefix(base, preserveCustomChatBase: preserveCustomChatBase) + ["models"])
    }

    private func apiPrefix(_ base: URLComponents, preserveCustomChatBase: Bool) -> [String] {
        let path = base.path.split(separator: "/").map(String.init)
        switch Self.explicitFormat(in: base) {
        case .chatCompletions, .geminiGenerateContent: return Array(path.dropLast(2))
        case .responses, .claudeMessages: return Array(path.dropLast())
        case nil: break
        }
        if let last = path.last?.lowercased(),
           last == "v1" || (self == .geminiGenerateContent && last == "v1beta")
            || (self == .chatCompletions && preserveCustomChatBase) {
            return path
        }
        return path + [defaultVersion]
    }

    private func url(_ base: URLComponents, path: [String]) -> URL? {
        var components = base
        components.path = "/" + path.joined(separator: "/")
        return components.url
    }
}
