import AppKit
import XCTest
import MacToolsPluginKit
@testable import MacTools

@MainActor
final class LauncherLifecycleTests: XCTestCase {
    private func defaults() throws -> UserDefaults {
        let suite = "LauncherLifecycleTests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        LauncherPreferences(defaults: defaults).update { $0.disabledSources = ["applications", "system-settings"] }
        return defaults
    }
    private func host(_ plugins: [any MacToolsPlugin], defaults: UserDefaults) -> PluginHost {
        PluginHost(plugins: plugins, shortcutStore: .init(userDefaults: defaults),
            pluginOrderingStore: .init(userDefaults: defaults), preferencesBackupStore: PreferencesBackupStore(userDefaults: defaults),
            globalShortcutManager: GlobalShortcutManager(registrar: FakeCarbonHotKeyRegistrar()))
    }
    func testSettingsReuseSourceSnapshotsAndInvalidateChangedProviders() async throws {
        let defaults = try defaults()
        let provider = DeclaredLauncherTestPlugin()
        let host = host([provider], defaults: defaults)
        var builds: [LauncherCategory?: Int] = [:]
        var systemLookups = 0
        let settings = LauncherSettingsModel(host: host, defaults: defaults, snapshot: { category in
            builds[category, default: 0] += 1
            return LauncherCatalogSnapshot.make(host: host, category: category, settings: { systemLookups += 1; return [] })
        })
        XCTAssertEqual(settings.results(for: .pluginFeatures).count, 1)
        XCTAssertEqual(systemLookups, 0)
        XCTAssertTrue(settings.results(for: .systemSettings).isEmpty)
        XCTAssertEqual(settings.results(for: .pluginFeatures).count, 1)
        XCTAssertEqual(builds[.pluginFeatures], 1)
        XCTAssertEqual(builds[.systemSettings], 1)
        provider.includesOther = true
        provider.onStateChange?()
        await host.waitForScheduledPluginStateRebuildForTests()
        await settings.waitForScheduledRefreshForTests()
        XCTAssertEqual(settings.results(for: .pluginFeatures).count, 2)
        XCTAssertTrue(settings.results(for: .systemSettings).isEmpty)
        XCTAssertEqual(systemLookups, 1)
        XCTAssertEqual(builds[.pluginFeatures], 2)
        provider.isExposed = false
        provider.onStateChange?()
        await host.waitForScheduledPluginStateRebuildForTests()
        await settings.waitForScheduledRefreshForTests()
        XCTAssertTrue(settings.results(for: .pluginFeatures).isEmpty)
    }

    func testRepeatedQueriesReuseOneCatalogSnapshot() async throws {
        let defaults = try defaults()
        var snapshots = 0
        let host = host([DeclaredLauncherTestPlugin()], defaults: defaults)
        let model = LauncherModel(host: host, defaults: defaults, systemSettings: { snapshots += 1; return [] })
        model.present()
        for _ in 0..<4 { await Task.yield() }
        let baseline = snapshots
        model.query = "T"
        model.query = "To"
        model.query = "Tool"
        XCTAssertEqual(snapshots, baseline)
        XCTAssertEqual(model.results.map(\.title), ["Tool"])
        model.setSearchComposing(true)
        model.query = "gongju"
        XCTAssertEqual(snapshots, baseline)
        XCTAssertEqual(model.results.map(\.title), ["Tool"])
        model.setSearchComposing(false)
        XCTAssertEqual(snapshots, baseline)
        XCTAssertTrue(model.results.isEmpty)
        model.reset()
    }

    func testCatalogRefreshReplacesProfilesWhenSearchableFieldsChange() throws {
        func page(_ title: String, keywords: [String]) -> LauncherSystemSetting {
            .init(id: "fixture", title: title, systemImage: "gearshape", extensionName: "Fixture",
                  bundleID: "test.launcher", keywords: keywords, minimumMajorVersion: 14)
        }
        let defaults = try defaults()
        let host = host([], defaults: defaults)
        var setting = page("abc", keywords: ["d"])
        let model = LauncherModel(host: host, defaults: defaults, systemSettings: { [setting] })
        model.present()
        defer { model.reset() }
        model.preferences.update { $0.disabledSources = ["applications", "system-operations", "plugin-features"] }

        model.query = "cd"
        XCTAssertTrue(model.results.isEmpty)
        for (title, keywords) in [("ab", ["cd"]), ("a", ["bcd"])] {
            setting = page(title, keywords: keywords)
            model.rebuild()
            XCTAssertEqual(model.results.map(\.id), ["system-setting.fixture"])
            XCTAssertEqual(model.results.first?.title, title)
        }
    }

