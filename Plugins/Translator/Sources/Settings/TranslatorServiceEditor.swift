import AppKit
import MacToolsPluginKit

/// Holds draft profiles and credentials for one preferences window.
@MainActor
final class TranslatorServiceEditor: PluginSettingsCollectionSession {
    private typealias Field = TranslatorProviderSaveFailure.Field

    private enum ID {
        static let apple = "apple-translation"
        static let appleLanguagePacks = "apple-language-packs"
        static let custom = "custom-model"
        static let preset = "preset"
        static let enabled = "enabled"
        static let add = "add"
        static let commitAdd = "commit-add"
        static let cancelAdd = "cancel-add"
        static let save = "save"
        static let restore = "restore"
        static let up = "up"
        static let down = "down"
        static let delete = "delete"
        static let getKey = "get-key"
        static let clearKey = "clear-key"
        static let undoClearKey = "undo-clear-key"
        static let resetPrompt = "reset-prompt"
        static let suggestedModel = "suggested-model"
    }

    private struct Addition {
        var presetID: String
        var profile: TranslatorProviderProfile
        var key = ""
    }

    private var profiles: [TranslatorProviderProfile]
    private var savedProfiles: [TranslatorProviderProfile]
    private var storedKeyIDs: Set<String>
    private var keys: [String: String] = [:]
    private var clears: Set<String> = []
    private var selection = ID.apple
    private var addition: Addition?
    private var failure: TranslatorProviderSaveFailure?
    private var didSave = false
    private let localization: PluginLocalization
    private let isCurrent: () -> Bool
    private let canUseStoredKey: (TranslatorProviderProfile) -> Bool
    private let appleEnabled: () -> Bool
    private let appleLanguagePacksStatus: () -> AppleTranslationLanguagePackStatus?
    private let setAppleEnabled: (Bool) -> Void
    private let persist: ([TranslatorProviderProfile], [String: String], Set<String>) -> TranslatorProviderSaveFailure?

    init(
        profiles: [TranslatorProviderProfile], storedKeyIDs: Set<String>, localization: PluginLocalization,
        isCurrent: @escaping () -> Bool, canUseStoredKey: @escaping (TranslatorProviderProfile) -> Bool,
        appleEnabled: @escaping () -> Bool, appleLanguagePacksStatus: @escaping () -> AppleTranslationLanguagePackStatus?,
        setAppleEnabled: @escaping (Bool) -> Void,
        save: @escaping ([TranslatorProviderProfile], [String: String], Set<String>) -> TranslatorProviderSaveFailure?
    ) {
        self.profiles = profiles
        savedProfiles = profiles.map { $0.normalized() }
        self.storedKeyIDs = storedKeyIDs
        self.localization = localization
        self.isCurrent = isCurrent
        self.canUseStoredKey = canUseStoredKey
        self.appleEnabled = appleEnabled
        self.appleLanguagePacksStatus = appleLanguagePacksStatus
        self.setAppleEnabled = setAppleEnabled
        persist = save
    }

    var snapshot: PluginSettingsCollectionSnapshot? {
        guard isCurrent() else { return nil }
        let canSave = self.canSave
        let apple = PluginSettingsCollectionItem(id: ID.apple, title: appleTitle, systemImage: "apple.logo",
            status: enabledStatus(appleEnabled()))
        let items = [apple] + profiles.enumerated().map { index, profile in
            PluginSettingsCollectionItem(id: profile.id, title: title(profile),
                systemImage: profile.kind == .openAICompatible ? "sparkles" : "globe", status: status(profile),
                commands: [
                    .init(id: ID.up, title: text("settings.providerRow.moveUpHelp", "上移"), isEnabled: index > 0),
                    .init(id: ID.down, title: text("settings.providerRow.moveDownHelp", "下移"), isEnabled: index + 1 < profiles.count),
                    .init(id: ID.delete, title: text("settings.providerRow.deleteHelp", "删除"), role: .destructive,
                        isEnabled: profiles.count > 1)
                ])
        }
        return .init(items: items, editor: editor,
            commands: [.init(id: ID.add, title: text("settings.providerList.addService", "添加翻译服务"),
                isEnabled: addition == nil)],
            footerCommands: [
                .init(id: ID.restore, title: text("settings.action.restoreDefaults", "恢复默认"), isEnabled: addition == nil),
                .init(id: ID.save, title: text("settings.action.save", "保存"), role: .prominent,
                    isEnabled: addition == nil && canSave)
            ],
            status: canSave || keys.values.contains(where: hasText)
                ? text("settings.action.unsaved", "有未保存的更改")
                : (didSave ? text("settings.message.saved", "已保存") : nil),
            error: failure.map { .init(message: $0.message, itemID: $0.profileID, fieldID: $0.field?.rawValue) })
    }

