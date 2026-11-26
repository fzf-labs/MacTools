import SwiftUI
import MacToolsPluginKit

struct TranslatorSettingsView: View {
    static let sectionID = "translator-settings"
    static let splitSectionID = "translator-split-preferences"

    private enum Destination: Hashable {
        case preferences(String)
        case apple
        case provider(String)
    }

    private enum ContentAnchor: Hashable {
        case field(String, TranslatorProviderSaveFailure.Field)
        case search(String)
    }

    private struct ScrollRequest: Equatable {
        let anchor: ContentAnchor
        let token = UUID()
    }

    @Environment(\.pluginSettingsSearchTarget) private var searchTarget
    @Environment(\.controlActiveState) private var controlActiveState
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var destination: Destination
    @State private var hoveredDestination: Destination?
    @State private var backHistory: [Destination] = []
    @State private var forwardHistory: [Destination] = []
    @State private var query = ""
    @State private var showsAddService = false
    @State private var scrollRequest: ScrollRequest?
    @State private var profiles: [TranslatorProviderProfile]
    @State private var savedProfiles: [TranslatorProviderProfile]
    @State private var storedKeyProfileIDs: Set<String>
    @State private var apiKeys: [String: String] = [:]
    @State private var clearedAPIKeyProfileIDs: Set<String> = []
    @State private var saveFailure: TranslatorProviderSaveFailure?
    @State private var didSave = false
    @FocusState private var focusedField: ContentAnchor?

    private let preferenceSections: [PluginSettingsSection]
    private let onPreferenceAction: (PluginSettingsAction) -> Void
    private let localization: PluginLocalization
    private let languagePair: TranslatorLanguagePair
    private let appleEnabled: Bool
    private let onToggleApple: (Bool) -> Void
    private let canUseStoredKey: (TranslatorProviderProfile) -> Bool
    private let onSave: ([TranslatorProviderProfile], [String: String], Set<String>) -> TranslatorProviderSaveFailure?
    private let onMakeNewProfile: ([TranslatorProviderProfile]) -> TranslatorProviderProfile
    private let onLeave: (() -> Void)?

    init(
        preferenceSections: [PluginSettingsSection],
        onPreferenceAction: @escaping (PluginSettingsAction) -> Void,
        profiles: [TranslatorProviderProfile],
        storedKeyProfileIDs: Set<String>,
        canUseStoredKey: @escaping (TranslatorProviderProfile) -> Bool,
        languagePair: TranslatorLanguagePair,
        appleEnabled: Bool,
        onToggleApple: @escaping (Bool) -> Void,
        localization: PluginLocalization = PluginLocalization(bundle: .main),
        onSave: @escaping ([TranslatorProviderProfile], [String: String], Set<String>) -> TranslatorProviderSaveFailure?,
        onMakeNewProfile: @escaping ([TranslatorProviderProfile]) -> TranslatorProviderProfile,
        onLeave: (() -> Void)? = nil
    ) {
        _destination = State(initialValue: preferenceSections.first.map { .preferences($0.id) } ?? .apple)
        _profiles = State(initialValue: profiles)
        _savedProfiles = State(initialValue: profiles.map { $0.normalized() })
        _storedKeyProfileIDs = State(initialValue: storedKeyProfileIDs)
        self.preferenceSections = preferenceSections
        self.onPreferenceAction = onPreferenceAction
        self.canUseStoredKey = canUseStoredKey
        self.localization = localization
        self.languagePair = languagePair
        self.appleEnabled = appleEnabled
        self.onToggleApple = onToggleApple
        self.onSave = onSave
        self.onMakeNewProfile = onMakeNewProfile
        self.onLeave = onLeave
    }

    var body: some View {
        GeometryReader { geometry in
            settingsLayout(titleBarHeight: geometry.safeAreaInsets.top)
        }
        .frame(idealHeight: 520)
        .sheet(isPresented: $showsAddService) {
            TranslatorAddServiceSheet(
                existingProfiles: profiles,
                makeCustomProfile: onMakeNewProfile,
                localization: localization,
                onAdd: addProfile
            )
        }
        .onChange(of: searchTarget, initial: true) { _, target in
            guard let target, target.pluginID == TranslatorConstants.pluginID else { return }
            query = ""
            if target.entryID == Self.sectionID {
                navigate(to: .apple)
            } else if let section = preferenceSections.first(where: { section in
                if section.id == target.entryID { return true }
                guard case let .rows(rows) = section.content else { return false }
                return rows.contains { $0.id == target.entryID }
            }) {
                navigate(to: .preferences(section.id))
                scrollRequest = ScrollRequest(anchor: .search(target.entryID))
            }
        }
    }

