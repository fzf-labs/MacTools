import AppKit
import Carbon
import MacToolsPluginKit
import XCTest
@testable import TranslatorPlugin

@MainActor
final class TranslatorPluginTests: XCTestCase {
    func testServiceEditorPreservesDraftAndLocatesCredentialError() throws {
        let storage = TranslatorInMemoryPluginStorage()
        let secrets = ValidationScopedTranslatorSecrets(legacy: nil, scoped: [:])
        let plugin = makePlugin(storage: storage, secretStore: secrets)
        let editor = try XCTUnwrap(plugin.makeSettingsCollectionSession(sectionID: "translator-settings"))
        let id = TranslatorProviderProfile.defaultID

        editor.handle(.select(itemID: id))
        editor.handle(.field(itemID: id, action: .setText(controlID: "name", value: "Work", phase: .changed)))
        editor.handle(.command(id: "save", itemID: nil))

        let failed = try XCTUnwrap(editor.snapshot)
        XCTAssertEqual(failed.error?.itemID, id)
        XCTAssertEqual(failed.error?.fieldID, "apiKey")
        XCTAssertEqual(failed.editor?.itemID, id)
        XCTAssertEqual(failed.items.first { $0.id == id }?.title, "Work")
        XCTAssertEqual(secrets.scopedWriteCount, 0)

        let key = "test-key"
        secrets.writeMode = .failBeforeWrite
        editor.handle(.field(itemID: id, action: .setText(controlID: "apiKey", value: key, phase: .changed)))
        editor.handle(.command(id: "save", itemID: nil))
        XCTAssertEqual(editor.snapshot?.error?.fieldID, "apiKey")
        XCTAssertNil(try secrets.loadAPIKey(forProfileID: id))

        secrets.writeMode = .success
        editor.handle(.command(id: "save", itemID: nil))
        editor.handle(.field(itemID: id, action: .setText(controlID: "apiKey", value: key, phase: .committed)))

        let saved = try XCTUnwrap(editor.snapshot)
        XCTAssertNil(saved.error)
        XCTAssertEqual(saved.footerCommands.first { $0.id == "save" }?.isEnabled, false)
        XCTAssertEqual(try secrets.loadAPIKey(forProfileID: id), key)
        XCTAssertEqual(TranslatorProviderProfileStore(storage: storage).loadProfiles().first?.name, "Work")
    }

    func testServiceEditorStagesListChangesAndStopsWritingAfterRestore() throws {
        let storage = TranslatorInMemoryPluginStorage()
        let secrets = ValidationScopedTranslatorSecrets(legacy: nil, scoped: [:])
        let plugin = makePlugin(storage: storage, secretStore: secrets)
        let backup = try XCTUnwrap(plugin.makePortablePreferencesBackup())
        let editor = try XCTUnwrap(plugin.makeSettingsCollectionSession(sectionID: "translator-settings"))
        let original = TranslatorProviderProfile.defaultID

        editor.handle(.command(id: "add", itemID: nil))
        editor.handle(.field(itemID: nil, action: .setSelection(controlID: "preset", optionID: "deepl")))
        editor.handle(.field(itemID: nil, action: .setText(controlID: "apiKey", value: "test-key", phase: .changed)))
        editor.handle(.command(id: "commit-add", itemID: nil))
        let added = try XCTUnwrap(editor.snapshot?.editor?.itemID)
        XCTAssertNotEqual(added, original)
        XCTAssertEqual(TranslatorProviderProfileStore(storage: storage).loadProfiles().map(\.id), [original])
        XCTAssertEqual(secrets.scopedWriteCount, 0)

        editor.handle(.command(id: "up", itemID: added))
        XCTAssertEqual(editor.snapshot?.items.dropFirst().map(\.id), [added, original])
        editor.handle(.field(itemID: added, action: .setBoolean(controlID: "enabled", value: false)))
        editor.handle(.command(id: "save", itemID: nil))
        XCTAssertEqual(TranslatorProviderProfileStore(storage: storage).loadProfiles().map(\.isEnabled), [false, false])
        editor.handle(.command(id: "delete", itemID: original))
        XCTAssertEqual(editor.snapshot?.items.dropFirst().map(\.id), [added])
        editor.handle(.command(id: "save", itemID: nil))
        XCTAssertEqual(TranslatorProviderProfileStore(storage: storage).loadProfiles().map(\.id), [added])

        editor.handle(.field(itemID: added, action: .setBoolean(controlID: "enabled", value: true)))
        XCTAssertTrue(plugin.restorePortablePreferencesReportingResult(from: backup))
        XCTAssertNil(editor.snapshot)
        editor.handle(.command(id: "save", itemID: nil))
        XCTAssertEqual(TranslatorProviderProfileStore(storage: storage).loadProfiles().map(\.id), [original])
        XCTAssertEqual(secrets.scopedWriteCount, 0)
    }

    func testCoreSettingsRoundTripWithoutRemoteCredentials() throws {
        let storage = TranslatorInMemoryPluginStorage()
        let secrets = CountingTranslatorSecretStore(apiKey: nil)
        let plugin = makePlugin(storage: storage, secretStore: secrets)
        let keys = TranslatorConstants.StorageKey.self
        let pair = TranslatorLanguagePair(first: .english, second: .japanese)
        var remote = TranslatorProviderProfile.defaultProfile()
        remote.isEnabled = false
        XCTAssertNil(plugin.saveConfiguration(profiles: [remote], apiKeys: [:], languagePair: pair))

        plugin.handleSettingsAction(.setSelection(controlID: keys.firstPreferredLanguage, optionID: "ja"))
        plugin.handleSettingsAction(.setSelection(controlID: keys.ocrLanguage, optionID: "en"))
        plugin.handleSettingsAction(.setBoolean(controlID: keys.ocrLanguageCorrection, value: false))
        storage.set(true, forKey: keys.appleTranslationEnabled)

        let backup = try XCTUnwrap(plugin.makePortablePreferencesBackup())
        let destinationStorage = TranslatorInMemoryPluginStorage()
        let destination = makePlugin(storage: destinationStorage, secretStore: secrets)
        XCTAssertTrue(destination.restorePortablePreferencesReportingResult(from: backup))
        XCTAssertEqual(LanguagePreferenceStore(storage: destinationStorage).loadPair(),
                       TranslatorLanguagePair(first: .japanese, second: .english))
        XCTAssertEqual(destinationStorage.string(forKey: keys.ocrLanguage), "en")
        XCTAssertFalse(destinationStorage.bool(forKey: keys.ocrLanguageCorrection))
        XCTAssertTrue(destinationStorage.bool(forKey: keys.appleTranslationEnabled))
        XCTAssertFalse(TranslatorProviderProfileStore(storage: destinationStorage).loadProfiles()[0].isEnabled)
        XCTAssertEqual(secrets.saveCount, 0)
    }