    func testHomeKeepsFavoriteOrderAndSortsRecentsByLastUse() throws {
        let defaults = try defaults()
        let pages = (0..<12).map { index in
            LauncherSystemSetting(id: "\(index)", title: "Display \(index)", systemImage: "display",
                                  extensionName: "Fixture", bundleID: "test.launcher", keywords: [], minimumMajorVersion: 14)
        }
        let host = host([], defaults: defaults)
        let model = LauncherModel(host: host, defaults: defaults, systemSettings: { pages })
        model.present()
        defer { model.reset() }

        let ids = pages.map { "system-setting." + $0.id }
        model.preferences.update {
            $0.disabledSources.remove("system-settings")
            $0.favorites = [ids[2], ids[1], ids[2]]
            $0.hidden.insert(ids[11])
        }
        for (index, id) in ids.enumerated() {
            model.preferences.record(id, now: Date(timeIntervalSince1970: Double(index)))
        }
        model.preferences.record(ids[0], now: Date(timeIntervalSince1970: 0))
        model.rebuild()

        let expected = [ids[2], ids[1]] + (3...10).reversed().map { ids[$0] }
        XCTAssertEqual(model.results.map(\.id), expected)
        model.query = " "
        XCTAssertEqual(Set(model.results.map(\.id)).intersection(ids), Set(ids.dropLast()))
    }

    func testInputDescriptorChangesRefreshLauncherAndSettingsWithoutActionCatalogChanges() async throws {
        let defaults = try defaults()
        let provider = LauncherInputTestPlugin()
        let host = host([provider], defaults: defaults)
        let launcher = LauncherModel(host: host, defaults: defaults, systemSettings: { [] })
        let settings = LauncherSettingsModel(host: host, defaults: defaults)
        launcher.present()
        defer { launcher.reset() }
        let actions = host.actionCatalogEntries
        let id = "input.launcher-input/compose"

        for alias in ["qzx", "jkv", "ywb"] {
            launcher.query = alias
            XCTAssertTrue(launcher.results.isEmpty)
            XCTAssertTrue(settings.filteredResults(for: .pluginFeatures, query: alias).isEmpty)

            provider.alias = alias
            host.actionInputRegistry.synchronize([provider])
            await settings.waitForScheduledRefreshForTests()
            for _ in 0..<16 where launcher.results.isEmpty { await Task.yield() }

            XCTAssertEqual(host.actionCatalogEntries, actions)
            XCTAssertEqual(launcher.results.map(\.id), [id])
            XCTAssertEqual(settings.filteredResults(for: .pluginFeatures, query: alias).map(\.id), [id])
        }
    }