    private func settingsLayout(titleBarHeight: CGFloat) -> some View {
        let toolbarHeight: CGFloat = 52
        let usesWindowTitleBar = titleBarHeight > 0
        let toolbarExtension = usesWindowTitleBar ? max(0, toolbarHeight - titleBarHeight) : 0

        return HStack(spacing: 0) {
            VStack(spacing: 0) {
                if onLeave != nil {
                    leaveButton
                        .padding(.leading, 4)
                        .padding(.top, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                searchField
                    .padding(.horizontal, PluginSettingsTheme.Spacing.rowVertical)
                    .padding(.top, onLeave == nil ? PluginSettingsTheme.Spacing.rowVertical : 6)
                    .padding(.bottom, PluginSettingsTheme.Spacing.rowVertical)
                ScrollView {
                    sidebar
                }
            }
            .padding(.top, toolbarExtension)
            .frame(width: 220)
            .background {
                if reduceTransparency {
                    Color(nsColor: .windowBackgroundColor)
                        .ignoresSafeArea(.container, edges: .top)
                } else {
                    Rectangle()
                        .fill(.regularMaterial)
                        .ignoresSafeArea(.container, edges: .top)
                }
            }

            Divider()
                .ignoresSafeArea(.container, edges: .top)

            VStack(spacing: 0) {
                if !usesWindowTitleBar {
                    navigationBar
                        .frame(height: toolbarHeight)
                }
                ScrollViewReader { proxy in
                    detail
                        .id(destination)
                        .task(id: scrollRequest) {
                            guard let request = scrollRequest else { return }
                            await Task.yield()
                            guard !Task.isCancelled else { return }
                            proxy.scrollTo(request.anchor, anchor: .center)
                            if case .field = request.anchor {
                                focusedField = request.anchor
                            }
                        }
                }
                if case .provider = destination {
                    Divider()
                    actions
                } else if hasUnsavedChanges || saveFailure != nil {
                    Divider()
                    actions
                }
            }
            .padding(.top, toolbarExtension)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                PluginSettingsTheme.Palette.fieldBackground
                    .ignoresSafeArea(.container, edges: .top)
            }
            .overlay(alignment: .topLeading) {
                if usesWindowTitleBar {
                    VStack(spacing: 0) {
                        navigationBar
                            .frame(height: titleBarHeight + toolbarExtension)
                        Spacer(minLength: 0)
                    }
                    .ignoresSafeArea(.container, edges: .top)
                }
            }
        }
    }

    private func navigate(to item: Destination) {
        guard item != destination else { return }
        backHistory.append(destination)
        forwardHistory.removeAll()
        show(item)
    }

    private func show(_ item: Destination) {
        focusedField = nil
        scrollRequest = nil
        destination = item
    }

    private var leaveTitle: String {
        let back = localization.string("navigation.leave", defaultValue: "返回")
        let title = localization.string("metadata.title", defaultValue: "翻译")
        return "\(back) \(title)"
    }

    private var leaveButton: some View {
        Button {
            onLeave?()
        } label: {
            Label(leaveTitle, systemImage: "chevron.backward")
                .frame(width: 36, height: 36)
        }
        .buttonStyle(.borderless)
        .labelStyle(.iconOnly)
        .help(leaveTitle)
    }

    private var navigationBar: some View {
        HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            HStack(spacing: 0) {
                Button {
                    guard let previous = backHistory.popLast() else { return }
                    forwardHistory.append(destination)
                    query = ""
                    show(previous)
                } label: {
                    Label(localization.string("navigation.back", defaultValue: "后退"), systemImage: "chevron.backward")
                        .frame(width: 36, height: 36)
                }
                .disabled(backHistory.isEmpty)

                Divider()
                    .frame(height: 20)

                Button {
                    guard let next = forwardHistory.popLast() else { return }
                    backHistory.append(destination)
                    query = ""
                    show(next)
                } label: {
                    Label(localization.string("navigation.forward", defaultValue: "前进"), systemImage: "chevron.forward")
                        .frame(width: 36, height: 36)
                }
                .disabled(forwardHistory.isEmpty)
            }
            .buttonStyle(.borderless)
            .labelStyle(.iconOnly)
            .fixedSize()
            .modifier(TranslatorSettingsCapsule())

            Text(destinationTitle)
                .font(PluginSettingsTheme.Typography.sectionTitle)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.controlCluster)
    }

    private var destinationTitle: String {
        switch destination {
        case let .preferences(id):
            preferenceSections.first { $0.id == id }?.title ?? ""
        case .apple:
            appleTitle
        case let .provider(id):
            profiles.first { $0.id == id }.map(providerTitle) ?? ""
        }
    }

    private var searchField: some View {
        let prompt = localization.string("search.settings.prompt", defaultValue: "搜索设置")
        return HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(prompt, text: $query)
                .textFieldStyle(.plain)
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel(localization.string("search.settings.clear", defaultValue: "清除搜索"))
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .modifier(TranslatorSettingsCapsule())
    }

