import Foundation
import MacToolsPluginKit

/// A preferences-window draft. The published snapshot never contains saved Keychain values.
@MainActor
final class AIAssistantServiceEditor: PluginSettingsCollectionSession {
    enum Field: String {
        case name, apiFormat, baseURL, model, apiKey, enabled, reasoning, defaultService, listedModel
    }

    private enum Command: String {
        case add, delete, makeDefault, save, fetchModels, testConnection
    }

    private var profiles: [AIAssistantProviderProfile]
    private var savedProfiles: [AIAssistantProviderProfile]
    private var defaultID: String?
    private var savedDefaultID: String?
    private var selectedID: String?
    private var storedKeyIDs: Set<String>
    private var editedKeys: [String: String] = [:]
    private var models: [String] = []
    private var inspection: Task<Void, Never>?
    private var status: String?
    private var failure: PluginSettingsCollectionError?

    private let localization: PluginLocalization
    private let isCurrent: () -> Bool
    private let isCredentialAuthorized: (AIAssistantProviderProfile) -> Bool
    private let persist: ([AIAssistantProviderProfile], String?, [String: String]) -> PluginSettingsCollectionError?
    private let fetchModels: (AIAssistantProviderProfile, String) async -> AIAssistantOutcome<[String]>
    private let testConnection: (AIAssistantProviderProfile, String) async -> AIAssistantOutcome<String>
    private let onChange: () -> Void

    init(
        profiles: [AIAssistantProviderProfile], defaultID: String?, storedKeyIDs: Set<String>,
        localization: PluginLocalization, isCurrent: @escaping () -> Bool,
        isCredentialAuthorized: @escaping (AIAssistantProviderProfile) -> Bool,
        save: @escaping ([AIAssistantProviderProfile], String?, [String: String]) -> PluginSettingsCollectionError?,
        fetchModels: @escaping (AIAssistantProviderProfile, String) async -> AIAssistantOutcome<[String]>,
        testConnection: @escaping (AIAssistantProviderProfile, String) async -> AIAssistantOutcome<String>,
        onChange: @escaping () -> Void
    ) {
        self.profiles = profiles
        self.savedProfiles = profiles
        self.defaultID = defaultID
        self.savedDefaultID = defaultID
        self.selectedID = defaultID ?? profiles.first?.id
        self.storedKeyIDs = storedKeyIDs
        self.localization = localization
        self.isCurrent = isCurrent
        self.isCredentialAuthorized = isCredentialAuthorized
        self.persist = save
        self.fetchModels = fetchModels
        self.testConnection = testConnection
        self.onChange = onChange
    }

    isolated deinit { inspection?.cancel() }

    var snapshot: PluginSettingsCollectionSnapshot? {
        guard isCurrent() else { return nil }
        return .init(
            items: profiles.map { profile in
                .init(id: profile.id, title: title(profile), systemImage: "sparkles",
                      status: profile.id == defaultID ? text("settings.provider.defaultBadge", "默认") : profile.apiFormat.title,
                      commands: [.init(id: Command.delete.rawValue, title: text("common.delete", "删除"),
                                       role: .destructive, isEnabled: profiles.count > 1)])
            },
            editor: selectedProfile.map(editor),
            commands: [.init(id: Command.add.rawValue, title: text("settings.providerList.addService", "添加 AI 服务"),
                             isEnabled: profiles.count < 64)],
            footerCommands: [.init(id: Command.save.rawValue, title: text("settings.action.saveService", "保存服务设置"),
                                   role: .prominent, isEnabled: hasChanges)],
            status: status ?? (hasChanges ? text("settings.action.unsaved", "有未保存的更改") : nil),
            error: failure
        )
    }

    func handle(_ action: PluginSettingsCollectionAction) {
        guard isCurrent() else { return }
        switch action {
        case let .select(itemID):
            guard itemID != selectedID, profiles.contains(where: { $0.id == itemID }) else { return }
            clearInspection()
            selectedID = itemID
        case let .field(itemID, action):
            guard itemID == selectedID else { return }
            edit(action)
        case let .command(id, itemID):
            guard let command = Command(rawValue: id) else { return }
            handle(command, itemID: itemID)
        }
    }

    private var selectedProfile: AIAssistantProviderProfile? {
        profiles.first { $0.id == selectedID }
    }