    func testOnlyDeclaredFunctionsAppearAndEmptyHomeHasNoPromotions() throws {
        let defaults = try defaults()
        let provider = DeclaredLauncherTestPlugin()
        let host = host([provider], defaults: defaults)
        let model = LauncherModel(host: host, defaults: defaults, systemSettings: { [] })
        model.preferences.toggleFavorite("tool.calculator.calculator")
        model.present()
        XCTAssertTrue(model.results.isEmpty)
        model.query = "Tool"
        XCTAssertEqual(model.results.map(\.title), ["Tool"])
        XCTAssertEqual(model.results.first?.category, .pluginFeatures)
        model.query = "Configure"
        XCTAssertTrue(model.results.isEmpty)
        XCTAssertTrue(model.preferences.personalization.favorites.contains("tool.calculator.calculator"))
        model.reset()
    }
    func testResultMenuSavesAliasAndKeepsHiddenResultAvailableInSettings() throws {
        let defaults = try defaults()
        let host = host([DeclaredLauncherTestPlugin()], defaults: defaults)
        let model = LauncherModel(host: host, defaults: defaults, systemSettings: { [] })
        model.present()
        defer { model.reset() }
        model.query = "Tool"
        let id = try XCTUnwrap(model.selectedID)

        XCTAssertTrue(model.openActions(for: id))
        model.finishActions(generation: model.actionsGeneration, targetID: id,
                            action: "edit-alias", restoringFocus: true)
        XCTAssertEqual(model.aliasEntry?.id, id)
        XCTAssertTrue(model.saveAlias("Quick Tool"))
        model.query = "Quick Tool"
        XCTAssertEqual(model.results.map(\.id), [id])

        XCTAssertTrue(model.openActions(for: id))
        model.finishActions(generation: model.actionsGeneration, targetID: id,
                            action: "hide-result", restoringFocus: true)
        XCTAssertTrue(model.results.isEmpty)

        let settings = LauncherSettingsModel(host: host, defaults: defaults)
        XCTAssertTrue(settings.results(for: nil).contains { $0.id == id })
        XCTAssertTrue(settings.preferences.personalization.hidden.contains(id))
        settings.preferences.update { $0.hidden.remove(id) }
        model.rebuild()
        XCTAssertEqual(model.results.map(\.id), [id])
    }

    func testCatalogRefreshKeepsSelectionAndWithdrawalPreservesPreferences() async throws {
        let defaults = try defaults()
        let provider = DeclaredLauncherTestPlugin()
        let host = host([provider], defaults: defaults)
        let model = LauncherModel(host: host, defaults: defaults, systemSettings: { [] })
        model.present(); model.query = "Tool"
        let id = try XCTUnwrap(model.selectedID)
        model.favorite()
        provider.includesOther = true
        provider.onStateChange?()
        await host.waitForScheduledPluginStateRebuildForTests()
        model.rebuild()
        XCTAssertEqual(model.selectedID, id)
        XCTAssertEqual(model.results.count, 2)
        provider.isExposed = false
        provider.onStateChange?()
        await host.waitForScheduledPluginStateRebuildForTests()
        model.rebuild()
        XCTAssertTrue(model.results.isEmpty)
        XCTAssertTrue(model.preferences.personalization.favorites.contains(id))
        model.activate()
        XCTAssertEqual(provider.executions, 0)
        model.reset()
    }

