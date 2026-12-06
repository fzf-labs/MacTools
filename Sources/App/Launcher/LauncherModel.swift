import AppKit
import Combine
import Foundation
import OSLog
import MacToolsPluginKit

struct LauncherItemAction: Identifiable {
    let id: String
    let title: String
    let systemImage: String
    init(id: String, title: String, systemImage: String = "return") {
        self.id = id; self.title = title; self.systemImage = systemImage
    }
}

struct LauncherResult: Identifiable {
    enum Target {
        case action(ActionReference)
        case content(ActionReference, text: String)
        case input(ActionInputItem)
        case application(ApplicationCatalogItem)
        case systemSetting(LauncherSystemSetting)
        case workspace(String)
        case pluginPreferences(String)
    }
    let id: String
    let title: String
    let subtitle: String
    let systemImage: String
    let keywords: [String]
    let category: LauncherCategory
    let pluginID: String?
    let target: Target
    var alternateSearchTitles: [String] {
        if case let .application(app) = target { return app.alternateNames }
        return []
    }
    var actions: [LauncherItemAction] {
        if case .application = target {
            return [.init(id: "open", title: LauncherText.open), .init(id: "reveal", title: LauncherText.reveal), .init(id: "copyPath", title: LauncherText.copyPath)]
        }
        if case .action = target { return [.init(id: "run", title: LauncherText.run)] }
        if case .content = target { return [.init(id: "run", title: LauncherText.run)] }
        return [.init(id: "run", title: LauncherText.open)]
    }
}

@MainActor
final class LauncherModel: ObservableObject {
    private struct RankedResult {
        let result: LauncherResult
        let tier: Int
        let favoritePosition: Int?
        let usage: LauncherPreferences.Usage?
    }

    @Published private(set) var focusRequestID: UInt = 0
    @Published var query = "" {
        didSet {
            guard query != oldValue, !isComposing else { return }
            if query != pastedQuery?.display { pastedQuery = nil }
            rank(resetSelection: true)
            scheduleContentMatch()
        }
    }
    @Published private(set) var results: [LauncherResult] = []
    @Published var selectedID: String?
    @Published var feedback: String?
    @Published var canRecoverSettings = false
    @Published var isBusy = false
    @Published var actionsVisible = false
    @Published private(set) var aliasEntry: LauncherResult?
    private(set) var actionsGeneration: UInt = 0
    private var actionsTargetID: String?
    @Published var isSuspended = false
    let preferences: LauncherPreferences
    let host: PluginHost
    private var openingTask: Task<Void, Never>?
    private var lifetime = UUID()
    private var isPresented = false
    private var isComposing = false
    private var catalogDirty = true
    private var catalogCache: [LauncherResult]?
    private var rankGeneration: UInt = 0
    private var rankTask: Task<Void, Never>?
    private var contentMatchGeneration: UInt = 0
    private var contentMatchTask: Task<Void, Never>?
    private var contentMatchCache: (query: String, reference: ActionReference?)?
    private var pastedQuery: (display: String, text: String)?
    private var pendingResetSelection = false
    private var profiles: [String: LauncherSearchProfile] = [:]
    private var subscriptions: Set<AnyCancellable> = []
    private let settings: () -> [LauncherSystemSetting]
    var dismiss: () -> Void = {}
    var hideForHandoff: () -> Void = {}
    var showSettings: () -> Void = {}
    var onCompletion: (() -> Void)?
    var onActionsClosed: ((Bool) -> Void)?

