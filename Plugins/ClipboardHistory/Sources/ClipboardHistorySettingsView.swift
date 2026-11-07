import AppKit
import MacToolsPluginKit
import SwiftUI
import UniformTypeIdentifiers

enum ClipboardHistorySettingsContentSection: Hashable {
    case history
    case snippets
    case exclusions
    case data
}

@MainActor
private final class ClipboardHistorySettingsPresentationModel: ObservableObject {
    struct Snapshot: Equatable {
        var usage: ClipboardHistoryUsage
        var historyItemCount: Int
        var savedItemCount: Int
        var snippetCount: Int
        var historyErrorMessage: String?
        var storageError: ClipboardHistoryStoreError?
        var savedErrorMessage: String?
        var savedFatalErrorMessage: String?
        var isHistoryLoaded: Bool
        var isClearingHistory: Bool
        var isCollectionOperational: Bool
        var canResetUnreadableHistory: Bool
        var isIgnoringNextCopy: Bool
    }

    @Published private(set) var snapshot: Snapshot

    init(
        controller: ClipboardHistoryController,
        savedLibraryController: ClipboardSavedLibraryController
    ) {
        snapshot = Self.makeSnapshot(
            controller: controller,
            savedLibraryController: savedLibraryController
        )
    }

    func refreshHistoryItems(_ items: [ClipboardHistoryItem]) {
        let historyItems = items.filter(\.isInHistory)
        var next = snapshot
        next.usage = ClipboardHistoryUsage(items: historyItems)
        next.historyItemCount = historyItems.count
        next.savedItemCount = items.lazy.filter(\.isSaved).count
        publish(next)
    }

    func refreshHistoryStatus(_ controller: ClipboardHistoryController) {
        var next = snapshot
        next.historyErrorMessage = controller.errorMessage
        next.storageError = controller.storageError
        next.isHistoryLoaded = controller.isLoaded
        next.isClearingHistory = controller.isClearingHistory
        next.isCollectionOperational = controller.isCollectionOperational
        next.canResetUnreadableHistory = controller.canResetUnreadablePersistentHistory
        next.isIgnoringNextCopy = controller.isIgnoringNextCopy
        publish(next)
    }

    func refreshSavedLibrary(_ controller: ClipboardSavedLibraryController) {
        var next = snapshot
        next.snippetCount = controller.items.count
        next.savedErrorMessage = controller.errorMessage
        next.savedFatalErrorMessage = controller.fatalErrorMessage
        publish(next)
    }

    func refreshSavedLibraryItems(_ items: [ClipboardSavedItem]) {
        var next = snapshot
        next.snippetCount = items.count
        publish(next)
    }

    private func publish(_ next: Snapshot) {
        guard next != snapshot else { return }
        snapshot = next
    }

    private static func makeSnapshot(
        controller: ClipboardHistoryController,
        savedLibraryController: ClipboardSavedLibraryController
    ) -> Snapshot {
        let historyItems = controller.items.filter(\.isInHistory)
        return Snapshot(
            usage: ClipboardHistoryUsage(items: historyItems),
            historyItemCount: historyItems.count,
            savedItemCount: controller.items.lazy.filter(\.isSaved).count,
            snippetCount: savedLibraryController.items.count,
            historyErrorMessage: controller.errorMessage,
            storageError: controller.storageError,
            savedErrorMessage: savedLibraryController.errorMessage,
            savedFatalErrorMessage: savedLibraryController.fatalErrorMessage,
            isHistoryLoaded: controller.isLoaded,
            isClearingHistory: controller.isClearingHistory,
            isCollectionOperational: controller.isCollectionOperational,
            canResetUnreadableHistory: controller.canResetUnreadablePersistentHistory,
            isIgnoringNextCopy: controller.isIgnoringNextCopy
        )
    }
}

