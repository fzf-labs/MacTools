import AppKit
import SwiftUI
import MacToolsPluginKit

struct LauncherRootView: View {
    @ObservedObject var model: LauncherModel
    @Environment(\.accessibilityReduceTransparency) private var reducesTransparency
    @ObservedObject private var localization = PluginRuntimeLocalization.source

    var body: some View {
        Group {
            if let entry = model.aliasEntry {
                LauncherAliasEditor(
                    title: entry.title,
                    initialAlias: model.preferences.personalization.aliases[entry.id] ?? "",
                    onCancel: model.closeAliasEditor,
                    onSave: model.saveAlias
                )
                    .id(entry.id)
            } else {
                searchResults
            }
        }
        .padding(PluginPaletteMetrics.contentPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            PluginPaletteSurface(reducesTransparency: reducesTransparency)
                .clipShape(RoundedRectangle(cornerRadius: PluginPaletteMetrics.surfaceCornerRadius, style: .continuous))
        }
        .environment(\.locale, PluginRuntimeLocalization.locale)
        .environment(\.layoutDirection, StandaloneCommandPaletteRootView.layoutDirection(for: PluginRuntimeLocalization.locale))
    }

    private var searchResults: some View {
        VStack(spacing: PluginPaletteMetrics.contentSpacing) {
            HStack(spacing: PluginPaletteMetrics.searchContentSpacing) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                CommandPaletteSearchField(text: $model.query, placeholder: LauncherText.search,
                    accessibilityLabel: LauncherText.search, accessibilityIdentifier: "mactools.launcher.search", focusRequestID: model.focusRequestID,
                    onCommand: { command in
                        switch command {
                        case let .moveSelection(offset): model.moveSelection(offset)
                        case .submit: model.activate()
                        case .alternateSubmit: model.openActions()
                        case .cancel: model.back()
                        }
                    }, preservesText: { _ in false }, onMarkedTextChange: { model.setSearchComposing($0) },
                    onTrailingRightArrow: { model.openActions() }, onPaste: model.preparePastedQuery)
                if model.isBusy { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, PluginPaletteMetrics.searchHorizontalPadding)
            .frame(height: PluginPaletteMetrics.toolbarControlSize.height)
            .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: PluginPaletteMetrics.searchCornerRadius))
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(model.sections) { section in
                            if !section.title.isEmpty {
                                Text(section.title)
                                    .font(PluginTypography.caption.font)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, PluginPaletteMetrics.rowHorizontalPadding)
                                    .padding(.top, 4)
                                    .accessibilityAddTraits(.isHeader)
                            }
                            ForEach(section.results) { result in
                                LauncherResultRow(model: model, result: result)
                                    .id(result.id)
                            }
                        }
                    }
                }
                .overlay {
                    if model.results.isEmpty {
                        Text(model.query.isEmpty ? LauncherText.emptyHome : LauncherText.noResults)
                            .foregroundStyle(.secondary)
                    }
                }
                .onChange(of: model.selectedID) { _, id in if let id { proxy.scrollTo(id) } }
            }
            if let feedback = model.feedback {
                Text(feedback).font(PluginTypography.caption.font).foregroundStyle(.secondary).textSelection(.enabled)
                if model.canRecoverSettings {
                    Button(LauncherText.openSystemSettings) { model.recoverSystemSettings() }.controlSize(.small)
                } else if case let .action(reference)? = model.selected?.target, model.host.canPresentActionOwner(for: reference) {
                    Button(LauncherText.settings) { model.dismiss(); _ = model.host.presentActionOwner(for: reference) }.controlSize(.small)
                }
            }
        }
    }
}

struct LauncherAliasEditor: View {
    let title: String
    let onCancel: () -> Void
    let onSave: (String) -> Bool
    private let hasSavedAlias: Bool
    @State private var alias: String
    @State private var hasError = false
    @FocusState private var focused: Bool

