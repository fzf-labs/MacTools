import Foundation
import MacToolsPluginKit

struct TranslatorProviderPreset: Equatable, Sendable {
    let id: String
    let name: String
    let kind: TranslatorProviderKind
    let apiFormat: TranslatorModelAPIFormat
    let baseURL: String
    let hosts: Set<String>
    let suggestedModels: [String]
    let documentationURL: URL?

    init(
        id: String, name: String, kind: TranslatorProviderKind, apiFormat: TranslatorModelAPIFormat = .chatCompletions,
        baseURL: String, hosts: Set<String>, suggestedModels: [String], documentationURL: URL?
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.apiFormat = apiFormat
        self.baseURL = baseURL
        self.hosts = hosts
        self.suggestedModels = suggestedModels
        self.documentationURL = documentationURL
    }

    static let openAI = TranslatorProviderPreset(
        id: "openai",
        name: "OpenAI",
        kind: .openAICompatible,
        baseURL: OpenAICompatibleConfiguration.defaultBaseURL,
        hosts: ["api.openai.com"],
        suggestedModels: [OpenAICompatibleConfiguration.defaultModel, "gpt-5.4"],
        documentationURL: URL(string: "https://platform.openai.com/api-keys")
    )

    static let deepSeek = TranslatorProviderPreset(
        id: "deepseek",
        name: "DeepSeek",
        kind: .openAICompatible,
        baseURL: "https://api.deepseek.com",
        hosts: ["api.deepseek.com"],
        suggestedModels: ["deepseek-chat", "deepseek-reasoner"],
        documentationURL: URL(string: "https://platform.deepseek.com/api_keys")
    )

    static let tencentHunyuan = TranslatorProviderPreset(
        id: "tencent-hunyuan",
        name: "Tencent Hunyuan",
        kind: .openAICompatible,
        baseURL: "https://tokenhub.tencentmaas.com/v1",
        hosts: ["tokenhub.tencentmaas.com"],
        suggestedModels: ["hy-mt2-plus", "hy-mt2-pro", "hy-mt2-lite"],
        documentationURL: URL(string: "https://cloud.tencent.com/document/product/1823/130090")
    )

    static let deepL = TranslatorProviderPreset(
        id: "deepl",
        name: "DeepL",
        kind: .deepL,
        baseURL: MachineTranslationEndpoint.deepLFree,
        hosts: ["api-free.deepl.com", "api.deepl.com"],
        suggestedModels: [],
        documentationURL: URL(string: "https://www.deepl.com/pro-api")
    )

    static let baidu = TranslatorProviderPreset(
        id: "baidu",
        name: "百度翻译",
        kind: .baidu,
        baseURL: MachineTranslationEndpoint.baidu,
        hosts: ["fanyi-api.baidu.com"],
        suggestedModels: [],
        documentationURL: URL(string: "https://fanyi-api.baidu.com/")
    )

    static let youdao = TranslatorProviderPreset(
        id: "youdao",
        name: "有道智云",
        kind: .youdao,
        baseURL: MachineTranslationEndpoint.youdao,
        hosts: ["openapi.youdao.com"],
        suggestedModels: [],
        documentationURL: URL(string: "https://ai.youdao.com/doc.s")
    )

    static let azureTranslator = TranslatorProviderPreset(
        id: "azure-translator",
        name: "Microsoft Azure Translator",
        kind: .azureTranslator,
        baseURL: MachineTranslationEndpoint.azureTranslator,
        hosts: ["api.cognitive.microsofttranslator.com"],
        suggestedModels: [],
        documentationURL: URL(string: "https://learn.microsoft.com/azure/ai-services/translator/text-translation/reference/authentication")
    )

    static let googleCloud = TranslatorProviderPreset(
        id: "google-cloud",
        name: "Google Cloud Translation",
        kind: .googleCloud,
        baseURL: MachineTranslationEndpoint.googleCloud,
        hosts: ["translation.googleapis.com"],
        suggestedModels: [],
        documentationURL: URL(string: "https://docs.cloud.google.com/translate/docs/authentication#api-keys")
    )