    func testFunctionVisibilityCanBeRestoredWithoutChangingItsShortcut() throws {
        let defaults = try defaults()
        let plugin = DeclaredLauncherTestPlugin()
        let host = host([plugin], defaults: defaults)
        let model = LauncherModel(host: host, defaults: defaults, systemSettings: { [] })
        model.present()
        defer { model.reset() }
        model.query = "Tool"

        let result = try XCTUnwrap(model.selected)
        let row = try XCTUnwrap(host.pluginSettingsItems
            .first { $0.pluginID == plugin.metadata.id }?.functionRows
            .first { $0.title == result.title })
        let reference = try XCTUnwrap(row.references.first)
        let id = LauncherIdentity.action(reference)
        XCTAssertEqual(id, result.id)
        let binding = ShortcutBinding(keyCode: 17, modifiers: [.control, .option, .command])
        guard case .success = host.setActionShortcutBinding(binding, to: reference) else {
            return XCTFail("The fixture must have an assigned shortcut")
        }

        let preferences = host.makeLauncherPreferences()
        preferences.setHidden(true, for: id, title: row.title)
        model.rebuild()
        XCTAssertTrue(model.results.isEmpty)
        XCTAssertTrue(host.pluginSettingsItems.flatMap(\.functionRows).contains { $0.id == row.id })
        XCTAssertEqual(host.actionShortcutSettingsItem(for: reference)?.assignment.binding, binding)
        XCTAssertTrue(host.actionAvailability(for: reference).isAvailable)

        preferences.setHidden(false, for: id, title: row.title)
        model.rebuild()
        XCTAssertEqual(model.results.map(\.id), [id])
    }
    func testLegacyInventoryAllowsActualWorkspaceActionsAndExcludesUnknownProviders() throws {
        let defaults = try defaults()
        let legacy = LegacyLauncherTestPlugin(id: "disk-clean", actionID: "scan-and-review")
        let unknown = LegacyLauncherTestPlugin(id: "unknown", actionID: "open")
        let host = host([legacy, unknown], defaults: defaults)
        let model = LauncherModel(host: host, defaults: defaults, systemSettings: { [] })
        let results = model.catalogResults()
        XCTAssertEqual(results.filter { $0.category == .pluginFeatures }.map(\.pluginID), ["disk-clean"])
        XCTAssertNil(LauncherActionPolicy.legacyRole(for: .init(providerID: "disk-clean", actionID: "open-settings")))
        XCTAssertNil(LauncherActionPolicy.legacyRole(for: .init(providerID: "activity-bar", actionID: "reset-today")))
    }
    func testMatchQualityWinsOverUsageAndHiddenEntriesCannotExecute() throws {
        let defaults = try defaults()
        let provider = DeclaredLauncherTestPlugin()
        provider.includesOther = true
        let host = host([provider], defaults: defaults)
        let model = LauncherModel(host: host, defaults: defaults, systemSettings: { [] })
        let other = try XCTUnwrap(model.catalogResults().first { $0.title == "Other Tool" })
        for _ in 0..<3 { model.preferences.record(other.id) }
        model.present(); model.query = "Tool"
        let selected = try XCTUnwrap(model.selected)
        XCTAssertEqual(selected.title, "Tool")
        XCTAssertTrue(model.openActions(for: selected.id))
        model.finishActions(generation: model.actionsGeneration, targetID: selected.id,
                            action: "hide-result", restoringFocus: true)
        XCTAssertEqual(model.results.map(\.title), ["Other Tool"])
        model.reset()
    }
    func testActionsRequireLiveResultAndCannotOpenDuringExecutionOrAfterDismissal() throws {
        let defaults = try defaults()
        let host = host([DeclaredLauncherTestPlugin()], defaults: defaults)
        let model = LauncherModel(host: host, defaults: defaults, systemSettings: { [] })
        XCTAssertFalse(model.openActions())
        model.present()
        XCTAssertFalse(model.openActions())
        model.query = "Tool"
        XCTAssertFalse(model.openActions(for: "missing"))
        XCTAssertTrue(model.openActions())
        let oldGeneration = model.actionsGeneration
        let targetID = try XCTUnwrap(model.selectedID)
        model.back()
        XCTAssertFalse(model.actionsVisible)
        XCTAssertFalse(model.query.isEmpty)
        XCTAssertTrue(model.openActions())
        model.finishActions(generation: oldGeneration, targetID: targetID, action: "favorite", restoringFocus: true)
        XCTAssertTrue(model.actionsVisible)
        XCTAssertFalse(model.preferences.personalization.favorites.contains(targetID))
        model.finishActions(generation: model.actionsGeneration, targetID: targetID, action: nil, restoringFocus: true)
        XCTAssertFalse(model.actionsVisible)
        model.isBusy = true
        XCTAssertFalse(model.openActions())
        model.reset()
        XCTAssertFalse(model.openActions())
    }

    func testPreparedOperationsAreOneUseAndReleaseOrInvalidateSafely() async throws {
        let operations = LauncherOperationRegistry(providerID: "test")
        var didRun = false
        let action = operations.prepare { didRun = true; return .succeeded() }
        XCTAssertTrue(operations.availability(action.reference).isAvailable)
        let invocation = ActionInvocation(reference: action.reference, source: .manual, mode: .foreground)
        let handle = try operations.begin(invocation)
        XCTAssertThrowsError(try operations.begin(invocation))
        operations.invalidate()
        let outcome = await handle.result()
        XCTAssertEqual(outcome, .cancelled)
        XCTAssertFalse(didRun)
        action.release(); action.release()
        XCTAssertFalse(operations.availability(action.reference).isAvailable)
    }
    func testContentClaimAppearsAboveKeywordResultsAndReceivesTheQuery() async throws {
        let defaults = try defaults()
        let plugin = ContentClaimTestPlugin()
        plugin.claim = ActionReference(key: .init(providerID: plugin.metadata.id, actionID: "perform"))
        let host = host([plugin], defaults: defaults)
        let model = LauncherModel(host: host, defaults: defaults, systemSettings: { [] })
        model.present()
        defer { model.reset() }
        model.query = "1700000000"
        XCTAssertTrue(model.results.isEmpty)
        XCTAssertEqual(plugin.matchCount, 0)
        await waitForContentMatch()
        let row = try XCTUnwrap(model.results.first)
        XCTAssertEqual(row.id, "launcher-content:launcher-test:perform")
        XCTAssertEqual(row.title, "Tool")
        XCTAssertEqual(row.subtitle, "Test")
        XCTAssertEqual(model.selectedID, row.id)
        model.activate()
        var spins = 0
        while model.isBusy, spins < 50 {
            await Task.yield()
            spins += 1
        }
        XCTAssertEqual(plugin.accepted, "1700000000")
        XCTAssertEqual(plugin.executions, 1)
        let actionIdentity = LauncherIdentity.action(plugin.claim!)
        XCTAssertNotNil(model.preferences.usage[actionIdentity])
        XCTAssertNil(model.preferences.usage[row.id])
    }

