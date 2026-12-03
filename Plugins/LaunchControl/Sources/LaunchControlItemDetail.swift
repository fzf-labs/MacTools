import SwiftUI
import MacToolsPluginKit

struct LaunchControlItemDetail: View {
    let item: LaunchControlItem
    let localization: PluginLocalization
    @Binding var noteDraft: String?
    let saveNote: (String) -> Bool
    let requestAction: (LaunchControlManagedAction) -> Void
    let revealItem: () -> Void
    let toggleFavorite: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.section) {
                identity
                actionBar
                Divider()
                launchConfiguration
                LaunchControlNoteSection(note: item.note, localization: localization, draft: $noteDraft, save: saveNote)
                Divider()
                inspector
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(PluginSettingsTheme.Spacing.section)
        }
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.controlCluster) {
            HStack(alignment: .top, spacing: PluginSettingsTheme.Spacing.rowContentControl) {
                LaunchControlOriginIcon(origin: item.origin, size: PluginSettingsTheme.Size.pageIcon)
                VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
                    Text(item.label)
                        .font(PluginTypography.pageTitle.font)
                        .textSelection(.enabled)
                        .accessibilityAddTraits(.isHeader)

                    Text(item.plistURL.path)
                        .font(PluginTypography.detail.font)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .fixedSize(horizontal: false, vertical: true)
            }

            LaunchControlActionLayout(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                HStack(spacing: 5) {
                    LaunchControlStatusDot(state: item.state)
                    Text(item.statusText(localization: localization))
                        .fontWeight(.medium)
                }
                Text([item.scope.title(localization: localization), item.origin.title(localization: localization)].joined(separator: " · "))
                    .foregroundStyle(.secondary)
                if !item.canManage {
                    Label(localization.string("manager.badge.readOnly", defaultValue: "只读"), systemImage: "lock")
                        .foregroundStyle(.secondary)
                }
            }
            .font(PluginTypography.detail.font)
        }
    }

    private var actionBar: some View {
        let favoriteTitle = item.isFavorite
            ? localization.string("manager.favorite.removeHelp", defaultValue: "取消关注")
            : localization.string("manager.favorite.addHelp", defaultValue: "关注启动项")
        return LaunchControlActionLayout(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            if item.canManage {
                if item.state == .running {
                    actionButton(.stop, systemImage: "stop.fill")
                        .buttonStyle(.bordered)
                        .disabled(item.isDisabled)
                } else {
                    actionButton(.start, systemImage: "play.fill")
                        .buttonStyle(.borderedProminent)
                        .disabled(item.isDisabled)
                }
            }

            Button(action: revealItem) {
                Label(localization.string("manager.action.revealInFinder", defaultValue: "在 Finder 中显示"), systemImage: "finder")
            }
            .buttonStyle(.bordered)

            Button(action: toggleFavorite) {
                Label(favoriteTitle, systemImage: item.isFavorite ? "star.fill" : "star")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(item.isFavorite ? Color.accentColor : Color.primary)
            }
            .buttonStyle(.bordered)
            .help(favoriteTitle)

            if item.canManage {
                managementMenu
            }
        }
    }

    private var managementMenu: some View {
        Menu {
            actionButton(.restart, systemImage: "arrow.clockwise")
                .disabled(item.isDisabled)

            Divider()

            actionButton(.bootstrap, systemImage: "tray.and.arrow.down")
                .disabled(item.isLoaded)
            actionButton(.bootout, systemImage: "tray.and.arrow.up")
                .disabled(!item.isLoaded)
            if item.isDisabled {
                actionButton(.enable, systemImage: "checkmark.circle")
            } else {
                actionButton(.disable, systemImage: "nosign")
            }
        } label: {
            Label(localization.string("manager.action.more", defaultValue: "更多操作"), systemImage: "ellipsis.circle")
        }
    }

    private func actionButton(_ action: LaunchControlManagedAction, systemImage: String) -> some View {
        Button {
            requestAction(action)
        } label: {
            Label(action.title(localization: localization), systemImage: systemImage)
        }
    }

    private var launchConfiguration: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.controlCluster) {
            PluginWorkspaceSectionHeader(
                localization.string("manager.field.command.title", defaultValue: "执行命令"),
                systemImage: "terminal"
            )
            Text(item.commandText(localization: localization))
                .font(PluginTypography.code.font)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(PluginSettingsTheme.Spacing.sectionHeaderContent)
                .pluginSettingsCardBackground(.recessed)

            Label(item.triggerSummary(localization: localization), systemImage: "clock")
                .font(PluginTypography.detail.font)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var inspector: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            keyFields
            rawPlist
        }
    }

    private var keyFields: some View {
        let notSet = localization.string("manager.field.notSet", defaultValue: "未设置")
        return DisclosureGroup(localization.string("manager.keyFields.title", defaultValue: "关键字段")) {
            VStack(alignment: .leading, spacing: 0) {
                fieldRow(
                    "RunAtLoad",
                    value: item.runAtLoad ? "true" : "false",
                    help: localization.string("manager.field.runAtLoad.help", defaultValue: "加载 LaunchAgent 后是否立即运行一次。")
                )
                Divider()
                fieldRow(
                    "KeepAlive",
                    value: item.keepAliveDescription ?? notSet,
                    help: localization.string("manager.field.keepAlive.help", defaultValue: "进程退出后是否按条件自动拉起。")
                )
                Divider()
                fieldRow(
                    "StartInterval",
                    value: item.startInterval.map { localization.format("manager.seconds", defaultValue: "%d 秒", $0) } ?? notSet,
                    help: localization.string("manager.field.startInterval.help", defaultValue: "按固定秒数间隔触发。")
                )
                Divider()
                fieldRow(
                    "StartCalendarInterval",
                    value: item.startCalendarDescription ?? notSet,
                    help: localization.string("manager.field.startCalendar.help", defaultValue: "按日历时间触发。")
                )
            }
            .pluginSettingsCardBackground(.recessed)
            .padding(.top, PluginSettingsTheme.Spacing.controlCluster)
        }
    }

    private func fieldRow(_ key: String, value: String, help: String) -> some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: PluginSettingsTheme.Spacing.controlCluster) {
                    Text(key)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                    Spacer(minLength: 0)
                    Text(value)
                        .textSelection(.enabled)
                        .fixedSize()
                }

                VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
                    Text(key).foregroundStyle(.secondary)
                    Text(value).textSelection(.enabled)
                }
            }
            .font(PluginTypography.code.font)

            Text(help)
                .font(PluginTypography.detail.font)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(PluginSettingsTheme.Spacing.controlCluster)
    }

    private var rawPlist: some View {
        DisclosureGroup(localization.string("manager.rawPlist.title", defaultValue: "原始 plist")) {
            ScrollView([.horizontal, .vertical]) {
                Text(item.rawPlist.isEmpty
                    ? localization.string("manager.rawPlist.unreadable", defaultValue: "无法以 UTF-8 显示原始内容")
                    : item.rawPlist
                )
                .font(PluginTypography.code.font)
                .textSelection(.enabled)
                .padding(PluginSettingsTheme.Spacing.sectionHeaderContent)
            }
            .defaultScrollAnchor(.topLeading)
            .frame(height: 180)
            .pluginSettingsCardBackground(.recessed)
            .padding(.top, PluginSettingsTheme.Spacing.controlCluster)
        }
    }
}