    func handle(_ action: PluginSettingsCollectionAction) {
        guard isCurrent() else { return }
        switch action {
        case let .select(itemID):
            guard addition == nil, itemID == ID.apple || profiles.contains(where: { $0.id == itemID }) else { return }
            selection = itemID
        case let .field(itemID, action):
            edit(itemID: itemID, action: action)
        case let .command(id, itemID):
            command(id, itemID: itemID)
        }
    }

    private var editor: PluginSettingsCollectionEditor? {
        if let addition {
            let choices = TranslatorProviderPreset.catalog.map { preset in
                let name = preset.displayName(localization: localization)
                let title = preset.kind == .openAICompatible ? "\(name) (\(preset.apiFormat.title))" : name
                return PluginSettingsOption(id: preset.id, title: title)
            } + [PluginSettingsOption(id: ID.custom, title: text("settings.providerList.add.custom", "自定义"))]
            let selector = PluginSettingsCollectionField.row(.init(id: ID.preset,
                title: text("settings.model.serviceType", "服务类型"),
                control: .picker(selectionID: addition.presetID, options: choices, style: .menu)))
            return .init(title: text("settings.providerList.addService", "添加翻译服务"), itemID: nil,
                fields: [selector] + fields(for: addition.profile, adding: true),
                commands: [
                    .init(id: ID.cancelAdd, title: text("common.cancel", "取消")),
                    .init(id: ID.commitAdd, title: text("settings.providerList.add", "添加"), role: .prominent,
                        isEnabled: addition.profile.validationError == nil && hasText(addition.key))
                ])
        }
        if selection == ID.apple {
            return .init(title: appleTitle, itemID: ID.apple, fields: appleFields)
        }
        guard let profile = profiles.first(where: { $0.id == selection }) else { return nil }
        return .init(title: title(profile), itemID: profile.id,
            fields: [.row(.init(id: ID.enabled, title: title(profile), control: .toggle(isOn: profile.isEnabled)))]
                + fields(for: profile, adding: false))
    }

    private var appleFields: [PluginSettingsCollectionField] {
        let available = AppleTranslationAvailability.isAvailable
        let enabled = appleEnabled()
        let description = available
            ? text("settings.appleTranslation.description", "使用本机语言包翻译，无需 API 密钥。")
            : text("settings.appleTranslation.unavailable", "需要 macOS 26 或更高版本。")
        let toggle = PluginSettingsCollectionField.row(.init(id: ID.enabled, title: appleTitle,
            description: description, isEnabled: available, control: .toggle(isOn: enabled)))
        guard enabled, let status = appleLanguagePacksStatus() else { return [toggle] }
        return [toggle, .row(.init(id: ID.appleLanguagePacks,
            title: text("settings.appleTranslation.languages", "离线语种"),
            description: text("settings.appleTranslation.languages.description", "在系统设置的「翻译语言」中下载。"),
            control: .status(text: status.title(localization: localization),
                systemImage: status == .installed ? "checkmark.circle" : "info.circle",
                tone: status == .installed ? .positive : .neutral,
                actionTitle: status == .supported
                    ? text("settings.appleTranslation.openLanguageSettings", "前往系统设置") : nil)))]
    }