    private var hasChanges: Bool {
        profiles != savedProfiles || defaultID != savedDefaultID
            || editedKeys.values.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private func editor(_ profile: AIAssistantProviderProfile) -> PluginSettingsCollectionEditor {
        let isDefault = profile.id == defaultID
        let hasKey = storedKeyIDs.contains(profile.id) && isCredentialAuthorized(profile)
        var fields: [PluginSettingsCollectionField] = [
            row(.defaultService, text("settings.provider.default.title", "默认服务"), control: isDefault
                ? .status(text: text("settings.provider.defaultBadge", "默认"), systemImage: "checkmark.circle",
                          tone: .positive, actionTitle: nil)
                : .action(title: text("settings.provider.makeDefault", "设为默认"), role: .normal),
                enabled: profile.isEnabled),
            row(.enabled, text("settings.providerRow.enabled", "已启用"), control: .toggle(isOn: profile.isEnabled),
                enabled: !isDefault),
            row(.name, text("settings.provider.name.title", "名称"), control: .textField(value: profile.name,
                prompt: text("settings.provider.name.placeholder", "AI 服务"), isRequired: true)),
            row(.apiFormat, text("settings.model.apiFormat", "接口格式"), control: .picker(
                selectionID: profile.apiFormat.rawValue,
                options: ModelAPIFormat.allCases.map { .init(id: $0.rawValue, title: $0.title) }, style: .menu)),
            row(.baseURL, text("settings.provider.baseURL.title", "服务地址"),
                control: .textField(value: profile.baseURL, prompt: endpointHint(profile.apiFormat), isRequired: true)),
            row(.apiKey, text("settings.provider.apiKey.title", "接口密钥"),
                description: hasKey ? text("settings.provider.apiKey.description", "留空则保留当前钥匙串内容。") : nil,
                control: .secureField(value: editedKeys[profile.id] ?? "", prompt: nil, isRequired: isDefault && !hasKey)),
            row(.model, text("settings.provider.model.title", "模型"),
                control: .textField(value: profile.model, prompt: nil, isRequired: true))
        ]

        if !models.isEmpty {
            let choices = [PluginSettingsOption(id: "", title: text("settings.modelList.help", "从可用模型中选择"))]
                + models.map { PluginSettingsOption(id: $0, title: $0) }
            fields.append(row(.listedModel, text("settings.provider.model.title", "模型"), control: .picker(
                selectionID: models.contains(profile.model) ? profile.model : "", options: choices, style: .menu)))
        }
        if profile.apiFormat == .chatCompletions {
            fields.append(row(.reasoning, text("settings.provider.reasoning.title", "请求思考过程"),
                description: text("settings.provider.reasoning.description", "为 DeepSeek / Qwen 等推理模型在请求中启用思考字段。"),
                control: .toggle(isOn: profile.enableReasoning)))
        }
        return .init(title: title(profile), itemID: profile.id, fields: fields, commands: [
            .init(id: Command.fetchModels.rawValue, title: text("settings.modelList.fetchHelp", "获取可用模型列表"),
                  isEnabled: inspection == nil),
            .init(id: Command.testConnection.rawValue, title: text("settings.test.title", "测试连接"),
                  isEnabled: inspection == nil)
        ])
    }

    private func edit(_ action: PluginSettingsAction) {
        // Drafts track each `.changed` edit; ignore late focus-loss commits after Save or inspection start.
        if case .setText(_, _, .committed) = action { return }
        guard let index = profiles.firstIndex(where: { $0.id == selectedID }),
              let field = Field(rawValue: action.controlID) else { return }
        let id = profiles[index].id
        switch (field, action) {
        case let (.name, .setText(_, value, _)): profiles[index].name = value
        case let (.baseURL, .setText(_, value, _)): profiles[index].baseURL = value
        case let (.model, .setText(_, value, _)): profiles[index].model = value
        case let (.apiKey, .setText(_, value, _)): editedKeys[id] = value
        case let (.enabled, .setBoolean(_, value)) where id != defaultID:
            profiles[index].isEnabled = value
            if value, defaultID == nil { defaultID = id }
        case let (.reasoning, .setBoolean(_, value)): profiles[index].enableReasoning = value
        case let (.apiFormat, .setSelection(_, value)):
            guard let format = ModelAPIFormat(rawValue: value) else { return }
            profiles[index].apiFormat = format
        case let (.listedModel, .setSelection(_, value)) where models.contains(value):
            profiles[index].model = value
            failure = nil
            status = nil
            return
        case (.defaultService, .invoke):
            handle(.makeDefault, itemID: id)
            return
        default:
            return
        }
        clearInspection(keepModels: field == .model || field == .name || field == .reasoning)
    }

    private func handle(_ command: Command, itemID: String?) {
        switch command {
        case .add:
            guard profiles.count < 64 else { return }
            clearInspection()
            let profile = AIAssistantProviderProfile(
                name: nextServiceName(),
                baseURL: "", model: ""
            )
            profiles.append(profile)
            selectedID = profile.id
            if defaultID == nil { defaultID = profile.id }
        case .delete:
            guard let itemID, profiles.count > 1, profiles.contains(where: { $0.id == itemID }) else { return }
            clearInspection()
            profiles.removeAll { $0.id == itemID }
            editedKeys[itemID] = nil
            if defaultID == itemID { defaultID = profiles.first(where: \.isEnabled)?.id }
            if selectedID == itemID { selectedID = defaultID ?? profiles.first?.id }
        case .makeDefault:
            guard let profile = selectedProfile, itemID == profile.id, profile.isEnabled else { return }
            clearInspection(keepModels: true)
            defaultID = profile.id
        case .save:
            save()
        case .fetchModels, .testConnection:
            guard let profile = selectedProfile, itemID == profile.id, inspection == nil else { return }
            inspect(command, profile: profile)
        }
    }

    private func save() {
        guard hasChanges else { return }
        clearInspection()
        if let error = persist(profiles, defaultID, editedKeys) {
            if let itemID = error.itemID, profiles.contains(where: { $0.id == itemID }) {
                selectedID = itemID
            }
            failure = error
            return
        }
        profiles = profiles.map { $0.normalized() }
        storedKeyIDs.formIntersection(profiles.map(\.id))
        storedKeyIDs.formUnion(profiles.compactMap { profile in
            guard profile.validationError == nil,
                  let key = editedKeys[profile.id], !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
            return profile.id
        })
        editedKeys.removeAll()
        savedProfiles = profiles
        savedDefaultID = defaultID
        status = text("settings.action.saved", "已保存")
    }

    private func inspect(_ command: Command, profile: AIAssistantProviderProfile) {
        clearInspection(keepModels: command == .testConnection)
        status = command == .fetchModels
            ? text("settings.modelList.fetching", "正在获取模型…")
            : text("settings.test.testing", "正在测试连接…")
        let key = editedKeys[profile.id] ?? ""
        let fetch = fetchModels
        let test = testConnection
        inspection = Task { [weak self] in
            switch command {
            case .fetchModels:
                let outcome = await fetch(profile, key)
                guard let self, !Task.isCancelled, isCurrent() else { return }
                switch outcome {
                case let .success(ids):
                    var seen: Set<String> = []
                    models = ids.filter { seen.insert($0).inserted }
                    status = models.isEmpty ? text("settings.modelList.empty", "暂无可用模型，点击刷新获取") : nil
                case let .failure(message):
                    reportInspectionError(message, id: profile.id)
                }
                inspection = nil
                onChange()
            case .testConnection:
                let outcome = await test(profile, key)
                guard let self, !Task.isCancelled, isCurrent() else { return }
                switch outcome {
                case let .success(message): status = message
                case let .failure(message): reportInspectionError(message, id: profile.id)
                }
                inspection = nil
                onChange()
            default:
                break
            }
        }
    }

    private func reportInspectionError(_ message: String, id: String) {
        status = nil
        failure = .init(message: message, itemID: id)
    }

    private func clearInspection(keepModels: Bool = false) {
        inspection?.cancel()
        inspection = nil
        failure = nil
        status = nil
        if !keepModels { models.removeAll() }
    }

    private func title(_ profile: AIAssistantProviderProfile) -> String {
        profile.normalizedName.isEmpty ? text("settings.provider.fallbackName", "AI 服务") : profile.normalizedName
    }

    private func nextServiceName() -> String {
        let existing = Set(profiles.map(\.normalizedName))
        var index = profiles.count + 1
        while index <= profiles.count + 65 {
            let candidate = localization.format("settings.providerList.newService", defaultValue: "AI 服务 %d", index)
            if !existing.contains(candidate) {
                return candidate
            }
            index += 1
        }
        return localization.format("settings.providerList.newService", defaultValue: "AI 服务 %d", profiles.count + 1)
    }

    private func endpointHint(_ format: ModelAPIFormat) -> String {
        switch format {
        case .chatCompletions: OpenAICompatibleConfiguration.defaultBaseURL
        case .responses: "https://api.openai.com/v1"
        case .claudeMessages: "https://api.anthropic.com/v1"
        case .geminiGenerateContent: "https://generativelanguage.googleapis.com/v1beta"
        }
    }

    private func row(
        _ field: Field, _ title: String, description: String? = nil, control: PluginSettingsControl, enabled: Bool = true
    ) -> PluginSettingsCollectionField {
        .row(.init(id: field.rawValue, title: title, description: description, isEnabled: enabled, control: control))
    }

    private func text(_ key: String, _ fallback: String) -> String {
        localization.string(key, defaultValue: fallback)
    }

    static func fieldID(for error: AIAssistantProviderProfileValidationError) -> String {
        switch error {
        case .blankName: Field.name.rawValue
        case .configuration(.blankModel), .configuration(.invalidGeminiModel): Field.model.rawValue
        case .configuration: Field.baseURL.rawValue
        }
    }
}