    private var sidebar: some View {
        let visibleProfiles = profiles.filter {
            matchesSearch(providerTitle($0), $0.model, $0.applicationID, $0.azureRegion,
                          providerSectionTitle($0.kind), $0.kind == .openAICompatible ? $0.apiFormat.title : "")
        }
        let showsApple = matchesSearch(appleTitle)
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(preferenceSections) { section in
                if let title = section.title, matchesSearch(title, preferenceSearchText(section)) {
                    sidebarItem(title, icon: section.systemImage ?? "gearshape",
                                tint: preferenceTint(section.systemImage), destination: .preferences(section.id))
                }
            }

            if showsApple || !visibleProfiles.isEmpty {
                HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                    Text(localization.string("settings.providerList.title", defaultValue: "翻译服务"))
                        .font(PluginSettingsTheme.Typography.secondaryLabel)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    addServiceButton
                }
                .frame(minHeight: 24)
                .padding(.leading, PluginSettingsTheme.Spacing.controlCluster)
                .padding(.top, PluginSettingsTheme.Spacing.controlCluster)

                if showsApple {
                    sidebarItem(appleTitle, icon: "apple.logo", tint: .gray, destination: .apple)
                }
                ForEach(visibleProfiles) { profile in
                    sidebarItem(providerTitle(profile), icon: providerIcon(profile.kind), tint: .teal,
                                destination: .provider(profile.id), status: providerStatus(for: profile))
                }
            }
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.controlCluster)
        .padding(.bottom, PluginSettingsTheme.Spacing.controlCluster)
    }

    private func preferenceSearchText(_ section: PluginSettingsSection) -> String {
        guard case let .rows(rows) = section.content else { return "" }
        return rows.map(\.title).joined(separator: " ")
    }

    private func matchesSearch(_ values: String...) -> Bool {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return search.isEmpty || values.contains { $0.localizedStandardContains(search) }
    }

    private func preferenceTint(_ icon: String?) -> Color {
        switch icon {
        case "text.viewfinder": .indigo
        case "externaldrive": .gray
        default: .blue
        }
    }

    private func sidebarItem(
        _ title: String,
        icon: String,
        tint: Color,
        destination item: Destination,
        status: (title: String, needsAttention: Bool)? = nil
    ) -> some View {
        let isSelected = destination == item
        let usesAccent = isSelected && controlActiveState != .inactive
        let background = if usesAccent {
            Color(nsColor: .selectedContentBackgroundColor)
        } else if isSelected {
            Color(nsColor: .unemphasizedSelectedContentBackgroundColor)
        } else if hoveredDestination == item {
            PluginSettingsTheme.Palette.sidebarHoverBackground
        } else {
            Color.clear
        }
        let selectionText = Color(nsColor: .alternateSelectedControlTextColor)

        return HStack(spacing: 0) {
            Button {
                navigate(to: item)
            } label: {
                HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                    settingsIcon(icon, tint: tint)
                    Text(title)
                        .font(PluginSettingsTheme.Typography.rowTitle)
                        .foregroundStyle(usesAccent ? selectionText : Color.primary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if status?.needsAttention == true {
                        Image(systemName: "exclamationmark.circle")
                            .foregroundStyle(usesAccent ? selectionText : Color.orange)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, PluginSettingsTheme.Spacing.controlCluster)
                .frame(height: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityValue(status?.title ?? "")
            .help(title)

            if case let .provider(id) = item {
                providerMenu(profileID: id, title: title, foreground: usesAccent ? selectionText : .secondary)
                    .padding(.trailing, PluginSettingsTheme.Spacing.controlCluster)
            }
        }
        .background(background, in: RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control))
        .overlay {
            if isSelected && contrast == .increased {
                RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control)
                    .strokeBorder(.primary, lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .onHover { hovering in
            if hovering {
                hoveredDestination = item
            } else if hoveredDestination == item {
                hoveredDestination = nil
            }
        }
    }

    private func settingsIcon(_ icon: String, tint: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: 5)
        return Image(systemName: icon)
            .font(PluginSettingsTheme.Typography.rowIcon)
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(tint.gradient, in: shape)
            .overlay { shape.strokeBorder(.white.opacity(0.22), lineWidth: 0.5) }
            .shadow(color: .black.opacity(0.16), radius: 0.75, y: 1)
            .accessibilityHidden(true)
    }

    private var detail: some View {
        Form {
            switch destination {
            case let .preferences(id):
                if let section = preferenceSections.first(where: { $0.id == id }),
                   case let .rows(rows) = section.content {
                    Section {
                        ForEach(rows) { row in
                            preferenceRow(row)
                                .pluginSettingsSearchAnchor(pluginID: TranslatorConstants.pluginID, entryID: row.id)
                                .id(ContentAnchor.search(row.id))
                        }
                    } header: {
                        Text(section.title ?? "")
                            .pluginSettingsSearchAnchor(pluginID: TranslatorConstants.pluginID, entryID: section.id)
                            .id(ContentAnchor.search(section.id))
                    }
                }
            case .apple:
                Section {
                    appleService
                } header: {
                    Text(localization.string("settings.providerList.title", defaultValue: "翻译服务"))
                        .pluginSettingsSearchAnchor(pluginID: TranslatorConstants.pluginID, entryID: Self.sectionID)
                }
            case let .provider(id):
                if let index = profiles.firstIndex(where: { $0.id == id }) {
                    Section {
                        providerHeader(index: index)
                    } header: {
                        Text(localization.string("settings.providerList.title", defaultValue: "翻译服务"))
                    }
                    providerEditor(index: index)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private var appleTitle: String {
        localization.string("settings.appleTranslation.title", defaultValue: "Apple 翻译")
    }

    @ViewBuilder
    private func preferenceRow(_ row: PluginSettingsRow) -> some View {
        switch row.control {
        case let .toggle(isOn):
            fieldRow(title: row.title, description: row.description ?? "") {
                Toggle(row.title, isOn: Binding(
                    get: { isOn },
                    set: { onPreferenceAction(.setBoolean(controlID: row.id, value: $0)) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }
        case let .picker(selectionID, options, _):
            fieldRow(title: row.title, description: row.description ?? "") {
                Picker(row.title, selection: Binding(
                    get: { selectionID },
                    set: { onPreferenceAction(.setSelection(controlID: row.id, optionID: $0)) }
                )) {
                    ForEach(options) { option in
                        Text(option.title).tag(option.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
                .frame(minWidth: 95, idealWidth: 140, maxWidth: 170)
            }
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var appleService: some View {
        fieldRow(title: appleTitle, description: appleServiceDescription, systemImage: "apple.logo") {
            Toggle(appleTitle, isOn: Binding(get: { appleEnabled }, set: { onToggleApple($0) }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(!AppleTranslationAvailability.isAvailable)
        }

        if #available(macOS 26.0, *), appleEnabled {
            fieldRow(
                title: localization.string("settings.appleTranslation.languages", defaultValue: "离线语种"),
                description: localization.string("settings.appleTranslation.languages.description", defaultValue: "在系统设置的「翻译语言」中下载。")
            ) {
                AppleTranslationLanguagePackStatus(pair: languagePair, localization: localization)
                    .id(languagePair.first.rawValue + ":" + languagePair.second.rawValue)
            }
        }
    }

    private var appleServiceDescription: String {
        if AppleTranslationAvailability.isAvailable {
            localization.string("settings.appleTranslation.description", defaultValue: "使用本机语言包翻译，无需 API 密钥。")
        } else {
            localization.string("settings.appleTranslation.unavailable", defaultValue: "需要 macOS 26 或更高版本。")
        }
    }

    private var addServiceButton: some View {
        let title = localization.string("settings.providerList.addService", defaultValue: "添加翻译服务")
        return Button {
            showsAddService = true
        } label: {
            Label(title, systemImage: "plus")
                .labelStyle(.iconOnly)
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .fixedSize()
        .help(title)
    }

    private func providerTitle(_ profile: TranslatorProviderProfile) -> String {
        profile.normalizedName.isEmpty
            ? localization.string("settings.providerRow.unnamed", defaultValue: "未命名服务")
            : profile.normalizedName
    }

    private func providerHeader(index: Int) -> some View {
        let profile = profiles[index]
        let title = providerTitle(profile)

        return HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            Label(title, systemImage: providerIcon(profile.kind))
                .font(PluginSettingsTheme.Typography.sectionTitle)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Toggle(title, isOn: binding(for: index, keyPath: \.isEnabled))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .pluginSettingsListRowPadding(interactive: true)
    }

    private func providerMenu(profileID: String, title: String, foreground: Color) -> some View {
        let actionsTitle = localization.string("settings.providerRow.actions", defaultValue: "服务操作")

        return Menu {
            Button(localization.string("settings.providerRow.moveUpHelp", defaultValue: "上移")) {
                moveProfile(id: profileID, by: -1)
            }
            .disabled(profileID == profiles.first?.id)
            Button(localization.string("settings.providerRow.moveDownHelp", defaultValue: "下移")) {
                moveProfile(id: profileID, by: 1)
            }
            .disabled(profileID == profiles.last?.id)
            Divider()
            Button(role: .destructive) {
                deleteProfile(id: profileID)
            } label: {
                Label(localization.string("settings.providerRow.deleteHelp", defaultValue: "删除"), systemImage: "trash")
            }
            .disabled(profiles.count == 1)
        } label: {
            Image(systemName: "ellipsis")
                .foregroundStyle(foreground)
                .frame(width: 18, height: 22)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .controlSize(.small)
        .fixedSize()
        .accessibilityLabel(Text(verbatim: "\(actionsTitle) · \(title)"))
        .help(actionsTitle)
    }

    @ViewBuilder
    private func providerEditor(index: Int) -> some View {
        let profile = profiles[index]

        Section {
            providerField(
                .name,
                profileID: profile.id,
                title: localization.string("settings.provider.name.title", defaultValue: "名称")
            ) { title, anchor in
                TextField(title, text: binding(for: index, keyPath: \.name))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .focused($focusedField, equals: anchor)
            }
            switch profile.kind {
            case .openAICompatible:
                let preset = TranslatorProviderPreset.matching(baseURL: profile.baseURL, apiFormat: profile.apiFormat)
                modelFormatRow(index: index)
                addressRow(index: index)
                apiKeyRow(profile: profile, preset: preset)
                modelRow(index: index, preset: preset)
            case .deepL:
                deepLPlanRow(index: index)
                apiKeyRow(profile: profile, preset: .deepL)
            case .baidu:
                applicationIDRow(index: index)
                apiKeyRow(profile: profile, preset: .baidu)
            case .youdao:
                applicationIDRow(index: index)
                apiKeyRow(profile: profile, preset: .youdao)
            case .azureTranslator:
                azureRegionRow(index: index)
                apiKeyRow(profile: profile, preset: .azureTranslator)
            case .googleCloud:
                apiKeyRow(profile: profile, preset: .googleCloud)
            }
        } header: {
            Text(providerSectionTitle(profile.kind))
        }

        if profile.kind == .openAICompatible {
            Section {
                promptEditor(index: index)
            } header: {
                Text(localization.string("settings.prompt.template.title", defaultValue: "提示词"))
            }
        }
    }

    private func providerSectionTitle(_ kind: TranslatorProviderKind) -> String {
        switch kind {
        case .openAICompatible:
            localization.string("settings.model.translation", defaultValue: "大模型翻译")
        case .deepL:
            "DeepL"
        case .baidu:
            localization.string("settings.provider.section.baidu", defaultValue: "百度翻译")
        case .youdao:
            localization.string("settings.provider.section.youdao", defaultValue: "有道智云")
        case .azureTranslator:
            TranslatorProviderPreset.azureTranslator.displayName(localization: localization)
        case .googleCloud:
            TranslatorProviderPreset.googleCloud.displayName(localization: localization)
        }
    }

    private func providerIcon(_ kind: TranslatorProviderKind) -> String {
        switch kind {
        case .openAICompatible: "network"
        case .deepL, .azureTranslator, .googleCloud: "globe"
        case .baidu, .youdao: "character.book.closed"
        }
    }

    private func secretTitle(for kind: TranslatorProviderKind) -> String {
        switch kind {
        case .openAICompatible, .azureTranslator, .googleCloud:
            localization.string("settings.provider.apiKey.title", defaultValue: "接口密钥")
        case .deepL:
            localization.string("settings.provider.secret.deepL", defaultValue: "Auth Key")
        case .baidu:
            localization.string("settings.provider.secret.baidu", defaultValue: "密钥")
        case .youdao:
            localization.string("settings.provider.secret.youdao", defaultValue: "应用密钥")
        }
    }

    private func providerField<Content: View>(
        _ field: TranslatorProviderSaveFailure.Field,
        profileID: String,
        title: String,
        description: String? = nil,
        @ViewBuilder content: (String, ContentAnchor) -> Content
    ) -> some View {
        let anchor = ContentAnchor.field(profileID, field)

        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: PluginSettingsTheme.Spacing.controlCluster) {
                Text(title)
                    .font(PluginSettingsTheme.Typography.rowTitle)
                    .frame(width: 104, alignment: .leading)
                    .padding(.top, 3)
                providerFieldContent(description: description, error: errorMessage(for: field, profileID: profileID)) {
                    content(title, anchor)
                }
                .frame(minWidth: 180)
            }

            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
                Text(title).font(PluginSettingsTheme.Typography.rowTitle)
                providerFieldContent(description: description, error: errorMessage(for: field, profileID: profileID)) {
                    content(title, anchor)
                }
            }
        }
        .id(anchor)
    }

    private func providerFieldContent<Content: View>(
        description: String?,
        error: String?,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
            content()
            if let error {
                errorLabel(error)
            } else if let description {
                Text(description)
                    .font(PluginSettingsTheme.Typography.rowDescription)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func modelFormatRow(index: Int) -> some View {
        providerField(.apiFormat, profileID: profiles[index].id,
                      title: localization.string("settings.model.apiFormat", defaultValue: "接口格式")) { _, _ in
            TranslatorModelFormatPicker(selection: binding(for: index, keyPath: \.apiFormat), localization: localization)
                .labelsHidden()
                .controlSize(.small)
        }
    }

    private func addressRow(index: Int) -> some View {
        providerField(
            .address,
            profileID: profiles[index].id,
            title: localization.string("settings.provider.baseURL.title", defaultValue: "服务地址")
        ) { title, anchor in
            TextField(title,
                      text: binding(for: index, keyPath: \.baseURL), prompt: Text(verbatim: "https://"))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .focused($focusedField, equals: anchor)
        }
    }

    private func apiKeyRow(profile: TranslatorProviderProfile, preset: TranslatorProviderPreset?) -> some View {
        providerField(
            .apiKey,
            profileID: profile.id,
            title: secretTitle(for: profile.kind),
            description: apiKeyDescription(for: profile)
        ) { title, anchor in
            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
                SecureField(title,
                            text: apiKeyBinding(profileID: profile.id),
                            prompt: profile.kind == .openAICompatible && profile.apiFormat == .chatCompletions ? Text("sk-…") : nil)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .focused($focusedField, equals: anchor)

                HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                    if let documentationURL = preset?.documentationURL {
                        Link(
                            localization.string("settings.provider.apiKey.obtain", defaultValue: "获取密钥"),
                            destination: documentationURL
                        )
                    }
                    if clearedAPIKeyProfileIDs.contains(profile.id) {
                        Button(localization.string("settings.provider.apiKey.undoClear", defaultValue: "撤销清除")) {
                            clearedAPIKeyProfileIDs.remove(profile.id)
                            clearSaveFeedback()
                        }
                        .buttonStyle(.link)
                    } else if hasSavedKey(profileID: profile.id) {
                        Button(localization.string("settings.provider.apiKey.clear", defaultValue: "清除密钥")) {
                            apiKeys[profile.id] = nil
                            clearedAPIKeyProfileIDs.insert(profile.id)
                            clearSaveFeedback()
                        }
                        .buttonStyle(.link)
                    }
                }
                .font(PluginSettingsTheme.Typography.rowDescription)
            }
        }
    }

    private func deepLPlanRow(index: Int) -> some View {
        providerField(
            .address,
            profileID: profiles[index].id,
            title: localization.string("settings.provider.deepL.plan", defaultValue: "方案"),
            description: localization.string(
                "settings.provider.deepL.plan.description",
                defaultValue: "免费版和专业版的密钥不能互换。"
            )
        ) { title, _ in
            Picker(title, selection: binding(for: index, keyPath: \.baseURL)) {
                Text(localization.string("settings.provider.deepL.free", defaultValue: "免费版"))
                    .tag(MachineTranslationEndpoint.deepLFree)
                Text(localization.string("settings.provider.deepL.pro", defaultValue: "专业版"))
                    .tag(MachineTranslationEndpoint.deepLPro)
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .controlSize(.small)
            .frame(minWidth: 95, idealWidth: 140, maxWidth: 170)
        }
    }

    private func applicationIDRow(index: Int) -> some View {
        let title = profiles[index].kind == .youdao
            ? localization.string("settings.provider.applicationID.youdao", defaultValue: "应用 ID")
            : localization.string("settings.provider.applicationID.baidu", defaultValue: "APP ID")
        return providerField(
            .applicationID,
            profileID: profiles[index].id,
            title: title
        ) { title, anchor in
            TextField(title, text: binding(for: index, keyPath: \.applicationID))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .focused($focusedField, equals: anchor)
        }
    }

    private func azureRegionRow(index: Int) -> some View {
        providerField(
            .azureRegion,
            profileID: profiles[index].id,
            title: TranslatorProviderPreset.azureRegionTitle(localization: localization),
            description: TranslatorProviderPreset.azureRegionDescription(localization: localization)
        ) { title, anchor in
            TextField(title, text: binding(for: index, keyPath: \.azureRegion), prompt: Text(verbatim: "eastus"))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .focused($focusedField, equals: anchor)
        }
    }

    private func modelRow(index: Int, preset: TranslatorProviderPreset?) -> some View {
        providerField(
            .model,
            profileID: profiles[index].id,
            title: localization.string("settings.provider.model.title", defaultValue: "模型")
        ) { title, anchor in
            HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                TextField(title,
                          text: binding(for: index, keyPath: \.model),
                          prompt: preset?.suggestedModels.first.map { Text($0) })
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .focused($focusedField, equals: anchor)
                if let preset {
                    TranslatorSuggestedModelMenu(preset: preset, model: binding(for: index, keyPath: \.model),
                                                 localization: localization)
                }
            }
        }
    }

    private func promptEditor(index: Int) -> some View {
        providerField(
            .prompt,
            profileID: profiles[index].id,
            title: localization.string("settings.prompt.template.title", defaultValue: "提示词"),
            description: localization.string(
                "settings.prompt.template.description",
                defaultValue: "必须包含 {{text}}。可使用 {{source_language}} 和 {{target_language}}。"
            )
        ) { title, anchor in
            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
                TextEditor(text: binding(for: index, keyPath: \.promptTemplate))
                    .font(PluginSettingsTheme.Typography.monospacedValue)
                    .scrollContentBackground(.hidden)
                    .padding(5)
                    .frame(height: 88)
                    .overlay {
                        RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.field)
                            .strokeBorder(PluginSettingsTheme.Palette.cardBorder)
                            .allowsHitTesting(false)
                    }
                    .accessibilityLabel(title)
                    .focused($focusedField, equals: anchor)
                Button(localization.string("settings.prompt.template.restore", defaultValue: "恢复默认提示词")) {
                    profiles[index].promptTemplate = OpenAICompatibleConfiguration.defaultPromptTemplate(localization: localization)
                    clearSaveFeedback()
                }
                .buttonStyle(.link)
                .font(PluginSettingsTheme.Typography.rowDescription)
            }
        }
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
            if let saveFailure, saveFailure.field == nil {
                errorLabel(saveFailure.message)
            }
            HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                Button(localization.string("settings.action.restoreDefaults", defaultValue: "恢复默认")) {
                    let profile = TranslatorProviderProfile.defaultProfile(localization: localization)
                    profiles = [profile]
                    backHistory.removeAll { item in
                        if case .provider = item { return true }
                        return false
                    }
                    forwardHistory.removeAll()
                    apiKeys = [:]
                    clearedAPIKeyProfileIDs = []
                    query = ""
                    show(.provider(profile.id))
                    clearSaveFeedback()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                if hasUnsavedChanges {
                    Text(localization.string("settings.action.unsaved", defaultValue: "有未保存的更改"))
                        .font(PluginSettingsTheme.Typography.rowDescription)
                        .foregroundStyle(.secondary)
                } else if didSave {
                    Label(localization.string("settings.message.saved", defaultValue: "已保存"), systemImage: "checkmark")
                        .font(PluginSettingsTheme.Typography.rowDescription)
                        .foregroundStyle(.secondary)
                }

                Button(localization.string("settings.action.save", defaultValue: "保存")) {
                    save()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(!canSave)
            }
        }
        .pluginSettingsListRowPadding(interactive: true)
    }

    private var hasUnsavedChanges: Bool {
        canSave || apiKeys.keys.contains { hasEnteredKey(profileID: $0) }
    }

    private var canSave: Bool {
        profiles.map { $0.normalized() } != savedProfiles || !clearedAPIKeyProfileIDs.isEmpty
            || profiles.contains { $0.isEnabled && hasEnteredKey(profileID: $0.id) }
    }

    private func providerStatus(for profile: TranslatorProviderProfile) -> (title: String, needsAttention: Bool) {
        guard profile.isEnabled else {
            return (localization.string("settings.providerRow.disabled", defaultValue: "未启用"), false)
        }
        if profile.validationError != nil {
            return (localization.string("settings.providerRow.incomplete", defaultValue: "配置待完善"), true)
        }
        if !hasEnteredKey(profileID: profile.id) && !hasUsableKey(for: profile) {
            return (localization.string("settings.providerRow.missingKey", defaultValue: "缺少密钥"), true)
        }
        return (localization.string("settings.providerRow.enabled", defaultValue: "已启用"), false)
    }

    private func apiKeyDescription(for profile: TranslatorProviderProfile) -> String {
        if clearedAPIKeyProfileIDs.contains(profile.id) {
            return localization.string("settings.provider.apiKey.clearPending", defaultValue: "保存后将删除已保存的密钥。")
        }
        if !profile.isEnabled {
            return localization.string("settings.provider.apiKey.enableToSave", defaultValue: "启用服务后可保存新密钥。")
        }
        if hasUsableKey(for: profile) {
            return localization.string("settings.provider.apiKey.description", defaultValue: "留空则保留已保存的密钥。")
        }
        return localization.string("settings.provider.apiKey.required", defaultValue: "输入此服务的 API 密钥。")
    }

    private func errorMessage(for field: TranslatorProviderSaveFailure.Field, profileID: String) -> String? {
        guard saveFailure?.profileID == profileID, saveFailure?.field == field else { return nil }
        return saveFailure?.message
    }

    private func errorLabel(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.circle")
            .font(PluginSettingsTheme.Typography.rowDescription)
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func fieldRow<Content: View>(
        title: String,
        description: String,
        systemImage: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
                Group {
                    if let systemImage {
                        Label(title, systemImage: systemImage)
                    } else {
                        Text(title)
                    }
                }
                .font(PluginSettingsTheme.Typography.rowTitle)
                Text(description)
                    .font(PluginSettingsTheme.Typography.rowDescription)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            content()
        }
    }

    private func binding<Value>(
        for index: Int,
        keyPath: WritableKeyPath<TranslatorProviderProfile, Value>
    ) -> Binding<Value> {
        let profile = profiles[index]
        return Binding(
            get: { profiles.first(where: { $0.id == profile.id })?[keyPath: keyPath] ?? profile[keyPath: keyPath] },
            set: { value in
                guard let currentIndex = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
                profiles[currentIndex][keyPath: keyPath] = value
                clearSaveFeedback()
            }
        )
    }

    private func apiKeyBinding(profileID: String) -> Binding<String> {
        Binding(
            get: { apiKeys[profileID] ?? "" },
            set: {
                apiKeys[profileID] = $0
                if hasEnteredKey(profileID: profileID) {
                    clearedAPIKeyProfileIDs.remove(profileID)
                }
                clearSaveFeedback()
            }
        )
    }

    private func hasSavedKey(profileID: String) -> Bool {
        storedKeyProfileIDs.contains(profileID) && !clearedAPIKeyProfileIDs.contains(profileID)
    }

    private func hasUsableKey(for profile: TranslatorProviderProfile) -> Bool {
        hasSavedKey(profileID: profile.id) && canUseStoredKey(profile)
    }

    private func hasEnteredKey(profileID: String) -> Bool {
        apiKeys[profileID]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    private func addProfile(_ profile: TranslatorProviderProfile, apiKey: String) {
        let defaultProfile = TranslatorProviderProfile.defaultProfile(localization: localization)
        if profiles == [defaultProfile], savedProfiles == [defaultProfile],
           !storedKeyProfileIDs.contains(defaultProfile.id), !hasEnteredKey(profileID: defaultProfile.id),
           !clearedAPIKeyProfileIDs.contains(defaultProfile.id) {
            // An unused default should not require a key when the user chooses another service.
            profiles[0].isEnabled = false
        }
        profiles.append(profile)
        apiKeys[profile.id] = apiKey
        query = ""
        navigate(to: .provider(profile.id))
        clearSaveFeedback()
    }

    private func moveProfile(id: String, by offset: Int) {
        guard let index = profiles.firstIndex(where: { $0.id == id }),
              profiles.indices.contains(index + offset) else { return }
        profiles.swapAt(index, index + offset)
        clearSaveFeedback()
    }

    private func deleteProfile(id deletedID: String) {
        guard profiles.count > 1, let index = profiles.firstIndex(where: { $0.id == deletedID }) else { return }
        profiles.remove(at: index)
        apiKeys.removeValue(forKey: deletedID)
        clearedAPIKeyProfileIDs.remove(deletedID)
        let deleted = Destination.provider(deletedID)
        backHistory.removeAll { $0 == deleted }
        forwardHistory.removeAll { $0 == deleted }
        if destination == deleted {
            let next = profiles.indices.contains(index) ? profiles[index] : profiles.last
            show(next.map { .provider($0.id) } ?? .apple)
        }
        clearSaveFeedback()
    }

    private func clearSaveFeedback() {
        saveFailure = nil
        didSave = false
    }

    private func save() {
        if let failure = onSave(profiles, apiKeys, clearedAPIKeyProfileIDs) {
            saveFailure = failure
            if let profileID = failure.profileID, let field = failure.field {
                query = ""
                navigate(to: .provider(profileID))
                scrollRequest = ScrollRequest(anchor: .field(profileID, field))
            }
            return
        }

        let enabledIDs = Set(profiles.filter(\.isEnabled).map(\.id))
        storedKeyProfileIDs.formIntersection(profiles.map(\.id))
        storedKeyProfileIDs.subtract(clearedAPIKeyProfileIDs)
        storedKeyProfileIDs.formUnion(enabledIDs.filter { hasEnteredKey(profileID: $0) })
        clearedAPIKeyProfileIDs = []
        apiKeys = apiKeys.filter { !enabledIDs.contains($0.key) }
        savedProfiles = profiles.map { $0.normalized() }
        saveFailure = nil
        didSave = true
    }
}

private struct TranslatorSettingsCapsule: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        Group {
            if #available(macOS 26.0, *), !reduceTransparency {
                content.glassEffect(.regular, in: Capsule())
            } else {
                content
                    .background(PluginSettingsTheme.Palette.keycapBackground, in: Capsule())
                    .overlay {
                        Capsule()
                            .strokeBorder(PluginSettingsTheme.Palette.cardBorder)
                            .allowsHitTesting(false)
                    }
            }
        }
        .overlay {
            if contrast == .increased {
                Capsule().strokeBorder(.primary)
                    .allowsHitTesting(false)
            }
        }
    }
}