    private func fields(for profile: TranslatorProviderProfile, adding: Bool) -> [PluginSettingsCollectionField] {
        let preset = Self.preset(for: profile)
        let allowsCustomFields = !adding || addition?.presetID == ID.custom
        func row(_ field: Field, _ title: String,
                 description: String? = nil, enabled: Bool = true, control: PluginSettingsControl) -> PluginSettingsCollectionField {
            .row(.init(id: field.rawValue, title: title, description: description,
                isEnabled: enabled, control: control))
        }
        var result: [PluginSettingsCollectionField] = []
        if allowsCustomFields {
            result.append(row(.name, text("settings.provider.name.title", "名称"),
                control: .textField(value: profile.name, prompt: nil, isRequired: true)))
        }
        switch profile.kind {
        case .openAICompatible:
            if allowsCustomFields {
                result.append(row(.apiFormat, text("settings.model.apiFormat", "接口格式"),
                    control: .picker(selectionID: profile.apiFormat.rawValue,
                        options: TranslatorModelAPIFormat.allCases.map { .init(id: $0.rawValue, title: $0.title) }, style: .menu)))
            }
            result.append(row(.address, text("settings.provider.baseURL.title", "服务地址"),
                enabled: allowsCustomFields,
                control: .textField(value: profile.baseURL, prompt: "https://", isRequired: true)))
            result.append(row(.model, text("settings.provider.model.title", "模型"),
                control: .textField(value: profile.model, prompt: preset?.suggestedModels.first, isRequired: true)))
            if let suggestions = preset?.suggestedModels, !suggestions.isEmpty {
                result.append(.row(.init(id: ID.suggestedModel, title: text("settings.provider.model.suggestions", "建议模型"),
                    control: .picker(selectionID: suggestions.contains(profile.model) ? profile.model : ID.custom,
                        options: [.init(id: ID.custom, title: text("settings.providerList.add.custom", "自定义"))]
                            + suggestions.map { .init(id: $0, title: $0) }, style: .menu))))
            }
        case .deepL:
            result.append(row(.address, text("settings.provider.deepL.plan", "方案"),
                description: text("settings.provider.deepL.plan.description", "免费版和专业版的密钥不能互换。"),
                control: .picker(selectionID: profile.baseURL, options: [
                    .init(id: MachineTranslationEndpoint.deepLFree, title: text("settings.provider.deepL.free", "免费版")),
                    .init(id: MachineTranslationEndpoint.deepLPro, title: text("settings.provider.deepL.pro", "专业版"))
                ], style: .menu)))
        case .baidu, .youdao:
            let title = profile.kind == .youdao
                ? text("settings.provider.applicationID.youdao", "应用 ID") : text("settings.provider.applicationID.baidu", "APP ID")
            result.append(row(.applicationID, title,
                control: .textField(value: profile.applicationID, prompt: nil, isRequired: true)))
        case .azureTranslator:
            result.append(row(.azureRegion, TranslatorProviderPreset.azureRegionTitle(localization: localization),
                description: TranslatorProviderPreset.azureRegionDescription(localization: localization),
                control: .textField(value: profile.azureRegion, prompt: "eastus", isRequired: false)))
        case .googleCloud:
            break
        }
        result.append(row(.apiKey, secretTitle(profile.kind), description: adding ? nil : keyDescription(profile),
            control: .secureField(value: adding ? addition?.key ?? "" : keys[profile.id] ?? "",
                prompt: nil, isRequired: false)))
        if preset?.documentationURL != nil {
            result.append(actionField(ID.getKey, text("settings.provider.apiKey.obtain", "获取密钥")))
        }
        if !adding, clears.contains(profile.id) {
            result.append(actionField(ID.undoClearKey, text("settings.provider.apiKey.undoClear", "撤销清除")))
        } else if !adding, storedKeyIDs.contains(profile.id) {
            result.append(actionField(ID.clearKey, text("settings.provider.apiKey.clear", "清除密钥")))
        }
        if !adding, profile.kind == .openAICompatible {
            result.append(.multilineText(id: Field.prompt.rawValue, title: text("settings.prompt.template.title", "提示词"),
                value: profile.promptTemplate, help: text("settings.prompt.template.description",
                    "必须包含 {{text}}。可使用 {{source_language}} 和 {{target_language}}。")))
            result.append(actionField(ID.resetPrompt, text("settings.prompt.template.restore", "恢复默认提示词")))
        }
        return result
    }

