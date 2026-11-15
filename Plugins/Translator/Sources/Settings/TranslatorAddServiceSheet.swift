import SwiftUI
import MacToolsPluginKit

struct TranslatorAddServiceSheet: View {
    private static let modelTranslationID = "model-translation"

    @Environment(\.dismiss) private var dismiss
    @State private var selectedServiceID = Self.modelTranslationID
    @State private var selectedModelPresetID: String? = TranslatorProviderPreset.openAI.id
    @State private var profile: TranslatorProviderProfile
    @State private var apiKey = ""

    let existingProfiles: [TranslatorProviderProfile]
    let makeCustomProfile: ([TranslatorProviderProfile]) -> TranslatorProviderProfile
    let localization: PluginLocalization
    let onAdd: (TranslatorProviderProfile, String) -> Void

    init(
        existingProfiles: [TranslatorProviderProfile],
        makeCustomProfile: @escaping ([TranslatorProviderProfile]) -> TranslatorProviderProfile,
        localization: PluginLocalization,
        onAdd: @escaping (TranslatorProviderProfile, String) -> Void
    ) {
        self.existingProfiles = existingProfiles
        self.makeCustomProfile = makeCustomProfile
        self.localization = localization
        self.onAdd = onAdd
        _profile = State(initialValue: TranslatorProviderPreset.openAI.makeProfile(
            existingProfiles: existingProfiles, localization: localization
        ))
    }

    private var preset: TranslatorProviderPreset? {
        if isModelTranslation {
            return availableModelPresets.first { $0.id == selectedModelPresetID }
        }
        return TranslatorProviderPreset.machineTranslationPresets.first { $0.id == selectedServiceID }
    }

    private var isModelTranslation: Bool {
        selectedServiceID == Self.modelTranslationID
    }

    private var availableModelPresets: [TranslatorProviderPreset] {
        TranslatorProviderPreset.modelPresets.filter { $0.apiFormat == profile.apiFormat }
    }

    private var serviceSelection: Binding<String> {
        Binding(get: { selectedServiceID }, set: { selection in
            guard selection != selectedServiceID else { return }
            selectedServiceID = selection
            if isModelTranslation {
                selectModelFormat(.chatCompletions)
            } else if let preset {
                profile = preset.makeProfile(existingProfiles: existingProfiles, localization: localization)
                apiKey = ""
            }
        })
    }

    private var modelFormatSelection: Binding<TranslatorModelAPIFormat> {
        Binding(get: { profile.apiFormat }, set: { format in
            guard profile.apiFormat != format else { return }
            selectModelFormat(format)
        })
    }

    private var modelPresetSelection: Binding<String?> {
        Binding(get: { selectedModelPresetID }, set: { id in
            guard id != selectedModelPresetID else { return }
            selectModelPreset(availableModelPresets.first { $0.id == id }, format: profile.apiFormat)
        })
    }

    private func selectModelFormat(_ format: TranslatorModelAPIFormat) {
        selectModelPreset(TranslatorProviderPreset.modelPresets.first { $0.apiFormat == format }, format: format)
    }

    private func selectModelPreset(_ preset: TranslatorProviderPreset?, format: TranslatorModelAPIFormat) {
        selectedModelPresetID = preset?.id
        if let preset {
            profile = preset.makeProfile(existingProfiles: existingProfiles, localization: localization)
        } else {
            profile = makeCustomProfile(existingProfiles)
            profile.name = ""
            profile.baseURL = ""
            profile.model = ""
            profile.apiFormat = format
        }
        apiKey = ""
    }

    private var secretTitle: String {
        switch preset?.kind {
        case .deepL:
            localization.string("settings.provider.secret.deepL", defaultValue: "Auth Key")
        case .baidu:
            localization.string("settings.provider.secret.baidu", defaultValue: "密钥")
        case .youdao:
            localization.string("settings.provider.secret.youdao", defaultValue: "应用密钥")
        case .openAICompatible, .azureTranslator, .googleCloud, nil:
            localization.string("settings.provider.apiKey.title", defaultValue: "接口密钥")
        }
    }

    private var applicationIDTitle: String {
        preset?.kind == .youdao
            ? localization.string("settings.provider.applicationID.youdao", defaultValue: "应用 ID")
            : localization.string("settings.provider.applicationID.baidu", defaultValue: "APP ID")
    }

