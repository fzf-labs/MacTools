import AppKit
import MacToolsPluginKit
import SwiftUI

struct HostsWindow: View {
    @ObservedObject var session: HostsSession
    @State private var showsConflicts = false

    var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            sidebar
                .toolbar(removing: .sidebarToggle)
                .navigationSplitViewColumnWidth(min: 232, ideal: 272, max: 340)
        } detail: {
            detail
                .toolbar(removing: .sidebarToggle)
        }
        .navigationSplitViewStyle(.balanced)
        .animation(nil, value: session.selection)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { await session.reloadSystem() }
        .alert(
            text("window.delete.title", "删除方案？"),
            isPresented: deletePresented,
            presenting: deleteIdentifier
        ) { id in
            Button(text("window.delete.confirm", "删除"), role: .destructive) { session.delete(id) }
            Button(text("window.cancel", "取消"), role: .cancel) {}
        } message: { _ in
            Text(text("window.delete.message", "从列表中删除。正在启用的方案会同时从系统 Hosts 里去掉。"))
        }
        .sheet(isPresented: restorePresented) {
            HostsRestoreSheet(session: session)
        }
        .controlSize(.regular)
    }

    private var sidebar: some View {
        List(selection: selection) {
            Section {
                systemRow
                    .tag(HostsSelection.system)
            } header: {
                sidebarSectionHeader(text("window.section.system", "系统"))
            }
            Section {
                ForEach(session.schemes) { scheme in
                    schemeRow(scheme).tag(HostsSelection.scheme(scheme.id))
                }
                .onMove { session.move(from: $0, to: $1) }
            } header: {
                sidebarSectionHeader(text("window.section.schemes", "方案")) {
                    conflictButton
                }
            }
        }
        .listStyle(.sidebar)
        .background(HostsSidebarSelectionStyle())
        .safeAreaInset(edge: .bottom, spacing: 0) { sidebarFooter }
    }

    private func sidebarSectionHeader<Trailing: View>(
        _ title: String,
        @ViewBuilder trailing: () -> Trailing = { EmptyView() }
    ) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(PluginTypography.sectionTitle.font)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            trailing()
        }
    }

    private var systemRow: some View {
        HStack(alignment: .center, spacing: 8) {
            sidebarSymbol("lock", tint: .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(text("window.system.title", "系统 Hosts"))
                    .font(PluginTypography.body.font)
                    .lineLimit(1)
                Text(text("window.system.subtitle", "只读"))
                    .font(PluginTypography.caption.font)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .listRowBackground(sidebarSelectionBackground(selected: session.selection == .system))
    }

    private func schemeRow(_ scheme: HostScheme) -> some View {
        HStack(alignment: .center, spacing: 8) {
            sidebarSymbol("list.bullet", tint: scheme.isEnabled ? .primary : .tertiary)
            VStack(alignment: .leading, spacing: 2) {
                Text(scheme.name.isEmpty ? text("window.scheme.placeholder", "未命名方案") : scheme.name)
                    .font(PluginTypography.body.font)
                    .foregroundStyle(scheme.name.isEmpty ? .secondary : .primary)
                    .lineLimit(1)
                Text(schemeSubtitle(scheme))
                    .font(PluginTypography.caption.font)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Toggle(
                isOn: Binding(
                    get: { scheme.isEnabled },
                    set: { session.setEnabled(scheme.id, $0) }
                )
            ) {
                Text(text("window.scheme.enabled", "启用"))
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
            .labelsHidden()
            .disabled(session.isApplying)
        }
        .padding(.vertical, 2)
        .listRowBackground(sidebarSelectionBackground(selected: session.selection == .scheme(scheme.id)))
        .contextMenu { schemeMenu(scheme) }
    }

    @ViewBuilder
    private func schemeMenu(_ scheme: HostScheme) -> some View {
        Button(text("window.duplicateScheme", "复制方案")) { session.duplicate(scheme.id) }
        Button(text("window.moveUp", "上移")) { session.moveUp(scheme.id) }
            .disabled(!session.canMoveUp(scheme.id))
        Button(text("window.moveDown", "下移")) { session.moveDown(scheme.id) }
            .disabled(!session.canMoveDown(scheme.id))
        Divider()
        Button(text("window.deleteScheme", "删除方案"), role: .destructive) { session.askDelete(scheme.id) }
    }

    private func sidebarSelectionBackground(selected: Bool) -> Color {
        selected ? Color.primary.opacity(0.10) : Color.clear
    }

    private func sidebarSymbol(_ systemName: String, tint: some ShapeStyle) -> some View {
        Image(systemName: systemName)
            .font(PluginTypography.body.font)
            .foregroundStyle(tint)
            .frame(width: 18, height: 18, alignment: .center)
    }

    private var sidebarFooter: some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider()
            HStack(spacing: 6) {
                sidebarAction(text("window.newScheme", "新建方案"), systemImage: "plus") {
                    session.addScheme()
                }
                sidebarAction(text("window.restore", "从备份恢复"), systemImage: "clock.arrow.circlepath") {
                    session.showBackups()
                }
                .disabled(session.isReading || session.isApplying)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
    }

    private func sidebarAction(
        _ title: String,
        systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .frame(width: 16, height: 16)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .help(title)
        .accessibilityLabel(title)
    }

    private var systemCommandBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 12) {
                Text(text("window.system.title", "系统 Hosts"))
                    .font(PluginTypography.body.font.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 12)
            }
            Text(text(
                "window.system.explanation",
                "这些内容位于管理区域之外。写入时会原样保留。"
            ))
            .font(PluginTypography.detail.font)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, HostsEntryMetrics.inset)
        .padding(.vertical, 12)
    }

    private var schemeCommandBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField(text("window.scheme.placeholder", "未命名方案"), text: nameBinding)
                .textFieldStyle(.roundedBorder)
                .font(PluginTypography.body.font.weight(.semibold))
            HStack(spacing: 8) {
                Picker(text("window.scheme.entries", "条目"), selection: modeBinding) {
                    Text(text("window.scheme.entries", "条目")).tag(HostsEditorMode.entries)
                    Text(text("window.scheme.source", "源码")).tag(HostsEditorMode.source)
                }
                .pickerStyle(.segmented)
                .fixedSize(horizontal: true, vertical: false)
                .labelsHidden()
                Spacer(minLength: 8)
            }
            .controlSize(.small)
        }
        .padding(.horizontal, HostsEntryMetrics.inset)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var detail: some View {
        switch session.selection {
        case .system:
            systemDetail
        case .scheme:
            schemeDetail
        }
    }

    private var systemDetail: some View {
        VStack(alignment: .leading, spacing: 0) {
            failureBanner
            systemCommandBar
            Divider()
            ScrollView {
                systemPreview
                    .padding(HostsEntryMetrics.inset)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var systemPreview: some View {
        if let region = session.region {
            if region.prefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               region.suffix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(text("window.system.empty", "系统 Hosts 是空的。"))
                    .font(PluginTypography.detail.font)
                    .foregroundStyle(.secondary)
            } else {
                sourceText(region.prefix)
                if !region.suffix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(text("window.system.after", "管理区域之后"))
                        .font(PluginTypography.caption.font)
                        .foregroundStyle(.secondary)
                    sourceText(region.suffix)
                }
            }
        } else if !session.isReading {
            Text(text("window.system.unavailable", "暂时无法读取系统 Hosts。"))
                .font(PluginTypography.detail.font)
                .foregroundStyle(.secondary)
        }
    }

    private var schemeDetail: some View {
        VStack(alignment: .leading, spacing: 0) {
            failureBanner
            schemeCommandBar
            Divider()
            if session.editorMode == .entries, rawCount > 0 {
                Text(format("window.unparsed", "源码里还有 %d 行未显示为条目。", rawCount))
                    .font(PluginTypography.caption.font)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, HostsEntryMetrics.inset)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Divider()
            }
            Group {
                if session.isLoadingDraft {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if session.editorMode == .entries {
                    entryTable
                } else {
                    HostsSyntaxEditor(text: sourceBinding)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var entryTable: some View {
        VStack(spacing: 0) {
            entryHeader
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(records) { line in
                        HostsEntryRow(
                            record: recordBinding(line.id),
                            addressPrompt: text("window.field.address", "IP 地址"),
                            namesPrompt: text("window.field.names", "主机名"),
                            commentPrompt: text("window.field.comment", "注释"),
                            enabledLabel: text("window.entry.enabled", "启用此条目"),
                            deleteLabel: text("window.delete.confirm", "删除"),
                            onDelete: { session.deleteEntry(id: line.id) }
                        )
                        Divider().padding(.leading, HostsEntryMetrics.inset)
                    }
                    addEntryRow
                }
            }
        }
    }

    private var addEntryRow: some View {
        Button {
            session.addEntry()
        } label: {
            HStack(spacing: HostsEntryMetrics.spacing) {
                Image(systemName: "plus")
                    .frame(width: HostsEntryMetrics.toggleWidth)
                Text(text("window.addEntry", "添加条目"))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(PluginTypography.body.font)
            .foregroundStyle(.secondary)
            .padding(.horizontal, HostsEntryMetrics.inset)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(text("window.addEntry", "添加条目"))
    }

    private var entryHeader: some View {
        HStack(spacing: HostsEntryMetrics.spacing) {
            Color.clear.frame(width: HostsEntryMetrics.toggleWidth, height: 1)
            Text(text("window.field.address", "IP 地址"))
                .frame(width: HostsEntryMetrics.addressWidth, alignment: .leading)
            Text(text("window.field.names", "主机名"))
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(text("window.field.comment", "注释"))
                .frame(width: HostsEntryMetrics.commentWidth, alignment: .leading)
            Color.clear.frame(width: HostsEntryMetrics.actionWidth, height: 1)
        }
        .font(PluginTypography.caption.font)
        .foregroundStyle(.secondary)
        .padding(.horizontal, HostsEntryMetrics.inset)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var failureBanner: some View {
        if let failure = session.failure {
            VStack(spacing: 0) {
                HostsFailureBanner(failure: failure, message: failureMessage(failure))
                Divider()
            }
        }
    }

    @ViewBuilder
    private var conflictButton: some View {
        if !session.configuredConflicts.isEmpty {
            Button {
                showsConflicts = true
            } label: {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(PluginTypography.caption.font)
                    .foregroundStyle(Color(nsColor: .systemRed))
            }
            .buttonStyle(.borderless)
            .help(text("window.conflicts.button", "重复主机名"))
            .accessibilityLabel(text("window.conflicts.button", "重复主机名"))
            .popover(isPresented: $showsConflicts, arrowEdge: .leading) {
                conflictPopover
            }
        }
    }

    private var conflictPopover: some View {
        let issues = session.configuredConflicts
        return ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(text(
                    "window.conflicts.acrossSchemes",
                    "这些主机名在多个方案里地址不同。同时启用时，按先出现的地址生效。"
                ))
                .font(PluginTypography.caption.font)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                ForEach(Array(issues.prefix(8))) { issue in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(issue.name)
                            .font(PluginTypography.body.font.weight(.semibold))
                            .lineLimit(1)
                        conflictHit(issue.effective, issue: issue, isEffective: true)
                        ForEach(Array(issue.later.prefix(4).enumerated()), id: \.offset) { _, hit in
                            conflictHit(hit, issue: issue, isEffective: false)
                        }
                    }
                }
                if issues.count > 8 {
                    Text(format("window.conflicts.more", "还有 %d 个", issues.count - 8))
                        .font(PluginTypography.caption.font)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .frame(width: 440, alignment: .leading)
        }
        .frame(maxHeight: 360)
    }

    private func conflictHit(_ hit: HostsNameHit, issue: HostsNameIssue, isEffective: Bool) -> some View {
        HStack(spacing: 8) {
            Text(conflictLabel(hit, isEffective: isEffective, addressesDiffer: issue.addressesDiffer))
                .font(PluginTypography.caption.font.weight(.medium))
                .foregroundStyle(conflictTint(hit, isEffective: isEffective))
                .frame(width: 52, alignment: .leading)
            Text(hit.address)
                .font(PluginTypography.code.font)
                .lineLimit(1)
                .frame(width: 148, alignment: .leading)
            Text(conflictOrigin(hit))
                .font(PluginTypography.caption.font)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private func conflictLabel(_ hit: HostsNameHit, isEffective: Bool, addressesDiffer: Bool) -> String {
        if !hit.isActive {
            return text("window.scheme.off", "未启用")
        }
        if isEffective {
            return text("window.conflicts.effective", "生效")
        }
        return addressesDiffer
            ? text("window.conflicts.unused", "不生效")
            : text("window.conflicts.duplicate", "重复")
    }

    private func conflictTint(_ hit: HostsNameHit, isEffective: Bool) -> Color {
        if !hit.isActive { return .secondary }
        return isEffective ? Color(nsColor: .systemGreen) : Color(nsColor: .systemOrange)
    }

    private func conflictOrigin(_ hit: HostsNameHit) -> String {
        switch hit.place {
        case .beforeMarkers:
            return text("window.conflicts.before", "系统 Hosts（前面）")
        case .afterMarkers:
            return text("window.conflicts.after", "系统 Hosts（后面）")
        case .scheme:
            let name = hit.schemeName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return name.isEmpty ? text("window.scheme.placeholder", "未命名方案") : name
        }
    }

    private func sourceText(_ value: String) -> some View {
        Text(value.isEmpty ? " " : value)
            .font(PluginTypography.code.font)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var selection: Binding<HostsSelection?> {
        Binding(
            get: { session.selection },
            set: { session.select($0 ?? .system) }
        )
    }

    private var modeBinding: Binding<HostsEditorMode> {
        Binding(get: { session.editorMode }, set: { session.setEditorMode($0) })
    }

    private var nameBinding: Binding<String> {
        Binding(
            get: { session.selectedScheme?.name ?? "" },
            set: { name in
                guard let id = session.selectedScheme?.id else { return }
                session.rename(id, to: name)
            }
        )
    }

    private var sourceBinding: Binding<String> {
        Binding(
            get: { session.selectedScheme?.content ?? "" },
            set: { session.updateSource($0) }
        )
    }

    private var records: [HostsLine] {
        session.draft.filter {
            if case .record = $0.kind { return true }
            return false
        }
    }

    private var rawCount: Int {
        session.draft.reduce(into: 0) { count, line in
            if case .raw = line.kind { count += 1 }
        }
    }

    private func recordBinding(_ id: UUID) -> Binding<HostsRecord> {
        Binding(
            get: { session.record(for: id) },
            set: { session.updateRecord(id: id, record: $0) }
        )
    }

    private func schemeSubtitle(_ scheme: HostScheme) -> String {
        let state = scheme.isEnabled
            ? text("window.scheme.on", "已启用")
            : text("window.scheme.off", "未启用")
        let count = format("window.entryCount", "%d 条", session.entryCount(for: scheme.id))
        return "\(state) · \(count)"
    }

    private var deleteIdentifier: UUID? {
        if case .delete(let id) = session.dialog { return id }
        return nil
    }

    private var deletePresented: Binding<Bool> {
        Binding(
            get: { deleteIdentifier != nil },
            set: { if !$0, deleteIdentifier != nil { session.dialog = nil } }
        )
    }

    private var restorePresented: Binding<Bool> {
        Binding(
            get: { session.isChoosingBackup },
            set: { if !$0 { session.isChoosingBackup = false } }
        )
    }

    private func failureMessage(_ failure: HostsFailure) -> String {
        hostsFailureMessage(failure, text: text) { key, fallback, first, second in
            format(key, fallback, first, second)
        }
    }

    private var localization: PluginLocalization { session.localization }

    private func text(_ key: String, _ fallback: String) -> String {
        localization.string(key, defaultValue: fallback)
    }

    private func format(_ key: String, _ fallback: String, _ value: Int) -> String {
        localization.format(key, defaultValue: fallback, value)
    }

    private func format(_ key: String, _ fallback: String, _ first: Int, _ second: Int) -> String {
        localization.format(key, defaultValue: fallback, first, second)
    }
}

private struct HostsFailureBanner: View {
    var failure: HostsFailure
    var message: String

    var body: some View {
        let tint = failure == .cancelled ? Color.secondary : Color(nsColor: .systemOrange)
        Label(message, systemImage: failure == .cancelled ? "info.circle" : "exclamationmark.triangle.fill")
            .font(PluginTypography.detail.font)
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(tint.opacity(0.12))
    }
}

private func hostsFailureMessage(
    _ failure: HostsFailure,
    text: (String, String) -> String,
    format: (String, String, Int, Int) -> String
) -> String {
    switch failure {
    case .brokenMarkers:
        return text("window.error.markers", "系统 Hosts 中的标记不完整，已停止写入。")
    case .invalidLines(let count, let example):
        return format("window.invalidLines", "有 %1$d 行无法识别，例如第 %2$d 行。", count, example)
    case .tooLarge:
        return text("window.error.tooLarge", "内容超出大小限制。")
    case .backupFailed:
        return text("window.error.backup", "无法保存写入前的备份，已停止写入。")
    case .notRegularFile:
        return text("window.error.symlink", "系统 Hosts 不是普通文件，已停止写入。")
    case .writeFailed:
        return text("window.error.write", "无法写入系统 Hosts。")
    case .verificationFailed:
        return text("window.error.verify", "写入后的内容与预期不一致。")
    case .unreadable:
        return text("window.error.read", "无法读取系统 Hosts。")
    case .markerInScheme:
        return text("window.error.markerInScheme", "方案内容不能包含管理标记。")
    case .cancelled:
        return text("window.error.cancelled", "已取消写入。")
    case .saveFailed:
        return text("window.error.save", "无法保存方案。")
    case .clipboardEmpty:
        return text("window.clipboardEmpty", "剪贴板里没有文本。")
    case .noManagedContent:
        return text("window.noManaged", "系统 Hosts 里没有可导入的管理内容。")
    case .tooManySchemes:
        return text("window.error.tooMany", "方案数量已达上限。")
    case .emptyResult:
        return text("window.error.empty", "写入结果是空的，已停止写入。")
    }
}

private struct HostsRestoreSheet: View {
    @ObservedObject var session: HostsSession

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(text("window.restore.title", "从备份恢复"))
                    .font(PluginTypography.sectionTitle.font)
                Text(text(
                    "window.restore.detail",
                    "恢复会替换整个系统 Hosts。方案列表不会改变。当前用户还不能写入时，macOS 会要求一次管理员密码。"
                ))
                .font(PluginTypography.detail.font)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)

            if let failure = session.failure {
                HostsFailureBanner(
                    failure: failure,
                    message: hostsFailureMessage(failure, text: text) { key, fallback, first, second in
                        format(key, fallback, first, second)
                    }
                )
                Divider()
            }

            if session.backups.isEmpty {
                ContentUnavailableView {
                    Label(text("window.restore.empty", "还没有备份"), systemImage: "clock.arrow.circlepath")
                } description: {
                    Text(text("window.restore.emptyDetail", "写入系统 Hosts 后，会在这里留下副本。"))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    List(session.backups, selection: backupSelection) { backup in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(backup.date.formatted(date: .abbreviated, time: .shortened))
                                .font(PluginTypography.body.font)
                            Text(backup.name)
                                .font(PluginTypography.caption.font)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .padding(.vertical, 2)
                        .tag(backup.name)
                    }
                    .listStyle(.sidebar)
                    .frame(width: 240)
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        Text(text("window.restore.content", "备份内容"))
                            .font(PluginTypography.caption.font)
                            .foregroundStyle(.secondary)
                        ScrollView {
                            Text(previewText.isEmpty ? " " : previewText)
                                .font(PluginTypography.code.font)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            Divider()
            HStack {
                Spacer()
                Button(text("window.cancel", "取消"), role: .cancel) { session.isChoosingBackup = false }
                    .disabled(session.isApplying)
                Button {
                    Task { await session.restoreSelectedBackup() }
                } label: {
                    if session.isApplying {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(text("window.restore.action", "恢复"))
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(session.isApplying || session.selectedBackupName == nil)
            }
            .padding(16)
        }
        .frame(width: 760, height: 520)
        .interactiveDismissDisabled(session.isApplying)
    }

    private var backupSelection: Binding<String?> {
        Binding(get: { session.selectedBackupName }, set: { session.selectedBackupName = $0 })
    }

    private var previewText: String {
        guard let name = session.selectedBackupName else { return "" }
        return session.previewBackup(name)
    }

    private func text(_ key: String, _ fallback: String) -> String {
        session.localization.string(key, defaultValue: fallback)
    }

    private func format(_ key: String, _ fallback: String, _ first: Int, _ second: Int) -> String {
        session.localization.format(key, defaultValue: fallback, first, second)
    }
}

private enum HostsEntryMetrics {
    static let inset: CGFloat = 16
    static let spacing: CGFloat = 10
    static let toggleWidth: CGFloat = 36
    static let addressWidth: CGFloat = 168
    static let commentWidth: CGFloat = 180
    static let actionWidth: CGFloat = 28
}

private struct HostsEntryRow: View {
    @Binding var record: HostsRecord
    var addressPrompt: String
    var namesPrompt: String
    var commentPrompt: String
    var enabledLabel: String
    var deleteLabel: String
    var onDelete: () -> Void

    var body: some View {
        HStack(spacing: HostsEntryMetrics.spacing) {
            Toggle(isOn: $record.isEnabled) { Text(enabledLabel) }
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
                .frame(width: HostsEntryMetrics.toggleWidth)
                .accessibilityLabel(enabledLabel)
            addressField
                .frame(width: HostsEntryMetrics.addressWidth, alignment: .leading)
            namesField
                .frame(maxWidth: .infinity, alignment: .leading)
            commentField
                .frame(width: HostsEntryMetrics.commentWidth, alignment: .leading)
            Button(action: onDelete) {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .frame(width: HostsEntryMetrics.actionWidth)
            .help(deleteLabel)
            .accessibilityLabel(deleteLabel)
        }
        .padding(.horizontal, HostsEntryMetrics.inset)
        .padding(.vertical, 6)
    }

    private var addressField: some View {
        TextField(addressPrompt, text: $record.address)
            .textFieldStyle(.plain)
            .font(PluginTypography.code.font)
            .foregroundStyle(addressColor)
            .autocorrectionDisabled()
    }

    private var namesField: some View {
        TextField(namesPrompt, text: $record.names)
            .textFieldStyle(.plain)
            .font(PluginTypography.code.font)
            .foregroundStyle(namesColor)
            .autocorrectionDisabled()
    }

    private var commentField: some View {
        TextField(commentPrompt, text: $record.comment)
            .textFieldStyle(.plain)
            .font(PluginTypography.body.font)
            .autocorrectionDisabled()
    }

    private var addressColor: Color {
        let value = record.address.trimmingCharacters(in: .whitespaces)
        if value.isEmpty || HostsDocument.isIPAddress(value) { return .primary }
        return Color(nsColor: .systemRed)
    }

    private var namesColor: Color {
        let value = record.names.trimmingCharacters(in: .whitespaces)
        if value.isEmpty || HostsDocument.namesAreValid(value) { return .primary }
        return Color(nsColor: .systemRed)
    }
}

private struct HostsSidebarSelectionStyle: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = HostsSidebarSelectionView()
        view.apply()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? HostsSidebarSelectionView)?.apply()
    }
}

private final class HostsSidebarSelectionView: NSView {
    private weak var tableView: NSTableView?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        tableView = nil
        apply()
    }

    override func layout() {
        super.layout()
        apply()
    }

    func apply() {
        if tableView == nil {
            tableView = Self.findTable(from: self)
        }
        guard let table = tableView else { return }
        if table.selectionHighlightStyle != .none {
            table.selectionHighlightStyle = .none
        }
    }

    private static func findTable(from view: NSView) -> NSTableView? {
        var ancestor = view.superview
        var depth = 0
        while let current = ancestor, depth < 8 {
            if let table = table(in: current) {
                return table
            }
            ancestor = current.superview
            depth += 1
        }
        return nil
    }

    private static func table(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        for child in view.subviews {
            if let table = table(in: child) { return table }
        }
        return nil
    }
}
