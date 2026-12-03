import AppKit
import SwiftUI
import MacToolsPluginKit

struct LaunchControlManagerView: View {
    private enum Pane: Hashable {
        case items
        case detail
    }

    @ObservedObject var controller: LaunchControlController
    let localization: PluginLocalization
    let openSettings: () -> Void

    @State private var scopeFilter: LaunchControlFilter = .user
    @State private var originFilter: LaunchControlOriginFilter = .all
    @State private var stateFilter: LaunchControlStateFilter = .all
    @State private var searchText = ""
    @State private var pendingAction: LaunchControlPendingAction?
    @State private var compactPane: Pane = .items
    @State private var noteDrafts: [String: String] = [:]

    var body: some View {
        let snapshot = controller.snapshot
        let visibleItems = matchingItems(in: snapshot.items)
        let selection = snapshot.selectedItemID.flatMap { selectedID in
            visibleItems.first { $0.id == selectedID }
        }

        GeometryReader { geometry in
            let width = geometry.size.width - 2 * PluginSettingsTheme.Spacing.cardContent
            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.controlCluster) {
                toolbar(isRefreshing: snapshot.isRefreshing)
                backupReferences
                feedback(for: snapshot)
                content(width: width, snapshot: snapshot, items: visibleItems, selection: selection)
                    .layoutPriority(1)
                LaunchControlStatusBar(snapshot: snapshot, localization: localization)
            }
            .padding(PluginSettingsTheme.Spacing.cardContent)
        }
        .onAppear {
            if snapshot.items.isEmpty, !snapshot.isRefreshing {
                controller.refresh()
            }
        }
        .onChange(of: selection?.id) { _, selectedID in
            if selectedID == nil {
                compactPane = .items
            }
        }
        .onChange(of: controller.noteRestorationRevisions) { previous, current in
            noteDrafts = noteDrafts.filter { previous[$0.key] == current[$0.key] }
        }
        .confirmationDialog(
            pendingAction?.confirmationTitle(localization: localization)
                ?? localization.string("manager.confirm.defaultTitle", defaultValue: "确认操作"),
            isPresented: Binding(
                get: { pendingAction != nil },
                set: { if !$0 { pendingAction = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingAction
        ) { request in
            Button(request.buttonTitle(localization: localization), role: request.role) {
                Task {
                    await controller.performManagedActionAndWait(request.action, item: request.item)
                }
            }
            Button(localization.string("manager.confirm.cancel", defaultValue: "取消"), role: .cancel) {}
        } message: { request in
            Text(request.message(localization: localization))
        }
    }

    private func toolbar(isRefreshing: Bool) -> some View {
        LaunchControlToolbarLayout(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            LaunchControlSearchField(
                text: $searchText,
                placeholder: localization.string("manager.search.placeholder", defaultValue: "搜索名称、命令或路径")
            )
            .frame(minWidth: 180, maxWidth: .infinity)
            .frame(height: PluginSettingsTheme.Size.controlHeight)

            filterControls

            toolbarActions(isRefreshing: isRefreshing)
        }
    }

    private var filterControls: some View {
        HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            Picker(localization.string("manager.filter.scope", defaultValue: "范围"), selection: $scopeFilter) {
                ForEach(LaunchControlFilter.allCases) { filter in
                    Text(filter.title(localization: localization)).tag(filter)
                }
            }
            Picker(localization.string("manager.filter.origin", defaultValue: "来源"), selection: $originFilter) {
                ForEach(LaunchControlOriginFilter.allCases) { filter in
                    Text(filter.title(localization: localization)).tag(filter)
                }
            }
            Picker(localization.string("manager.filter.state", defaultValue: "状态"), selection: $stateFilter) {
                ForEach(LaunchControlStateFilter.allCases) { filter in
                    Text(filter.title(localization: localization)).tag(filter)
                }
            }
        }
        .labelsHidden()
    }

    private func toolbarActions(isRefreshing: Bool) -> some View {
        let favorites = localization.string("manager.action.favoriteFilter", defaultValue: "关注")
        let refresh = isRefreshing
            ? localization.string("manager.action.refreshing", defaultValue: "刷新中")
            : localization.string("manager.action.refresh", defaultValue: "刷新")
        let settings = localization.string("settings.preferences", defaultValue: "设置")
        return HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            Button {
                originFilter = originFilter == .favorite ? .all : .favorite
            } label: {
                Label(favorites, systemImage: originFilter == .favorite ? "star.fill" : "star")
                    .foregroundStyle(originFilter == .favorite ? Color.accentColor : Color.primary)
            }
            .help(favorites)
            .accessibilityAddTraits(originFilter == .favorite ? .isSelected : [])

            Button(action: controller.refresh) {
                Label(refresh, systemImage: "arrow.clockwise")
            }
            .help(refresh)
            .disabled(isRefreshing)

            Button(action: openSettings) {
                Label(settings, systemImage: "gearshape")
            }
            .help(settings)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.bordered)
        .fixedSize()
    }