    private var canAdd: Bool {
        profile.validationError == nil && !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        let modelTitle = localization.string("settings.provider.model.title", defaultValue: "模型")

        VStack(alignment: .leading, spacing: 0) {
            Text(localization.string("settings.providerList.addService", defaultValue: "添加翻译服务"))
                .font(PluginSettingsTheme.Typography.sectionTitle)
                .accessibilityAddTraits(.isHeader)
                .padding(PluginSettingsTheme.Spacing.rowHorizontal)

            Form {
                Section {
                    Picker(localization.string("settings.model.serviceType", defaultValue: "服务类型"),
                           selection: serviceSelection) {
                        Text(localization.string("settings.model.translation", defaultValue: "大模型翻译"))
                            .tag(Self.modelTranslationID)
                        ForEach(TranslatorProviderPreset.machineTranslationPresets, id: \.id) { preset in
                            Text(preset.displayName(localization: localization)).tag(preset.id)
                        }
                    }
                    .pickerStyle(.menu)

                    if isModelTranslation {
                        TranslatorModelFormatPicker(selection: modelFormatSelection, localization: localization)
                        Picker(localization.string("settings.providerList.provider", defaultValue: "服务商"),
                               selection: modelPresetSelection) {
                            ForEach(availableModelPresets, id: \.id) { preset in
                                Text(preset.displayName(localization: localization)).tag(Optional(preset.id))
                            }
                            Text(localization.string("settings.providerList.add.custom", defaultValue: "自定义"))
                                .tag(nil as String?)
                        }
                        .pickerStyle(.menu)

                        if preset == nil {
                            TextField(localization.string("settings.provider.name.title", defaultValue: "名称"),
                                      text: $profile.name)
                        }
                        TextField(localization.string("settings.provider.baseURL.title", defaultValue: "服务地址"),
                                  text: $profile.baseURL, prompt: Text(verbatim: "https://"))
                            .disabled(preset != nil)
                    }

                    if preset?.kind == .deepL {
                        Picker(localization.string("settings.provider.deepL.plan", defaultValue: "方案"),
                               selection: $profile.baseURL) {
                            Text(localization.string("settings.provider.deepL.free", defaultValue: "免费版"))
                                .tag(MachineTranslationEndpoint.deepLFree)
                            Text(localization.string("settings.provider.deepL.pro", defaultValue: "专业版"))
                                .tag(MachineTranslationEndpoint.deepLPro)
                        }
                        .pickerStyle(.menu)
                    }

                    if preset?.kind == .baidu || preset?.kind == .youdao {
                        TextField(applicationIDTitle, text: $profile.applicationID)
                    }

                    if preset?.kind == .azureTranslator {
                        TextField(TranslatorProviderPreset.azureRegionTitle(localization: localization),
                                  text: $profile.azureRegion, prompt: Text(verbatim: "eastus"))
                    }

                    if isModelTranslation {
                        LabeledContent(modelTitle) {
                            HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                                TextField(modelTitle, text: $profile.model)
                                    .labelsHidden()
                                    .frame(minWidth: 140, idealWidth: 220, maxWidth: 260)
                                if let preset, !preset.suggestedModels.isEmpty {
                                    TranslatorSuggestedModelMenu(preset: preset, model: $profile.model,
                                                                 localization: localization)
                                }
                            }
                        }
                    }

                    SecureField(secretTitle, text: $apiKey)
                } footer: {
                    VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
                        if preset?.kind == .deepL {
                            Text(localization.string(
                                "settings.provider.deepL.plan.description",
                                defaultValue: "免费版和专业版的密钥不能互换。"
                            ))
                        }
                        if preset?.kind == .azureTranslator {
                            Text(TranslatorProviderPreset.azureRegionDescription(localization: localization))
                        }
                        if let documentationURL = preset?.documentationURL {
                            Link(localization.string("settings.provider.apiKey.obtain", defaultValue: "获取密钥"),
                                 destination: documentationURL)
                        }
                    }
                }
                .textFieldStyle(.roundedBorder)
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .fixedSize(horizontal: false, vertical: true)

            Divider()

            HStack {
                Spacer()
                Button(localization.string("common.cancel", defaultValue: "取消"), role: .cancel) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button(localization.string("settings.providerList.add", defaultValue: "添加")) {
                    guard canAdd else { return }
                    var service = profile.normalized()
                    service.isEnabled = true
                    onAdd(service, apiKey)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canAdd)
            }
            .padding(PluginSettingsTheme.Spacing.rowHorizontal)
        }
        .frame(width: 460)
    }
}

struct TranslatorModelFormatPicker: View {
    @Binding var selection: TranslatorModelAPIFormat
    let localization: PluginLocalization

    var body: some View {
        Picker(localization.string("settings.model.apiFormat", defaultValue: "接口格式"), selection: $selection) {
            ForEach(TranslatorModelAPIFormat.allCases, id: \.self) { format in
                Text(verbatim: format.title).tag(format)
            }
        }
        .pickerStyle(.menu)
    }
}

struct TranslatorSuggestedModelMenu: View {
    let preset: TranslatorProviderPreset
    @Binding var model: String
    let localization: PluginLocalization

    var body: some View {
        let title = localization.string("settings.provider.model.suggestions", defaultValue: "建议模型")
        Menu {
            ForEach(preset.suggestedModels, id: \.self) { suggestion in
                Button(suggestion) {
                    model = TranslatorProviderPreset.model(current: model, selectedSuggestion: suggestion)
                }
            }
        } label: {
            Label(title, systemImage: "list.bullet")
                .labelStyle(.iconOnly)
        }
        .menuStyle(.borderedButton)
        .controlSize(.small)
        .fixedSize()
        .help(title)
    }
}
