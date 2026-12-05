import MacToolsPluginKit
import SwiftUI

struct AppVolumeMixerWindow: View {
    private enum Scope: Hashable {
        case running
        case closed
    }

    @ObservedObject var plugin: AppVolumePlugin
    @ObservedObject var catalog: AppVolumeMixerCatalog
    let localization: PluginLocalization
    @State private var search = ""
    @State private var scope = Scope.running
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let isRunning = scope == .running
        let applications = AppVolumeMixerCatalog.matchingEntries(
            catalog.entries,
            query: query,
            isRunning: isRunning
        )

        VStack(spacing: 0) {
            toolbar
            Divider()
            if applications.isEmpty {
                if catalog.isLoading {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    emptyState(isSearching: !query.isEmpty)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        appSection(
                            isRunning
                                ? localization.string("mixer.running", defaultValue: "运行中")
                                : localization.string("mixer.notRunning", defaultValue: "未运行"),
                            systemImage: isRunning ? "waveform" : "square.grid.2x2",
                            entries: applications,
                            isRunning: isRunning
                        )
                        .id(scope)
                        .padding(PluginSettingsTheme.Spacing.rowHorizontal)
                    }
                    .onChange(of: query) {
                        scroll.scrollTo(scope, anchor: .top)
                    }
                    .onChange(of: scope) {
                        scroll.scrollTo(scope, anchor: .top)
                    }
                }
            }
            if let error = plugin.mixerErrorMessage {
                Divider()
                feedback(error)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if plugin.mixerNeedsPermission { plugin.refresh() }
        }
    }

    private var toolbar: some View {
        let searchTitle = localization.string("mixer.search", defaultValue: "搜索应用")
        return HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                Button {
                    isSearchFocused = true
                } label: {
                    Label(searchTitle, systemImage: "magnifyingglass")
                        .labelStyle(.iconOnly)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(searchTitle)
                .keyboardShortcut("f", modifiers: .command)
                .focusable(false)

                TextField(searchTitle, text: $search, prompt: Text(searchTitle).foregroundStyle(.secondary))
                    .textFieldStyle(.plain)
                    .focused($isSearchFocused)

                if !search.isEmpty {
                    Button {
                        search = ""
                        isSearchFocused = true
                    } label: {
                        Label(
                            localization.string("mixer.clearSearch", defaultValue: "清除搜索"),
                            systemImage: "xmark.circle.fill"
                        )
                        .labelStyle(.iconOnly)
                        .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, PluginSettingsTheme.Spacing.controlCluster)
            .frame(height: PluginSettingsTheme.Size.controlHeight)
            .modifier(PluginWorkspaceEditorSurface())
            .overlay {
                if isSearchFocused {
                    RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.field)
                        .strokeBorder(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            Picker(localization.string("mixer.scope", defaultValue: "应用范围"), selection: $scope) {
                Text(localization.string("mixer.running", defaultValue: "运行中")).tag(Scope.running)
                Text(localization.string("mixer.notRunning", defaultValue: "未运行")).tag(Scope.closed)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
    }

    @ViewBuilder
    private func emptyState(isSearching: Bool) -> some View {
        if isSearching {
            ContentUnavailableView(
                localization.string("mixer.empty", defaultValue: "未找到应用"),
                systemImage: "magnifyingglass"
            )
        } else {
            ContentUnavailableView(
                scope == .running
                    ? localization.string("mixer.noRunning", defaultValue: "暂无运行中的应用")
                    : localization.string("mixer.noClosed", defaultValue: "暂无未运行的应用"),
                systemImage: "square.grid.2x2"
            )
        }
    }

    private func appSection(
        _ title: String,
        systemImage: String,
        entries: [AppVolumeMixerCatalog.Entry],
        isRunning: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            HStack {
                Label {
                    Text(title).foregroundStyle(isRunning ? .primary : .secondary)
                } icon: {
                    Image(systemName: systemImage)
                        .foregroundStyle(isRunning ? Color.accentColor : Color.secondary)
                }
                .font(PluginTypography.sectionTitle.font)
                .accessibilityAddTraits(.isHeader)

                Spacer()
                Text(entries.count, format: .number)
                    .font(PluginTypography.value.font)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, PluginSettingsTheme.Spacing.controlCluster)

            LazyVStack(spacing: 0) {
                ForEach(entries) { entry in
                    AppVolumeMixerRow(
                        application: entry.application,
                        icon: catalog.icon(for: entry.application),
                        isRunning: isRunning,
                        plugin: plugin
                    )
                    if entry.id != entries.last?.id {
                        PluginSettingsListDivider(leadingInset: AppVolumeMixerRow.dividerInset(isRunning: isRunning))
                    }
                }
            }
            .pluginSettingsCardBackground(.standard)
            .overlay {
                RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.hostCard)
                    .strokeBorder(PluginSettingsTheme.Palette.cardBorder, lineWidth: PluginSettingsTheme.Stroke.hairline)
                    .allowsHitTesting(false)
            }
        }
    }

    private func feedback(_ message: String) -> some View {
        HStack(alignment: .center, spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            Label {
                Text(message)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            .font(PluginTypography.detail.font)
            .frame(maxWidth: .infinity, alignment: .leading)
            if plugin.mixerNeedsPermission {
                Button(localization.string("panel.permission.openSettings", defaultValue: "打开隐私设置")) {
                    plugin.requestMixerPermission()
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
    }
}

private struct AppVolumeMixerRow: View {
    let application: AppVolumeMixerApplication
    let icon: NSImage
    let isRunning: Bool
    @ObservedObject var plugin: AppVolumePlugin
    @State private var isEditing = false
    @State private var draft: Double?

    private static func iconSize(isRunning: Bool) -> CGFloat {
        isRunning ? 32 : 24
    }

    static func dividerInset(isRunning: Bool) -> CGFloat {
        PluginSettingsTheme.Spacing.rowHorizontal + iconSize(isRunning: isRunning)
            + PluginSettingsTheme.Spacing.rowContentControl
    }

    var body: some View {
        let storedVolume = plugin.volume(for: application.id)
        let value = draft ?? storedVolume
        let iconSize = Self.iconSize(isRunning: isRunning)
        HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            Image(nsImage: icon)
                .resizable()
                .frame(width: iconSize, height: iconSize)
                .accessibilityHidden(true)
            Text(application.name)
                .font(isRunning ? PluginTypography.sectionTitle.font : PluginTypography.body.font)
                .lineLimit(1)
                .help(application.name)
                .frame(maxWidth: .infinity, alignment: .leading)
            volumeControls(value: value, storedVolume: storedVolume)
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, isRunning ? PluginSettingsTheme.Spacing.rowVertical : PluginSettingsTheme.Spacing.controlCluster)
        .onDisappear {
            if isEditing { plugin.cancelMixerPreview(for: application.id) }
        }
    }

    private func volumeControls(value: Double, storedVolume: Double) -> some View {
        HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            Image(systemName: value == 0 ? "speaker.slash.fill" : "speaker.wave.2")
                .font(PluginTypography.caption.font)
                .foregroundStyle(.secondary)
                .frame(width: 18)
                .accessibilityHidden(true)
            Slider(
                value: Binding(
                    get: { draft ?? storedVolume },
                    set: { value in
                        let gain = (value * 100).rounded() / 100
                        if isEditing {
                            draft = gain
                            plugin.previewMixerVolume(gain, for: application.id)
                        } else {
                            commit(gain)
                        }
                    }
                ),
                in: 0...1,
                onEditingChanged: { editing in
                    isEditing = editing
                    if !editing, let draft { commit(draft) }
                }
            )
            .labelsHidden()
            .accessibilityLabel(application.name)
            .frame(minWidth: 92, idealWidth: 162, maxWidth: 220)
            .disabled(!plugin.canEditMixerVolume(for: application.id))

            Text(value, format: .percent.precision(.fractionLength(0)))
                .font(PluginTypography.value.font)
                .foregroundStyle(value == 0 ? .secondary : .primary)
                .frame(width: 48, height: 24)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.field))
                .accessibilityHidden(true)
        }
    }

    private func commit(_ gain: Double) {
        draft = gain
        Task {
            await plugin.setMixerVolume(gain, for: application)
            if !isEditing, draft == gain { draft = nil }
        }
    }
}
