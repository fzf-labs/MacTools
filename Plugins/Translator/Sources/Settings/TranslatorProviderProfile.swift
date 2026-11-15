import Foundation
import MacToolsPluginKit

enum TranslatorProviderKind: String, Codable, Equatable, Sendable {
    case openAICompatible
    case deepL
    case baidu
    case youdao
    case azureTranslator
    case googleCloud
}

struct TranslatorProviderProfile: Codable, Equatable, Identifiable, Sendable {
    static let defaultID = "openai"
    static let defaultName = "OpenAI"

    var id: String
    var name: String
    var isEnabled: Bool
    var kind: TranslatorProviderKind
    var applicationID: String
    var azureRegion: String
    var apiFormat: TranslatorModelAPIFormat
    var baseURL: String
    var model: String
    var promptTemplate: String

    init(
        id: String = UUID().uuidString,
        name: String,
        isEnabled: Bool = true,
        kind: TranslatorProviderKind = .openAICompatible,
        applicationID: String = "",
        azureRegion: String = "",
        apiFormat: TranslatorModelAPIFormat = .chatCompletions,
        baseURL: String = OpenAICompatibleConfiguration.defaultBaseURL,
        model: String = OpenAICompatibleConfiguration.defaultModel,
        promptTemplate: String = OpenAICompatibleConfiguration.defaultPromptTemplate
    ) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.kind = kind
        self.applicationID = applicationID
        self.azureRegion = azureRegion
        self.apiFormat = apiFormat
        self.baseURL = baseURL
        self.model = model
        self.promptTemplate = promptTemplate
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, isEnabled, kind, applicationID, azureRegion, apiFormat, baseURL, model, promptTemplate
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        isEnabled = try container.decode(Bool.self, forKey: .isEnabled)
        kind = try container.decodeIfPresent(TranslatorProviderKind.self, forKey: .kind) ?? .openAICompatible
        applicationID = try container.decodeIfPresent(String.self, forKey: .applicationID) ?? ""
        azureRegion = try container.decodeIfPresent(String.self, forKey: .azureRegion) ?? ""
        apiFormat = try container.decodeIfPresent(TranslatorModelAPIFormat.self, forKey: .apiFormat) ?? .chatCompletions
        baseURL = try container.decode(String.self, forKey: .baseURL)
        model = try container.decode(String.self, forKey: .model)
        promptTemplate = try container.decode(String.self, forKey: .promptTemplate)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(isEnabled, forKey: .isEnabled)
        try container.encode(kind, forKey: .kind)
        try container.encode(applicationID, forKey: .applicationID)
        if !azureRegion.isEmpty { try container.encode(azureRegion, forKey: .azureRegion) }
        if kind == .openAICompatible, apiFormat != .chatCompletions { try container.encode(apiFormat, forKey: .apiFormat) }
        try container.encode(baseURL, forKey: .baseURL)
        try container.encode(model, forKey: .model)
        try container.encode(promptTemplate, forKey: .promptTemplate)
    }

    static func defaultProfile(
        localization: PluginLocalization = PluginLocalization(bundle: .main)
    ) -> TranslatorProviderProfile {
        TranslatorProviderProfile(
            id: defaultID,
            name: defaultName,
            isEnabled: true,
            promptTemplate: OpenAICompatibleConfiguration.defaultPromptTemplate(localization: localization)
        )
    }

    var normalizedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var configuration: OpenAICompatibleConfiguration {
        OpenAICompatibleConfiguration(
            baseURL: baseURL,
            model: model,
            promptTemplate: promptTemplate,
            apiFormat: apiFormat
        )
    }

    var credentialDestination: String {
        let address = normalized().baseURL
        guard kind == .openAICompatible, apiFormat != .chatCompletions,
              var url = URLComponents(string: address) else { return address }
        // Record the protocol in the local grant without changing the request URL.
        url.fragment = apiFormat.rawValue
        return url.string ?? address
    }

    var validationError: TranslatorProviderProfileValidationError? {
        if normalizedName.isEmpty {
            return .blankName
        }

        switch kind {
        case .openAICompatible:
            if let configurationError = configuration.validationError {
                return .configuration(configurationError)
            }
        case .deepL:
            if MachineTranslationEndpoint.canonical(kind: kind, baseURL: baseURL) == nil {
                return .invalidServiceAddress
            }
        case .azureTranslator, .googleCloud:
            if MachineTranslationEndpoint.canonical(kind: kind, baseURL: baseURL) == nil {
                return .invalidCloudEndpoint
            }
            if kind == .azureTranslator, MachineTranslationEndpoint.normalizedAzureRegion(azureRegion) == nil {
                return .invalidAzureRegion
            }
        case .baidu, .youdao:
            if applicationID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return .blankApplicationID
            }
        }

        return nil
    }

    func normalized() -> TranslatorProviderProfile {
        var copy = self
        copy.name = normalizedName
        copy.applicationID = applicationID.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .openAICompatible:
            copy.baseURL = configuration.normalizedBaseURL
            copy.model = configuration.normalizedModel
        case .deepL, .azureTranslator, .googleCloud:
            if let canonical = MachineTranslationEndpoint.canonical(kind: kind, baseURL: baseURL) {
                copy.baseURL = canonical
            } else {
                copy.baseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        case .baidu:
            copy.baseURL = MachineTranslationEndpoint.baidu
        case .youdao:
            copy.baseURL = MachineTranslationEndpoint.youdao
        }
        if kind == .azureTranslator, let region = MachineTranslationEndpoint.normalizedAzureRegion(azureRegion) {
            copy.azureRegion = region
        }
        return copy
    }
}