    func testPastedTextOffersTranslationAndPassesOriginalLineBreaks() async throws {
        let defaults = try defaults()
        let plugin = PastedTranslationTestPlugin()
        let host = host([plugin], defaults: defaults)
        let model = LauncherModel(host: host, defaults: defaults, systemSettings: { [] })
        model.present()
        defer { model.reset() }

        model.query = "Bonjour"
        await waitForContentMatch()
        XCTAssertTrue(model.results.isEmpty)

        let paste = "Good morning\n你好"
        model.query = try XCTUnwrap(model.preparePastedQuery(paste))
        await waitForContentMatch()
        let row = try XCTUnwrap(model.selected)
        guard case let .content(reference, text) = row.target else { return XCTFail("Expected a content action") }
        XCTAssertEqual(reference.key.actionID, "input-translation")
        XCTAssertEqual(text, paste)
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(plugin.executions, 0)

        model.activate()
        for _ in 0..<50 where model.isBusy { await Task.yield() }
        XCTAssertEqual(plugin.accepted, paste)
        XCTAssertEqual(plugin.executions, 1)
        model.query = "Edited search"
        XCTAssertTrue(model.results.isEmpty)

        let ambiguous = "Tool"
        model.query = try XCTUnwrap(model.preparePastedQuery(ambiguous))
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(plugin.executions, 1)
        XCTAssertGreaterThan(model.results.count, 1)
        guard case .content = model.results.first?.target else {
            return XCTFail("Expected the translation recommendation to stay first")
        }
        let action = try XCTUnwrap(model.results.first { if case .action = $0.target { return true }; return false })
        model.selectedID = action.id
        model.activate()
        for _ in 0..<50 where plugin.executions < 2 { await Task.yield() }
        XCTAssertEqual(plugin.accepted, ambiguous)
        XCTAssertEqual(plugin.executions, 2)
    }

