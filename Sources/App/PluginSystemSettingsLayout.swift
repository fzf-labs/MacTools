import SwiftUI
import MacToolsPluginKit

/// Host-rendered System Settings chrome for a plugin whose preference sections stay declarative.
struct PluginSystemSettingsLayout: View {
    let host: PluginHost
    let item: PluginSettingsPageItem
    var onLeave: (() -> Void)? = nil

    @Environment(\.pluginSettingsSearchTarget) private var searchTarget
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var destinationID: String?
    @State private var backHistory: [String] = []
    @State private var forwardHistory: [String] = []
    @State private var query = ""
    @State private var pendingScrollID: String?

    private var pluginID: String { item.pluginID }
    private var sections: [PluginSettingsSection] { item.preferenceSections }

    var body: some View {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let visibleSections = search.isEmpty ? sections : sections.filter { matches($0, search: search) }
        let selectedSection = visibleSections.first { $0.id == destinationID } ?? visibleSections.first

        GeometryReader { geometry in
            let titleBarHeight = geometry.safeAreaInsets.top
            HStack(spacing: 0) {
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
                        sidebar(visibleSections, selectedID: selectedSection?.id)
                    }
                }
                .padding(.top, titleBarHeight > 0 ? max(0, 52 - titleBarHeight) : 0)
                .frame(width: 220)
                .background {
                    if reduceTransparency {
                        Color(nsColor: .windowBackgroundColor)
                            .ignoresSafeArea(.container, edges: .top)
                    } else {
                        Rectangle().fill(.regularMaterial)
                            .ignoresSafeArea(.container, edges: .top)
                    }
                }

                Divider()
                    .ignoresSafeArea(.container, edges: .top)

                VStack(spacing: 0) {
                    navigationBar(selectedSection)
                        .frame(height: max(52, titleBarHeight))
                    detail(selectedSection)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(PluginSettingsTheme.Palette.fieldBackground)
                .ignoresSafeArea(.container, edges: .top)
            }
        }
        .onAppear {
            if destinationID == nil {
                destinationID = sections.first?.id
            }
        }
        .onChange(of: sections.map(\.id)) { _, ids in
            guard let destinationID, !ids.contains(destinationID) else { return }
            self.destinationID = ids.first
            backHistory.removeAll()
            forwardHistory.removeAll()
        }
        .onChange(of: searchTarget, initial: true) { _, target in
            guard let target, target.pluginID == pluginID else { return }
            query = ""
            guard let id = sectionID(matching: target.entryID) else { return }
            navigate(to: id)
            pendingScrollID = target.scrollID
        }
    }

    private func navigationBar(_ selectedSection: PluginSettingsSection?) -> some View {
        HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            if sections.count > 1 {
                HStack(spacing: 0) {
                    historyButton(
                        AppL10n.settings("navigation.back", defaultValue: "后退"),
                        symbol: "chevron.backward",
                        enabled: !backHistory.isEmpty
                    ) {
                        guard let previous = backHistory.popLast() else { return }
                        forwardHistory.append(currentDestination)
                        show(previous)
                    }
                    Divider().frame(height: 20)
                    historyButton(
                        AppL10n.settings("navigation.forward", defaultValue: "前进"),
                        symbol: "chevron.forward",
                        enabled: !forwardHistory.isEmpty
                    ) {
                        guard let next = forwardHistory.popLast() else { return }
                        backHistory.append(currentDestination)
                        show(next)
                    }
                }
                .modifier(PluginSystemSettingsCapsule())
            }

            if let selectedSection {
                Text(categoryTitle(selectedSection))
                    .font(PluginSettingsTheme.Typography.sectionTitle)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            if let section = selectedSection, section.headerAccessory != nil {
                host.pluginSettingsHeaderAccessoryViewItem(for: pluginID, sectionID: section.id).content
            }
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.controlCluster)
    }

    private var leaveTitle: String {
        let back = AppL10n.settings("secondaryPanel.back", defaultValue: "返回")
        return item.title.isEmpty ? back : "\(back) \(item.title)"
    }

    private var leaveButton: some View {
        PluginSettingsLeaveButton(title: leaveTitle) { onLeave?() }
    }

    private var searchField: some View {
        let prompt = AppL10n.search("search.settings.prompt", defaultValue: "搜索")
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
                .accessibilityLabel(AppL10n.search("search.clear", defaultValue: "清除搜索"))
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .modifier(PluginSystemSettingsCapsule())
    }

    private func sidebar(_ visibleSections: [PluginSettingsSection], selectedID: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(visibleSections) { section in
                PluginSettingsCategoryButton(
                    title: categoryTitle(section),
                    symbol: section.systemImage,
                    isSelected: selectedID == section.id
                ) {
                    navigate(to: section.id)
                }
            }
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.controlCluster)
        .padding(.bottom, PluginSettingsTheme.Spacing.controlCluster)
    }

    private func detail(_ selectedSection: PluginSettingsSection?) -> some View {
        GeometryReader { geometry in
            ScrollViewReader { proxy in
                Group {
                    if let section = selectedSection, section.presentation == .groupedForm, case .custom = section.content {
                        host.pluginSettingsContentViewItem(for: pluginID, sectionID: section.id).content
                    } else {
                        Form {
                            if let section = selectedSection {
                                PluginFormSection(
                                    pluginHost: host,
                                    pluginID: pluginID,
                                    section: section,
                                    layoutWidths: SettingsGroupedFormWidths(
                                        viewportWidth: geometry.size.width,
                                        widthPolicy: .standard
                                    ),
                                    showsSectionHeader: false
                                )
                            }
                        }
                    }
                }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
                .padding(.top, PluginSettingsTheme.Spacing.rowVertical)
                .task(id: pendingScrollID) {
                    guard let pendingScrollID else { return }
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    proxy.scrollTo(pendingScrollID, anchor: .center)
                }
            }
        }
    }

    private var currentDestination: String {
        destinationID ?? sections.first?.id ?? ""
    }

    private func historyButton(
        _ title: String,
        symbol: String,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .frame(width: 36, height: 36)
        }
        .buttonStyle(.borderless)
        .labelStyle(.iconOnly)
        .disabled(!enabled)
        .help(title)
    }

    private func categoryTitle(_ section: PluginSettingsSection) -> String {
        if let title = section.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            return title
        }
        return AppL10n.settings("tab.general", defaultValue: "通用")
    }

    private func navigate(to id: String) {
        query = ""
        guard id != currentDestination else { return }
        backHistory.append(currentDestination)
        forwardHistory.removeAll()
        show(id)
    }

    private func show(_ id: String) {
        query = ""
        destinationID = id
    }

    private func sectionID(matching entryID: String) -> String? {
        sections.first { section in
            if section.id == entryID { return true }
            switch section.content {
            case let .rows(rows):
                return rows.contains { $0.isVisible && $0.id == entryID }
            case let .custom(content):
                return content.embeddedShortcutGroupIDs.contains(entryID)
            case .shortcutGroup:
                return false
            }
        }?.id
    }

    private func matches(_ section: PluginSettingsSection, search: String) -> Bool {
        if categoryTitle(section).localizedStandardContains(search)
            || section.footer?.localizedStandardContains(search) == true {
            return true
        }
        guard case let .rows(rows) = section.content else { return false }
        return rows.contains { row in
            row.isVisible && (
                row.title.localizedStandardContains(search)
                || row.description?.localizedStandardContains(search) == true
                || row.keywords.contains { $0.localizedStandardContains(search) }
            )
        }
    }
}

