import Foundation
import MacToolsPluginKit

@MainActor
final class ObjectStorageTargetEditor: PluginSettingsCollectionSession {
    private enum Field: String {
        case provider, name, account, bucket, region, endpoint, accessKey, secret, prefix, publicURL
    }

    private enum Command: String {
        case add, cancel, save, selectDefault, remove
    }

    private struct Draft {
        var target: ObjectStorageTarget
        var secret = ""
        let isNew: Bool
    }

    private let store: ObjectStorageTargets
    private let localization: PluginLocalization
    private var draft: Draft?
    private var error: PluginSettingsCollectionError?
    private var didSave = false

    init(store: ObjectStorageTargets, localization: PluginLocalization) {
        self.store = store
        self.localization = localization
    }

    var snapshot: PluginSettingsCollectionSnapshot? {
        let items = store.targets.map { target in
            let isReady = target.configuration.isComplete && store.hasSecret(target)
            let isDefault = isReady && store.selectedID == target.id
            var commands: [PluginSettingsCollectionCommand] = []
            if isReady && !isDefault { commands.append(command(.selectDefault, text("targets.makeDefault", "设为默认"))) }
            if target.id != ObjectStorageTarget.legacyID {
                commands.append(command(.remove, text("targets.remove", "删除"), role: .destructive))
            }
            let status = isDefault
                ? text("targets.default", "默认")
                : (target.name.isEmpty ? nil : target.configuration.provider.title)
            return PluginSettingsCollectionItem(
                id: target.id, title: target.title, systemImage: "externaldrive",
                status: status, commands: commands
            )
        }
        let hasChanges = draft.map(isDirty) ?? false
        return .init(
            items: items, editor: draft.map(editor),
            commands: [command(.add, text("targets.add", "添加上传目标"))],
            footerCommands: draft == nil ? [] : [
                command(.cancel, text("common.cancel", "取消")),
                command(.save, text("settings.action.save", "保存配置"), role: .prominent, enabled: hasChanges),
            ],
            status: hasChanges ? text("settings.action.unsaved", "有未保存的更改")
                : (didSave ? text("settings.message.saved", "已保存") : nil),
            error: error
        )
    }

    func handle(_ action: PluginSettingsCollectionAction) {
        error = nil
        didSave = false
        switch action {
        case let .select(itemID):
            guard let target = store.targets.first(where: { $0.id == itemID }) else { return }
            draft = Draft(target: target, isNew: false)
        case let .field(itemID, action):
            guard var draft, draft.target.id == itemID else { return }
            update(&draft, action: action)
            self.draft = draft
        case let .command(id, itemID):
            guard let command = Command(rawValue: id) else { return }
            handle(command, itemID: itemID)
        }
    }

    private func handle(_ command: Command, itemID: String?) {
        switch command {
        case .add:
            let config = R2Configuration(accountID: "", bucket: "", accessKeyID: "", publicBaseURL: "", objectPrefix: "")
            draft = Draft(target: .init(id: UUID().uuidString, configuration: config), isNew: true)
        case .cancel:
            draft = nil
        case .save:
            guard let draft, itemID == nil, isDirty(draft) else { return }
            save(draft)
        case .selectDefault, .remove:
            guard let target = store.targets.first(where: { $0.id == itemID }) else { return }
            do {
                if command == .selectDefault {
                    try store.select(target)
                } else {
                    try store.remove(target)
                    if draft?.target.id == target.id { draft = nil }
                }
            } catch {
                show(error, itemID: target.id)
            }
        }
    }

    private func save(_ draft: Draft) {
        let target = draft.target.normalized()
        let config = target.configuration
        let itemID = target.id
        let invalidField: Field?
        if !config.provider.isValidBucket(config.bucket) {
            invalidField = .bucket
        } else if config.provider.requiresRegion && config.region.isEmpty {
            invalidField = .region
        } else if config.provider != .azureBlobStorage && config.accessKeyID.isEmpty {
            invalidField = .accessKey
        } else if !config.endpoint.isEmpty && ObjectStorageProvider.customEndpoint(config.endpoint) == nil {
            invalidField = .endpoint
        } else if config.provider.address(for: config, objectKey: "check")?.url == nil {
            invalidField = config.provider.requiresRegion ? .region : .account
        } else if !config.publicBaseURL.isEmpty && R2PublicURLValidator.baseURL(from: config.publicBaseURL) == nil {
            invalidField = .publicURL
        } else if !R2ObjectPrefixValidator.isValid(config.objectPrefix) {
            invalidField = .prefix
        } else {
            invalidField = nil
        }
        if let invalidField {
            error = .init(message: text("error.configuration.invalid", "请检查上传目标配置。"),
                          itemID: itemID, fieldID: invalidField.rawValue)
            return
        }

        do {
            try store.save(target, secret: draft.secret.trimmingCharacters(in: .whitespacesAndNewlines))
            self.draft = Draft(target: target, isNew: false)
            didSave = true
        } catch {
            show(error, itemID: itemID)
        }
    }

    private func show(_ failure: Error, itemID: String?) {
        switch failure {
        case let upload as R2UploadError:
            let field: Field? = switch upload {
            case .missingSecret, .invalidSASToken: .secret
            default: nil
            }
            error = .init(message: upload.message(localization: localization), itemID: itemID, fieldID: field?.rawValue)
        case let security as R2SecretStoreError:
            error = .init(message: security.message(localization: localization), itemID: itemID)
        default:
            error = .init(message: failure.localizedDescription, itemID: itemID)
        }
    }