    func testContentClaimSkipsInvalidReferencesAndKeepsKeywordResultsImmediate() async throws {
        let defaults = try defaults()
        let first = ContentClaimTestPlugin()
        let second = CountingClaimPlugin()
        let host = host([first, second], defaults: defaults)
        let model = LauncherModel(host: host, defaults: defaults, systemSettings: { [] })
        model.present()
        defer { model.reset() }

        model.query = "Tool"
        XCTAssertEqual(model.results.map(\.title).sorted(), ["Tool", "Tool"])
        XCTAssertEqual(first.matchCount, 0)
        await waitForContentMatch()
        XCTAssertEqual(first.matchCount, 0)
        XCTAssertEqual(model.results.map(\.title).sorted(), ["Tool", "Tool"])

        first.claim = ActionReference(key: .init(providerID: "someone-else", actionID: "perform"))
        model.query = "1700000001"
        await waitForContentMatch()
        XCTAssertEqual(model.results.map(\.id), ["launcher-content:second-claim:perform"])
        XCTAssertEqual(second.matchCount, 1)

        first.claim = ActionReference(key: .init(providerID: first.metadata.id, actionID: "missing"))
        model.query = "1700000002"
        await waitForContentMatch()
        XCTAssertEqual(second.matchCount, 2)
        XCTAssertEqual(model.results.map(\.id), ["launcher-content:second-claim:perform"])

        first.claim = ActionReference(key: .init(providerID: first.metadata.id, actionID: "configure"))
        model.query = "1700000003"
        await waitForContentMatch()
        XCTAssertEqual(second.matchCount, 3)

        first.claim = ActionReference(key: .init(providerID: first.metadata.id, actionID: "perform"))
        model.query = "1700000004"
        await waitForContentMatch()
        XCTAssertEqual(model.results.first?.id, "launcher-content:launcher-test:perform")
        XCTAssertEqual(second.matchCount, 3)
        let matchesBeforeRefresh = first.matchCount
        model.rebuild()
        await waitForContentMatch()
        XCTAssertEqual(first.matchCount, matchesBeforeRefresh)
        XCTAssertEqual(model.results.first?.id, "launcher-content:launcher-test:perform")

        model.query = "1700000005"
        model.query = "1700000006"
        await waitForContentMatch()
        XCTAssertFalse(first.queries.contains("1700000005"))
        XCTAssertTrue(first.queries.contains("1700000006"))

        let hidden = LauncherIdentity.action(first.claim!)
        model.preferences.setHidden(true, for: hidden)
        model.query = "1700000007"
        await waitForContentMatch()
        XCTAssertFalse(model.results.contains { $0.id.hasPrefix("launcher-content:") })

        model.preferences.setHidden(false, for: hidden)
        model.preferences.update { $0.disabledSources.insert(first.metadata.id) }
        model.query = "1700000008"
        await waitForContentMatch()
        XCTAssertFalse(model.results.contains { $0.id.hasPrefix("launcher-content:") })

        model.preferences.update { $0.disabledSources.remove(first.metadata.id) }
        model.preferences.update { $0.disabledSources.insert(LauncherCategory.pluginFeatures.rawValue) }
        model.query = "1700000009"
        await waitForContentMatch()
        XCTAssertTrue(model.results.isEmpty)

        model.preferences.update { $0.disabledSources.remove(LauncherCategory.pluginFeatures.rawValue) }
        first.claim = nil
        model.query = "1700000010"
        await waitForContentMatch()
        XCTAssertEqual(model.results.map(\.id), ["launcher-content:second-claim:perform"])

        model.query = String(repeating: "a", count: LauncherContentQuery.maximumUTF8Bytes + 1)
        await waitForContentMatch()
        XCTAssertFalse(first.queries.contains { $0.count > LauncherContentQuery.maximumUTF8Bytes })
    }

    func testSystemSettingsAvailabilityAndFailedNavigation() {
        XCTAssertTrue(LauncherSystemSettings.availableEntries(majorVersion: 13, extensionExists: { _ in true }).isEmpty)
        let pages = LauncherSystemSettings.availableEntries(majorVersion: 14, extensionExists: { $0 == "Wi-Fi" })
        XCTAssertEqual(pages.map(\.id), ["wifi"])
        var opened: URL?
        XCTAssertFalse(LauncherSystemSettings.open(pages[0], using: { opened = $0; return false }))
        XCTAssertEqual(opened?.absoluteString, "x-apple.systempreferences:com.apple.wifi-settings-extension")
    }
}

private func waitForContentMatch() async {
    for _ in 0..<8 { await Task.yield() }
}

@MainActor
private final class ContentClaimTestPlugin: DeclaredLauncherTestPlugin, PluginLauncherContentMatching {
    var claim: ActionReference?
    var matchCount = 0
    var queries: [String] = []
    var accepted: String?
    func launcherContentMatch(for query: String) -> ActionReference? {
        matchCount += 1
        queries.append(query)
        return claim
    }
    func acceptLauncherContent(_ text: String, for reference: ActionReference) {
        accepted = text.isEmpty ? nil : text
    }
}

@MainActor
private final class PastedTranslationTestPlugin: LegacyLauncherTestPlugin, PluginLauncherActionProviding, PluginLauncherContentMatching {
    var accepted: String?

    init() { super.init(id: "translator", actionID: "input-translation") }

    func launcherRole(for reference: ActionReference) -> LauncherActionRole? { .pluginFeature }

