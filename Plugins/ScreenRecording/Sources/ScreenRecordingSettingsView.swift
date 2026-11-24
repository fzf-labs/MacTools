import SwiftUI
import MacToolsPluginKit

/// System Settings layout for Screen Recording preferences. Save and Recording are separate sidebar categories.
struct ScreenRecordingSettingsView: View {
    static let sectionID = "screen-recording-system-settings"

    private enum Destination: Hashable {
        case save
        case recording
    }

    private struct Category: Identifiable {
        let id: Destination
        let title: String
        let icon: String
        let tint: Color
        let keywords: String
    }

    @Environment(\.controlActiveState) private var controlActiveState
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.pluginSettingsSearchTarget) private var searchTarget
    @State private var destination: Destination = .save
    @State private var hovered: Destination?
    @State private var backHistory: [Destination] = []
    @State private var forwardHistory: [Destination] = []
    @State private var query = ""
    @State private var folderPath: String
    @State private var autoZoom: Bool

    private let text: (String, String) -> String
    private let currentFolder: () -> URL
    private let chooseFolder: () -> Void
    private let revealFolder: () -> Void
    private let setAutoZoom: (Bool) -> Void

    init(
        folder: URL,
        autoZoom: Bool,
        text: @escaping (String, String) -> String,
        currentFolder: @escaping () -> URL,
        chooseFolder: @escaping () -> Void,
        revealFolder: @escaping () -> Void,
        setAutoZoom: @escaping (Bool) -> Void
    ) {
        _folderPath = State(initialValue: folder.path)
        _autoZoom = State(initialValue: autoZoom)
        self.text = text
        self.currentFolder = currentFolder
        self.chooseFolder = chooseFolder
        self.revealFolder = revealFolder
        self.setAutoZoom = setAutoZoom
    }

    var body: some View {
        GeometryReader { geometry in
            settingsLayout(titleBarHeight: geometry.safeAreaInsets.top)
        }
        .frame(minWidth: 560, idealWidth: 720, minHeight: 420, idealHeight: 560)
        .onChange(of: searchTarget, initial: true) { _, target in
            guard let target, target.pluginID == "screen-recording" else { return }
            query = ""
            if target.entryID == "recording" || target.entryID == "auto-zoom" {
                navigate(to: .recording)
            } else {
                navigate(to: .save)
            }
        }
    }

    private var categories: [Category] {
        [
            Category(id: .save, title: text("settings.output.title", "保存"), icon: "folder", tint: .gray,
                     keywords: text("settings.folder.title", "保存位置")),
            Category(id: .recording, title: text("settings.recording.title", "录制"), icon: "record.circle", tint: .red,
                     keywords: text("overlay.record.autoZoom", "自动缩放")),
        ]
    }

    private func settingsLayout(titleBarHeight: CGFloat) -> some View {
        let toolbarHeight: CGFloat = 52
        let usesWindowTitleBar = titleBarHeight > 0
        let toolbarExtension = usesWindowTitleBar ? max(0, toolbarHeight - titleBarHeight) : 0
        return HStack(spacing: 0) {
            VStack(spacing: 0) {
                searchField
                    .padding(PluginSettingsTheme.Spacing.rowVertical)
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
                    navigationBar.frame(height: toolbarHeight)
                }
                detail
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
                        navigationBar.frame(height: titleBarHeight + toolbarExtension)
                        Spacer(minLength: 0)
                    }
                    .ignoresSafeArea(.container, edges: .top)
                }
            }
        }
    }

    private var navigationBar: some View {
        HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            HStack(spacing: 0) {
                historyButton("settings.navigation.back", "后退", symbol: "chevron.backward", enabled: !backHistory.isEmpty) {
                    guard let previous = backHistory.popLast() else { return }
                    forwardHistory.append(destination)
                    show(previous)
                }
                Divider().frame(height: 20)
                historyButton("settings.navigation.forward", "前进", symbol: "chevron.forward", enabled: !forwardHistory.isEmpty) {
                    guard let next = forwardHistory.popLast() else { return }
                    backHistory.append(destination)
                    show(next)
                }
            }
            .modifier(RecordingSettingsCapsule())

            Text(categories.first { $0.id == destination }?.title ?? "")
                .font(PluginSettingsTheme.Typography.sectionTitle)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.controlCluster)
    }

    private func historyButton(
        _ key: String,
        _ fallback: String,
        symbol: String,
        enabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(text(key, fallback), systemImage: symbol)
                .frame(width: 36, height: 36)
        }
        .buttonStyle(.borderless)
        .labelStyle(.iconOnly)
        .disabled(!enabled)
    }

    private var searchField: some View {
        let prompt = text("settings.search.prompt", "搜索")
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
                .accessibilityLabel(text("settings.search.clear", "清除搜索"))
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .modifier(RecordingSettingsCapsule())
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(categories.filter { matches($0.title, $0.keywords) }) { category in
                sidebarItem(category)
            }
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.controlCluster)
        .padding(.bottom, PluginSettingsTheme.Spacing.controlCluster)
    }

    private func sidebarItem(_ category: Category) -> some View {
        let isSelected = destination == category.id
        let usesAccent = isSelected && controlActiveState != .inactive
        let background = if usesAccent {
            Color(nsColor: .selectedContentBackgroundColor)
        } else if isSelected {
            Color(nsColor: .unemphasizedSelectedContentBackgroundColor)
        } else if hovered == category.id {
            PluginSettingsTheme.Palette.sidebarHoverBackground
        } else {
            Color.clear
        }
        let selectionText = Color(nsColor: .alternateSelectedControlTextColor)
        return Button {
            navigate(to: category.id)
        } label: {
            HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                settingsIcon(category.icon, tint: category.tint)
                Text(category.title)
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
        .help(category.title)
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
                hovered = category.id
            } else if hovered == category.id {
                hovered = nil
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
            case .save:
                Section {
                    saveFolder
                } footer: {
                    Text(text("record.settings.output", "录像自动保存为 MOV。"))
                }
            case .recording:
                Section {
                    recordingRow
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .padding(.top, PluginSettingsTheme.Spacing.rowVertical)
    }

    private var saveFolder: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: PluginSettingsTheme.Spacing.rowContentControl) {
                folderText
                folderButtons
            }
            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowContentControl) {
                folderText
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    folderButtons
                }
            }
        }
        .settingsDetailRow()
    }

    private var folderText: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
            Text(text("settings.folder.title", "保存位置"))
                .font(PluginSettingsTheme.Typography.rowTitle)
                .lineLimit(1)
            Text(folderPath)
                .font(PluginSettingsTheme.Typography.rowDescription)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help(folderPath)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var folderButtons: some View {
        HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            Button(action: copyFolderPath) {
                Label(text("settings.folder.copy", "复制路径"), systemImage: "doc.on.doc")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help(text("settings.folder.copy", "复制路径"))
            .accessibilityLabel(text("settings.folder.copy", "复制路径"))
            .accessibilityIdentifier("screen-recording.settings.copyFolder")
            Button(text("settings.folder.reveal", "在访达中显示"), action: revealFolder)
                .buttonStyle(.bordered)
                .accessibilityIdentifier("screen-recording.settings.revealFolder")
            Button(text("settings.folder.choose", "选择文件夹…"), action: chooseAndRefresh)
                .buttonStyle(.bordered)
                .accessibilityIdentifier("screen-recording.settings.chooseFolder")
        }
        .controlSize(.small)
        .fixedSize(horizontal: true, vertical: false)
    }

    private var recordingRow: some View {
        HStack(alignment: .center, spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
                Text(text("overlay.record.autoZoom", "自动缩放"))
                    .font(PluginSettingsTheme.Typography.rowTitle)
                    .lineLimit(1)
                Text(text("settings.autoZoom.description", "仅区域和显示器录制可用。点击或滚动时放大该位置，随后恢复全景。"))
                    .font(PluginSettingsTheme.Typography.rowDescription)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Toggle(text("overlay.record.autoZoom", "自动缩放"), isOn: $autoZoom)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .fixedSize()
                .onChange(of: autoZoom) { _, value in setAutoZoom(value) }
        }
        .settingsDetailRow()
    }

    private func copyFolderPath() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(folderPath, forType: .string)
    }

    private func chooseAndRefresh() {
        chooseFolder()
        folderPath = currentFolder().path
    }

    private func navigate(to item: Destination) {
        guard item != destination else { return }
        backHistory.append(destination)
        forwardHistory.removeAll()
        show(item)
    }

    private func show(_ item: Destination) {
        query = ""
        destination = item
    }

    private func matches(_ values: String...) -> Bool {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return search.isEmpty || values.contains { $0.localizedStandardContains(search) }
    }
}

private extension View {
    /// Replaces the grouped form's default insets so title, description, and trailing controls share one row.
    func settingsDetailRow() -> some View {
        listRowInsets(EdgeInsets(
            top: PluginSettingsTheme.Spacing.interactiveRowVertical,
            leading: PluginSettingsTheme.Spacing.rowHorizontal,
            bottom: PluginSettingsTheme.Spacing.interactiveRowVertical,
            trailing: PluginSettingsTheme.Spacing.rowHorizontal
        ))
    }
}

private struct RecordingSettingsCapsule: ViewModifier {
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