    func testOmittedTextPreservesDestinationOnlyTemplateRegardlessOfExportOptIn() throws {
        let source = makePlugin()
        let payload = try XCTUnwrap(source.makePortablePreferencesBackup())
        for optedIn in [false, true] {
            let storage = TranslatorInMemoryPluginStorage()
            let destination = makePlugin(storage: storage)
            let original = TranslatorProviderProfile.defaultProfile()
            let draft = TranslatorProviderProfile(id: "private-draft", name: "Private draft", isEnabled: false,
                baseURL: "", model: "", promptTemplate: "Destination-only private {{text}}")
            XCTAssertNil(destination.saveConfiguration(profiles: [original, draft], apiKeys: [:],
                languagePair: .init(first: .english, second: .simplifiedChinese)))
            destination.handleSettingsAction(.setBoolean(controlID: "preferences-backup.include-prompt-text", value: optedIn))

            XCTAssertTrue(destination.restorePortablePreferencesReportingResult(from: payload))
            XCTAssertEqual(TranslatorProviderProfileStore(storage: storage).loadProfiles(), [original, draft])
            XCTAssertEqual(storage.bool(forKey: "preferences-backup.include-prompt-text"), optedIn)
        }
    }

    func testCloudProfilesRoundTripWithoutExportingOrAuthorizingKeys() throws {
        let storage = TranslatorInMemoryPluginStorage()
        let secrets = ValidationScopedTranslatorSecrets(legacy: nil, scoped: [:])
        let source = makePlugin(storage: storage, secretStore: secrets)
        var azure = TranslatorProviderPreset.azureTranslator.makeProfile(existingProfiles: [])
        azure.azureRegion = " EastUS "
        azure.isEnabled = true
        var google = TranslatorProviderPreset.googleCloud.makeProfile(existingProfiles: [azure])
        google.isEnabled = true
        let pair = TranslatorLanguagePair(first: .english, second: .simplifiedChinese)
        XCTAssertNil(source.saveConfiguration(
            profiles: [azure, google], apiKeys: [azure.id: "azure-secret", google.id: "google-secret"], languagePair: pair
        ))
        let backup = try XCTUnwrap(source.makePortablePreferencesBackup())
        let exported = String(decoding: backup, as: UTF8.self)
        XCTAssertFalse(exported.contains("azure-secret"))
        XCTAssertFalse(exported.contains("google-secret"))

        let destinationStorage = TranslatorInMemoryPluginStorage()
        let destination = makePlugin(storage: destinationStorage)
        XCTAssertTrue(destination.restorePortablePreferencesReportingResult(from: backup))
        let restored = TranslatorProviderProfileStore(storage: destinationStorage).loadProfiles()
        XCTAssertEqual(restored, [azure.normalized(), google.normalized()])
        XCTAssertEqual(restored.first?.azureRegion, "eastus")
        let authorization = PortableCredentialAuthorization(storage: destinationStorage)
        XCTAssertFalse(authorization.allows(profileID: azure.id, baseURL: azure.baseURL))
        XCTAssertFalse(authorization.allows(profileID: google.id, baseURL: google.baseURL))
    }

    func testModelFormatsRoundTripAlongsideLegacyChatCompletions() throws {
        let storage = TranslatorInMemoryPluginStorage()
        let source = makePlugin(storage: storage, secretStore: ValidationScopedTranslatorSecrets(legacy: nil, scoped: [:]))
        var profiles = [TranslatorProviderPreset.openAI, .openAIResponses, .claude, .gemini].map {
            $0.makeProfile(existingProfiles: [])
        }
        for index in profiles.indices { profiles[index].isEnabled = true }
        let keys = Dictionary(uniqueKeysWithValues: profiles.map { ($0.id, "private-test-key") })
        XCTAssertNil(source.saveConfiguration(
            profiles: profiles, apiKeys: keys, languagePair: .init(first: .english, second: .simplifiedChinese)
        ))
        XCTAssertEqual(TranslatorProviderProfileStore(storage: storage).loadProfiles(), profiles)

        let backup = try XCTUnwrap(source.makePortablePreferencesBackup())
        XCTAssertFalse(String(decoding: backup, as: UTF8.self).contains("private-test-key"))
        let destinationStorage = TranslatorInMemoryPluginStorage()
        let destination = makePlugin(storage: destinationStorage)
        XCTAssertTrue(destination.restorePortablePreferencesReportingResult(from: backup))
        XCTAssertEqual(TranslatorProviderProfileStore(storage: destinationStorage).loadProfiles(), profiles)

        let authorization = PortableCredentialAuthorization(storage: storage)
        var switched = profiles[1]
        switched.apiFormat = .chatCompletions
        XCTAssertTrue(authorization.allows(profileID: profiles[1].id, baseURL: profiles[1].credentialDestination))
        XCTAssertFalse(authorization.allows(profileID: switched.id, baseURL: switched.credentialDestination))
    }