    static let openAIResponses = TranslatorProviderPreset(
        id: "openai-responses", name: "OpenAI", kind: .openAICompatible, apiFormat: .responses,
        baseURL: openAI.baseURL, hosts: openAI.hosts, suggestedModels: openAI.suggestedModels,
        documentationURL: openAI.documentationURL
    )

    static let claude = TranslatorProviderPreset(
        id: "claude", name: "Anthropic Claude", kind: .openAICompatible, apiFormat: .claudeMessages,
        baseURL: "https://api.anthropic.com", hosts: ["api.anthropic.com"],
        suggestedModels: ["claude-haiku-5-5", "claude-sonnet-5-5"],
        documentationURL: URL(string: "https://platform.claude.com/settings/keys")
    )

    static let gemini = TranslatorProviderPreset(
        id: "gemini", name: "Google Gemini", kind: .openAICompatible, apiFormat: .geminiGenerateContent,
        baseURL: "https://generativelanguage.googleapis.com", hosts: ["generativelanguage.googleapis.com"],
        suggestedModels: ["gemini-3.1-flash-lite"],
        documentationURL: URL(string: "https://aistudio.google.com/api-keys")
    )

    static let modelPresets: [TranslatorProviderPreset] = [
        .openAI, .deepSeek, .tencentHunyuan, .openAIResponses, .claude, .gemini,
    ]
    static let machineTranslationPresets: [TranslatorProviderPreset] = [
        .deepL, .azureTranslator, .googleCloud, .baidu, .youdao,
    ]
    static let catalog = modelPresets + machineTranslationPresets

    static func azureRegionTitle(localization: PluginLocalization) -> String {
        localization.string("settings.provider.azure.region", defaultValue: "Azure 区域")
    }

    static func azureRegionDescription(localization: PluginLocalization) -> String {
        localization.string("settings.provider.azure.region.description", defaultValue: "全球资源可留空。其他资源请填写 Azure 门户中显示的区域代码。")
    }

    static func matching(baseURL: String, apiFormat: TranslatorModelAPIFormat = .chatCompletions) -> TranslatorProviderPreset? {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let host = URLComponents(string: trimmed)?.host?.lowercased(), !host.isEmpty else {
            return nil
        }
        return modelPresets.first { $0.apiFormat == apiFormat && $0.hosts.contains(host) }
    }

    /// Matching a known service never replaces a model the user already saved.
    /// The model changes only when they pick a suggestion.
    static func model(current: String, selectedSuggestion: String?) -> String {
        guard let selectedSuggestion else { return current }
        let trimmed = selectedSuggestion.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? current : trimmed
    }

    func displayName(localization: PluginLocalization = PluginLocalization(bundle: .main)) -> String {
        if id == Self.tencentHunyuan.id {
            return localization.string("settings.provider.section.tencentHunyuan", defaultValue: "腾讯混元")
        }
        switch kind {
        case .baidu:
            return localization.string("settings.provider.section.baidu", defaultValue: "百度翻译")
        case .youdao:
            return localization.string("settings.provider.section.youdao", defaultValue: "有道智云")
        case .openAICompatible, .deepL, .azureTranslator, .googleCloud:
            return name
        }
    }

    func makeProfile(
        existingProfiles: [TranslatorProviderProfile],
        localization: PluginLocalization = PluginLocalization(bundle: .main)
    ) -> TranslatorProviderProfile {
        let serviceName = displayName(localization: localization)
        return TranslatorProviderProfile(
            name: uniqueName(serviceName, among: existingProfiles),
            isEnabled: false,
            kind: kind,
            apiFormat: apiFormat,
            baseURL: baseURL,
            model: suggestedModels.first ?? "",
            promptTemplate: OpenAICompatibleConfiguration.defaultPromptTemplate(localization: localization)
        )
    }

    private func uniqueName(_ displayName: String, among profiles: [TranslatorProviderProfile]) -> String {
        let existing = Set(profiles.map(\.normalizedName))
        if !existing.contains(displayName) {
            return displayName
        }

        var index = 2
        while existing.contains("\(displayName) \(index)") {
            index += 1
        }
        return "\(displayName) \(index)"
    }
}