@MainActor
struct ClipboardHistorySettingsView: View {
    @Environment(\.locale) private var locale
    @Environment(\.layoutDirection) private var layoutDirection
    let controller: ClipboardHistoryController
    let savedLibraryController: ClipboardSavedLibraryController
    @ObservedObject private var settings: ClipboardHistorySettingsStore
    @StateObject private var presentation: ClipboardHistorySettingsPresentationModel
    private let localization: PluginLocalization
    private let settingsContext: PluginSettingsContext?
    private let contentSections: Set<ClipboardHistorySettingsContentSection>
    private let onManageSnippets: (() -> Void)?
    private let backupService: (() -> ClipboardBackupService?)?
    private let onBackupSuspend: () -> Void
    private let onBackupResume: (Bool) -> Void
    @State private var clearRequest: ClipboardHistorySettingsClearRequest?
    @State private var setupDestination: ClipboardHistorySetupDestination?

    init(
        controller: ClipboardHistoryController,
        savedLibraryController: ClipboardSavedLibraryController,
        localization: PluginLocalization,
        settingsContext: PluginSettingsContext? = nil,
        contentSections: Set<ClipboardHistorySettingsContentSection> = [
            .history,
            .snippets,
            .exclusions,
            .data,
        ],
        onManageSnippets: (() -> Void)? = nil,
        backupService: (() -> ClipboardBackupService?)? = nil,
        onBackupSuspend: @escaping () -> Void = {},
        onBackupResume: @escaping (Bool) -> Void = { _ in }
    ) {
        self.controller = controller
        self.savedLibraryController = savedLibraryController
        self.localization = localization
        self.settingsContext = settingsContext
        self.contentSections = contentSections
        self.onManageSnippets = onManageSnippets
        self.backupService = backupService
        self.onBackupSuspend = onBackupSuspend
        self.onBackupResume = onBackupResume
        _settings = ObservedObject(wrappedValue: controller.settings)
        _presentation = StateObject(wrappedValue: ClipboardHistorySettingsPresentationModel(
            controller: controller,
            savedLibraryController: savedLibraryController
        ))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.section) {
            if contentSections.contains(.history) {
                historySection
            }
            if contentSections.contains(.snippets) {
                snippetsSection
            }
            if contentSections.contains(.exclusions) {
                exclusionsSection
            }
            if contentSections.contains(.data) {
                dataSection
            }
        }
        .onReceive(controller.objectWillChange) { _ in
            refreshHistoryStatusAfterPublication()
        }
        .onReceive(controller.itemUpdates) { update in
            presentation.refreshHistoryItems(update.items)
        }
        .onReceive(savedLibraryController.objectWillChange) { _ in
            refreshSavedLibraryAfterPublication()
        }
        .onReceive(savedLibraryController.itemUpdates) { update in
            presentation.refreshSavedLibraryItems(update.items)
        }
        .onAppear {
            guard contentSections.contains(.history),
                  settingsContext != nil,
                  settings.shouldAutomaticallyPresentInitialSetup()
            else {
                return
            }
            setupDestination = .guide
        }
        .sheet(item: $setupDestination) { _ in
            if let settingsContext {
                ClipboardHistorySetupSheet(
                    controller: controller,
                    localization: localization,
                    settingsContext: settingsContext
                )
                .environment(\.locale, locale)
                .environment(\.layoutDirection, layoutDirection)
            }
        }
        .alert(item: $clearRequest) { request in
            switch request {
            case .all:
                Alert(
                    title: Text(localization.string("clear.all.title", defaultValue: "清除全部剪贴板历史？")),
                    message: Text(localization.string(
                        "clear.all.message",
                        defaultValue: "Clears History. Saved clips and snippets are kept. This cannot be undone."
                    ) + "\n\n" + queueRetentionNotice),
                    primaryButton: .destructive(Text(localization.string("settings.data.clearHistory", defaultValue: "Clear History"))) {
                        Task { await controller.clearAllHistory() }
                    },
                    secondaryButton: .cancel(Text(localization.string("common.cancel", defaultValue: "取消")))
                )
            case .savedClips:
                Alert(
                    title: Text(localization.string(
                        "settings.saved.clear.title",
                        defaultValue: "Clear Saved Clips?"
                    )),
                    message: Text(localization.string(
                        "settings.saved.clear.message",
                        defaultValue: "Removes Saved status from clips in History and permanently deletes Saved-only clips. History and snippets are kept. This cannot be undone."
                    ) + "\n\n" + queueRetentionNotice),
                    primaryButton: .destructive(Text(localization.string(
                        "settings.saved.clear.confirm",
                        defaultValue: "Clear Saved Clips"
                    ))) {
                        Task { _ = await controller.clearAllSavedItems() }
                    },
                    secondaryButton: .cancel(Text(localization.string("common.cancel", defaultValue: "取消")))
                )
            case .snippets:
                Alert(
                    title: Text(localization.string(
                        "settings.snippets.clear.title",
                        defaultValue: "Delete All Snippets?"
                    )),
                    message: Text(localization.string(
                        "settings.snippets.clear.message",
                        defaultValue: "Permanently deletes all snippets and their keywords. History and Saved clips are kept. This cannot be undone."
                    ) + "\n\n" + queueRetentionNotice),
                    primaryButton: .destructive(Text(localization.string(
                        "settings.snippets.clear.confirm",
                        defaultValue: "Delete Snippets"
                    ))) {
                        Task { _ = await savedLibraryController.clearAll() }
                    },
                    secondaryButton: .cancel(Text(localization.string("common.cancel", defaultValue: "取消")))
                )
            case .resetUnreadable:
                Alert(
                    title: Text(localization.string(
                        "settings.storage.reset.title",
                        defaultValue: "Delete Unreadable Clipboard Data?"
                    )),
                    message: Text(localization.string(
                        "settings.storage.reset.message",
                        defaultValue: "This deletes the current Clipboard database and its local key. Its History, Saved clips, and snippets cannot be recovered."
                    )),
                    primaryButton: .destructive(Text(localization.string(
                        "settings.storage.reset.confirm",
                        defaultValue: "删除并重新开始"
                    ))) {
                        Task {
                            // Drain snippet reads and writes before the shared database/key reset.
                            // The stores also share a database coordinator, so no queued operation
                            // can recreate the database inside the reset boundary.
                            savedLibraryController.stop()
                            if await controller.resetUnreadablePersistentHistory() {
                                savedLibraryController.reloadAfterExternalDatabaseReset()
                            } else {
                                savedLibraryController.start()
                            }
                        }
                    },
                    secondaryButton: .cancel(Text(localization.string("common.cancel", defaultValue: "取消")))
                )
            }
        }
    }

    private func refreshHistoryStatusAfterPublication() {
        Task { @MainActor in
            await Task.yield()
            presentation.refreshHistoryStatus(controller)
        }
    }

    private func refreshSavedLibraryAfterPublication() {
        Task { @MainActor in
            await Task.yield()
            presentation.refreshSavedLibrary(savedLibraryController)
        }
    }

    private var queueRetentionNotice: String {
        localization.string(
            "queue.explicit.retentionNotice",
            defaultValue: "An active explicit paste queue keeps its encrypted copies until the queue finishes or is canceled."
        )
    }

    private var historySection: some View {
        VStack(spacing: 0) {
            if showsPrivacyOverview {
                privacyAndStorageOverview
                PluginSettingsListDivider()
            }
            collectionSection
            PluginSettingsListDivider()
            clipboardMaintenanceRows
            PluginSettingsListDivider()
            retentionOptions
        }
    }

    private var showsPrivacyOverview: Bool {
        presentation.snapshot.historyErrorMessage != nil || !settings.hasCompletedInitialSetup
    }

    private var privacyAndStorageOverview: some View {
        PluginSettingsItem(
            title: localization.string("settings.privacyOverview.section", defaultValue: "Privacy & Storage"),
            description: localization.string(
                "settings.privacyOverview.summary",
                defaultValue: "Content and its encryption key are stored in Clipboard’s local data folder."
            ),
            systemImage: "lock.shield"
        ) {
            HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
                Text(encryptedStorageStatusTitle)
                    .font(PluginSettingsTheme.Typography.statusBadge)
                    .foregroundStyle(encryptedStorageStatusColor)
                    .fixedSize()
                Button {
                    setupDestination = .guide
                } label: {
                    Text(settings.hasCompletedInitialSetup
                        ? localization.string("setup.show", defaultValue: "Setup Guide")
                        : localization.string("setup.continue", defaultValue: "Continue Setup"))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .disabled(settingsContext == nil)
            }
        }
        .pluginSettingsListRowPadding(interactive: true)
    }

    private var snippetsSection: some View {
        VStack(spacing: 0) {
            if let errorMessage = presentation.snapshot.savedFatalErrorMessage
                ?? presentation.snapshot.savedErrorMessage {
                VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(PluginSettingsTheme.Typography.rowDescription)
                        .foregroundStyle(.red)
                    Text(localization.string(
                        "settings.snippets.description",
                        defaultValue: "Reusable editable templates with optional keywords, tags, and paste-time variables."
                    ))
                        .font(PluginSettingsTheme.Typography.rowDescription)
                        .foregroundStyle(.secondary)
                    HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
                        Button(localization.string(
                            "settings.storage.retry",
                            defaultValue: "Retry"
                        )) {
                            savedLibraryController.retryLoading()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        if presentation.snapshot.savedFatalErrorMessage != nil {
                            Button(localization.string(
                                "settings.snippets.clear",
                                defaultValue: "Delete Snippets"
                            ) + "…", role: .destructive) {
                                clearRequest = .snippets
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .pluginSettingsListRowPadding(interactive: true)
                PluginSettingsListDivider()
            }

            PluginSettingsItem(
                title: localization.string("settings.snippets.library.title", defaultValue: "Snippet Library"),
                description: localization.format(
                    "settings.snippets.count", defaultValue: "%d snippets", presentation.snapshot.snippetCount
                ),
                systemImage: "text.quote"
            ) {
                Button(localization.string("settings.snippets.manage", defaultValue: "Manage Snippets")) {
                    onManageSnippets?()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(onManageSnippets == nil)
            }
            .pluginSettingsListRowPadding(interactive: true)

            PluginSettingsListDivider()
            PluginSettingsItem(
                title: localization.string("settings.saved.expansion.title", defaultValue: "Expand Snippet Keywords"),
                description: localization.string(
                    "settings.saved.expansion.description",
                    defaultValue: "Replace a snippet keyword as you type. Secure text fields are ignored."
                ),
                systemImage: "text.cursor"
            ) {
                HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
                    Text(keywordExpansionStatusTitle)
                        .font(PluginSettingsTheme.Typography.statusBadge)
                        .foregroundStyle(keywordExpansionStatusColor)
                        .fixedSize()
                    if settings.keywordExpansionStatus == .accessibilityRequired {
                        Button(localization.string("settings.saved.expansion.allowAccess", defaultValue: "Allow Access")) {
                            _ = ClipboardHistoryAccessibilityCheck.requestTrust(prompt: true)
                            settings.refreshKeywordExpansion()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    ClipboardSettingsSwitch(
                        accessibilityLabel: localization.string("settings.saved.expansion.title", defaultValue: "Expand Snippet Keywords"),
                        isOn: $settings.isKeywordExpansionEnabled
                    )
                }
            }
            .pluginSettingsListRowPadding(interactive: true)
            if let diagnostic = keywordExpansionDiagnosticTitle {
                Text(diagnostic)
                    .font(PluginSettingsTheme.Typography.rowDescription)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .pluginSettingsListRowPadding()
            }
            PluginSettingsListDivider()
            settingPickerRow(
                title: localization.string("settings.snippets.expandedLimit.title", defaultValue: "Expanded Text Limit"),
                description: localization.string("settings.snippets.expandedLimit.description", defaultValue: "Limits the final text after variables expand. Oversized output is rejected."),
                systemImage: "textformat.size",
                selection: $settings.maximumExpandedTextByteCount
            ) {
                ForEach(ClipboardHistorySettingsStore.allowedExpandedTextByteCounts, id: \.self) { count in
                    Text(byteCountTitle(count)).tag(count)
                }
            }
        }
    }

    private var keywordExpansionStatusTitle: String {
        switch settings.keywordExpansionStatus {
        case .off:
            localization.string("settings.saved.expansion.status.off", defaultValue: "Off")
        case .noKeywords:
            localization.string("settings.saved.expansion.status.noKeywords", defaultValue: "No Keywords")
        case .accessibilityRequired:
            localization.string("permission.accessibility.title", defaultValue: "Permission Needed")
        case .ready:
            localization.string("settings.saved.expansion.status.listening", defaultValue: "Listening")
        case .unavailable:
            localization.string("settings.saved.expansion.status.unavailable", defaultValue: "Unavailable")
        }
    }

    private var keywordExpansionStatusColor: Color {
        switch settings.keywordExpansionStatus {
        case .ready: .green
        case .accessibilityRequired, .unavailable: .orange
        case .off, .noKeywords: .secondary
        }
    }

    private var keywordExpansionDiagnosticTitle: String? {
        guard settings.isKeywordExpansionEnabled else { return nil }
        switch settings.keywordExpansionDiagnostic {
        case .listening:
            return localization.string("settings.expansion.listening", defaultValue: "Waiting for typing in another app.")
        case .receivingTyping:
            return localization.string("settings.expansion.receiving", defaultValue: "Listening for a configured keyword.")
        case .expanded:
            return localization.string("settings.expansion.expanded", defaultValue: "Last keyword expanded successfully.")
        case .unsupportedEditor:
            return localization.string("settings.expansion.unsupported", defaultValue: "This field does not expose a supported, non-secure text editor. Paste the snippet from Clipboard instead.")
        case .focusUnavailable:
            return localization.string("settings.expansion.focusUnavailable", defaultValue: "The focused editor could not be reached. Try typing the keyword again.")
        case .focusOwnershipUnverified:
            return localization.string("settings.expansion.focusOwnershipUnverified", defaultValue: "The focused editor was found, but its app window could not be verified. Paste the snippet from Clipboard instead.")
        case .selectionUnavailable:
            return localization.string("settings.expansion.selection", defaultValue: "This editor does not expose its text selection. Paste the snippet from Clipboard instead.")
        case .contextChanged:
            return localization.string("settings.expansion.contextChanged", defaultValue: "The text or cursor changed before expansion; nothing was replaced.")
        case .templateUnavailable:
            return localization.string("settings.expansion.templateUnavailable", defaultValue: "The snippet is not ready. Retry after it finishes loading.")
        case .replacementUnavailable:
            return localization.string("settings.expansion.replacementUnavailable", defaultValue: "This editor did not allow text replacement. Paste the snippet from Clipboard instead.")
        case nil:
            return nil
        }
    }

    private var collectionSection: some View {
        PluginSettingsItem(
            title: localization.string("settings.collection.toggleTitle", defaultValue: "Enable Clipboard History"),
            description: collectionDescription,
            systemImage: "clipboard"
        ) {
            ClipboardSettingsSwitch(
                accessibilityLabel: localization.string("settings.collection.toggle", defaultValue: "Enable Clipboard History"),
                isOn: Binding(
                    get: { !settings.isPaused && presentation.snapshot.isCollectionOperational },
                    set: { isEnabled in
                        guard presentation.snapshot.isCollectionOperational else { return }
                        settings.setPaused(!isEnabled)
                    }
                )
            )
            .disabled(!presentation.snapshot.isCollectionOperational)
        }
        .pluginSettingsListRowPadding(interactive: true)
    }

    private var clipboardMaintenanceRows: some View {
        VStack(spacing: 0) {
            PluginSettingsItem(
                title: localization.string("action.clearCurrent.title", defaultValue: "Clear Current Clipboard"),
                description: localization.string(
                    "action.clearCurrent.description",
                    defaultValue: "Clear the current clipboard contents. History and Saved items are kept."
                ),
                systemImage: "clipboard"
            ) {
                Button(localization.string("common.clear", defaultValue: "Clear")) {
                    controller.clearCurrentClipboard()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .pluginSettingsListRowPadding(interactive: true)
            PluginSettingsListDivider()
            PluginSettingsItem(
                title: localization.string("shortcut.ignoreNext.title", defaultValue: "Ignore Next Copy"),
                description: localization.string(
                    "shortcut.ignoreNext.description",
                    defaultValue: "The next clipboard change won’t be read or saved and will cancel automatically after 15 seconds."
                ),
                systemImage: "eye.slash"
            ) {
                Button(
                    presentation.snapshot.isIgnoringNextCopy
                        ? localization.string("panel.action.cancelIgnore", defaultValue: "Cancel Ignore Next Copy")
                        : localization.string("shortcut.ignoreNext.title", defaultValue: "Ignore Next Copy")
                ) {
                    if controller.isIgnoringNextCopy {
                        controller.cancelNextCaptureSuppression()
                    } else {
                        _ = controller.ignoreNextCopy()
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!controller.canSuppressNextCapture && !controller.isIgnoringNextCopy)
            }
            .pluginSettingsListRowPadding(interactive: true)
        }
    }

    private var collectionDescription: String {
        if let errorMessage = presentation.snapshot.historyErrorMessage {
            return errorMessage
        }
        if !presentation.snapshot.isHistoryLoaded {
            return localization.string(
                "settings.collection.loadingDescription",
                defaultValue: "正在准备本机加密存储…"
            )
        }
        if presentation.snapshot.isClearingHistory {
            return localization.string(
                "settings.collection.clearingDescription",
                defaultValue: "正在安全清除加密历史…"
            )
        }
        if settings.isPaused {
            return localization.string(
                "settings.collection.pausedDescription",
                defaultValue: "Recording is paused. Existing history is kept."
            )
        }
        return localization.string(
            "settings.collection.activeDescription",
            defaultValue: "Automatically save copied content to find and paste it later."
        )
    }

    private var encryptedStorageStatusTitle: String {
        if presentation.snapshot.historyErrorMessage != nil {
            return localization.string("settings.storage.status.attention", defaultValue: "需要处理")
        }
        if presentation.snapshot.isHistoryLoaded {
            return localization.string("settings.storage.status.ready", defaultValue: "已就绪")
        }
        return localization.string("settings.storage.status.preparing", defaultValue: "准备中")
    }

    private var encryptedStorageStatusColor: Color {
        if presentation.snapshot.historyErrorMessage != nil {
            return .orange
        }
        return presentation.snapshot.isHistoryLoaded ? .green : .secondary
    }



    private var storageRecoveryDescription: String? {
        switch presentation.snapshot.storageError {
        case .missingEncryptionKey, .invalidEncryptionKey:
            localization.string(
                "settings.storage.recovery.missingKey",
                defaultValue: "现有数据库只有使用原来的加密密钥才能读取。请先尝试恢复该密钥；确认无法恢复后，才能删除无法读取的历史并重新开始。"
            )
        case .invalidEnvelope, .authenticationFailed, .historyTooLarge:
            localization.string(
                "settings.storage.recovery.unreadable",
                defaultValue: "原始加密数据已保留。请先重试；确认不再需要恢复时再删除它。"
            )
        case .insufficientDiskSpace, .unavailableStorage:
            localization.string(
                "settings.storage.recovery.unavailable",
                defaultValue: "解决本机存储问题后重试。问题解决前，剪贴板历史不会继续收集。"
            )
        case nil:
            nil
        }
    }

    private var retentionOptions: some View {
        VStack(spacing: 0) {
            settingPickerRow(
                title: localization.string("settings.retention.maximum.title", defaultValue: "最多保留"),
                description: localization.string(
                    "settings.retention.maximum.description",
                    defaultValue: "达到条数上限时，会自动移除最早的历史记录。已存项目不受影响。"
                ),
                selection: $settings.maximumItemCount
            ) {
                ForEach(ClipboardHistorySettingsStore.allowedItemCounts, id: \.self) { count in
                    Text(localization.format(
                        "settings.retention.itemCount",
                        defaultValue: "%d 条",
                        count
                    ))
                    .tag(count)
                }
            }
            PluginSettingsListDivider()
            settingPickerRow(
                title: localization.string("settings.retention.expiration.title", defaultValue: "闲置过期时间"),
                description: localization.string(
                    "settings.retention.expiration.description",
                    defaultValue: "按最后使用时间计算；未使用过的记录按添加时间计算。"
                ),
                selection: $settings.expiration
            ) {
                ForEach(ClipboardHistoryExpiration.allCases) { expiration in
                    Text(expirationTitle(expiration)).tag(expiration)
                }
            }
        }
    }

    private var exclusionsSection: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button {
                    chooseExcludedApplications()
                } label: {
                    Label(localization.string("common.add", defaultValue: "添加"), systemImage: "plus")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .pluginSettingsListRowPadding(interactive: true)

            PluginSettingsListDivider()

            if settings.excludedApplications.isEmpty {
                Text(localization.string("settings.exclusions.empty", defaultValue: "未排除任何应用"))
                    .font(PluginSettingsTheme.Typography.rowDescription)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .pluginSettingsListRowPadding()
            } else {
                ForEach(Array(settings.excludedApplications.enumerated()), id: \.element.id) { index, app in
                    let localizedAppName = displayName(for: app)
                    PluginSettingsItem(title: localizedAppName, systemImage: "app") {
                        Button {
                            settings.removeExcludedApplication(bundleIdentifier: app.bundleIdentifier)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help(localization.string("common.remove", defaultValue: "移除"))
                        .accessibilityLabel(localization.format(
                            "settings.exclusions.removeAccessibility",
                            defaultValue: "移除 %@",
                            localizedAppName
                        ))
                    }
                    .help(app.bundleIdentifier)
                    .pluginSettingsListRowPadding(interactive: true)
                    if index < settings.excludedApplications.count - 1 {
                        PluginSettingsListDivider()
                    }
                }
            }

            Text(localization.string(
                "settings.exclusions.footnote",
                defaultValue: "排除依据是复制发生时观察到的前台应用，不能替代密码管理器或安全输入保护。"
            ))
                .font(PluginSettingsTheme.Typography.rowDescription)
                .foregroundStyle(.secondary)
                .pluginSettingsListRowPadding()
        }
    }

    private var dataSection: some View {
        VStack(spacing: 0) {
            clearDataRow(
                title: localization.string("settings.data.saved.title", defaultValue: "Saved Clips"),
                description: localization.string("settings.data.clearSaved.summary", defaultValue: "Clear saved clips and keep history."),
                systemImage: "bookmark",
                request: .savedClips,
                disabled: presentation.snapshot.historyErrorMessage != nil
                    || presentation.snapshot.savedItemCount == 0
                    || presentation.snapshot.isClearingHistory
            )
            if let backupService {
                PluginSettingsListDivider()
                ClipboardBackupRegion(
                    localization: localization,
                    controller: controller,
                    makeService: backupService,
                    suspend: onBackupSuspend,
                    resume: onBackupResume,
                    provisionalSavedMetadata: { [:] }
                )
            }
            if let errorMessage = presentation.snapshot.historyErrorMessage {
                PluginSettingsListDivider()
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(PluginSettingsTheme.Typography.rowDescription)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .pluginSettingsListRowPadding()

                if let recoveryDescription = storageRecoveryDescription {
                    Text(recoveryDescription)
                        .font(PluginSettingsTheme.Typography.rowDescription)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .pluginSettingsListRowPadding()
                }

                HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
                    Button(localization.string("settings.storage.retry", defaultValue: "重试")) {
                        controller.retryStorageAccess()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    if presentation.snapshot.canResetUnreadableHistory {
                        Button(localization.string(
                            "settings.storage.resetUnreadable",
                            defaultValue: "Delete Unreadable Clipboard Data…"
                        ), role: .destructive) {
                            clearRequest = .resetUnreadable
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Spacer()
                }
                .pluginSettingsListRowPadding(interactive: true)
            }
        }
    }

    private func clearDataRow(
        title: String, description: String, systemImage: String,
        request: ClipboardHistorySettingsClearRequest, disabled: Bool
    ) -> some View {
        PluginSettingsItem(title: title, description: description, systemImage: systemImage) {
            Button(role: .destructive) {
                clearRequest = request
            } label: {
                Text(localization.string("common.clear", defaultValue: "Clear") + "…")
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: 64)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
            .accessibilityLabel(title + " · " + localization.string("common.clear", defaultValue: "Clear"))
            .disabled(disabled)
        }
        .pluginSettingsListRowPadding(interactive: true)
    }

    private func displayName(for application: ClipboardExcludedApplication) -> String {
        let installedLocalizedName: String? = if let applicationURL = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: application.bundleIdentifier
        ),
           let applicationBundle = Bundle(url: applicationURL),
           let localizedName = (applicationBundle.object(forInfoDictionaryKey: "CFBundleDisplayName")
               ?? applicationBundle.object(forInfoDictionaryKey: "CFBundleName")) as? String,
           !localizedName.isEmpty {
            localizedName
        } else {
            nil
        }
        return ClipboardExcludedApplicationDisplayName.resolve(
            application: application,
            installedLocalizedName: installedLocalizedName
        ) { key in
            switch key {
            case "excludedApplication.passwords":
                localization.string("excludedApplication.passwords", defaultValue: "密码")
            case "excludedApplication.keychainAccess":
                localization.string("excludedApplication.keychainAccess", defaultValue: "钥匙串访问")
            default:
                nil
            }
        }
    }

    private func settingPickerRow<Selection: Hashable, Content: View>(
        title: String,
        description: String,
        systemImage: String = "slider.horizontal.3",
        selection: Binding<Selection>,
        @ViewBuilder content: () -> Content
    ) -> some View {
        PluginSettingsItem(title: title, description: description, systemImage: systemImage) {
            Picker(title, selection: selection, content: content)
                .labelsHidden()
                .pickerStyle(.menu)
                .monospacedDigit()
                .frame(minWidth: 120, idealWidth: 160, maxWidth: 180, alignment: .trailing)
        }
        .pluginSettingsListRowPadding(interactive: true)
    }

    private func chooseExcludedApplications() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        PluginPresentationSafety.prepareForWindowOrdering()
        guard panel.runModal() == .OK else { return }

        let applications = panel.urls.compactMap { url -> ClipboardExcludedApplication? in
            guard let bundle = Bundle(url: url),
                  let identifier = bundle.bundleIdentifier,
                  !identifier.isEmpty else {
                return nil
            }
            let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
                ?? url.deletingPathExtension().lastPathComponent
            return ClipboardExcludedApplication(bundleIdentifier: identifier, name: name)
        }
        settings.addExcludedApplications(applications)
    }

    private func expirationTitle(_ expiration: ClipboardHistoryExpiration) -> String {
        switch expiration {
        case .never: localization.string("settings.retention.expiration.never", defaultValue: "永不")
        case .oneDay: localization.string("settings.retention.expiration.oneDay", defaultValue: "1 天")
        case .sevenDays: localization.string("settings.retention.expiration.sevenDays", defaultValue: "7 天")
        case .thirtyDays: localization.string("settings.retention.expiration.thirtyDays", defaultValue: "30 天")
        case .ninetyDays: localization.string("settings.retention.expiration.ninetyDays", defaultValue: "90 天")
        }
    }

    private func byteCountTitle(_ byteCount: Int) -> String {
        if byteCount >= 1_024 * 1_024 * 1_024 {
            return localization.format(
                "settings.retention.byteCount.gigabytes",
                defaultValue: "%d GB",
                byteCount / (1_024 * 1_024 * 1_024)
            )
        }
        return byteCount >= 1_024 * 1_024
            ? localization.format(
                "settings.retention.byteCount.megabytes",
                defaultValue: "%d MB",
                byteCount / (1_024 * 1_024)
            )
            : localization.format(
                "settings.retention.byteCount.kilobytes",
                defaultValue: "%d KB",
                byteCount / 1_024
            )
    }
}

private enum ClipboardHistorySettingsClearRequest: String, Identifiable {
    case all
    case savedClips
    case snippets
    case resetUnreadable

    var id: String { rawValue }
}

private struct ClipboardSettingsSwitch: NSViewRepresentable {
    @Environment(\.isEnabled) private var isEnabled
    let accessibilityLabel: String
    @Binding var isOn: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(isOn: $isOn)
    }

    func makeNSView(context: Context) -> ClipboardAccessibleSwitch {
        let control = ClipboardAccessibleSwitch()
        control.controlSize = .small
        control.isEnabled = isEnabled
        control.target = context.coordinator
        control.action = #selector(Coordinator.didToggle(_:))
        control.setAccessibilityLabel(accessibilityLabel)
        control.state = isOn ? .on : .off
        return control
    }

    func updateNSView(_ control: ClipboardAccessibleSwitch, context: Context) {
        context.coordinator.isOn = $isOn
        control.isEnabled = isEnabled
        control.setAccessibilityLabel(accessibilityLabel)
        control.state = isOn ? .on : .off
    }

    @MainActor
    final class Coordinator: NSObject {
        var isOn: Binding<Bool>

        init(isOn: Binding<Bool>) {
            self.isOn = isOn
        }

        @objc func didToggle(_ sender: NSSwitch) {
            isOn.wrappedValue = sender.state == .on
        }
    }
}

private final class ClipboardAccessibleSwitch: NSSwitch {
    override func accessibilityPerformPress() -> Bool {
        performClick(nil)
        return true
    }
}
