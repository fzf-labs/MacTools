import AppKit
import SwiftUI
import MacToolsPluginKit

struct CommonShortcutBindingWarning: Identifiable {
    let id = UUID()
    let shortcutID: String
    let binding: ShortcutBinding
}

func commonShortcutBindingWarningAlert(
    _ warning: CommonShortcutBindingWarning,
    onConfirm: @escaping () -> Void
) -> Alert {
    Alert(
        title: Text(AppL10n.settingsFormat(
            "shortcuts.commonConflictWarning.title",
            defaultValue: "仍要使用“%@”？",
            ShortcutFormatter.displayString(for: warning.binding)
        )),
        message: Text(AppL10n.settings(
            "shortcuts.commonConflictWarning.message",
            defaultValue: "这是全局快捷键，可能覆盖其他应用的常用操作。"
        )),
        primaryButton: .default(
            Text(AppL10n.settings(
                "shortcuts.commonConflictWarning.confirm",
                defaultValue: "仍要使用"
            )),
            action: onConfirm
        ),
        secondaryButton: .cancel(
            Text(AppL10n.settings(
                "shortcuts.commonConflictWarning.cancel",
                defaultValue: "取消"
            ))
        )
    )
}

private enum ShortcutSettingsLayout {
    static let controlLabelMaxWidth: CGFloat = 160
    static let groupedControlMinWidth: CGFloat = 260
    static let groupedControlMaxWidth: CGFloat = 380
    static let summaryMinWidth: CGFloat = 220
}

private struct PendingActionShortcutReplacement: Identifiable {
    let reference: ActionReference
    let assignmentID: UUID?
    let binding: ShortcutBinding
    let ownerDescription: String

    var id: String { assignmentID?.uuidString ?? reference.key.id }
}

struct PluginActionShortcutRowsContent: View {
    @ObservedObject var pluginHost: PluginHost
    let items: [ActionShortcutCatalogItem]
    var hidesNeutralStatusBadges = false
    var usesCompactRecorder = false
    @State private var pendingReplacement: PendingActionShortcutReplacement?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if usesCompactRecorder {
                if let item = items.first {
                    row(item).id(item.id)
                }
            } else if let error = pluginHost.actionShortcutLoadError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(PluginSettingsTheme.Typography.rowDescription)
                    .foregroundStyle(.red)
                    .pluginSettingsListRowPadding(interactive: false)
            } else if items.isEmpty {
                ContentUnavailableView(
                    FeatureL10n.string("没有匹配的操作"),
                    systemImage: "command"
                )
                .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    row(item)
                    if index < items.count - 1 {
                        PluginSettingsListDivider()
                    }
                }
            }
        }
        .alert(item: $pendingReplacement) { replacement in
            Alert(
                title: Text(FeatureL10n.string("替换快捷键？")),
                message: Text(FeatureL10n.format(
                    "此快捷键已分配给“%@”。替换后，原操作将不再使用它。",
                    replacement.ownerDescription
                )),
                primaryButton: .destructive(Text(FeatureL10n.string("替换"))) {
                    _ = pluginHost.setActionShortcutBinding(
                        replacement.binding,
                        to: replacement.reference,
                        assignmentID: replacement.assignmentID,
                        replacingConflictingActionAssignments: true
                    )
                },
                secondaryButton: .cancel()
            )
        }
    }

    private func row(_ item: ActionShortcutCatalogItem) -> some View {
        ActionShortcutCatalogRow(
            pluginHost: pluginHost,
            item: item,
            hidesNeutralStatusBadge: hidesNeutralStatusBadges,
            usesCompactRecorder: usesCompactRecorder,
            onRecord: { binding in record(binding, for: item) },
            onClear: {
                pluginHost.clearActionShortcut(for: item.reference, assignmentID: item.assignmentID)
            }
        )
    }

    private func record(
        _ binding: ShortcutBinding,
        for item: ActionShortcutCatalogItem
    ) -> PluginShortcutRecordingResult {
        switch pluginHost.setActionShortcutBinding(
            binding,
            to: item.reference,
            assignmentID: item.assignmentID
        ) {
        case .success:
            return .accepted
        case let .failure(.conflict(ownerDescription)):
            pendingReplacement = PendingActionShortcutReplacement(
                reference: item.reference,
                assignmentID: item.assignmentID,
                binding: binding,
                ownerDescription: ownerDescription
            )
            return .accepted
        case let .failure(error):
            return .rejected(error.localizedDescription)
        }
    }
}
extension PluginActionShortcutRowsContent {
    init(
        pluginHost: PluginHost,
        providerID: String,
        actionIDs: Set<String>,
        hidesNeutralStatusBadges: Bool = false
    ) {
        self.init(
            pluginHost: pluginHost,
            items: pluginHost.actionShortcutCatalogItems.filter {
                $0.reference.key.providerID == providerID && actionIDs.contains($0.reference.key.actionID)
            },
            hidesNeutralStatusBadges: hidesNeutralStatusBadges
        )
    }
}

