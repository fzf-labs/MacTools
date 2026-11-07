import SwiftUI
import MacToolsPluginKit

/// Renders the host-derived functions and their available actions.
@MainActor
struct PluginFunctionRowsSection: View {
    @ObservedObject var pluginHost: PluginHost
    let item: PluginSettingsPageItem
    var widths: SettingsGroupedFormWidths? = nil

    @Environment(\.pluginSettingsSearchTarget) private var searchTarget
    @StateObject private var launcherPreferences: LauncherPreferences
    @State private var query = ""
    @State private var showsConflictsOnly = false

    private var showsSearch: Bool { item.functionRows.count >= 8 }

    init(pluginHost: PluginHost, item: PluginSettingsPageItem, widths: SettingsGroupedFormWidths? = nil) {
        self.pluginHost = pluginHost
        self.item = item
        self.widths = widths
        _launcherPreferences = StateObject(wrappedValue: pluginHost.makeLauncherPreferences())
    }

    var body: some View {
        if !item.functionRows.isEmpty || item.functionShortcutEditor != nil {
            if let widths {
                Section {
                    content.frame(width: widths.sectionLayout)
                } header: {
                    SettingsGroupedFormSectionHeader(
                        title: AppL10n.settings("plugins.configuration.section.functions", defaultValue: "功能"),
                        systemImage: "square.grid.2x2",
                        layoutWidth: widths.readableContent
                    )
                }
            } else {
                content
            }
        }
    }

    private var content: some View {
        let byReference = Dictionary(grouping: pluginHost.actionShortcutCatalogItems, by: \.reference)
        let legacyByID = Dictionary(uniqueKeysWithValues: item.shortcutItems.map { ($0.id, $0) })
        let launcherResults = Dictionary(uniqueKeysWithValues:
            LauncherCatalogSnapshot.make(host: pluginHost, category: .pluginFeatures).map { ($0.id, $0) }
        )
        let rows = item.functionRows.map { row in
            FunctionShortcutRow(
                function: row,
                actions: row.references.flatMap { byReference[$0] ?? [] }.filter {
                    $0.assignmentID != nil || ($0.canAssign && item.functionShortcutEditor == nil)
                },
                legacy: row.shortcutDefinitionIDs.sorted().compactMap {
                    legacyByID["\(row.pluginID).shortcut.\($0)"]
                },
                launcherResult: launcherResult(for: row, in: launcherResults)
            )
        }
        let conflicts = rows.reduce(0) { $0 + $1.conflictCount }
        let filteringConflicts = showsConflictsOnly && conflicts > 0
        let term = showsSearch ? query.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let visible = rows.filter { row in
            let function = row.function
            if searchTarget == PluginSettingsSearchTarget(pluginID: function.pluginID, entryID: function.id) {
                return true
            }
            let alias = row.launcherResult.flatMap { launcherPreferences.personalization.aliases[$0.id] }
            return (!filteringConflicts || row.conflictCount > 0)
                && (row.matches(term) || alias?.localizedCaseInsensitiveContains(term) == true)
        }

        return VStack(alignment: .leading, spacing: 0) {
            if showsSearch {
                searchField
                PluginSettingsListDivider()
            }
            if conflicts > 0 {
                Button {
                    query = ""
                    showsConflictsOnly.toggle()
                } label: {
                    Label(
                        filteringConflicts
                            ? AppL10n.settings("plugins.configuration.functions.showAll", defaultValue: "显示全部功能")
                            : AppL10n.settingsFormat("plugins.configuration.functions.conflictCount",
                                                   defaultValue: "%@ 个快捷键冲突", conflicts.formatted(.number.locale(PluginRuntimeLocalization.locale))),
                        systemImage: filteringConflicts ? "line.3.horizontal" : "exclamationmark.triangle"
                    )
                    .font(PluginSettingsTheme.Typography.rowDescription)
                    .foregroundStyle(filteringConflicts ? Color.accentColor : .orange)
                }
                .buttonStyle(.borderless)
                .pluginSettingsListRowPadding(interactive: false)
                PluginSettingsListDivider()
            }
            if let error = pluginHost.actionShortcutLoadError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(PluginSettingsTheme.Typography.rowDescription)
                    .foregroundStyle(.red)
                    .pluginSettingsListRowPadding(interactive: false)
            }
            ForEach(Array(visible.enumerated()), id: \.element.function.id) { index, row in
                PluginFunctionRowView(
                    pluginHost: pluginHost,
                    launcherPreferences: launcherPreferences,
                    row: row,
                    missingPermissions: item.missingPermissionCards
                )
                .pluginSettingsSearchAnchor(pluginID: row.function.pluginID, entryID: row.function.id)
                if index < visible.count - 1 { PluginSettingsListDivider() }
            }
            if visible.isEmpty {
                Text(FeatureL10n.string("没有匹配的操作"))
                    .font(PluginSettingsTheme.Typography.rowDescription)
                    .foregroundStyle(.secondary)
                    .pluginSettingsListRowPadding(interactive: false)
            }
            if let editor = item.functionShortcutEditor,
               (!visible.isEmpty || term.isEmpty) && !filteringConflicts {
                if !visible.isEmpty { PluginSettingsListDivider() }
                pluginHost.pluginSettingsContentViewItem(for: item.pluginID, sectionID: editor.id).content
                    .pluginSettingsSearchAnchor(pluginID: item.pluginID, entryID: editor.id)
            }
        }
        .onChange(of: item.pluginID) { _, _ in
            query = ""
            showsConflictsOnly = false
        }
        .onChange(of: showsSearch) { _, visible in
            if !visible { query = "" }
        }
        .onChange(of: conflicts) { _, count in
            if count == 0 { showsConflictsOnly = false }
        }
    }

    private func launcherResult(
        for function: PluginFunctionRowItem,
        in results: [String: LauncherResult]
    ) -> LauncherResult? {
        if function.opensWorkspace {
            return results["workspace." + function.pluginID]
        }
        guard function.references.count == 1, let reference = function.references.first else { return nil }
        return results[LauncherIdentity.action(reference)]
    }

    private var searchField: some View {
        let title = AppL10n.settings("plugins.configuration.functions.search", defaultValue: "搜索功能")
        return HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(title, text: $query, prompt: Text(title))
                .textFieldStyle(.plain)
                .labelsHidden()
                .accessibilityLabel(title)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(LauncherText.clearSearch)
            }
        }
        .pluginSettingsListRowPadding(interactive: true)
    }
}