    private func edit(itemID: String?, action: PluginSettingsAction) {
        // The draft already receives each change. A focus-loss commit can arrive after Save.
        if case .setText(_, _, .committed) = action { return }
        if let itemID {
            guard addition == nil else { return }
            if itemID == ID.apple {
                switch action {
                case let .setBoolean(ID.enabled, value):
                    setAppleEnabled(value)
                case .invoke(ID.appleLanguagePacks) where appleLanguagePacksStatus() == .supported:
                    NSWorkspace.shared.open(AppleTranslationLanguagePackStatus.settingsURL)
                default:
                    break
                }
                return
            }
            guard let index = profiles.firstIndex(where: { $0.id == itemID }) else { return }
            if case let .setText(Field.apiKey.rawValue, value, _) = action {
                keys[itemID] = value
                if hasText(value) { clears.remove(itemID) }
            } else if case let .invoke(controlID) = action {
                switch controlID {
                case ID.getKey:
                    openKeyDocumentation(for: profiles[index])
                    return
                case ID.clearKey:
                    guard storedKeyIDs.contains(itemID) else { return }
                    keys[itemID] = nil
                    clears.insert(itemID)
                case ID.undoClearKey:
                    clears.remove(itemID)
                case ID.resetPrompt:
                    profiles[index].promptTemplate = OpenAICompatibleConfiguration.defaultPromptTemplate(
                        localization: localization)
                default:
                    return
                }
            } else {
                Self.update(&profiles[index], action: action)
            }
            clearFeedback()
        } else if var draft = addition {
            switch action {
            case let .setSelection(ID.preset, value):
                guard draft.presetID != value, let next = newAddition(presetID: value) else { return }
                draft = next
            case let .setText(Field.apiKey.rawValue, value, _):
                draft.key = value
            case .invoke(ID.getKey):
                openKeyDocumentation(for: draft.profile)
                return
            default:
                Self.update(&draft.profile, action: action)
            }
            addition = draft
        }
    }

    private static func update(_ profile: inout TranslatorProviderProfile, action: PluginSettingsAction) {
        switch action {
        case let .setBoolean(ID.enabled, value): profile.isEnabled = value
        case let .setText(Field.name.rawValue, value, _): profile.name = value
        case let .setText(Field.address.rawValue, value, _) where profile.kind == .openAICompatible: profile.baseURL = value
        case let .setText(Field.model.rawValue, value, _): profile.model = value
        case let .setText(Field.prompt.rawValue, value, _): profile.promptTemplate = value
        case let .setText(Field.applicationID.rawValue, value, _): profile.applicationID = value
        case let .setText(Field.azureRegion.rawValue, value, _): profile.azureRegion = value
        case let .setSelection(Field.address.rawValue, value) where profile.kind == .deepL
            && [MachineTranslationEndpoint.deepLFree, MachineTranslationEndpoint.deepLPro].contains(value):
            profile.baseURL = value
        case let .setSelection(Field.apiFormat.rawValue, value) where profile.kind == .openAICompatible:
            if let format = TranslatorModelAPIFormat(rawValue: value) { profile.apiFormat = format }
        case let .setSelection(ID.suggestedModel, value):
            if preset(for: profile)?.suggestedModels.contains(value) == true {
                profile.model = value
            }
        default:
            break
        }
    }

    private func command(_ id: String, itemID: String?) {
        if let itemID {
            guard addition == nil, let index = profiles.firstIndex(where: { $0.id == itemID }) else { return }
            switch id {
            case ID.delete where profiles.count > 1:
                profiles.remove(at: index)
                keys[itemID] = nil
                clears.remove(itemID)
                if selection == itemID { selection = profiles[min(index, profiles.count - 1)].id }
            case ID.up where index > 0:
                profiles.swapAt(index, index - 1)
            case ID.down where index + 1 < profiles.count:
                profiles.swapAt(index, index + 1)
            default:
                return
            }
            clearFeedback()
            return
        }
        switch id {
        case ID.add where addition == nil:
            addition = newAddition(presetID: TranslatorProviderPreset.openAI.id)
            clearFeedback()
        case ID.cancelAdd:
            addition = nil
        case ID.commitAdd:
            commitAddition()
        case ID.restore where addition == nil:
            let profile = TranslatorProviderProfile.defaultProfile(localization: localization)
            profiles = [profile]
            keys = [:]
            clears = []
            selection = profile.id
            clearFeedback()
        case ID.save where addition == nil && canSave:
            save()
        default:
            break
        }
    }

    private func newAddition(presetID: String) -> Addition? {
        if presetID == ID.custom {
            return Addition(presetID: presetID, profile: TranslatorProviderProfile(
                name: "", isEnabled: false, baseURL: "", model: "",
                promptTemplate: OpenAICompatibleConfiguration.defaultPromptTemplate(localization: localization)
            ))
        }
        guard let preset = TranslatorProviderPreset.catalog.first(where: { $0.id == presetID }) else { return nil }
        return Addition(presetID: presetID, profile: preset.makeProfile(existingProfiles: profiles, localization: localization))
    }