    init(host: PluginHost, defaults: UserDefaults = .standard,
         systemSettings: (() -> [LauncherSystemSetting])? = nil) {
        self.host = host
        self.settings = systemSettings ?? { [weak host] in host?.systemSettingsCatalog.items ?? [] }
        preferences = LauncherPreferences(defaults: defaults)
        preferences.onPersistentChange = { [weak host] in host?.preferencesBackupChangeReporter.didPersist(.application) }
        LauncherCatalogSnapshot.pluginChanges(in: host).sink { [weak self] in
            Task { @MainActor [weak self] in self?.noteCatalogDirty() }
        }.store(in: &subscriptions)
        host.applicationCatalog.$items.dropFirst().sink { [weak self] _ in
            Task { @MainActor [weak self] in self?.noteCatalogDirty() }
        }.store(in: &subscriptions)
        host.systemSettingsCatalog.$items.dropFirst().sink { [weak self] _ in
            Task { @MainActor [weak self] in self?.noteCatalogDirty() }
        }.store(in: &subscriptions)
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspace.publisher(for: name).sink { [weak self] _ in
                Task { @MainActor [weak self] in self?.noteCatalogDirty() }
            }.store(in: &subscriptions)
        }
        NotificationCenter.default.publisher(for: .launcherPreferencesChanged).sink { [weak self] _ in
            Task { @MainActor [weak self] in self?.scheduleRank() }
        }.store(in: &subscriptions)
        PluginRuntimeLocalization.source.$revision.dropFirst().sink { [weak self] _ in
            Task { @MainActor [weak self] in self?.noteCatalogDirty() }
        }.store(in: &subscriptions)
    }
    var selected: LauncherResult? { results.first { $0.id == selectedID } }
    var sections: [LauncherResultsSection] {
        guard query.isEmpty else { return [.init(id: 0, title: "", results: results)] }
        let favoriteIDs = Set(preferences.personalization.favorites)
        return [.init(id: 0, title: LauncherText.favorite, results: results.filter { favoriteIDs.contains($0.id) }),
                .init(id: 1, title: LauncherText.recent, results: results.filter { !favoriteIDs.contains($0.id) })].filter { !$0.results.isEmpty }
    }
    /// A clean snapshot ranks before the panel appears. A stale snapshot is shown immediately and
    /// replaced on the next turn. The first snapshot waits until the panel has been drawn.
    func present(deferColdRanking: Bool = false) {
        AppLog.launcher.debug("Presenting launcher")
        let hadSnapshot = catalogCache != nil
        let needsRebuild = catalogDirty || !hadSnapshot
        reset()
        isPresented = true
        focusRequestID &+= 1
        host.captureCurrentFocusedWindowTarget()
        host.launcherSystemActions.captureTarget()
        let disabled = preferences.personalization.disabledSources
        if !disabled.contains(LauncherCategory.applications.rawValue) { host.applicationCatalog.loadIfNeeded() }
        if !disabled.contains(LauncherCategory.systemSettings.rawValue) { host.systemSettingsCatalog.refresh() }
        host.refreshLauncherProviderIfNeeded("apple-shortcuts")
        if !deferColdRanking || !needsRebuild {
            rank(resetSelection: true)
        } else if hadSnapshot {
            catalogDirty = false
            rank(resetSelection: true)
            catalogDirty = true
            scheduleRank()
        } else {
            scheduleRank(resetSelection: true)
        }
    }
    func setSearchComposing(_ composing: Bool) {
        let ended = isComposing && !composing
        isComposing = composing
        if composing {
            contentMatchTask?.cancel()
            contentMatchTask = nil
            contentMatchGeneration &+= 1
        }
        guard ended, isPresented else { return }
        if query != pastedQuery?.display { pastedQuery = nil }
        rank(resetSelection: true)
        scheduleContentMatch()
    }
    func reset() {
        contentMatchGeneration &+= 1
        contentMatchTask?.cancel()
        contentMatchTask = nil
        contentMatchCache = nil
        pastedQuery = nil
        isPresented = false
        isComposing = false
        rankGeneration &+= 1
        rankTask?.cancel()
        rankTask = nil
        pendingResetSelection = false
        lifetime = UUID()
        actionsGeneration &+= 1
        actionsTargetID = nil
        openingTask?.cancel(); openingTask = nil
        query = ""; results = []; selectedID = nil; feedback = nil
        aliasEntry = nil
        isBusy = false; actionsVisible = false; isSuspended = false; canRecoverSettings = false
    }
    @discardableResult
    func openActions(for id: String? = nil) -> Bool {
        guard !isBusy, isPresented, aliasEntry == nil else { return false }
        if let id { guard results.contains(where: { $0.id == id }) else { return false }; selectedID = id }
        guard selected != nil else { return false }
        if !actionsVisible || actionsTargetID != selectedID { actionsGeneration &+= 1 }
        actionsTargetID = selectedID
        actionsVisible = true
        return true
    }
    func finishActions(generation: UInt, targetID: String, action: String?, restoringFocus: Bool) {
        guard generation == actionsGeneration else { return }
        actionsVisible = false
        isSuspended = false
        if action == "settings" { showSettings(); return }
        if let action, let entry = results.first(where: { $0.id == targetID }) {
            selectedID = targetID
            switch action {
            case "favorite":
                favorite()
            case "edit-alias":
                aliasEntry = entry
            case "hide-result":
                preferences.setHidden(true, for: entry.id, title: entry.title)
                rebuild()
            default:
                activate(actionID: action)
            }
        }
        guard isPresented, !isBusy else { return }
        onActionsClosed?(restoringFocus || action == "favorite")
        focusSearch()
    }

    func saveAlias(_ alias: String) -> Bool {
        guard let entry = aliasEntry,
              preferences.setAlias(alias, for: entry.id, title: entry.title) else { return false }
        closeAliasEditor()
        return true
    }

    func closeAliasEditor() {
        aliasEntry = nil
        focusSearch()
    }

    func focusSearch() {
        guard isPresented, !isBusy, aliasEntry == nil else { return }
        focusRequestID &+= 1
    }
    func back() {
        if aliasEntry != nil { closeAliasEditor() }
        else if actionsVisible { actionsVisible = false }
        else { dismiss() }
    }

    func moveSelection(_ offset: Int) {
        guard !results.isEmpty else { return }
        let index = results.firstIndex { $0.id == selectedID } ?? 0
        selectedID = results[min(max(index + offset, 0), results.count - 1)].id
    }
    func quickSelect(_ number: Int) {
        guard aliasEntry == nil, results.indices.contains(number - 1) else { return }
        selectedID = results[number - 1].id
        activate()
    }
    /// Includes hidden categories/items so Settings can restore them. Business configuration never enters this inventory.
    func catalogResults() -> [LauncherResult] {
        if !catalogDirty, let catalogCache { return catalogCache }
        let built = LauncherCatalogSnapshot.make(host: host, settings: settings)
        if !profiles.isEmpty, let catalogCache {
            let previous = Dictionary(uniqueKeysWithValues: catalogCache.map { ($0.id, $0) })
            profiles = Dictionary(uniqueKeysWithValues: built.compactMap { result in
                guard let profile = profiles[result.id], let old = previous[result.id],
                      old.title == result.title, old.keywords == result.keywords,
                      old.alternateSearchTitles == result.alternateSearchTitles else { return nil }
                return (result.id, profile)
            })
        }
        catalogCache = built
        catalogDirty = false
        return built
    }

    func rebuild(resetSelection: Bool = false) {
        catalogDirty = true
        rank(resetSelection: resetSelection)
    }

    private func noteCatalogDirty() {
        catalogDirty = true
        scheduleRank()
    }

    private func scheduleRank(resetSelection: Bool = false) {
        pendingResetSelection = pendingResetSelection || resetSelection
        guard isPresented else { return }
        rankGeneration &+= 1
        let generation = rankGeneration
        rankTask?.cancel()
        rankTask = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled, generation == rankGeneration else { return }
            rankTask = nil
            guard isPresented else { return }
            let resetSelection = pendingResetSelection
            pendingResetSelection = false
            rank(resetSelection: resetSelection)
        }
    }

    private func rank(resetSelection: Bool = false) {
        guard isPresented else { return }
        let personalization = preferences.personalization
        let prepared = LauncherSearch.Query(query)
        let isHome = query.isEmpty
        let usage = preferences.usage
        let favoritePositions = Dictionary(
            personalization.favorites.enumerated().map { ($0.element, $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )
        let ranked = catalogResults().compactMap { result -> RankedResult? in
            guard !personalization.disabledSources.contains(result.category.rawValue),
                  !personalization.hidden.contains(result.id),
                  result.pluginID.map({ !personalization.disabledSources.contains($0) }) ?? true else { return nil }
            let favorite = favoritePositions[result.id]
            let activity = usage[result.id]
            guard !isHome || favorite != nil || activity != nil else { return nil }

            let tier: Int
            if prepared.text.isEmpty {
                tier = 0
            } else {
                let profile = profiles[result.id] ?? LauncherSearchProfile(
                    title: result.title, keywords: result.keywords, alternateTitles: result.alternateSearchTitles
                )
                profiles[result.id] = profile
                guard let match = LauncherSearch.tier(query: prepared, profile: profile,
                                                      alias: personalization.aliases[result.id]) else { return nil }
                tier = match
            }
            return RankedResult(result: result, tier: tier, favoritePosition: favorite, usage: activity)
        }.sorted { a, b in
            if a.tier != b.tier { return a.tier > b.tier }
            if a.favoritePosition != b.favoritePosition { return (a.favoritePosition ?? .max) < (b.favoritePosition ?? .max) }
            if a.usage?.count != b.usage?.count { return (a.usage?.count ?? 0) > (b.usage?.count ?? 0) }
            if a.usage?.lastUsed != b.usage?.lastUsed { return (a.usage?.lastUsed ?? .distantPast) > (b.usage?.lastUsed ?? .distantPast) }
            return a.result.title.localizedStandardCompare(b.result.title) == .orderedAscending
        }
        if isHome {
            let favorites = ranked.prefix { $0.favoritePosition != nil }.map(\.result)
            let recent = ranked.dropFirst(favorites.count)
                .sorted { ($0.usage?.lastUsed ?? .distantPast) > ($1.usage?.lastUsed ?? .distantPast) }
            results = favorites + recent.prefix(8).map(\.result)
        } else { results = ranked.prefix(100).map(\.result) }
        if let suggestion = contentSuggestion(personalization: personalization) {
            results.insert(suggestion, at: 0)
        }
        if resetSelection || !results.contains(where: { $0.id == selectedID }) { selectedID = results.first?.id }
    }

    /// Keyword ranking stays synchronous. Content claims run once on the next turn.
    private func scheduleContentMatch() {
        contentMatchTask?.cancel()
        contentMatchTask = nil
        guard isPresented, !isComposing else { return }
        let text = LauncherContentQuery.normalized(query)
        guard LauncherContentQuery.canConsultPlugins(text) else {
            contentMatchCache = nil
            return
        }
        if contentMatchCache?.query == text { return }
        contentMatchGeneration &+= 1
        let generation = contentMatchGeneration
        contentMatchTask = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled, generation == self.contentMatchGeneration else { return }
            guard LauncherContentQuery.normalized(self.query) == text else { return }
            let reference = self.host.launcherContentMatch(for: text)
            guard !Task.isCancelled, generation == self.contentMatchGeneration else { return }
            guard LauncherContentQuery.normalized(self.query) == text else { return }
            self.contentMatchCache = (text, reference)
            self.contentMatchTask = nil
            self.rank(resetSelection: false)
        }
    }

    func preparePastedQuery(_ paste: String) -> String? {
        let text = LauncherContentQuery.normalized(paste)
        guard !text.isEmpty, text.utf8.count <= LauncherContentQuery.maximumUTF8Bytes else { return nil }
        let display = PaletteSearchText.normalizedSingleLineText(text)
        pastedQuery = (display, text)
        if display == query { rank(resetSelection: true) }
        return display
    }

    private func contentSuggestion(personalization: LauncherPersonalization) -> LauncherResult? {
        let paste = pastedQuery.flatMap { $0.display == query ? $0.text : nil }
        guard contentMatchCache != nil || paste != nil else { return nil }
        let text = LauncherContentQuery.normalized(query)
        let hasMatched = contentMatchCache?.query == text
        guard hasMatched || !LauncherContentQuery.canConsultPlugins(text) else { return nil }
        let matchedReference = hasMatched ? contentMatchCache?.reference : nil
        guard let reference = matchedReference ?? paste.flatMap({ host.launcherTranslationMatch(forPastedText: $0) }) else {
            return nil
        }
        guard !personalization.disabledSources.contains(LauncherCategory.pluginFeatures.rawValue),
              !personalization.disabledSources.contains(reference.key.providerID),
              let definition = host.actionRegistry.definition(for: reference.key),
              host.launcherRole(for: reference) == .pluginFeature,
              host.launcherPluginTitle(reference.key.providerID) != nil else { return nil }
        let submitted = matchedReference == nil ? (paste ?? text) : text
        let id = "launcher-content:\(reference.key.providerID):\(reference.key.actionID)"
        let actionIdentity = LauncherIdentity.action(reference)
        guard !personalization.hidden.contains(id), !personalization.hidden.contains(actionIdentity) else { return nil }
        let subtitle = host.isLauncherInputTranslation(reference)
            ? Self.pastedTranslationPreview(submitted) : definition.description
        return LauncherResult(
            id: id, title: definition.title, subtitle: subtitle,
            systemImage: definition.systemImage, keywords: [], category: .pluginFeatures,
            pluginID: reference.key.providerID, target: .content(reference, text: submitted)
        )
    }

    private static func pastedTranslationPreview(_ text: String) -> String {
        let line = PaletteSearchText.normalizedSingleLineText(text)
        let maxCount = 80
        guard line.count > maxCount else { return line }
        return String(line.prefix(maxCount)).trimmingCharacters(in: .whitespaces) + "…"
    }
    func activate(actionID: String? = nil) {
        guard !isBusy, aliasEntry == nil, let selected,
              isLiveResult(selected),
              !preferences.personalization.hidden.contains(selected.id),
              !preferences.personalization.disabledSources.contains(selected.category.rawValue) else { rebuild(); return }
        actionsVisible = false; feedback = nil; canRecoverSettings = false
        if case let .input(item) = selected.target {
            guard host.actionInputRegistry.contains(item), host.launcherRole(for: .init(key: item.id)) != nil else { rebuild(); return }
            dismiss()
            host.appPresentationHandler?(.composeActionInput(item))
            return
        }
        let revision = lifetime
        isBusy = true
        openingTask = Task { [weak self] in
            guard let self else { return }
            defer { if lifetime == revision { isBusy = false; openingTask = nil } }
            let prepared: LauncherPreparedAction
            var contentText: String?
            var identity = actionID == nil || actionID == "open" || actionID == "run" ? selected.id : nil
            switch selected.target {
            case let .content(reference, text):
                guard host.launcherRole(for: reference) != nil else { rebuild(); return }
                prepared = .init(reference: reference)
                contentText = text
                if identity != nil { identity = LauncherIdentity.action(reference) }
            case let .action(reference):
                guard host.launcherRole(for: reference) != nil else { rebuild(); return }
                prepared = .init(reference: reference)
                if let pasted = pastedQuery, pasted.display == query,
                   host.launcherTranslationMatch(forPastedText: pasted.text) == reference {
                    contentText = pasted.text
                }
            case let .application(app):
                prepared = host.launcherOperations.prepare {
                    guard ApplicationScanner.isValidAppBundle(at: app.url.path) else { return .failed(message: LauncherText.unavailable) }
                    if actionID == "reveal" { NSWorkspace.shared.activateFileViewerSelecting([app.url]); return .succeeded() }
                    if actionID == "copyPath" {
                        NSPasteboard.general.clearContents()
                        return NSPasteboard.general.setString(app.url.path, forType: .string) ? .succeeded() : .failed(message: LauncherText.unavailable)
                    }
                    do {
                        let running = NSWorkspace.shared.runningApplications.first { $0.bundleURL?.resolvingSymlinksInPath() == app.url.resolvingSymlinksInPath() }
                        if let running, running.activate(options: [.activateAllWindows]) { return .succeeded() }
                        let configuration = NSWorkspace.OpenConfiguration()
                        configuration.allowsRunningApplicationSubstitution = false
                        _ = try await NSWorkspace.shared.openApplication(at: app.url, configuration: configuration)
                        return .succeeded()
                    } catch { return .failed(message: LauncherText.unavailable) }
                }
            case let .systemSetting(page):
                prepared = host.launcherOperations.prepare { [weak self] in
                    if let self, await self.host.systemSettingsCatalog.canOpen(page), LauncherSystemSettings.open(page) { return .succeeded() }
                    self?.canRecoverSettings = true
                    return .failed(message: LauncherText.settingsFailed)
                }
            case let .workspace(pluginID):
                prepared = host.launcherOperations.prepare { [weak host = self.host] in
                    guard let host, host.canOpenLauncherWorkspace(pluginID),
                          host.presentPluginWorkspaceWindow(pluginID: pluginID) else {
                        return .failed(message: LauncherText.unavailable)
                    }
                    return .succeeded()
                }
            case let .pluginPreferences(pluginID):
                prepared = host.launcherOperations.prepare { [weak host = self.host] in
                    guard host?.presentLauncherPluginPreferences(pluginID: pluginID) == true else {
                        return .failed(message: LauncherText.unavailable)
                    }
                    return .succeeded()
                }
            case .input: return
            }
            await execute(prepared, identity: identity, content: contentText, revision: revision)
        }
    }
    private func isLiveResult(_ result: LauncherResult) -> Bool {
        if case .content = result.target { return results.contains { $0.id == result.id } }
        return catalogResults().contains { $0.id == result.id }
    }
    private func execute(_ prepared: LauncherPreparedAction, identity: String?, content: String?, revision: UUID) async {
        guard case let .success(action) = host.actionRegistry.registeredAction(for: prepared.reference),
              let mode = ActionSurfaceExecutionSupport.preferredMode(for: action.definition) else {
            prepared.release(); feedback = LauncherText.unavailable; return
        }
        hideForHandoff()
        if let content { host.acceptLauncherContent(content, for: prepared.reference) }
        let start = await host.actionExecutor.startSurfaceIndependentTrackingCompletion(
            .init(reference: prepared.reference, source: .manual, mode: mode), expectedDefinition: action.definition,
            completionObserver: { [weak self] outcome in
                prepared.release()
                if case .completed(.succeeded) = outcome, let identity { self?.preferences.record(identity) }
            })
        if content != nil {
            if case .started = start.outcome {} else {
                host.acceptLauncherContent("", for: prepared.reference)
            }
        }
        guard revision == lifetime else {
            if case .started = start.outcome {} else { prepared.release() }
            return
        }
        switch start.outcome {
        case .started:
            if let completion = start.completion {
                for await outcome in completion {
                    guard lifetime == revision else { return }
                    if case .completed(.succeeded) = outcome { dismiss() }
                    else { feedback = ActionSurfaceExecutionSupport.feedback(for: outcome); onCompletion?() }
                }
            } else { dismiss() }
        case .cancelled: prepared.release(); onCompletion?()
        case let .rejected(reason):
            prepared.release(); feedback = ActionSurfaceExecutionSupport.message(for: reason); onCompletion?()
        }
    }
    func favorite() {
        guard let selected else { return }
        preferences.toggleFavorite(selected.id, title: selected.title)
    }
    func recoverSystemSettings() { _ = NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app")) }
}

struct LauncherResultsSection: Identifiable {
    let id: Int
    let title: String
    let results: [LauncherResult]
}