private struct ActionShortcutCatalogRow: View {
    @ObservedObject var pluginHost: PluginHost
    let item: ActionShortcutCatalogItem
    var hidesNeutralStatusBadge = false
    var usesCompactRecorder = false
    let onRecord: (ShortcutBinding) -> PluginShortcutRecordingResult
    let onClear: () -> Void

    var body: some View {
        if usesCompactRecorder {
            FunctionShortcutControl(
                title: item.title,
                bindingText: item.bindingText,
                canAssign: item.canAssign && pluginHost.actionShortcutLoadError == nil,
                canClear: pluginHost.actionShortcutLoadError == nil,
                onRecord: onRecord,
                onClear: onClear
            )
        } else {
            HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
                Image(systemName: PluginSystemImage.resolvedName(item.systemImage))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 24)

                VStack(
                    alignment: .leading,
                    spacing: PluginSettingsTheme.Spacing.rowTitleDescription
                ) {
                    HStack(spacing: 8) {
                        Text(item.title)
                            .font(PluginSettingsTheme.Typography.emphasizedRowTitle)
                            .lineLimit(1)
                        if ActionShortcutStatusBadgePolicy.shouldShow(
                            item.status,
                            hidesNeutralStatus: hidesNeutralStatusBadge
                        ) {
                            statusBadge
                        }
                    }

                    Text(supportingText)
                        .font(PluginSettingsTheme.Typography.rowDescription)
                        .foregroundStyle(supportingColor)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                recorder
            }
            .pluginSettingsListRowPadding(interactive: true)
        }
    }

    private var recorder: some View {
        PluginSettingsShortcutRecorderControl(
            title: item.title,
            displayText: item.bindingText,
            canAssign: item.canAssign && pluginHost.actionShortcutLoadError == nil,
            canClear: !item.bindingText.isEmpty && pluginHost.actionShortcutLoadError == nil,
            clearTitle: FeatureL10n.string("清除快捷键"),
            onRecord: onRecord,
            onClear: onClear
        )
    }

    @ViewBuilder
    private var statusBadge: some View {
        Text(statusTitle)
            .font(PluginSettingsTheme.Typography.statusBadge)
            .foregroundStyle(statusColor)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(statusColor.opacity(0.12)))
    }

    private var statusTitle: String {
        switch item.status {
        case .assigned: FeatureL10n.string("已分配")
        case .unassigned: FeatureL10n.string("未分配")
        case .conflicted: FeatureL10n.string("冲突")
        case .unavailable: FeatureL10n.string("不可用")
        }
    }

    private var statusColor: Color {
        switch item.status {
        case .assigned: .green
        case .unassigned: .secondary
        case .conflicted: .orange
        case .unavailable: .red
        }
    }

    private var supportingColor: Color {
        switch item.status {
        case .assigned, .unassigned:
            .secondary
        case .conflicted:
            .orange
        case .unavailable:
            .red
        }
    }

    private var supportingText: String {
        switch item.status {
        case .assigned, .unassigned:
            [item.description, item.permissionSummary]
                .compactMap { $0 }
                .joined(separator: " · ")
        case let .conflicted(owner):
            FeatureL10n.format("与“%@”冲突。", owner)
        case let .unavailable(reason):
            reason ?? FeatureL10n.string("此操作当前不可用。")
        }
    }
}