private struct LaunchControlNoteSection: View {
    let note: String
    let localization: PluginLocalization
    @Binding var draft: String?
    let save: (String) -> Bool
    @FocusState private var isEditorFocused: Bool
    @State private var saveFailed = false

    private var title: String {
        localization.string("manager.note.title", defaultValue: "备注")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.controlCluster) {
            if let draft {
                PluginWorkspaceSectionHeader(title, systemImage: "note.text")
                editor(draft)
            } else if note.isEmpty {
                Button {
                    draft = ""
                } label: {
                    Label(localization.string("manager.note.add", defaultValue: "添加备注"), systemImage: "plus")
                }
                .buttonStyle(.bordered)
            } else {
                HStack {
                    PluginWorkspaceSectionHeader(title, systemImage: "note.text")
                    Spacer()
                    Button(localization.string("manager.note.edit", defaultValue: "编辑")) {
                        draft = note
                    }
                    .buttonStyle(.bordered)
                }
                Text(note)
                    .font(PluginTypography.body.font)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: draft != nil) { _, isEditing in
            if !isEditing {
                saveFailed = false
            }
        }
    }

    private func editor(_ currentDraft: String) -> some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.controlCluster) {
            TextEditor(text: Binding(
                get: { draft ?? "" },
                set: { newValue in
                    if draft != nil {
                        draft = newValue
                    }
                }
            ))
            .font(PluginTypography.body.font)
            .scrollContentBackground(.hidden)
            .frame(height: 88)
            .padding(5)
            .modifier(PluginWorkspaceEditorSurface())
            .accessibilityLabel(title)
            .focused($isEditorFocused)
            .onAppear { isEditorFocused = true }

            if saveFailed {
                Label(
                    localization.string("manager.note.saveFailed", defaultValue: "无法保存备注，请重试。"),
                    systemImage: "exclamationmark.triangle"
                )
                .font(PluginTypography.detail.font)
                .foregroundStyle(.orange)
            }

            HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                Spacer()
                Button(localization.string("manager.confirm.cancel", defaultValue: "取消")) {
                    draft = nil
                }
                .buttonStyle(.bordered)

                Button(localization.string("manager.note.save", defaultValue: "保存")) {
                    if save(currentDraft) {
                        draft = nil
                    } else {
                        saveFailed = true
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(currentDraft.trimmingCharacters(in: .whitespacesAndNewlines) == note)
            }
        }
    }
}