    func testPortableRestoreRejectsInvalidEnabledMergedTemplateWithoutMutation() throws {
        let storage = TranslatorInMemoryPluginStorage()
        let secret = CountingTranslatorSecretStore(apiKey: "local-key")
        let destination = makePlugin(storage: storage, secretStore: secret)
        let active = TranslatorProviderProfile.defaultProfile()
        let draft = TranslatorProviderProfile(id: "draft", name: "Draft", isEnabled: false,
            promptTemplate: "Unfinished private template")
        XCTAssertNil(destination.saveConfiguration(profiles: [active, draft], apiKeys: [:],
            languagePair: .init(first: .english, second: .simplifiedChinese)))
        let before = storage.data(forKey: TranslatorConstants.StorageKey.providerProfiles)
        var enabled = draft
        enabled.isEnabled = true
        enabled.promptTemplate = "Translate {{text}}"
        let sourceStorage = TranslatorInMemoryPluginStorage()
        try TranslatorProviderProfileStore(storage: sourceStorage).saveProfiles([active, enabled])
        let source = makePlugin(storage: sourceStorage)
        let payload = try XCTUnwrap(source.makePortablePreferencesBackup())

        XCTAssertFalse(destination.restorePortablePreferencesReportingResult(from: payload))
        XCTAssertEqual(storage.data(forKey: TranslatorConstants.StorageKey.providerProfiles), before)
        XCTAssertEqual(secret.loadCount, 0)
        XCTAssertEqual(secret.saveCount, 0)

        enabled.isEnabled = false
        try TranslatorProviderProfileStore(storage: sourceStorage).saveProfiles([active, enabled])
        let disabledPayload = try XCTUnwrap(makePlugin(storage: sourceStorage).makePortablePreferencesBackup())
        XCTAssertTrue(destination.restorePortablePreferencesReportingResult(from: disabledPayload))
        XCTAssertEqual(TranslatorProviderProfileStore(storage: storage).loadProfiles().first { $0.id == draft.id }, draft)
    }