enum ActionShortcutStatusBadgePolicy {
    static func shouldShow(
        _ status: ActionShortcutCatalogStatus,
        hidesNeutralStatus: Bool
    ) -> Bool {
        guard hidesNeutralStatus else { return true }
        switch status {
        case .assigned, .unassigned:
            return false
        case .conflicted, .unavailable:
            return true
        }
    }
}

struct ShortcutSettingsRowsView: View {
    @ObservedObject var pluginHost: PluginHost
    let items: [ShortcutSettingsItem]
    var alignsWithActionRows = false
    var usesCompactRecorder = false
    @State private var pendingWarning: CommonShortcutBindingWarning?
    @State private var pendingConflict: PluginHost.ShortcutBindingConflict?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                ShortcutSettingsStandardRow(
                    item: item,
                    recordShortcut: { binding in
                        configure(item, binding: binding)
                    },
                    onBeginRecording: {
                        pluginHost.clearShortcutError(for: item.id)
                    },
                    onClear: {
                        clear(item)
                    },
                    onReset: {
                        reset(item)
                    },
                    alignsWithActionRows: alignsWithActionRows,
                    usesCompactRecorder: usesCompactRecorder
                )
                .pluginSettingsSearchAnchor(
                    pluginID: item.pluginID,
                    entryID: item.id
                )