    init(title: String, initialAlias: String, onCancel: @escaping () -> Void, onSave: @escaping (String) -> Bool) {
        self.title = title
        self.onCancel = onCancel
        self.onSave = onSave
        hasSavedAlias = !initialAlias.isEmpty
        _alias = State(initialValue: initialAlias)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PluginPaletteMetrics.contentSpacing) {
            Label(LauncherText.editAlias, systemImage: "text.cursor")
                .font(PluginSettingsTheme.Typography.sectionTitle)
            Text(title)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField(LauncherText.alias, text: $alias, prompt: Text(LauncherText.alias))
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit(save)
                .onChange(of: alias) { _, _ in hasError = false }
            if hasError {
                Text(LauncherText.aliasConflict)
                    .font(PluginSettingsTheme.Typography.rowDescription)
                    .foregroundStyle(.red)
            }
            HStack {
                if hasSavedAlias {
                    Button(LauncherText.remove) { hasError = !onSave("") }
                }
                Spacer()
                Button(LauncherText.cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(LauncherText.save, action: save)
                    .buttonStyle(.borderedProminent)
            }
            .controlSize(.small)
        }
        .padding(PluginSettingsTheme.Spacing.section)
        .frame(maxWidth: 460)
        .onAppear { focused = true }
    }

    private func save() {
        hasError = !onSave(alias)
    }
}

private struct LauncherApplicationIcon: View {
    let catalog: ApplicationCatalog
    let application: ApplicationCatalogItem
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: "app")
            }
        }
        .task(id: application.id) {
            if let cached = catalog.cachedIcon(for: application) {
                image = cached
                return
            }
            // One uncached icon at a time, with a turn between them, so a click is not
            // stuck behind a burst of NSWorkspace icon lookups.
            await LauncherIconLoads.shared.acquire()
            defer { LauncherIconLoads.shared.release() }
            await Task.yield()
            guard !Task.isCancelled else { return }
            image = catalog.icon(for: application)
        }
    }
}

@MainActor
private final class LauncherIconLoads {
    static let shared = LauncherIconLoads()
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        if !busy {
            busy = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        if waiters.isEmpty {
            busy = false
        } else {
            waiters.removeFirst().resume()
        }
    }
}

private struct LauncherResultRow: View {
    @ObservedObject var model: LauncherModel
    let result: LauncherResult
    @State private var isHovered = false
    private var isSelected: Bool { model.selectedID == result.id }
    private var showsMore: Bool { isHovered || isSelected }
    private var secondaryText: Color { isSelected ? PluginPaletteColors.selectedText : .secondary }
    private var categoryLabel: String {
        result.pluginID != nil && !result.subtitle.isEmpty ? result.subtitle : result.category.title
    }

    var body: some View {
        HStack(spacing: PluginPaletteMetrics.rowContentSpacing) {
            Button {
                model.selectedID = result.id
                model.activate()
            } label: {
                HStack(spacing: PluginPaletteMetrics.rowContentSpacing) {
                    Group {
                        if case let .application(app) = result.target {
                            LauncherApplicationIcon(catalog: model.host.applicationCatalog, application: app)
                        } else { Image(systemName: result.systemImage) }
                    }
                    .frame(width: 28, height: 28).accessibilityHidden(true)
                    Text(result.title).font(PluginTypography.body.font).lineLimit(1)
                    if case .application = result.target, result.subtitle == LauncherText.running {
                        Text(LauncherText.running).font(PluginTypography.caption.font).foregroundStyle(secondaryText)
                    }
                    Spacer(minLength: 4)
                    Text(categoryLabel).font(PluginTypography.caption.font).foregroundStyle(secondaryText).lineLimit(1)
                    if model.preferences.personalization.favorites.contains(result.id) {
                        Image(systemName: "star.fill").foregroundStyle(secondaryText).accessibilityLabel(LauncherText.favorite)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable(false)
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { model.openActions(for: result.id) } label: {
                Image(systemName: "ellipsis").frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable(false)
            .help(LauncherText.moreActions)
            .accessibilityLabel(result.title + ": " + LauncherText.moreActions)
            .opacity(showsMore ? 1 : 0).allowsHitTesting(showsMore).accessibilityHidden(!showsMore)
        }
        .foregroundStyle(isSelected ? PluginPaletteColors.selectedText : Color.primary)
        .pluginPaletteSelectableRow(isSelected: isSelected)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction { model.selectedID = result.id; model.activate() }
        .accessibilityAction(named: Text(LauncherText.moreActions)) { model.openActions(for: result.id) }
        .overlay {
            LauncherResultMenu(model: model, result: result, requested: model.actionsVisible && model.selectedID == result.id)
        }
    }
}