    func testExcludedLegacyPromptSizeDoesNotBlockPortableExport() throws {
        let storage = TranslatorInMemoryPluginStorage()
        var profile = TranslatorProviderProfile.defaultProfile()
        profile.promptTemplate = String(repeating: "x", count: 1_048_577) + " {{text}}"
        try TranslatorProviderProfileStore(storage: storage).saveProfiles([profile])
        let raw = storage.data(forKey: TranslatorConstants.StorageKey.providerProfiles)
        let plugin = makePlugin(storage: storage)

        let backup = try XCTUnwrap(plugin.makePortablePreferencesBackup())
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: backup) as? [String: Any])
        let profiles = try XCTUnwrap(object["profiles"] as? [[String: Any]])
        XCTAssertTrue(profiles.allSatisfy { $0["promptTemplate"] == nil })
        XCTAssertEqual(storage.data(forKey: TranslatorConstants.StorageKey.providerProfiles), raw)
        plugin.handleSettingsAction(.setBoolean(controlID: "preferences-backup.include-prompt-text", value: true))
        XCTAssertNil(plugin.makePortablePreferencesBackup())
        plugin.handleSettingsAction(.setBoolean(controlID: "preferences-backup.include-prompt-text", value: false))

        storage.set(Data(), forKey: "preferences-backup.restore.v2")
        XCTAssertNil(plugin.makePortablePreferencesBackup())
        storage.removeObject(forKey: "preferences-backup.restore.v2")
        XCTAssertNotNil(plugin.makePortablePreferencesBackup())
        XCTAssertEqual(storage.data(forKey: TranslatorConstants.StorageKey.providerProfiles), raw)
    }


    func testPrimaryPanelReflectsPermissionAndSetupState() {
        XCTAssertEqual(
            makePlugin(accessibilityTrustProvider: { false }).rowState.subtitle,
            "启用前需要辅助功能授权"
        )

        let storage = TranslatorInMemoryPluginStorage()
        let plugin = makePlugin(storage: storage, secretStore: CountingTranslatorSecretStore(apiKey: nil))
        let message = plugin.saveConfiguration(
            OpenAICompatibleConfiguration(
                baseURL: "https://gateway.example.com",
                model: "gpt-test",
                promptTemplate: "{{text}}"
            ),
            apiKey: "",
            languagePair: TranslatorLanguagePair(first: .english, second: .simplifiedChinese)
        )

        XCTAssertEqual(message, "API Key 不能为空。")
        XCTAssertEqual(plugin.rowState.subtitle, "需要配置翻译服务")
    }

    func testSavingBlankAPIKeyPreservesExistingKey() {
        let secretStore = CountingTranslatorSecretStore(apiKey: "sk-existing")
        let plugin = makePlugin(secretStore: secretStore)

        let message = plugin.saveConfiguration(
            OpenAICompatibleConfiguration(
                baseURL: TranslatorProviderProfile.defaultProfile().baseURL,
                model: "gpt-test",
                promptTemplate: "{{text}}"
            ),
            apiKey: "",
            languagePair: TranslatorLanguagePair(first: .english, second: .simplifiedChinese)
        )

        XCTAssertNil(message)
        XCTAssertEqual(secretStore.saveCount, 0)
        XCTAssertEqual(plugin.rowState.subtitle, "按 ⌥D 划词，⌥S 截图")
    }

    func testClearingStoredAPIKeyRejectsEnabledProfileAndDeletesDisabledProfile() throws {
        let storage = TranslatorInMemoryPluginStorage()
        var enabled = TranslatorProviderProfile.defaultProfile()
        let disabled = TranslatorProviderProfile(
            id: "draft",
            name: "Draft",
            isEnabled: false,
            baseURL: "https://gateway.example/v1"
        )
        let secret = ValidationScopedTranslatorSecrets(
            legacy: "legacy-key",
            scoped: [enabled.id: "stored-key", disabled.id: "draft-key"]
        )
        storage.set(try JSONEncoder().encode([enabled, disabled]), forKey: TranslatorConstants.StorageKey.providerProfiles)
        let plugin = makePlugin(storage: storage, secretStore: secret)
        let pair = TranslatorLanguagePair(first: .english, second: .simplifiedChinese)

        let rejected = plugin.persistProviderSettings(
            profiles: [enabled, disabled],
            apiKeys: [:],
            languagePair: pair,
            clearedAPIKeyProfileIDs: [enabled.id]
        )
        XCTAssertEqual(rejected?.profileID, enabled.id)
        XCTAssertEqual(rejected?.field, .apiKey)
        XCTAssertEqual(try secret.loadAPIKey(forProfileID: enabled.id), "stored-key")
        XCTAssertEqual(try secret.loadAPIKey(forProfileID: disabled.id), "draft-key")

        XCTAssertNil(plugin.saveConfiguration(
            profiles: [enabled, disabled],
            apiKeys: [enabled.id: "replacement-key"],
            languagePair: pair,
            clearedAPIKeyProfileIDs: [enabled.id]
        ))
        XCTAssertEqual(try secret.loadAPIKey(forProfileID: enabled.id), "replacement-key")

        enabled.isEnabled = false
        XCTAssertNil(plugin.saveConfiguration(
            profiles: [enabled, disabled],
            apiKeys: [:],
            languagePair: pair,
            clearedAPIKeyProfileIDs: [disabled.id]
        ))
        XCTAssertNil(try secret.loadAPIKey(forProfileID: disabled.id))
        XCTAssertEqual(try secret.loadAPIKey(forProfileID: enabled.id), "replacement-key")

        XCTAssertNil(plugin.saveConfiguration(
            profiles: [enabled, disabled],
            apiKeys: [:],
            languagePair: pair,
            clearedAPIKeyProfileIDs: [enabled.id]
        ))
        XCTAssertNil(try secret.loadAPIKey())
        XCTAssertNil(try secret.loadAPIKey(forProfileID: enabled.id))
    }

    func testCredentialUpgradePreservesActiveServiceBesideIncompleteDisabledDraft() throws {
        for endpoint in ["https://gateway.example/v1", "HTTPS://gateway.example/v1?api-version=2026-01-01"] {
            let storage = TranslatorInMemoryPluginStorage()
            let secret = CountingTranslatorSecretStore(apiKey: "existing-local-key")
            var active = TranslatorProviderProfile.defaultProfile()
            active.baseURL = endpoint
            let draft = TranslatorProviderProfile(id: "draft", name: "Draft", isEnabled: false, baseURL: "")
            let profiles = [active, draft]
            storage.set(try JSONEncoder().encode(profiles), forKey: TranslatorConstants.StorageKey.providerProfiles)
            let plugin = makePlugin(storage: storage, secretStore: secret)

            let grants = PortableCredentialAuthorization(storage: storage)
            XCTAssertTrue(grants.isInitialized)
            XCTAssertTrue(grants.allows(profileID: active.id, baseURL: endpoint))
            XCTAssertFalse(grants.allows(profileID: draft.id, baseURL: draft.baseURL))
            XCTAssertNil(plugin.saveConfiguration(profiles: profiles, apiKeys: [:],
                languagePair: .init(first: .english, second: .simplifiedChinese)))
            XCTAssertEqual(try JSONDecoder().decode([TranslatorProviderProfile].self,
                from: XCTUnwrap(storage.data(forKey: TranslatorConstants.StorageKey.providerProfiles))), profiles)
            XCTAssertEqual(secret.loadCount, 0)
            XCTAssertEqual(secret.saveCount, 0)
        }
    }

    func testSavedIncompleteDisabledDraftTransfersWithoutCredentialAccess() throws {
        let source = makePlugin()
        let active = TranslatorProviderProfile.defaultProfile()
        let draft = TranslatorProviderProfile(id: "draft", name: "", isEnabled: false, baseURL: "https://", model: "")
        XCTAssertNil(source.saveConfiguration(profiles: [active, draft], apiKeys: [:],
            languagePair: .init(first: .english, second: .simplifiedChinese)))
        let data = try XCTUnwrap(source.makePortablePreferencesBackup())
        let storage = TranslatorInMemoryPluginStorage()
        let secret = CountingTranslatorSecretStore(apiKey: "local-secret")
        let destination = makePlugin(storage: storage, secretStore: secret)
        XCTAssertTrue(destination.restorePortablePreferencesReportingResult(from: data))
        let saved = try XCTUnwrap(storage.data(forKey: TranslatorConstants.StorageKey.providerProfiles))
        let profiles = try JSONDecoder().decode([TranslatorProviderProfile].self, from: saved)
        XCTAssertEqual(profiles.first { $0.id == draft.id }, draft)

        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var incoming = try XCTUnwrap(object["profiles"] as? [[String: Any]])
        incoming[1]["isEnabled"] = true
        object["profiles"] = incoming
        XCTAssertFalse(destination.restorePortablePreferencesReportingResult(from: try JSONSerialization.data(withJSONObject: object)))
        incoming[1]["isEnabled"] = false
        incoming[1]["baseURL"] = "https://user:secret@gateway.example/v1"
        object["profiles"] = incoming
        XCTAssertFalse(destination.restorePortablePreferencesReportingResult(from: try JSONSerialization.data(withJSONObject: object)))
        XCTAssertEqual(storage.data(forKey: TranslatorConstants.StorageKey.providerProfiles), saved)
        XCTAssertEqual(secret.loadCount, 0)
        XCTAssertEqual(secret.saveCount, 0)
    }

    func testPrimaryPanelTogglePersistsDisabledStateAndNotifies() {
        let storage = TranslatorInMemoryPluginStorage()
        let plugin = makePlugin(storage: storage)
        var didNotify = false
        plugin.onStateChange = { didNotify = true }

        plugin.handleAction(.setSwitch(false))

        XCTAssertEqual(storage.bool(forKey: "translator.shortcut.enabled"), false)
        XCTAssertTrue(didNotify)
        XCTAssertFalse(plugin.rowState.isOn)
    }

    func testActionsReuseTranslationStartersAndMigrateLegacyBindings() async throws {
        var selectStartCount = 0
        let plugin = makePlugin(selectTranslationStarter: { selectStartCount += 1 })
        plugin.shortcutBindingResolver = { shortcutID in
            shortcutID == "translator.select-translation"
                ? ShortcutBinding(keyCode: UInt16(kVK_ANSI_D), modifiers: [.option])
                : nil
        }
        let reference = try XCTUnwrap(plugin.actionCatalogEntries.first?.reference)

        let result = try await plugin.beginAction(
            ActionInvocation(reference: reference, source: .test, mode: .foreground)
        ).result()

        XCTAssertEqual(plugin.actionDefinitions.map(\.key.actionID), [
            "select-translation",
            "screenshot-translation",
            "input-translation",
        ])
        XCTAssertEqual(plugin.legacyActionShortcutAssignments.count, 1)
        XCTAssertEqual(
            plugin.legacyActionShortcutAssignments.first?.legacyShortcutDefinitionID,
            "translator.select-translation"
        )
        XCTAssertEqual(result, .succeeded())
        XCTAssertEqual(selectStartCount, 1)
    }

    func testTranslationEntriesShareEditableMultiserviceWorkflow() async throws {
        let panel = RecordingTranslatorPanelController()
        let storage = TranslatorInMemoryPluginStorage()
        let plugin = TranslatorPlugin(
            context: PluginRuntimeContext(pluginID: "translator", storage: storage),
            accessibilityTrustProvider: { false },
            screenRecordingPermissionProvider: { false },
            secretStore: CountingTranslatorSecretStore(apiKey: nil),
            panelController: panel,
            selectedTextCapturePipeline: SelectedTextCapturePipeline(strategies: [FixtureSelectedTextCapture()]),
            screenshotRegionCapturer: FixtureScreenshotCapture(),
            ocrTextRecognizer: FixtureOCR(),
            translationProviderFactoryOverride: {
                .providers([
                    .init(id: "one", title: "One", provider: FixtureTranslationProvider(title: "One")),
                    .init(id: "two", title: "Two", provider: FixtureTranslationProvider(title: "Two")),
                    .init(id: "offline", title: "Offline", errorMessage: "Unavailable"),
                ])
            }
        )
        let input = ActionReference(key: ActionKey(providerID: "translator", actionID: "input-translation"))
        XCTAssertEqual(plugin.actionAvailability(for: input), .available)
        XCTAssertTrue(plugin.permissionRequirementIDs(for: input.key).isEmpty)

        for (actionID, source, text) in [
            ("select-translation", TranslatorQuerySource.selectedText, "Selected text"),
            ("screenshot-translation", .screenshot, "Recognized text"),
            ("input-translation", .input, "Typed text"),
        ] {
            let finished = expectation(description: actionID)
            panel.onSnapshot = { snapshot in
                if snapshot.phase == .success { finished.fulfill() }
            }
            let reference = ActionReference(key: ActionKey(providerID: "translator", actionID: actionID))
            _ = try plugin.beginAction(ActionInvocation(reference: reference, source: .test, mode: .foreground))
            if source == .input {
                XCTAssertEqual(panel.snapshot.phase, .idle)
                XCTAssertNil(panel.snapshot.sourceText)
                panel.onAction?(.submit("  \(text)  ", source: .french, target: .japanese))
            }
            await fulfillment(of: [finished], timeout: 5)
            XCTAssertEqual(panel.snapshot.querySource, source)
            XCTAssertEqual(panel.snapshot.sourceText, text)
            XCTAssertEqual(panel.snapshot.providerResults.map(\.phase), [.success, .success, .error])
            XCTAssertEqual(panel.snapshot.providerResults.compactMap(\.text), ["One: \(text)", "Two: \(text)"])
        }
        let pair = TranslatorLanguageSelection(source: .french, target: .japanese)
        XCTAssertEqual(panel.snapshot.languageSelection, pair)

        let retried = expectation(description: "Retry retains explicit languages")
        panel.onSnapshot = { snapshot in
            if snapshot.phase == .success { retried.fulfill() }
        }
        panel.onAction?(.retry)
        await fulfillment(of: [retried], timeout: 5)
        XCTAssertEqual(panel.snapshot.languageSelection, pair)

        let pasted = "Hello\nGood morning"
        XCTAssertNil(plugin.launcherContentMatch(for: pasted))
        let pastedTranslation = expectation(description: "Launcher text translates immediately")
        var sawOriginalBeforeSuccess = false
        panel.onSnapshot = { snapshot in
            if snapshot.phase == .idle, snapshot.sourceText == pasted { sawOriginalBeforeSuccess = true }
            if snapshot.phase == .success { pastedTranslation.fulfill() }
        }
        plugin.acceptLauncherContent(pasted, for: input)
        _ = try plugin.beginAction(.init(reference: input, source: .manual, mode: .foreground))
        XCTAssertTrue(sawOriginalBeforeSuccess)
        await fulfillment(of: [pastedTranslation], timeout: 5)
        XCTAssertEqual(panel.snapshot.sourceText, pasted)
        XCTAssertEqual(panel.snapshot.providerResults.compactMap(\.text), ["One: \(pasted)", "Two: \(pasted)"])

        _ = try plugin.beginAction(.init(reference: input, source: .manual, mode: .foreground))
        XCTAssertEqual(panel.snapshot.phase, .idle)
        XCTAssertNil(panel.snapshot.sourceText)
    }

    func testImportedEndpointRemainsQuarantinedWithoutChangingLocalConsentOrKeys() throws {
        for endpoint in ["https://imported.example/v1", "http://10.0.0.10:8000/gateway/v1", "http://[fd12::1]:8000/v1"] {
            let storage = TranslatorInMemoryPluginStorage()
            let secret = CountingTranslatorSecretStore(apiKey: "local-secret")
            let plugin = makePlugin(storage: storage, secretStore: secret)
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(plugin.makePortablePreferencesBackup())) as? [String: Any])
            var profiles = try XCTUnwrap(object["profiles"] as? [[String: Any]])
            profiles[0]["baseURL"] = endpoint
            object["profiles"] = profiles
            let incoming = try JSONSerialization.data(withJSONObject: object)
            XCTAssertTrue(plugin.restorePortablePreferencesReportingResult(from: incoming))
            XCTAssertTrue(plugin.restorePortablePreferencesReportingResult(from: incoming))
            XCTAssertNotNil(plugin.makePortablePreferencesBackup())
            let reloaded = makePlugin(storage: storage, secretStore: secret)
            let id = try XCTUnwrap(profiles[0]["id"] as? String)
            XCTAssertFalse(PortableCredentialAuthorization(storage: storage).allows(profileID: id, baseURL: endpoint))
            XCTAssertEqual(secret.loadCount, 0)
            XCTAssertEqual(secret.saveCount, 0)
            XCTAssertFalse(storage.bool(forKey: "preferences-backup.include-prompt-text"))
            XCTAssertNotNil(reloaded.saveConfiguration(OpenAICompatibleConfiguration(baseURL: endpoint, model: "test", promptTemplate: "{{text}}"), apiKey: "", languagePair: .init(first: .english, second: .simplifiedChinese)))
        }
    }

    func testFailedCredentialReplacementPreservesOnlyVerifiedUnchangedAccess() throws {
        for (changesKey, readFails) in [(false, false), (true, false), (false, true)] {
            let storage = TranslatorInMemoryPluginStorage()
            let secret = CountingTranslatorSecretStore(apiKey: "original-local-key")
            let plugin = makePlugin(storage: storage, secretStore: secret)
            let profile = TranslatorProviderProfile.defaultProfile()
            var edited = profile
            edited.baseURL = "https://changed.example/v1"
            secret.saveFailure = (changesKey, readFails)
            XCTAssertNotNil(plugin.saveConfiguration(profiles: [edited], apiKeys: [edited.id: "replacement-local-key"],
                languagePair: .init(first: .english, second: .simplifiedChinese)))
            let authorization = PortableCredentialAuthorization(storage: storage)
            let preservesAccess = !changesKey && !readFails
            XCTAssertEqual(authorization.allows(profileID: profile.id, baseURL: profile.baseURL), preservesAccess)
            XCTAssertFalse(authorization.allows(profileID: edited.id, baseURL: edited.baseURL))
            secret.saveFailure = nil
            let reloaded = makePlugin(storage: storage, secretStore: secret)
            XCTAssertEqual(TranslatorProviderProfileStore(storage: storage).loadProfiles(), [profile])
            XCTAssertEqual(reloaded.saveConfiguration(profiles: [profile], apiKeys: [:],
                languagePair: .init(first: .english, second: .simplifiedChinese)) == nil, preservesAccess)
        }
    }

    func testSavingOfficialServiceAuthorizesItsActualEndpoint() throws {
        let storage = TranslatorInMemoryPluginStorage()
        let secret = ValidationScopedTranslatorSecrets(legacy: nil, scoped: [:])
        let plugin = makePlugin(storage: storage, secretStore: secret)
        var draft = TranslatorProviderPreset.baidu.makeProfile(existingProfiles: [])
        draft.isEnabled = true
        draft.applicationID = "test-app-id"
        draft.baseURL = "https://old.example"
        let pair = TranslatorLanguagePair(first: .english, second: .simplifiedChinese)

        XCTAssertNil(plugin.saveConfiguration(profiles: [draft], apiKeys: [draft.id: "test-key"], languagePair: pair))
        let saved = try XCTUnwrap(TranslatorProviderProfileStore(storage: storage).loadProfiles().first)
        let authorization = PortableCredentialAuthorization(storage: storage)
        XCTAssertEqual(saved.baseURL, MachineTranslationEndpoint.baidu)
        XCTAssertTrue(authorization.allows(profileID: saved.id, baseURL: saved.baseURL))
        XCTAssertFalse(authorization.allows(profileID: saved.id, baseURL: draft.baseURL))

        let reloaded = makePlugin(storage: storage, secretStore: secret)
        XCTAssertNil(reloaded.saveConfiguration(profiles: [saved], apiKeys: [:], languagePair: pair))
        XCTAssertEqual(secret.scopedWriteCount, 1)
    }

    func testDisabledImportedProfileCannotAuthorizeUnsavedReplacementKey() throws {
        let storage = TranslatorInMemoryPluginStorage()
        let secret = CountingTranslatorSecretStore(apiKey: "existing-destination-secret")
        var local = TranslatorProviderProfile.defaultProfile()
        local.isEnabled = false
        let other = TranslatorProviderProfile(id: "other", name: "Other", baseURL: "https://other.example/v1")
        storage.set(try JSONEncoder().encode([local, other]), forKey: TranslatorConstants.StorageKey.providerProfiles)
        let plugin = makePlugin(storage: storage, secretStore: secret)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(plugin.makePortablePreferencesBackup())) as? [String: Any])
        var profiles = try XCTUnwrap(object["profiles"] as? [[String: Any]])
        local.baseURL = "https://imported.example/v1"
        profiles[0]["baseURL"] = local.baseURL
        object["profiles"] = profiles
        let incoming = try JSONSerialization.data(withJSONObject: object)
        XCTAssertTrue(plugin.restorePortablePreferencesReportingResult(from: incoming))

        XCTAssertNil(plugin.saveConfiguration(profiles: [local, other], apiKeys: [local.id: "replacement-key"],
            languagePair: .init(first: .english, second: .simplifiedChinese)))
        XCTAssertEqual(secret.saveCount, 0)
        XCTAssertFalse(PortableCredentialAuthorization(storage: storage).allows(profileID: local.id, baseURL: local.baseURL))

        let reopened = makePlugin(storage: storage, secretStore: secret)
        local.isEnabled = true
        XCTAssertNotNil(reopened.saveConfiguration(profiles: [local, other], apiKeys: [:],
            languagePair: .init(first: .english, second: .simplifiedChinese)))
        XCTAssertEqual(secret.loadCount, 0)
        XCTAssertEqual(secret.saveCount, 0)
        XCTAssertFalse(PortableCredentialAuthorization(storage: storage).allows(profileID: local.id, baseURL: local.baseURL))

        XCTAssertNil(reopened.saveConfiguration(profiles: [local, other], apiKeys: [local.id: "replacement-key"],
            languagePair: .init(first: .english, second: .simplifiedChinese)))
        XCTAssertEqual(secret.saveCount, 1)
        XCTAssertTrue(PortableCredentialAuthorization(storage: storage).allows(profileID: local.id, baseURL: local.baseURL))
    }

    func testCredentialValidationPrecedesAllProviderWrites() throws {
        for scenario in ["A-first-B-blank", "B-first-B-blank", "both-keys-present", "B-write-fails"] {
            let storage = TranslatorInMemoryPluginStorage()
            let profile = TranslatorProviderProfile.defaultProfile()
            let other = TranslatorProviderProfile(id: "other", name: "Other", baseURL: "https://other.example/v1")
            let secret = ValidationScopedTranslatorSecrets(legacy: nil, scoped: [profile.id: "original-local-key"])
            let plugin = makePlugin(storage: storage, secretStore: secret)
            XCTAssertNil(plugin.saveConfiguration(profiles: [profile], apiKeys: [:],
                languagePair: .init(first: .english, second: .simplifiedChinese)))
            let profiles = scenario == "B-first-B-blank" ? [other, profile] : [profile, other]
            var keys = [profile.id: "original-local-key"]
            if scenario == "both-keys-present" || scenario == "B-write-fails" { keys[other.id] = "other-key" }
            if scenario == "B-write-fails" { secret.rejectedProfileID = other.id }
            let error = plugin.saveConfiguration(profiles: profiles, apiKeys: keys,
                languagePair: .init(first: .english, second: .simplifiedChinese))
            let authorization = PortableCredentialAuthorization(storage: storage)
            let allowed = authorization.allows(profileID: profile.id, baseURL: profile.baseURL)
            XCTAssertEqual(error != nil, scenario != "both-keys-present")
            XCTAssertTrue(allowed)
            XCTAssertEqual(try secret.loadAPIKey(forProfileID: profile.id), "original-local-key")
            if error != nil { XCTAssertEqual(TranslatorProviderProfileStore(storage: storage).loadProfiles(), [profile]) }
            let reloaded = makePlugin(storage: storage, secretStore: secret)
            let retryError = reloaded.saveConfiguration(profiles: [profile], apiKeys: [:],
                languagePair: .init(first: .english, second: .simplifiedChinese))
            XCTAssertNil(retryError)

        }
    }

    func testFailedScopedReplacementVerifiesEffectiveLegacyKey() throws {
        for scenario in ["legacy-only-fail-before-write", "scoped-fail-before-write", "legacy-success", "legacy-partial-write-failure"] {
            let storage = TranslatorInMemoryPluginStorage()
            let profile = TranslatorProviderProfile.defaultProfile()
            let isScoped = scenario == "scoped-fail-before-write"
            let secret = ValidationScopedTranslatorSecrets(legacy: isScoped ? nil : "original-local-key",
                scoped: isScoped ? [profile.id:"original-local-key"] : [:])
            let plugin = makePlugin(storage: storage, secretStore: secret)
            XCTAssertNil(plugin.saveConfiguration(profiles: [profile], apiKeys: [:],
                languagePair: .init(first: .english, second: .simplifiedChinese)))
            secret.writeMode = scenario == "legacy-success" ? .success
                : scenario == "legacy-partial-write-failure" ? .writeThenFail : .failBeforeWrite
            let error = plugin.saveConfiguration(profiles: [profile], apiKeys: [profile.id:"replacement-local-key"],
                languagePair: .init(first: .english, second: .simplifiedChinese))
            let allowed = PortableCredentialAuthorization(storage: storage).allows(profileID: profile.id, baseURL: profile.baseURL)
            XCTAssertEqual(error != nil, scenario != "legacy-success")
            XCTAssertEqual(allowed, scenario != "legacy-partial-write-failure")
            if !isScoped { XCTAssertEqual(try secret.loadAPIKey(), "original-local-key") }
            if scenario == "legacy-only-fail-before-write" { XCTAssertNil(try secret.loadAPIKey(forProfileID: profile.id)) }
            let reloaded = makePlugin(storage: storage, secretStore: secret)
            let retryError = reloaded.saveConfiguration(profiles: [profile], apiKeys: [:],
                languagePair: .init(first: .english, second: .simplifiedChinese))
            XCTAssertEqual(retryError != nil, !allowed)

        }
    }

    func testMachineTranslationProfileRestoresWithoutItsSecret() throws {
        let secrets = CountingTranslatorSecretStore(apiKey: nil)
        let source = makePlugin(secretStore: secrets)
        var profile = TranslatorProviderPreset.baidu.makeProfile(existingProfiles: [])
        profile.id = "baidu-main"
        profile.isEnabled = true
        profile.applicationID = "baidu-app"
        let secret = "baidu-secret-value"
        XCTAssertNil(source.saveConfiguration(
            profiles: [profile],
            apiKeys: [profile.id: secret],
            languagePair: .init(first: .english, second: .simplifiedChinese)
        ))

        let backup = try XCTUnwrap(source.makePortablePreferencesBackup())
        let json = try XCTUnwrap(String(data: backup, encoding: .utf8))
        XCTAssertFalse(json.contains(secret))
        XCTAssertTrue(json.contains("baidu-app"))

        let destinationStorage = TranslatorInMemoryPluginStorage()
        let destinationSecrets = CountingTranslatorSecretStore(apiKey: nil)
        let destination = makePlugin(storage: destinationStorage, secretStore: destinationSecrets)
        XCTAssertTrue(destination.restorePortablePreferencesReportingResult(from: backup))
        let restored = try XCTUnwrap(
            TranslatorProviderProfileStore(storage: destinationStorage).loadProfiles().first { $0.id == "baidu-main" }
        )
        XCTAssertEqual(restored.kind, .baidu)
        XCTAssertEqual(restored.applicationID, "baidu-app")
        XCTAssertEqual(restored.baseURL, MachineTranslationEndpoint.baidu)
        XCTAssertEqual(destinationSecrets.saveCount, 0)
    }

    func testPortableRestoreRejectsMachineTranslationProfileOnUntrustedHost() throws {
        let source = makePlugin()
        var profile = TranslatorProviderPreset.deepL.makeProfile(existingProfiles: [])
        profile.id = "deepl-main"
        profile.isEnabled = true
        XCTAssertNil(source.saveConfiguration(
            profiles: [profile],
            apiKeys: [profile.id: "deepl-secret"],
            languagePair: .init(first: .english, second: .simplifiedChinese)
        ))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(source.makePortablePreferencesBackup())) as? [String: Any])
        var profiles = try XCTUnwrap(object["profiles"] as? [[String: Any]])
        profiles[0]["baseURL"] = "https://evil.example"
        object["profiles"] = profiles
        let tampered = try JSONSerialization.data(withJSONObject: object)

        XCTAssertFalse(makePlugin().restorePortablePreferencesReportingResult(from: tampered))
    }

    private func makePlugin(
        storage: TranslatorInMemoryPluginStorage? = nil,
        accessibilityTrustProvider: @escaping @MainActor @Sendable () -> Bool = { true },
        secretStore: (any TranslatorSecretStoring)? = nil,
        selectTranslationStarter: (() -> Void)? = nil
    ) -> TranslatorPlugin {
        let storage = storage ?? TranslatorInMemoryPluginStorage()
        return TranslatorPlugin(
            context: PluginRuntimeContext(pluginID: "translator", storage: storage),
            accessibilityTrustProvider: accessibilityTrustProvider,
            accessibilityTrustRequester: { _ in true },
            screenRecordingPermissionProvider: { true },
            selectTranslationStarter: selectTranslationStarter,
            secretStore: secretStore ?? CountingTranslatorSecretStore(apiKey: "sk-test"),
            panelController: RecordingTranslatorPanelController(),
            selectedTextCapturePipeline: SelectedTextCapturePipeline(strategies: [])
        )
    }
}