private struct FunctionShortcutRow {
    let function: PluginFunctionRowItem
    let actions: [ActionShortcutCatalogItem]
    let legacy: [ShortcutSettingsItem]
    let launcherResult: LauncherResult?

    var shortcutCount: Int { actions.count + legacy.count }
    var conflictOwners: [String] {
        actions.compactMap {
            if case let .conflicted(owner) = $0.status { return owner }
            return nil
        }
    }
    var conflictCount: Int { conflictOwners.count }

    var actionShortcut: ActionShortcutCatalogItem? { shortcutCount == 1 ? actions.first : nil }
    var legacyShortcut: ShortcutSettingsItem? { shortcutCount == 1 ? legacy.first : nil }

    func matches(_ term: String) -> Bool {
        term.isEmpty || ([function.title, function.detail ?? ""]
            + actions.flatMap { [$0.title, $0.description, $0.bindingText] }
            + legacy.flatMap { [$0.title, $0.description, $0.bindingText] })
            .contains { $0.localizedCaseInsensitiveContains(term) }
    }
}

@MainActor
private struct PluginFunctionRowView: View {
    @ObservedObject var pluginHost: PluginHost
    @ObservedObject var launcherPreferences: LauncherPreferences
    let row: FunctionShortcutRow
    let missingPermissions: [PluginPermissionCard]
    @State private var showsDescription = false
    @State private var showsAliasEditor = false
    @State private var showsShortcuts = false
    @State private var isRunning = false
    @State private var copyFeedbackID: UUID?
    @State private var commandError: String?