    @ViewBuilder
    private var backupReferences: some View {
        let references = controller.unmatchedBackupReferences
        if !references.isEmpty {
            DisclosureGroup(localization.string("backup.unmatched", defaultValue: "待匹配的启动项配置")) {
                ScrollView {
                    VStack(alignment: .leading) {
                        ForEach(references, id: \.self) { reference in
                            Text(reference.plistFileName)
                                .font(PluginTypography.detail.font)
                                .lineLimit(1)
                                .help(reference.plistFileName)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 120)
            }
        }
    }

    @ViewBuilder
    private func feedback(for snapshot: LaunchControlSnapshot) -> some View {
        if let message = snapshot.errorMessage ?? snapshot.operationMessage {
            let hasError = snapshot.errorMessage != nil
            Label {
                Text(message)
                    .lineLimit(3)
                    .textSelection(.enabled)
            } icon: {
                Image(systemName: hasError ? "exclamationmark.triangle.fill" : "info.circle")
                    .foregroundStyle(hasError ? Color.orange : Color.secondary)
            }
            .font(PluginTypography.detail.font)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(PluginSettingsTheme.Spacing.controlCluster)
            .pluginSettingsCardBackground(.standard)
        }
    }

    private func content(
        width: CGFloat,
        snapshot: LaunchControlSnapshot,
        items: [LaunchControlItem],
        selection: LaunchControlItem?
    ) -> some View {
        let compact = width < 700
        return Group {
            if compact {
                VStack(spacing: 0) {
                    listHeader(count: items.count, compact: true)
                    Divider()
                    if compactPane == .items {
                        itemList(items, selectedID: selection?.id, snapshot: snapshot, compact: true)
                    } else {
                        detail(selection, isRefreshing: snapshot.isRefreshing)
                    }
                }
            } else {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        listHeader(count: items.count, compact: false)
                        Divider()
                        itemList(items, selectedID: selection?.id, snapshot: snapshot, compact: false)
                    }
                    .frame(width: min(max(width * 0.32, 250), 320))

                    Divider()

                    detail(selection, isRefreshing: snapshot.isRefreshing)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .pluginSettingsCardBackground(.standard)
    }

    private func listHeader(count: Int, compact: Bool) -> some View {
        HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            if compact {
                Picker("", selection: $compactPane) {
                    Text(localization.string("manager.list.title", defaultValue: "启动项")).tag(Pane.items)
                    Text(localization.string("manager.compact.detail", defaultValue: "详情")).tag(Pane.detail)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
            }
            if !compact || compactPane == .items {
                Text(localization.format("manager.list.count", defaultValue: "%@ 项", count.formatted()))
                    .font(PluginTypography.value.font)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.controlCluster)
    }

    private func itemList(
        _ items: [LaunchControlItem],
        selectedID: String?,
        snapshot: LaunchControlSnapshot,
        compact: Bool
    ) -> some View {
        List(selection: Binding<String?>(
            get: {
                guard let currentID = controller.snapshot.selectedItemID else { return nil }
                if currentID == selectedID { return currentID }
                return items.contains(where: { $0.id == currentID }) ? currentID : nil
            },
            set: { newID in
                controller.selectItem(id: newID)
                if compact, newID != nil {
                    compactPane = .detail
                }
            }
        )) {
            ForEach(items) { item in
                LaunchControlItemRow(
                    item: item,
                    showsScope: scopeFilter == .all,
                    localization: localization,
                    onFavoriteToggle: { controller.setFavorite(!item.isFavorite, for: item) }
                )
                .listRowSeparator(.hidden)
                .tag(item.id)
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .overlay {
            if snapshot.isRefreshing && snapshot.items.isEmpty {
                ProgressView(localization.string("manager.list.scanning", defaultValue: "正在扫描"))
            } else if items.isEmpty {
                ContentUnavailableView(
                    localization.string("manager.list.empty", defaultValue: "没有匹配项目"),
                    systemImage: "magnifyingglass"
                )
            }
        }
    }

    private func detail(_ item: LaunchControlItem?, isRefreshing: Bool) -> some View {
        Group {
            if let item {
                LaunchControlItemDetail(
                    item: item,
                    localization: localization,
                    noteDraft: Binding(
                        get: { noteDrafts[item.id] },
                        set: { noteDrafts[item.id] = $0 }
                    ),
                    saveNote: { controller.setNote($0, for: item) },
                    requestAction: { pendingAction = LaunchControlPendingAction(action: $0, item: item) },
                    revealItem: { controller.openInFinder(item) },
                    toggleFavorite: { controller.setFavorite(!item.isFavorite, for: item) }
                )
                .id(item.id)
            } else {
                ContentUnavailableView {
                    Label(isRefreshing
                        ? localization.string("manager.placeholder.loadingTitle", defaultValue: "正在读取启动项")
                        : localization.string("manager.placeholder.title", defaultValue: "选择一个启动项"),
                        systemImage: "list.bullet.rectangle"
                    )
                } description: {
                    Text(localization.string("manager.placeholder.description", defaultValue: "查看 plist 字段、运行状态和可用操作"))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func matchingItems(in items: [LaunchControlItem]) -> [LaunchControlItem] {
        let scope = scopeFilter.scope
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.filter { item in
            guard scope == nil || scope == item.scope,
                  originFilter.matches(item),
                  stateFilter.matches(item.state) else { return false }
            guard !query.isEmpty else { return true }
            return [
                item.label,
                item.commandText(localization: localization),
                item.plistURL.path,
                item.origin.title(localization: localization),
                item.triggerSummary(localization: localization),
                item.note,
            ].joined(separator: "\n").localizedCaseInsensitiveContains(query)
        }
    }
}

private struct LaunchControlStatusBar: View {
    let snapshot: LaunchControlSnapshot
    let localization: PluginLocalization
    @State private var showsScanLog = false

    var body: some View {
        let counts = snapshot.items.reduce(into: (running: 0, failed: 0)) { counts, item in
            switch item.state {
            case .running: counts.running += 1
            case .failed: counts.failed += 1
            default: break
            }
        }
        HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            statusCount(
                counts.running,
                title: localization.string("manager.metric.running", defaultValue: "运行中"),
                systemImage: "play.fill",
                color: counts.running > 0 ? .green : .secondary
            )
            statusCount(
                counts.failed,
                title: localization.string("manager.metric.failed", defaultValue: "异常"),
                systemImage: "exclamationmark.triangle",
                color: counts.failed > 0 ? .red : .secondary
            )
            Spacer(minLength: 0)
            if snapshot.isRefreshing || !snapshot.scanLogEntries.isEmpty {
                scanLogButton
            }
        }
        .font(PluginTypography.caption.font)
        .padding(.horizontal, PluginSettingsTheme.Spacing.controlCluster)
    }

    private func statusCount(_ count: Int, title: String, systemImage: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
                .foregroundStyle(color)
                .accessibilityHidden(true)
            Text(title)
                .foregroundStyle(.secondary)
            Text(count, format: .number)
                .monospacedDigit()
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    private var scanLogButton: some View {
        let title = snapshot.isRefreshing
            ? localization.string("manager.scanActivity.title", defaultValue: "扫描进度")
            : localization.string("manager.scanActivity.log", defaultValue: "扫描记录")
        return Button {
            showsScanLog.toggle()
        } label: {
            HStack(spacing: 5) {
                if snapshot.isRefreshing {
                    ProgressView().accessibilityHidden(true)
                } else {
                    Image(systemName: "clock.arrow.circlepath").accessibilityHidden(true)
                }
                Text(title)
                Image(systemName: "chevron.up").imageScale(.small).accessibilityHidden(true)
            }
            .lineLimit(1)
        }
        .buttonStyle(.borderless)
        .help(title)
        .popover(isPresented: $showsScanLog, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.controlCluster) {
                PluginWorkspaceSectionHeader(title, systemImage: "clock.arrow.circlepath")
                if let target = snapshot.currentScanTarget {
                    Text(target)
                        .font(PluginTypography.detail.font)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(target)
                }
                ScrollViewReader { proxy in
                    let entries = snapshot.scanLogEntries
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(entries.indices, id: \.self) { index in
                                Text(entries[index])
                                    .font(PluginTypography.code.font)
                                    .textSelection(.enabled)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(PluginSettingsTheme.Spacing.controlCluster)
                    }
                    .defaultScrollAnchor(.bottom)
                    .frame(height: 144)
                    .pluginSettingsCardBackground(.recessed)
                    .onChange(of: entries, initial: true) {
                        if let last = entries.indices.last {
                            proxy.scrollTo(last, anchor: .bottom)
                        }
                    }
                }
            }
            .padding(PluginSettingsTheme.Spacing.cardContent)
            .frame(width: 380)
        }
    }
}

private struct LaunchControlToolbarLayout: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrangement(for: proposal.width, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let arrangement = arrangement(for: bounds.width, subviews: subviews)
        for (view, frame) in zip(subviews, arrangement.frames) {
            view.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    private func arrangement(for proposedWidth: CGFloat?, subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        // Measure the search field at its minimum so the toolbar wraps only when needed.
        let search = subviews[0].sizeThatFits(ProposedViewSize(width: 0, height: nil))
        let filters = subviews[1].sizeThatFits(.unspecified)
        let actions = subviews[2].sizeThatFits(.unspecified)
        let preferredWidth = search.width + filters.width + actions.width + 2 * spacing
        let width = proposedWidth ?? preferredWidth
        if width >= preferredWidth {
            let height = max(search.height, filters.height, actions.height)
            return (CGSize(width: width, height: height), [
                CGRect(x: 0, y: (height - search.height) / 2, width: width - filters.width - actions.width - 2 * spacing, height: search.height),
                CGRect(x: width - filters.width - actions.width - spacing, y: (height - filters.height) / 2, width: filters.width, height: filters.height),
                CGRect(x: width - actions.width, y: (height - actions.height) / 2, width: actions.width, height: actions.height),
            ])
        }

        let firstRowHeight = max(search.height, actions.height)
        let filtersWidth = min(width, filters.width)
        let filtersSize = subviews[1].sizeThatFits(ProposedViewSize(width: filtersWidth, height: nil))
        return (CGSize(width: width, height: firstRowHeight + spacing + filtersSize.height), [
            CGRect(x: 0, y: (firstRowHeight - search.height) / 2, width: max(0, width - actions.width - spacing), height: search.height),
            CGRect(x: 0, y: firstRowHeight + spacing, width: filtersWidth, height: filtersSize.height),
            CGRect(x: width - actions.width, y: (firstRowHeight - actions.height) / 2, width: actions.width, height: actions.height),
        ])
    }
}

private struct LaunchControlSearchField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.sendsWholeSearchString = false
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.searchChanged(_:))
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.text = $text
        field.placeholderString = placeholder
        field.setAccessibilityLabel(placeholder)
        if field.stringValue != text {
            field.stringValue = text
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            searchChanged(field)
        }

        @objc func searchChanged(_ field: NSSearchField) {
            if text.wrappedValue != field.stringValue {
                text.wrappedValue = field.stringValue
            }
        }
    }
}

struct LaunchControlOriginIcon: View {
    let origin: LaunchControlOrigin
    let size: CGFloat

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.40, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: size * 0.23))
            .accessibilityHidden(true)
    }

    private var systemImage: String {
        switch origin {
        case .userCreated: "terminal"
        case .thirdParty: "app"
        case .system: "gearshape"
        }
    }

    private var tint: Color {
        switch origin {
        case .userCreated: .accentColor
        case .thirdParty, .system: .secondary
        }
    }
}

struct LaunchControlStatusDot: View {
    let state: LaunchControlState

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 6, height: 6)
            .accessibilityHidden(true)
    }

    private var color: Color {
        switch state {
        case .running: .green
        case .failed: .red
        case .loaded: .blue
        case .disabled, .unloaded, .unknown: .secondary
        }
    }
}

private struct LaunchControlItemRow: View {
    let item: LaunchControlItem
    let showsScope: Bool
    let localization: PluginLocalization
    let onFavoriteToggle: () -> Void

    var body: some View {
        let favoriteTitle = item.isFavorite
            ? localization.string("manager.favorite.removeHelp", defaultValue: "取消关注")
            : localization.string("manager.favorite.addHelp", defaultValue: "关注启动项")
        return HStack(spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            LaunchControlOriginIcon(origin: item.origin, size: PluginSettingsTheme.Size.controlHeight)

            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
                Text(item.label)
                    .font(PluginSettingsTheme.Typography.rowTitle)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(item.label)

                HStack(spacing: 5) {
                    LaunchControlStatusDot(state: item.state)
                    Text(stateDescription)
                    .font(PluginTypography.caption.font)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: onFavoriteToggle) {
                Label(favoriteTitle, systemImage: item.isFavorite ? "star.fill" : "star")
                    .labelStyle(.iconOnly)
                    .font(PluginSettingsTheme.Typography.rowIcon)
                    .foregroundStyle(item.isFavorite ? Color.accentColor : Color.secondary)
                    .frame(width: 22, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help(favoriteTitle)
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
    }

    private var stateDescription: String {
        let state = item.state.title(localization: localization)
        guard showsScope else { return state }
        return localization.format(
            "manager.itemRow.scopeStatus",
            defaultValue: "%@ · %@",
            item.scope.title(localization: localization),
            state
        )
    }
}

struct LaunchControlBackupPreference: View {
    @ObservedObject var controller: LaunchControlController
    let localization: PluginLocalization

    var body: some View {
        Toggle(localization.string("backup.includeNotes", defaultValue: "将备注包含在备份中"), isOn: Binding(
            get: { controller.includesNotesInBackup },
            set: { controller.setIncludesNotesInBackup($0) }
        ))
        .toggleStyle(.switch)
    }
}