enum TranslatorProviderProfileValidationError: Error, Equatable, Sendable {
    case blankName
    case configuration(OpenAICompatibleConfigurationError)
    case blankApplicationID
    case invalidServiceAddress
    case invalidCloudEndpoint
    case invalidAzureRegion
}

extension TranslatorProviderProfileValidationError: LocalizedError {
    var errorDescription: String? {
        errorDescription()
    }

    func errorDescription(localization: PluginLocalization = PluginLocalization(bundle: .main)) -> String {
        switch self {
        case .blankName:
            return localization.string("providerProfile.error.blankName", defaultValue: "服务名称不能为空。")
        case let .configuration(error):
            return error.errorDescription(localization: localization)
        case .blankApplicationID:
            return localization.string("providerProfile.error.blankApplicationID", defaultValue: "应用 ID 不能为空。")
        case .invalidCloudEndpoint:
            return localization.string("machineTranslation.error.invalidConfiguration", defaultValue: "翻译服务配置无效。")
        case .invalidServiceAddress:
            return localization.string("providerProfile.error.invalidServiceAddress", defaultValue: "请选择有效的 DeepL 方案。")
        case .invalidAzureRegion:
            return localization.string("providerProfile.error.invalidAzureRegion", defaultValue: "请输入有效的 Azure 区域。")
        }
    }
}

struct TranslatorProviderSaveFailure: Error, Equatable {
    enum Field: Hashable {
        case name, address, model, apiKey, prompt, applicationID, azureRegion, apiFormat

        init(validationError: TranslatorProviderProfileValidationError) {
            switch validationError {
            case .blankName: self = .name
            case .configuration(.blankBaseURL), .configuration(.invalidBaseURL), .invalidServiceAddress, .invalidCloudEndpoint:
                self = .address
            case .configuration(.blankModel), .configuration(.invalidGeminiModel): self = .model
            case .configuration(.endpointFormatMismatch): self = .address
            case .configuration(.missingTextPlaceholder): self = .prompt
            case .blankApplicationID: self = .applicationID
            case .invalidAzureRegion: self = .azureRegion
            }
        }
    }

    let message: String
    var profileID: String? = nil
    var field: Field? = nil
}

@MainActor
struct TranslatorProviderProfileStore {
    let storage: PluginStorage
    let localization: PluginLocalization

    init(
        storage: PluginStorage,
        localization: PluginLocalization = PluginLocalization(bundle: .main)
    ) {
        self.storage = storage
        self.localization = localization
    }

    func loadProfiles() -> [TranslatorProviderProfile] {
        if let data = storage.data(forKey: TranslatorConstants.StorageKey.providerProfiles),
           let profiles = try? JSONDecoder().decode([TranslatorProviderProfile].self, from: data),
           !profiles.isEmpty {
            return profiles
        }

        return [legacyProfile()]
    }

    func saveProfiles(_ profiles: [TranslatorProviderProfile]) throws {
        let normalizedProfiles = profiles.map { $0.normalized() }
        let data = try JSONEncoder().encode(normalizedProfiles)
        let previous = storage.object(forKey: TranslatorConstants.StorageKey.providerProfiles)
        storage.set(data, forKey: TranslatorConstants.StorageKey.providerProfiles)
        guard storage.data(forKey: TranslatorConstants.StorageKey.providerProfiles) == data else {
            if let previous { storage.set(previous, forKey: TranslatorConstants.StorageKey.providerProfiles) }
            else { storage.removeObject(forKey: TranslatorConstants.StorageKey.providerProfiles) }
            throw CocoaError(.fileWriteUnknown)
        }
    }

    func makeNewProfile(existingProfiles: [TranslatorProviderProfile]) -> TranslatorProviderProfile {
        var index = existingProfiles.count + 1
        var name = "OpenAI \(index)"
        let existingNames = Set(existingProfiles.map(\.normalizedName))

        while existingNames.contains(name) {
            index += 1
            name = "OpenAI \(index)"
        }

        return TranslatorProviderProfile(
            name: name,
            isEnabled: false,
            promptTemplate: OpenAICompatibleConfiguration.defaultPromptTemplate(localization: localization)
        )
    }

    private func legacyProfile() -> TranslatorProviderProfile {
        TranslatorProviderProfile(
            id: TranslatorProviderProfile.defaultID,
            name: TranslatorProviderProfile.defaultName,
            isEnabled: true,
            baseURL: storage.string(forKey: TranslatorConstants.StorageKey.openAIBaseURL)
                ?? OpenAICompatibleConfiguration.defaultBaseURL,
            model: storage.string(forKey: TranslatorConstants.StorageKey.openAIModel)
                ?? OpenAICompatibleConfiguration.defaultModel,
            promptTemplate: storage.string(forKey: TranslatorConstants.StorageKey.openAIPromptTemplate)
                ?? OpenAICompatibleConfiguration.defaultPromptTemplate(localization: localization)
        )
    }
}