private struct LaunchControlActionLayout: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = frames(fitting: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(width: frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(fitting: bounds.width, subviews: subviews)) {
            view.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    private func frames(fitting width: CGFloat, subviews: Subviews) -> [CGRect] {
        var origin = CGPoint.zero
        var rowHeight: CGFloat = 0
        return subviews.map { view in
            let ideal = view.sizeThatFits(.unspecified)
            let size = ideal.width > width
                ? view.sizeThatFits(ProposedViewSize(width: width, height: nil))
                : ideal
            if origin.x > 0, origin.x + size.width > width {
                origin = CGPoint(x: 0, y: origin.y + rowHeight + spacing)
                rowHeight = 0
            }
            let frame = CGRect(origin: origin, size: size)
            origin.x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            return frame
        }
    }
}

struct LaunchControlPendingAction {
    let action: LaunchControlManagedAction
    let item: LaunchControlItem

    var role: ButtonRole? {
        switch action {
        case .bootout, .disable, .stop: .destructive
        case .bootstrap, .enable, .start, .restart: nil
        }
    }

    func confirmationTitle(localization: PluginLocalization) -> String {
        localization.format(
            "manager.confirm.title",
            defaultValue: "确认%@启动项？",
            action.title(localization: localization)
        )
    }

    func buttonTitle(localization: PluginLocalization) -> String {
        localization.format(
            "manager.confirm.buttonTitle",
            defaultValue: "%@ %@",
            action.title(localization: localization),
            item.label
        )
    }

    func message(localization: PluginLocalization) -> String {
        localization.format(
            "manager.confirm.message",
            defaultValue: "%@\n%@\n\n此操作会调用 launchctl %@。用户级 LaunchAgent 通常可以恢复，但禁用、卸载或停止可能影响后台任务。",
            item.label,
            item.plistURL.path,
            action.title(localization: localization)
        )
    }
}