                if index < items.count - 1 {
                    PluginSettingsListDivider()
                }
            }
        }
        .alert(item: $pendingWarning) { warning in
            commonShortcutBindingWarningAlert(warning) {
                guard let item = items.first(where: { $0.id == warning.shortcutID }) else {
                    return
                }
                _ = save(item, binding: warning.binding)
            }
        }
        .confirmationDialog(
            FeatureL10n.string("处理快捷键冲突"),
            isPresented: Binding(
                get: { pendingConflict != nil },
                set: { if !$0 { pendingConflict = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingConflict
        ) { conflict in
            if conflict.canSwap {
                Button(FeatureL10n.string("交换快捷键")) {
                    _ = pluginHost.resolveShortcutBindingConflict(conflict, resolution: .swap)
                    pendingConflict = nil
                }
            }
            Button(FeatureL10n.string("替换原快捷键"), role: .destructive) {
                _ = pluginHost.resolveShortcutBindingConflict(conflict, resolution: .replace)
                pendingConflict = nil
            }
            Button(FeatureL10n.string("取消"), role: .cancel) {
                pendingConflict = nil
            }
        } message: { conflict in
            Text(FeatureL10n.format(
                "此快捷键已分配给“%@”。交换会保留两个操作的快捷键；替换会清除原操作的快捷键。",
                conflict.ownerDescription
            ))
        }
    }

    private func configure(_ item: ShortcutSettingsItem, binding: ShortcutBinding) -> String? {
        if MacToolsReservedShortcutBindings.requiresConflictWarning(for: binding) {
            pendingWarning = CommonShortcutBindingWarning(shortcutID: item.id, binding: binding)
            return nil
        }

        return save(item, binding: binding)
    }

    private func save(_ item: ShortcutSettingsItem, binding: ShortcutBinding) -> String? {
        pluginHost.clearShortcutError(for: item.id)
        if let conflict = pluginHost.shortcutBindingConflict(
            for: binding,
            targetShortcutID: item.id
        ) {
            pendingConflict = conflict
            return nil
        }
        return pluginHost.setShortcutBindingAndReturnError(binding, for: item.id)
    }

    private func clear(_ item: ShortcutSettingsItem) {
        pluginHost.clearShortcutError(for: item.id)
        pluginHost.clearShortcut(for: item.id)
    }

    private func reset(_ item: ShortcutSettingsItem) {
        pluginHost.clearShortcutError(for: item.id)
        pluginHost.resetShortcut(for: item.id)
    }
}

struct GroupedShortcutSettingsRowsView: View {
    @ObservedObject var pluginHost: PluginHost
    let groups: [ShortcutSettingsGroup]
    @State private var pendingWarning: CommonShortcutBindingWarning?
    @State private var pendingConflict: PluginHost.ShortcutBindingConflict?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                GroupedShortcutSettingsRow(
                    group: group,
                    recordShortcut: configure,
                    onBeginRecording: { item in
                        pluginHost.clearShortcutError(for: item.id)
                    },
                    onClear: clear,
                    onReset: reset
                )
                .pluginSettingsSearchAnchor(
                    pluginID: group.items.first?.pluginID ?? "",
                    entryID: group.id
                )

                if index < groups.count - 1 {
                    PluginSettingsListDivider()
                }
            }
        }
        .alert(item: $pendingWarning) { warning in
            commonShortcutBindingWarningAlert(warning) {
                guard let item = groups
                    .flatMap(\.items)
                    .first(where: { $0.id == warning.shortcutID })
                else {
                    return
                }
                _ = save(item, binding: warning.binding)
            }
        }
        .confirmationDialog(
            FeatureL10n.string("处理快捷键冲突"),
            isPresented: Binding(
                get: { pendingConflict != nil },
                set: { if !$0 { pendingConflict = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingConflict
        ) { conflict in
            if conflict.canSwap {
                Button(FeatureL10n.string("交换快捷键")) {
                    _ = pluginHost.resolveShortcutBindingConflict(conflict, resolution: .swap)
                    pendingConflict = nil
                }
            }
            Button(FeatureL10n.string("替换原快捷键"), role: .destructive) {
                _ = pluginHost.resolveShortcutBindingConflict(conflict, resolution: .replace)
                pendingConflict = nil
            }
            Button(FeatureL10n.string("取消"), role: .cancel) {
                pendingConflict = nil
            }
        } message: { conflict in
            Text(FeatureL10n.format(
                "此快捷键已分配给“%@”。交换会保留两个操作的快捷键；替换会清除原操作的快捷键。",
                conflict.ownerDescription
            ))
        }
    }

    private func configure(_ item: ShortcutSettingsItem, binding: ShortcutBinding) -> String? {
        if MacToolsReservedShortcutBindings.requiresConflictWarning(for: binding) {
            pendingWarning = CommonShortcutBindingWarning(shortcutID: item.id, binding: binding)
            return nil
        }

        return save(item, binding: binding)
    }

    private func save(_ item: ShortcutSettingsItem, binding: ShortcutBinding) -> String? {
        pluginHost.clearShortcutError(for: item.id)
        if let conflict = pluginHost.shortcutBindingConflict(
            for: binding,
            targetShortcutID: item.id
        ) {
            pendingConflict = conflict
            return nil
        }
        return pluginHost.setShortcutBindingAndReturnError(binding, for: item.id)
    }

    private func clear(_ item: ShortcutSettingsItem) {
        pluginHost.clearShortcutError(for: item.id)
        pluginHost.clearShortcut(for: item.id)
    }

    private func reset(_ item: ShortcutSettingsItem) {
        pluginHost.clearShortcutError(for: item.id)
        pluginHost.resetShortcut(for: item.id)
    }
}

struct ShortcutSettingsGroup: Identifiable {
    let id: String
    let title: String
    let description: String?
    let items: [ShortcutSettingsItem]
}

private struct ShortcutSettingsStandardRow: View {
    let item: ShortcutSettingsItem
    let recordShortcut: (ShortcutBinding) -> String?
    let onBeginRecording: () -> Void
    let onClear: () -> Void
    let onReset: () -> Void
    let alignsWithActionRows: Bool
    var usesCompactRecorder = false

    private var supportingText: String {
        item.errorMessage ?? item.description
    }

    private var supportingColor: Color {
        item.errorMessage == nil ? .secondary : .red
    }

    private var rowHelpText: String {
        [item.title, supportingText]
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    var body: some View {
        if usesCompactRecorder {
            FunctionShortcutControl(
                title: item.title,
                bindingText: item.bindingText,
                canClear: item.canClear,
                onRecord: { PluginShortcutRecordingResult.from(errorMessage: recordShortcut($0)) },
                onClear: onClear,
                onBeginRecording: onBeginRecording
            )
        } else {
            rowContent
                .pluginSettingsListRowPadding(interactive: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var rowContent: some View {
        if alignsWithActionRows {
            HStack(alignment: .center, spacing: PluginSettingsTheme.Spacing.rowContentControl) {
                summary
                shortcutControl.fixedSize(horizontal: true, vertical: false)
            }
        } else {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: PluginSettingsTheme.Spacing.rowContentControl) {
                summary
                    .frame(minWidth: ShortcutSettingsLayout.summaryMinWidth)
                shortcutControl
            }

            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowContentControl) {
                summary
                shortcutControl
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        }
    }

    private var summary: some View {
        HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            if alignsWithActionRows, let systemImage = item.settingsControlSystemImage {
                Image(systemName: PluginSystemImage.resolvedName(systemImage))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 24)
            }

            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
                HStack(spacing: 8) {
                    Text(summaryTitle)
                        .font(PluginSettingsTheme.Typography.emphasizedRowTitle)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(summaryTitle)

                    if item.isRequired {
                        ShortcutStatusBadge(text: AppL10n.settings("shortcuts.required", defaultValue: "必填"))
                    }
                }

                if !supportingText.isEmpty {
                    Text(supportingText)
                        .font(PluginSettingsTheme.Typography.rowDescription)
                        .foregroundStyle(supportingColor)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(supportingText)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .help(rowHelpText)
    }

    private var summaryTitle: String {
        if alignsWithActionRows, let title = item.settingsControlTitle {
            return title
        }
        return item.title
    }

    private var shortcutControl: some View {
        ShortcutBindingControl(
            item: item,
            onRecord: { binding in
                PluginShortcutRecordingResult.from(
                    errorMessage: recordShortcut(binding)
                )
            },
            onBeginRecording: onBeginRecording,
            onReset: onReset,
            onClear: onClear,
            title: alignsWithActionRows ? nil : item.settingsControlTitle,
            systemImage: alignsWithActionRows ? nil : item.settingsControlSystemImage
        )
    }
}

struct FunctionShortcutControl: View {
    static let width: CGFloat = 104

    let title: String
    let bindingText: String
    var canAssign = true
    let canClear: Bool
    let onRecord: (ShortcutBinding) -> PluginShortcutRecordingResult
    let onClear: () -> Void
    var onBeginRecording: (() -> Void)?
    @State private var isRecording = false

    private var hasBinding: Bool {
        !bindingText.isEmpty && bindingText != ShortcutFormatter.displayString(for: nil)
    }

    var body: some View {
        let showsClear = hasBinding && canClear
        let clearTitle = FeatureL10n.string("清除快捷键")
        let actionTitle = if showsClear && !canAssign {
            clearTitle
        } else {
            hasBinding ? FeatureL10n.string("更改快捷键") : FeatureL10n.string("设置快捷键")
        }
        return Button { isRecording = true } label: {
            Group {
                if hasBinding {
                    Text(bindingText.replacingOccurrences(of: " + ", with: "\u{2009}"))
                        .font(PluginSettingsTheme.Typography.monospacedValue)
                        .foregroundStyle(.blue)
                        .lineLimit(1)
                } else {
                    Image(systemName: "keyboard")
                        .font(PluginSettingsTheme.Typography.rowIcon)
                        .foregroundStyle(.blue)
                }
            }
            .frame(width: Self.width, height: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(!canAssign && !showsClear)
        .help(hasBinding ? "\(actionTitle) · \(bindingText)" : actionTitle)
        .accessibilityLabel(Text(actionTitle + " · " + title))
        .accessibilityValue(Text(hasBinding ? bindingText : ""))
        .background {
            let anchor = PluginShortcutRecordingAnchor(
                isPresented: $isRecording,
                onRecord: onRecord,
                onBeginRecording: onBeginRecording
            )
            if showsClear {
                anchor.withClearAction(title: clearTitle, allowsRecording: canAssign, perform: onClear)
            } else {
                anchor
            }
        }
    }
}

struct GroupedShortcutSettingsRow: View {
    private enum Layout {
        static let spacing = PluginSettingsTheme.Spacing.rowContentControl
        static let summaryIdealWidth: CGFloat = 120
        static let controlMinWidth = ShortcutSettingsLayout.groupedControlMinWidth
        static let controlMaxWidth = ShortcutSettingsLayout.groupedControlMaxWidth
    }

    let group: ShortcutSettingsGroup
    let recordShortcut: (ShortcutSettingsItem, ShortcutBinding) -> String?
    let onBeginRecording: (ShortcutSettingsItem) -> Void
    let onClear: (ShortcutSettingsItem) -> Void
    let onReset: (ShortcutSettingsItem) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: Layout.spacing) {
                groupSummary
                fixedWidthControls
            }

            VStack(alignment: .leading, spacing: Layout.spacing) {
                groupSummary
                adaptiveControls
            }
        }
        .pluginSettingsListRowPadding(interactive: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var groupSummary: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
            Text(group.title)
                .font(PluginSettingsTheme.Typography.emphasizedRowTitle)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(group.title)

            if !supportingText.isEmpty {
                Text(supportingText)
                    .font(PluginSettingsTheme.Typography.rowDescription)
                    .foregroundStyle(supportingColor)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(supportingText)
            }
        }
        .frame(
            minWidth: 0,
            idealWidth: Layout.summaryIdealWidth,
            maxWidth: .infinity,
            alignment: .leading
        )
    }

    private var fixedWidthControls: some View {
        HStack(alignment: .center, spacing: Layout.spacing) {
            ForEach(group.items) { item in
                shortcutControl(for: item)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var adaptiveControls: some View {
        LazyVGrid(
            columns: [
                GridItem(
                    .adaptive(
                        minimum: Layout.controlMinWidth,
                        maximum: Layout.controlMaxWidth
                    ),
                    spacing: Layout.spacing,
                    alignment: .leading
                )
            ],
            alignment: .leading,
            spacing: Layout.spacing
        ) {
            ForEach(group.items) { item in
                shortcutControl(for: item)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func shortcutControl(for item: ShortcutSettingsItem) -> some View {
        ShortcutBindingControl(
            item: item,
            onRecord: { binding in
                PluginShortcutRecordingResult.from(
                    errorMessage: recordShortcut(item, binding)
                )
            },
            onBeginRecording: { onBeginRecording(item) },
            onReset: { onReset(item) },
            onClear: { onClear(item) },
            title: item.settingsControlTitle,
            systemImage: item.settingsControlSystemImage
        )
    }

    private var supportingText: String {
        let messages = group.items.compactMap(\.errorMessage)
        if !messages.isEmpty {
            return messages.joined(separator: "；")
        }

        return group.description ?? ""
    }

    private var supportingColor: Color {
        group.items.contains(where: { $0.errorMessage != nil }) ? .red : .secondary
    }
}

private struct ShortcutBindingControl: View {
    let item: ShortcutSettingsItem
    let onRecord: (ShortcutBinding) -> PluginShortcutRecordingResult
    let onBeginRecording: () -> Void
    let onReset: () -> Void
    let onClear: () -> Void
    var title: String? = nil
    var systemImage: String? = nil

    @ViewBuilder
    var body: some View {
        if hasControlLabel {
            PluginSettingsShortcutControlLayout(
                maximumLabelWidth: ShortcutSettingsLayout.controlLabelMaxWidth
            ) {
                controlLabel
                recorderControl
            }
        } else {
            recorderControl
        }
    }

    @ViewBuilder
    private var controlLabel: some View {
        HStack(spacing: 6) {
            if let systemImage {
                Image(systemName: PluginSystemImage.resolvedName(systemImage))
                    .pluginSettingsRowIconStyle(.secondary)
            }

            if let title {
                Text(title)
                    .font(PluginSettingsTheme.Typography.secondaryLabel)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .help(title ?? item.title)
    }

    private var recorderControl: some View {
        PluginSettingsShortcutRecorderControl(
            title: title ?? item.title,
            displayText: item.bindingText,
            canClear: item.canClear,
            resetTitle: shouldOfferReset
                ? AppL10n.settings("shortcuts.resetHelp", defaultValue: "重置为默认快捷键")
                : nil,
            clearTitle: AppL10n.settings("shortcuts.clearHelp", defaultValue: "清除快捷键"),
            onRecord: onRecord,
            onBeginRecording: onBeginRecording,
            onReset: shouldOfferReset ? onReset : nil,
            onClear: onClear
        )
    }

    private var hasControlLabel: Bool {
        title != nil || systemImage != nil
    }

    private var shouldOfferReset: Bool {
        !item.usesDefaultValue
    }
}

private struct ShortcutStatusBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(PluginSettingsTheme.Typography.statusBadge)
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(SettingsStyle.activeControlBackground)
            )
    }
}