private struct PluginSettingsCategoryButton: View {
    let title: String
    let symbol: String?
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.controlActiveState) private var controlActiveState
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isHovered = false

    var body: some View {
        let usesAccent = isSelected && controlActiveState != .inactive
        let background = if usesAccent {
            Color(nsColor: .selectedContentBackgroundColor)
        } else if isSelected {
            Color(nsColor: .unemphasizedSelectedContentBackgroundColor)
        } else if isHovered {
            PluginSettingsTheme.Palette.sidebarHoverBackground
        } else {
            Color.clear
        }
        let selectionText = Color(nsColor: .alternateSelectedControlTextColor)
        return Button(action: action) {
            HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                settingsIcon(symbol ?? "gearshape", tint: iconTint(symbol))
                Text(title)
                    .font(PluginSettingsTheme.Typography.rowTitle)
                    .foregroundStyle(usesAccent ? selectionText : Color.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, PluginSettingsTheme.Spacing.controlCluster)
            .frame(height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(title)
        .background(background, in: RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control))
        .overlay {
            if isSelected && contrast == .increased {
                RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control)
                    .strokeBorder(.primary, lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .onHover { isHovered = $0 }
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

    private func iconTint(_ symbol: String?) -> Color {
        switch symbol {
        case "folder.badge.gearshape", "folder", "internaldrive", "macwindow":
            return .gray
        case "clock", "paintbrush", "text.cursor":
            return .orange
        case "network", "shuffle", "app.badge.checkmark":
            return .green
        case "eye.slash", "waveform":
            return .purple
        case "key":
            return .yellow
        default:
            return .blue
        }
    }
}

struct PluginSettingsLeaveButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "chevron.backward")
                .frame(width: 36, height: 36)
        }
        .buttonStyle(.borderless)
        .labelStyle(.iconOnly)
        .help(title)
        .keyboardShortcut(.cancelAction)
    }
}

private struct PluginSystemSettingsCapsule: ViewModifier {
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