private final class CountingTranslatorSecretStore: TranslatorSecretStoring, @unchecked Sendable {
    private var apiKey: String?
    private(set) var saveCount = 0
    private(set) var loadCount = 0
    var saveFailure: (changesKey: Bool, readFails: Bool)?

    init(apiKey: String?) {
        self.apiKey = apiKey
    }

    func containsAPIKey() throws -> Bool {
        apiKey?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    func containsAPIKey(forProfileID _: String) throws -> Bool {
        try containsAPIKey()
    }

    func loadAPIKey() throws -> String? {
        loadCount += 1
        if saveCount > 0, saveFailure?.readFails == true { throw CocoaError(.fileReadUnknown) }
        return apiKey
    }

    func loadAPIKey(forProfileID _: String) throws -> String? {
        loadCount += 1
        if saveCount > 0, saveFailure?.readFails == true { throw CocoaError(.fileReadUnknown) }
        return apiKey
    }

    func saveAPIKey(_ apiKey: String) throws {
        saveCount += 1
        if let saveFailure {
            if saveFailure.changesKey { self.apiKey = apiKey }
            throw CocoaError(.fileWriteUnknown)
        }
        self.apiKey = apiKey
    }

    func saveAPIKey(_ apiKey: String, forProfileID _: String) throws {
        try saveAPIKey(apiKey)
    }

    func deleteAPIKey() throws {
        apiKey = nil
    }

    func deleteAPIKey(forProfileID _: String) throws {
        try deleteAPIKey()
    }
}

@MainActor
private final class RecordingTranslatorPanelController: TranslatorPanelControlling {
    var onAction: ((TranslatorPanelAction) -> Void)?
    var onSnapshot: ((TranslatorPanelSnapshot) -> Void)?
    private(set) var snapshot = TranslatorPanelSnapshot.idle

