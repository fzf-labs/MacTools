import SwiftUI
import MacToolsPluginKit

enum RightClickSettingsTab: String, CaseIterable, Identifiable {
    case functions, menu
    var id: Self { self }
    var title: String { switch self { case .functions: "Function Settings"; case .menu: "Menu Layout" } }
}

struct RightClickWorkspaceView: View {
    @ObservedObject var session: RightClickSettingsSession
    let localization: PluginLocalization
    @State private var tab = RightClickSettingsTab.functions
    @State private var category = RightClickCategory.create
    @State private var expandedAction: RightClickAction?
    @State private var revealAction: RightClickAction?
    @State private var showsPreview = false
    @State private var previewScenario = "files"

    private typealias Spacing = PluginSettingsTheme.Spacing
    private typealias Typography = PluginSettingsTheme.Typography
    private func text(_ key: String) -> String { localization.string(key, defaultValue: key) }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sectionHeaderContent) {
            toolbar
            if let error = session.error {
                HStack(alignment: .top, spacing: Spacing.rowContentControl) {
                    Label(text(error), systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if session.needsSaveRetry { Button(text("Retry")) { session.saveDraft() } }
                }
                .font(Typography.rowDescription).padding(Spacing.cardContent)
                .pluginSettingsCardBackground(.standard)
            }
            // Keep both native scroll hierarchies mounted so tab changes preserve
            // scroll offsets, expanded editors, menu selections, and preview state.
            ZStack(alignment: .topLeading) {
                functions
                    .opacity(tab == .functions ? 1 : 0)
                    .allowsHitTesting(tab == .functions)
                    .disabled(session.isWorking || tab != .functions)
                    .accessibilityElement(children: .contain)
                    .accessibilityHidden(tab != .functions)
                RightClickMenuLayoutView(session: session, localization: localization, configure: showSettings)
                    .opacity(tab == .menu ? 1 : 0)
                    .allowsHitTesting(tab == .menu)
                    .disabled(session.isWorking || tab != .menu)
                    .accessibilityElement(children: .contain)
                    .accessibilityHidden(tab != .menu)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .buttonStyle(.bordered).controlSize(.small)
        .onChange(of: tab) { _, selected in
            if selected != .menu { showsPreview = false }
        }
    }

    private var toolbar: some View {
        HStack(spacing: Spacing.rowContentControl) {
            Picker("", selection: $tab) {
                ForEach(RightClickSettingsTab.allCases) { Text(text($0.title)).tag($0) }
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
            .accessibilityLabel(text("Function Settings") + ", " + text("Menu Layout"))
            Spacer(minLength: 0)
            if tab == .menu {
                previewControls.disabled(session.isWorking)
            }
            if session.isWorking {
                ProgressView().controlSize(.small).accessibilityLabel(text("Processing files…"))
            }
            Menu {
                Button(text("Import Templates and Icons")) { commands.importPackage() }
                Button(text("Export Templates and Icons")) { commands.exportPackage() }.disabled(session.configuration.resources.isEmpty)
            } label: { Image(systemName: "ellipsis") }
            .menuIndicator(.hidden).fixedSize().accessibilityLabel(text("Templates and Icons Package"))
            .disabled(session.isWorking)
        }
    }

    private var previewControls: some View {
        HStack(spacing: Spacing.rowContentControl) {
            Toggle(text("Show Icons"), isOn: $session.configuration.showIcons)
                .toggleStyle(.switch)
            Button { showsPreview.toggle() } label: {
                Label(text("Preview Menu"), systemImage: "eye")
            }
            .popover(isPresented: $showsPreview, arrowEdge: .bottom) {
                RightClickMenuPreview(session: session, localization: localization, previewScenario: $previewScenario)
                    .frame(width: 320, height: 440)
                    .padding(Spacing.cardContent)
                    .controlSize(.small)
            }
        }
        .fixedSize()
    }

    private var functions: some View {
        RightClickWorkspaceColumns(category: category, localization: localization) {
            navigation
        } detail: {
            RightClickActionSettingsView(session: session, localization: localization, category: category,
                                         expandedAction: $expandedAction, revealAction: $revealAction)
        }
    }

    private var navigation: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.rowTitleDescription) {
                ForEach(RightClickCategory.allCases) { item in
                    RightClickNavigationRow(title: text(item.title), symbol: item.symbol,
                                            selected: category == item) { navigate(item) }
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private var commands: RightClickResourceCommands { .init(session: session, localization: localization) }

    private func navigate(_ category: RightClickCategory) {
        guard self.category != category else { return }
        expandedAction = nil
        revealAction = nil
        self.category = category
    }

    private func showSettings(_ action: RightClickAction) {
        category = action.category
        expandedAction = RightClickResourceEditorKind(action: action) == nil ? nil : action
        revealAction = action
        tab = .functions
    }
}

struct RightClickWorkspaceColumns<Sidebar: View, Detail: View>: View {
    let category: RightClickCategory
    let localization: PluginLocalization
    var showsIcons = true
    @ViewBuilder let sidebar: Sidebar
    @ViewBuilder let detail: Detail

    private typealias Spacing = PluginSettingsTheme.Spacing

    var body: some View {
        GeometryReader { geometry in
            let sidebarWidth = min(200, max(120, geometry.size.width * 0.25))

            VStack(alignment: .leading, spacing: Spacing.sectionHeaderContent) {
                HStack(alignment: .firstTextBaseline, spacing: Spacing.section) {
                    header("Category", symbol: "list.bullet")
                        .frame(width: sidebarWidth, alignment: .leading)
                    header(category.title, symbol: category.symbol)
                }
                .lineLimit(1)
                .frame(minHeight: PluginSettingsTheme.Size.rowIcon)

                HStack(alignment: .top, spacing: Spacing.section) {
                    sidebar.frame(width: sidebarWidth)
                    detail.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
    }

    private func header(_ title: String, symbol: String) -> some View {
        RightClickSectionHeader(title: localization.string(title, defaultValue: title), symbol: symbol, showsIcon: showsIcons)
    }
}