    func launcherContentMatch(for query: String) -> ActionReference? { nil }

    func acceptLauncherContent(_ text: String, for reference: ActionReference) {
        accepted = text.isEmpty ? nil : text
    }
}

@MainActor
private final class CountingClaimPlugin: LegacyLauncherTestPlugin, PluginLauncherActionProviding, PluginLauncherContentMatching {
    var matchCount = 0
    init() { super.init(id: "second-claim", actionID: "perform") }
    func launcherRole(for reference: ActionReference) -> LauncherActionRole? { .pluginFeature }
    func launcherContentMatch(for query: String) -> ActionReference? {
        matchCount += 1
        return ActionReference(key: .init(providerID: metadata.id, actionID: actionID))
    }
    func acceptLauncherContent(_ text: String, for reference: ActionReference) {}
}

@MainActor
private class LegacyLauncherTestPlugin: MacToolsPlugin, PluginActionProviding {
    let id: String
    let actionID: String
    var metadata: PluginMetadata { .init(id: id, title: "Test Plugin", iconName: "command", iconTint: .blue, order: 1, defaultDescription: "Test") }
    var onStateChange: (() -> Void)?
    var requestPermissionGuidance: ((String) -> Void)?
    var shortcutBindingResolver: ((String) -> ShortcutBinding?)?
    var executions = 0
    init(id: String, actionID: String) { self.id = id; self.actionID = actionID }
    var actionCatalogEntries: [ActionCatalogEntry] { actionDefinitions.map { .init(reference: .init(key: $0.key), title: $0.title) } }
    var actionDefinitions: [ActionDefinition] { [.init(key: .init(providerID: id, actionID: actionID), title: "Tool", description: "Test", systemImage: "command", capabilities: [.foregroundInteractive])] }
    func actionAvailability(for reference: ActionReference) -> ActionAvailability { .available }
    func beginAction(_ invocation: ActionInvocation) throws -> ActionExecutionHandle { executions += 1; return .init { .succeeded() } }
}

@MainActor
private class DeclaredLauncherTestPlugin: LegacyLauncherTestPlugin, PluginLauncherActionProviding {
    var includesOther = false
    var isExposed = true
    init() { super.init(id: "launcher-test", actionID: "perform") }
    override var actionDefinitions: [ActionDefinition] {
        [("perform", "Tool"), ("other", "Other Tool"), ("configure", "Configure Plugin")].map { id, title in
            .init(key: .init(providerID: metadata.id, actionID: id), title: title, description: "Test", systemImage: "command", capabilities: [.foregroundInteractive])
        }
    }
    override var actionCatalogEntries: [ActionCatalogEntry] {
        actionDefinitions.filter { includesOther || $0.key.actionID != "other" }.map { .init(reference: .init(key: $0.key), title: $0.title) }
    }
    func launcherRole(for reference: ActionReference) -> LauncherActionRole? {
        !isExposed || reference.key.actionID == "configure" ? nil : .pluginFeature
    }
}

@MainActor
private final class LauncherInputTestPlugin: LegacyLauncherTestPlugin, PluginLauncherActionProviding, PluginActionInputProviding {
    var alias = "initial"
    private var key: ActionKey { .init(providerID: id, actionID: actionID) }

    init() { super.init(id: "launcher-input", actionID: "compose") }

    override var actionCatalogEntries: [ActionCatalogEntry] { [] }
    override var actionDefinitions: [ActionDefinition] {
        [.init(key: key, title: "Compose", description: "Test", systemImage: "command",
               parameters: [.init(id: "text", title: "Text", kind: .string, privacy: .sensitive, portability: .localOnly)],
               capabilities: [.foregroundInteractive])]
    }
    var actionInputDescriptors: [ActionInputDescriptor] {
        [.init(key: key, parameterID: "text", placeholder: "Text", destination: "Fixture", submitTitle: "Send", aliases: [alias])]
    }
    func launcherRole(for reference: ActionReference) -> LauncherActionRole? { .pluginFeature }
    func prepareActionInput(_ descriptor: ActionInputDescriptor) async throws -> ActionInputSession {
        .init(destination: descriptor.destination)
    }
    func releaseActionInput(_ session: ActionInputSession) {}
}