    func show(snapshot: TranslatorPanelSnapshot) { self.snapshot = snapshot }
    func update(snapshot: TranslatorPanelSnapshot) {
        self.snapshot = snapshot
        onSnapshot?(snapshot)
    }
    func close() {}
}

private struct FixtureSelectedTextCapture: SelectedTextCapturing {
    let strategyID = SelectedTextCaptureStrategyID.accessibility

    func capture(context: SelectedTextCaptureContext) async -> SelectedTextCaptureResult {
        .init(text: "Selected text", strategyID: strategyID, isEditable: false,
              sourceApplicationBundleID: nil, failureReason: nil)
    }
}

private struct FixtureScreenshotCapture: ScreenshotRegionCapturing {
    func captureRegion() async -> ScreenshotCaptureResult {
        let rect = CGRect(x: 0, y: 0, width: 100, height: 100)
        return .success(image: NSImage(size: rect.size), selectedRect: rect, screenFrame: rect)
    }
}

private struct FixtureOCR: OCRTextRecognizing {
    func recognizeText(in image: NSImage) async throws -> OCRTextRecognitionResult {
        .init(text: "Recognized text", lines: [])
    }
}

private struct FixtureTranslationProvider: TranslationProviding {
    let title: String

    func translate(text: String, languageSelection: TranslatorLanguageSelection) async throws -> TranslationResult {
        .init(providerTitle: title, text: "\(title): \(text)", sourceText: text, languageSelection: languageSelection)
    }
}

private final class ValidationScopedTranslatorSecrets: TranslatorSecretStoring, @unchecked Sendable {
    enum WriteMode { case success, failBeforeWrite, writeThenFail }
    private var legacy: String?
    private var scoped: [String: String]
    var rejectedProfileID: String?
    var writeMode = WriteMode.success
    private(set) var scopedWriteCount = 0
    init(legacy: String?, scoped: [String: String]) { self.legacy = legacy; self.scoped = scoped }
    func containsAPIKey() throws -> Bool { legacy != nil }
    func containsAPIKey(forProfileID profileID: String) throws -> Bool { scoped[profileID] != nil }
    func loadAPIKey() throws -> String? { legacy }
    func loadAPIKey(forProfileID profileID: String) throws -> String? { scoped[profileID] }
    func saveAPIKey(_ apiKey: String) throws { legacy = apiKey }
    func saveAPIKey(_ apiKey: String, forProfileID profileID: String) throws {
        scopedWriteCount += 1
        if profileID == rejectedProfileID || writeMode == .failBeforeWrite { throw CocoaError(.fileWriteUnknown) }
        scoped[profileID] = apiKey
        if writeMode == .writeThenFail { throw CocoaError(.fileWriteUnknown) }
    }
    func deleteAPIKey() throws { legacy = nil }
    func deleteAPIKey(forProfileID profileID: String) throws { scoped.removeValue(forKey: profileID) }
}