    private func update(_ draft: inout Draft, action: PluginSettingsAction) {
        switch action {
        case let .setSelection(Field.provider.rawValue, providerID):
            guard draft.isNew, let provider = ObjectStorageProvider(rawValue: providerID),
                  draft.target.configuration.provider != provider else { return }
            draft.target.configuration.provider = provider
            draft.target.configuration.accountID = ""
            draft.target.configuration.region = ""
            draft.target.configuration.endpoint = ""
            draft.target.configuration.accessKeyID = ""
            draft.secret = ""
        case let .setText(id, value, _):
            guard let field = Field(rawValue: id) else { return }
            switch field {
            case .provider: break
            case .name: draft.target.name = value
            case .account: draft.target.configuration.accountID = value
            case .bucket: draft.target.configuration.bucket = value
            case .region: draft.target.configuration.region = value
            case .endpoint: draft.target.configuration.endpoint = value
            case .accessKey: draft.target.configuration.accessKeyID = value
            case .secret: draft.secret = value
            case .prefix: draft.target.configuration.objectPrefix = value
            case .publicURL: draft.target.configuration.publicBaseURL = value
            }
        default:
            break
        }
    }

    private func editor(_ draft: Draft) -> PluginSettingsCollectionEditor {
        let target = draft.target
        let config = target.configuration
        let provider = config.provider
        let azure = provider == .azureBlobStorage
        var fields: [PluginSettingsCollectionField] = []
        if draft.isNew {
            fields.append(.row(.init(
                id: Field.provider.rawValue, title: text("targets.provider", "服务提供商"),
                control: .picker(selectionID: provider.rawValue, options: ObjectStorageProvider.allCases.map {
                    .init(id: $0.rawValue, title: $0.title)
                }, style: .menu)
            )))
        }
        if target.id != ObjectStorageTarget.legacyID {
            fields.append(row(.name, text("targets.name", "名称"), value: target.name, required: false))
        }
        if provider == .cloudflareR2 || azure {
            fields.append(row(.account, azure ? text("targets.azure.account", "存储账户") : "Account ID", value: config.accountID))
        }
        fields.append(row(.bucket, azure ? text("targets.container", "容器") : text("targets.bucket", "存储桶"),
                          value: config.bucket, prompt: provider == .tencentCOS ? "bucket-1250000000" : nil))
        if let example = provider.regionExample {
            fields.append(row(.region, text("targets.region", "地域"), value: config.region, prompt: example))
        }
        if provider == .alibabaOSS {
            fields.append(row(.endpoint, text("targets.customEndpoint", "上传域名"), value: config.endpoint,
                              prompt: "https://oss.example.com", required: false,
                              description: text("targets.oss.endpointHelp", "如存储桶要求使用自定义域名，请填写已绑定到桶的 HTTPS 地址。")))
        }
        if !azure {
            let key = provider == .tencentCOS ? "SecretId" : (provider == .googleCloudStorage ? "HMAC Access ID" : "Access Key ID")
            fields.append(row(.accessKey, key, value: config.accessKeyID))
        }
        let secret = azure ? text("targets.azure.sas", "容器 SAS 令牌")
            : (provider == .tencentCOS ? "SecretKey" : "Secret Access Key")
        let hasSecret = !draft.isNew && store.hasSecret(target)
        fields.append(.row(.init(
            id: Field.secret.rawValue, title: secret,
            description: azure ? text("targets.azure.permissions", "容器 SAS 需要读取和写入权限。") : nil,
            control: .secureField(
                value: draft.secret,
                prompt: hasSecret ? text("settings.secret.saved", "已保存；留空不会覆盖") : nil,
                isRequired: !hasSecret
            )
        )))
        fields.append(row(.prefix, text("settings.options.objectPrefix", "对象前缀"), value: config.objectPrefix, required: false))
        fields.append(row(.publicURL, text("settings.options.publicURL", "公开访问地址"), value: config.publicBaseURL,
                          prompt: "https://cdn.example.com", required: false))
        return .init(
            title: draft.isNew ? text("targets.add", "添加上传目标") : target.title,
            itemID: target.id, fields: fields
        )
    }

    private func isDirty(_ draft: Draft) -> Bool {
        draft.isNew || !draft.secret.isEmpty
            || store.targets.first(where: { $0.id == draft.target.id }) != draft.target.normalized()
    }

    private func row(_ field: Field, _ title: String, value: String, prompt: String? = nil,
                     required: Bool = true, description: String? = nil) -> PluginSettingsCollectionField {
        .row(.init(id: field.rawValue, title: title, description: description,
                   control: .textField(value: value, prompt: prompt, isRequired: required)))
    }

    private func command(_ id: Command, _ title: String, role: PluginSettingsActionRole = .normal,
                         enabled: Bool = true) -> PluginSettingsCollectionCommand {
        .init(id: id.rawValue, title: title, role: role, isEnabled: enabled)
    }

    private func text(_ key: String, _ fallback: String) -> String {
        localization.string(key, defaultValue: fallback)
    }
}