    private func commitAddition() {
        guard let addition, addition.profile.validationError == nil, hasText(addition.key) else { return }
        let defaultProfile = TranslatorProviderProfile.defaultProfile(localization: localization)
        if profiles == [defaultProfile], savedProfiles == [defaultProfile],
           !storedKeyIDs.contains(defaultProfile.id), !hasText(keys[defaultProfile.id] ?? ""),
           !clears.contains(defaultProfile.id) {
            profiles[0].isEnabled = false
        }
        var profile = addition.profile.normalized()
        profile.isEnabled = true
        profiles.append(profile)
        keys[profile.id] = addition.key
        selection = profile.id
        self.addition = nil
        clearFeedback()
    }

    private func save() {
        if let error = persist(profiles, keys, clears) {
            if let item = error.profileID, profiles.contains(where: { $0.id == item }) {
                failure = error
                selection = item
            } else {
                failure = .init(message: error.message)
            }
            return
        }
        let enabledIDs = Set(profiles.filter(\.isEnabled).map(\.id))
        storedKeyIDs.formIntersection(profiles.map(\.id))
        storedKeyIDs.subtract(clears)
        storedKeyIDs.formUnion(enabledIDs.filter { hasText(keys[$0] ?? "") })
        clears = []
        keys = keys.filter { !enabledIDs.contains($0.key) }
        profiles = profiles.map { $0.normalized() }
        savedProfiles = profiles
        failure = nil
        didSave = true
    }

    private func clearFeedback() {
        failure = nil
        didSave = false
    }

    private var canSave: Bool {
        profiles.map { $0.normalized() } != savedProfiles || !clears.isEmpty
            || profiles.contains { $0.isEnabled && hasText(keys[$0.id] ?? "") }
    }

    private func actionField(_ id: String, _ title: String) -> PluginSettingsCollectionField {
        .row(.init(id: id, title: title, control: .action(title: title, role: .normal)))
    }

    private var appleTitle: String { text("settings.appleTranslation.title", "Apple 翻译") }

    private func title(_ profile: TranslatorProviderProfile) -> String {
        profile.normalizedName.isEmpty ? text("settings.provider.fallbackName", "翻译服务") : profile.normalizedName
    }

    private func status(_ profile: TranslatorProviderProfile) -> String {
        guard profile.isEnabled else { return enabledStatus(false) }
        if profile.validationError != nil { return text("settings.providerRow.incomplete", "配置待完善") }
        if !hasText(keys[profile.id] ?? ""), !hasUsableKey(profile) {
            return text("settings.providerRow.missingKey", "缺少密钥")
        }
        return enabledStatus(true)
    }

    private func enabledStatus(_ enabled: Bool) -> String {
        enabled ? text("settings.providerRow.enabled", "已启用") : text("settings.providerRow.disabled", "未启用")
    }

    private func secretTitle(_ kind: TranslatorProviderKind) -> String {
        switch kind {
        case .deepL: text("settings.provider.secret.deepL", "Auth Key")
        case .baidu: text("settings.provider.secret.baidu", "密钥")
        case .youdao: text("settings.provider.secret.youdao", "应用密钥")
        default: text("settings.provider.apiKey.title", "接口密钥")
        }
    }

    private func keyDescription(_ profile: TranslatorProviderProfile) -> String {
        if clears.contains(profile.id) {
            return text("settings.provider.apiKey.clearPending", "保存后将删除已保存的密钥。")
        }
        if !profile.isEnabled {
            return text("settings.provider.apiKey.enableToSave", "启用服务后可保存新密钥。")
        }
        return hasUsableKey(profile)
            ? text("settings.provider.apiKey.description", "留空则保留已保存的密钥。")
            : text("settings.provider.apiKey.required", "输入此服务的 API 密钥。")
    }

    private func hasUsableKey(_ profile: TranslatorProviderProfile) -> Bool {
        storedKeyIDs.contains(profile.id) && !clears.contains(profile.id) && canUseStoredKey(profile)
    }

    private func openKeyDocumentation(for profile: TranslatorProviderProfile) {
        if let url = Self.preset(for: profile)?.documentationURL { NSWorkspace.shared.open(url) }
    }

    private static func preset(for profile: TranslatorProviderProfile) -> TranslatorProviderPreset? {
        if profile.kind == .openAICompatible {
            return TranslatorProviderPreset.matching(baseURL: profile.baseURL, apiFormat: profile.apiFormat)
        }
        return TranslatorProviderPreset.machineTranslationPresets.first { $0.kind == profile.kind }
    }

    private func hasText(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func text(_ key: String, _ fallback: String) -> String {
        localization.string(key, defaultValue: fallback)
    }
}