    private let accessorySize: CGFloat = 24
    private let aliasWidth: CGFloat = 112
    private var function: PluginFunctionRowItem { row.function }
    private var description: String {
        function.detail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
    private var hasDetails: Bool {
        !description.isEmpty || !actionSurfaces.isEmpty
    }

    var body: some View {
        HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            Image(systemName: PluginSystemImage.resolvedName(function.systemImage))
                .foregroundStyle(.secondary)
                .frame(width: accessorySize)
                .accessibilityHidden(true)

            HStack(spacing: 0) {
                Text(function.title)
                    .font(PluginSettingsTheme.Typography.rowTitle)
                    .lineLimit(1)
                    .help(function.title)
                if hasDetails {
                    descriptionButton
                }
                statusIcons
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            accessories
        }
        .pluginSettingsListRowPadding(interactive: true)
        .task(id: copyFeedbackID) {
            guard copyFeedbackID != nil else { return }
            do {
                try await Task.sleep(for: .seconds(2))
                copyFeedbackID = nil
            } catch {}
        }
    }

    private var accessories: some View {
        HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            Group {
                if function.opensWorkspace {
                    openWorkspaceButton
                } else if !runnableReferences.isEmpty {
                    runButton
                } else {
                    accessoryPlaceholder
                }
            }
            .frame(width: accessorySize, height: accessorySize)
            Group {
                if let result = row.launcherResult {
                    favoriteButton(result)
                } else {
                    accessoryPlaceholder
                }
            }
            .frame(width: accessorySize, height: accessorySize)
            Group {
                if let result = row.launcherResult {
                    visibilityButton(result)
                } else {
                    accessoryPlaceholder
                }
            }
            .frame(width: accessorySize, height: accessorySize)
            Group {
                if let result = row.launcherResult {
                    aliasButton(result)
                } else {
                    accessoryPlaceholder
                }
            }
            .frame(width: aliasWidth, height: accessorySize)
            shortcutControl
                .frame(width: FunctionShortcutControl.width, height: accessorySize)
            Group {
                if hasMenuCommands {
                    moreMenu
                } else {
                    accessoryPlaceholder
                }
            }
            .frame(width: accessorySize, height: accessorySize)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var accessoryPlaceholder: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func aliasButton(_ result: LauncherResult) -> some View {
        let alias = launcherPreferences.personalization.aliases[result.id]
        return Button { showsAliasEditor = true } label: {
            HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                Image(systemName: alias == nil ? "tag" : "tag.fill")
                    .font(PluginSettingsTheme.Typography.rowIcon)
                    .foregroundStyle(.purple)
                if let alias {
                    Text(alias)
                        .font(PluginSettingsTheme.Typography.secondaryLabel)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
            }
            .frame(width: aliasWidth, height: accessorySize, alignment: .trailing)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(alias.map { FeatureL10n.format("别名：%@", $0) } ?? LauncherText.editAlias)
        .accessibilityLabel(Text(LauncherText.editAlias + " · " + function.title))
        .accessibilityValue(Text(alias ?? ""))
        .popover(isPresented: $showsAliasEditor, arrowEdge: .bottom) {
            LauncherAliasEditor(
                title: result.title,
                initialAlias: alias ?? "",
                onCancel: { showsAliasEditor = false },
                onSave: { alias in
                    guard launcherPreferences.setAlias(alias, for: result.id, title: result.title) else {
                        return false
                    }
                    showsAliasEditor = false
                    return true
                }
            )
            .frame(width: 300)
        }
    }

    private func favoriteButton(_ result: LauncherResult) -> some View {
        let isFavorite = launcherPreferences.personalization.favorites.contains(result.id)
        let label = isFavorite ? LauncherText.removeFavorite : FeatureL10n.string("收藏到启动器")
        return Button {
            launcherPreferences.toggleFavorite(result.id, title: result.title)
        } label: {
            Image(systemName: isFavorite ? "star.fill" : "star")
                .font(PluginSettingsTheme.Typography.rowIcon)
                .foregroundStyle(.yellow)
                .frame(width: accessorySize, height: accessorySize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(label)
        .accessibilityLabel(Text(label + " · " + function.title))
        .accessibilityValue(Text(isFavorite ? FeatureL10n.string("已收藏") : ""))
    }

    private var descriptionButton: some View {
        let label = FeatureL10n.string("详情")
        return Button { showsDescription.toggle() } label: {
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary)
                .frame(width: accessorySize, height: accessorySize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(label)
        .accessibilityLabel(Text(label + " · " + function.title))
        .popover(isPresented: $showsDescription, arrowEdge: .bottom) {
            descriptionContent
        }
    }

    @ViewBuilder
    private var shortcutControl: some View {
        if let shortcut = row.actionShortcut {
            PluginActionShortcutRowsContent(pluginHost: pluginHost, items: [shortcut], usesCompactRecorder: true)
        } else if let shortcut = row.legacyShortcut {
            ShortcutSettingsRowsView(pluginHost: pluginHost, items: [shortcut], usesCompactRecorder: true)
        } else if row.shortcutCount > 1 {
            Button { showsShortcuts.toggle() } label: {
                Label(row.shortcutCount.formatted(.number.locale(PluginRuntimeLocalization.locale)), systemImage: "command")
                    .font(PluginSettingsTheme.Typography.rowTitle)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityLabel(Text(AppL10n.settings("shortcuts.title", defaultValue: "快捷键") + " · " + function.title))
            .popover(isPresented: $showsShortcuts, arrowEdge: .bottom) {
                ScrollView {
                    VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
                        if !row.actions.isEmpty {
                            PluginActionShortcutRowsContent(pluginHost: pluginHost, items: row.actions)
                        }
                        if !row.legacy.isEmpty {
                            ShortcutSettingsRowsView(pluginHost: pluginHost, items: row.legacy)
                        }
                    }
                    .padding(PluginSettingsTheme.Spacing.cardContent)
                }
                .frame(width: 520)
                .frame(maxHeight: 400)
            }
        } else {
            accessoryPlaceholder
        }
    }

    private var issueDescription: String? {
        var messages: [String] = []
        if let reason = function.state.reason {
            messages.append(reason.isEmpty ? FeatureL10n.string("不可用") : reason)
        }
        if let permission = requiredPermission {
            messages.append(FeatureL10n.format("所需权限：%@", permission.title))
        }
        for owner in row.conflictOwners {
            messages.append(FeatureL10n.format("与“%@”冲突。", owner))
        }
        if let error = row.legacyShortcut?.errorMessage {
            messages.append(error)
        }
        if let commandError { messages.append(commandError) }
        var seen = Set<String>()
        let uniqueMessages = messages.filter { seen.insert($0).inserted }
        return uniqueMessages.isEmpty ? nil : uniqueMessages.joined(separator: "\n")
    }

    private var statusIcons: some View {
        let preferences = launcherPreferences.personalization
        let resultID = row.launcherResult?.id
        let isHidden = resultID.map { preferences.hidden.contains($0) } ?? false

        return HStack(spacing: 0) {
            statusIcon("eye.slash", label: isHidden ? FeatureL10n.string("已在启动器中隐藏") : nil)
            statusIcon("exclamationmark.triangle", label: issueDescription, tint: .orange)
            statusIcon("checkmark", label: copyFeedbackID != nil ? FeatureL10n.string("已复制") : nil)
        }
    }

    @ViewBuilder
    private func statusIcon(_ systemImage: String, label: String?, tint: Color = .secondary) -> some View {
        if let label {
            Image(systemName: systemImage)
                .font(PluginSettingsTheme.Typography.rowIcon)
                .foregroundStyle(tint)
                .frame(width: accessorySize, height: accessorySize)
                .help(label)
                .accessibilityLabel(Text(label))
        }
    }

    private var requiredPermission: PluginPermissionCard? {
        let titles = Set(function.references.flatMap { pluginHost.actionPermissionTitles(for: $0) })
        return missingPermissions.first { titles.contains($0.title) }
    }

    private var descriptionContent: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowVertical) {
            if !description.isEmpty {
                Text(description)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(actionSurfaces, id: \.surfaceID) { surface in
                Label(surface.surfaceTitle, systemImage: surface.systemImage)
            }
        }
        .font(PluginSettingsTheme.Typography.rowDescription)
        .foregroundStyle(.secondary)
        .frame(width: 260, alignment: .leading)
        .padding(PluginSettingsTheme.Spacing.cardContent)
    }

    private var actionSurfaces: [ActionSurfaceAssignmentSummary] {
        var seen = Set<String>()
        return function.references.flatMap { pluginHost.actionSurfaceAssignmentSummaries(for: $0) }
            .filter { seen.insert($0.surfaceID).inserted }
    }

    private var runLinks: [ActionReference] {
        function.references.filter {
            if case .unavailable = pluginHost.actionRunLinkPresentation(for: $0) { return false }
            return true
        }
    }

    private var runnableReferences: [ActionReference] {
        function.references.filter { reference in
            executionMode(for: reference) != nil && pluginHost.actionAvailability(for: reference).isAvailable
        }
    }

    private var shortcutToReset: ShortcutSettingsItem? {
        guard let shortcut = row.legacyShortcut, !shortcut.usesDefaultValue else { return nil }
        return shortcut
    }

    private var hasMenuCommands: Bool {
        requiredPermission != nil || shortcutToReset != nil || !runLinks.isEmpty
    }

    private var moreMenu: some View {
        let links = runLinks
        return Menu {
            if let permission = requiredPermission {
                Button(FeatureL10n.string("打开权限设置"), systemImage: "gearshape") {
                    pluginHost.performPermissionAction(pluginID: permission.pluginID, permissionID: permission.permissionID)
                }
            }
            if let shortcut = shortcutToReset {
                Button(AppL10n.settings("shortcuts.resetHelp", defaultValue: "重置为默认快捷键"),
                       systemImage: "arrow.counterclockwise") {
                    pluginHost.clearShortcutError(for: shortcut.id)
                    pluginHost.resetShortcut(for: shortcut.id)
                }
            }
            if !links.isEmpty {
                Section {
                    if function.references.count == 1, let reference = links.first {
                        runLinkCommands(reference)
                    } else {
                        ForEach(links, id: \.self) { reference in
                            Menu(actionTitle(reference)) { runLinkCommands(reference) }
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .help(FeatureL10n.string("更多"))
        .accessibilityLabel(Text(FeatureL10n.string("更多") + " · " + function.title))
    }

    private func actionTitle(_ reference: ActionReference) -> String {
        pluginHost.actionCatalogEntries.first { $0.reference == reference }?.title
            ?? pluginHost.actionRegistry.definition(for: reference.key)?.title
            ?? function.title
    }

    private var openWorkspaceButton: some View {
        let label = LauncherText.open
        return Button {
            _ = pluginHost.presentPluginWorkspaceWindow(pluginID: function.pluginID)
        } label: {
            Image(systemName: "arrow.up.right")
                .font(PluginSettingsTheme.Typography.rowIcon)
                .foregroundStyle(.secondary)
                .frame(width: accessorySize, height: accessorySize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(label)
        .accessibilityLabel(Text(label + " · " + function.title))
    }

    @ViewBuilder
    private var runButton: some View {
        let runnable = runnableReferences
        if runnable.count == 1, let reference = runnable.first {
            let opensWindow = reference.key.actionID == "open" || reference.key.actionID.hasPrefix("open-")
            let label = opensWindow ? LauncherText.open : LauncherText.run
            Button { run(reference) } label: {
                Image(systemName: opensWindow ? "arrow.up.right" : "play")
                    .font(PluginSettingsTheme.Typography.rowIcon)
                    .foregroundStyle(.secondary)
                    .frame(width: accessorySize, height: accessorySize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(isRunning)
            .help(label)
            .accessibilityLabel(Text(label + " · " + function.title))
        } else if !runnable.isEmpty {
            Menu {
                ForEach(runnable, id: \.self) { reference in
                    Button(actionTitle(reference)) { run(reference) }
                }
            } label: {
                Image(systemName: "play")
                    .font(PluginSettingsTheme.Typography.rowIcon)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .disabled(isRunning)
            .help(LauncherText.run)
            .accessibilityLabel(Text(LauncherText.run + " · " + function.title))
        }
    }

    private func visibilityButton(_ result: LauncherResult) -> some View {
        let isHidden = launcherPreferences.personalization.hidden.contains(result.id)
        let label = isHidden
            ? FeatureL10n.string("在启动器中显示")
            : FeatureL10n.string("在启动器中隐藏")
        return Button {
            launcherPreferences.setHidden(!isHidden, for: result.id, title: result.title)
        } label: {
            Image(systemName: isHidden ? "eye" : "eye.slash")
                .font(PluginSettingsTheme.Typography.rowIcon)
                .foregroundStyle(.secondary)
                .frame(width: accessorySize, height: accessorySize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(label)
        .accessibilityLabel(Text(label + " · " + function.title))
    }

    private func executionMode(for reference: ActionReference) -> ActionExecutionMode? {
        guard case let .success(action) = pluginHost.actionRegistry.registeredAction(for: reference),
              action.catalogEntry != nil else { return nil }
        return ActionSurfaceExecutionSupport.preferredMode(for: action.definition)
    }

    private func run(_ reference: ActionReference) {
        guard !isRunning, let mode = executionMode(for: reference) else { return }
        isRunning = true
        commandError = nil
        Task {
            defer { isRunning = false }
            let outcome = await pluginHost.actionExecutor.execute(
                ActionInvocation(reference: reference, source: .manual, mode: mode)
            )
            commandError = ActionSurfaceExecutionSupport.feedback(for: outcome)
        }
    }

    @ViewBuilder
    private func runLinkCommands(_ reference: ActionReference) -> some View {
        switch pluginHost.actionRunLinkPresentation(for: reference) {
        case let .available(link, _):
            Button(FeatureL10n.string("复制运行链接")) { copy(link.url) }
            Button(FeatureL10n.string("复制终端命令")) { copy(link.terminalCommand) }
        case .needsPreset:
            Button(FeatureL10n.string("复制运行链接")) { createAndCopy(reference, value: \.url) }
            Button(FeatureL10n.string("复制终端命令")) { createAndCopy(reference, value: \.terminalCommand) }
        case .unavailable:
            EmptyView()
        }
    }

    private func createAndCopy(_ reference: ActionReference, value: KeyPath<ActionRunLinkRepresentation, String>) {
        switch pluginHost.createActionRunLink(for: reference) {
        case let .success(link): copy(link[keyPath: value])
        case let .failure(error): commandError = actionRunLinkErrorMessage(error)
        }
    }

    private func copy(_ value: String) {
        ActionRunLinkClipboard.copy(value)
        commandError = nil
        copyFeedbackID = UUID()
    }
}
