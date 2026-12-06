import AppKit
import Foundation
import MacToolsPluginKit
import XCTest

@testable import ScreenRecordingPlugin

@MainActor
final class ScreenRecordingPluginTests: XCTestCase {
    func testRecordingChooserFitsEveryTargetAndRoutesKeyboardSelection() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let environment = RecordingEnvironment(context: context(RecordingTestStorage()))
        let targets: [(RecordingControlsView.TargetKind, String)] = [
            (.display, "display"), (.region, "region"), (.application, "application"), (.window, "window"),
        ]
        func descendants(of view: NSView) -> [NSView] {
            view.subviews.flatMap { [$0] + descendants(of: $0) }
        }
        for (index, (target, identifier)) in targets.enumerated() {
            let panel = RecordingModePanel(environment: environment, screen: screen)
            defer { panel.close() }
            let content = try XCTUnwrap(panel.contentView)
            content.layoutSubtreeIfNeeded()
            let control = try XCTUnwrap(descendants(of: content).first {
                $0.accessibilityIdentifier() == "screen-recording.launcher.\(identifier)"
            })
            let rect = control.convert(control.bounds, to: content)
            XCTAssertFalse(rect.isEmpty)
            XCTAssertTrue(content.bounds.contains(rect))
            XCTAssertFalse(control.isHiddenOrHasHiddenAncestor)

            func key(_ code: UInt16, characters: String) throws -> NSEvent {
                try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: panel.windowNumber, context: nil, characters: characters,
                    charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
            }
            var selections: [RecordingControlsView.TargetKind] = []
            panel.onChoose = { selections.append($0) }
            for _ in 0..<index {
                panel.keyDown(with: try key(124, characters: "\u{F703}"))
            }
            let confirm = try key(36, characters: "\r")
            panel.keyDown(with: confirm)
            panel.keyDown(with: confirm)
            XCTAssertEqual(selections, [target])
        }
    }

    func testDeclaredSettingsEditRecordingPreferences() throws {
        let storage = RecordingTestStorage()
        let folder = URL(fileURLWithPath: "/tmp/recording-settings-test", isDirectory: true)
        var selection = folder
        var revealed: URL?
        let plugin = ScreenRecordingPlugin(
            context: context(storage), defaults: emptyDefaults(), screenAccess: { true },
            folderPicker: { _ in selection }, revealFolder: { revealed = $0 }
        )
        let page = try XCTUnwrap(plugin.settingsPage)
        guard case let .form(sections) = page.body,
              let saveSection = sections.first(where: { $0.id == "save" }),
              case let .rows(saveRows) = saveSection.content,
              let folderRow = saveRows.first,
              case let .folderLocation(location) = folderRow.control,
              let recordingSection = sections.first(where: { $0.id == "recording" }),
              case let .rows(recordingRows) = recordingSection.content,
              let zoomRow = recordingRows.first,
              case let .toggle(zoomEnabled) = zoomRow.control else {
            return XCTFail("Expected the shared folder and toggle settings controls")
        }

        plugin.handleSettingsAction(.invoke(controlID: folderRow.id))
        plugin.handleSettingsAction(.invoke(controlID: location.revealActionID))
        plugin.handleSettingsAction(.setBoolean(controlID: zoomRow.id, value: !zoomEnabled))
        XCTAssertEqual(revealed, folder)
        XCTAssertEqual(storage.string(forKey: "saveFolder"), folder.path)
        XCTAssertEqual(storage.object(forKey: "recordingAutoZoom") as? Bool, !zoomEnabled)

        selection = try XCTUnwrap(URL(string: "https://example.com/"))
        plugin.handleSettingsAction(.invoke(controlID: folderRow.id))
        XCTAssertEqual(storage.string(forKey: "saveFolder"), folder.path)
    }

    func testRecordingPreferencesMigrateFromScreenshotAndStayPortable() throws {
        let suite = "ScreenRecordingMigration-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("/tmp/existing-recordings", forKey: "plugin.screenshot.saveFolder")
        defaults.set(false, forKey: "plugin.screenshot.recordingAutoZoom")

        let sourceStorage = RecordingTestStorage()
        let source = ScreenRecordingPlugin(context: context(sourceStorage), defaults: defaults)
        XCTAssertEqual(sourceStorage.string(forKey: "saveFolder"), "/tmp/existing-recordings")
        XCTAssertEqual(sourceStorage.object(forKey: "recordingAutoZoom") as? Bool, false)
        XCTAssertEqual(sourceStorage.object(forKey: "migratedFromScreenshot") as? Bool, true)

        let destinationStorage = RecordingTestStorage()
        destinationStorage.set("/tmp/untouched", forKey: "saveFolder")
        destinationStorage.set(true, forKey: "recordingAutoZoom")
        let destination = ScreenRecordingPlugin(context: context(destinationStorage), defaults: defaults)
        XCTAssertTrue(destination.restorePortablePreferencesReportingResult(from: try XCTUnwrap(source.makePortablePreferencesBackup())))
        XCTAssertEqual(destinationStorage.object(forKey: "recordingAutoZoom") as? Bool, false)
        XCTAssertEqual(destinationStorage.string(forKey: "saveFolder"), "/tmp/untouched")
    }

    func testPanelShortcutAndPermissionContracts() {
        let plugin = ScreenRecordingPlugin(context: context(RecordingTestStorage()), defaults: emptyDefaults())
        XCTAssertEqual(plugin.metadata.id, "screen-recording")
        XCTAssertEqual(plugin.launcherRole(for: ActionReference(key: plugin.actionDefinitions[0].key)), .pluginFeature)
        XCTAssertNil(plugin.launcherRole(for: ActionReference(key: ActionKey(providerID: "screen-recording", actionID: "missing"))))
        XCTAssertEqual(plugin.actionDefinitions.map(\.key.actionID), ["record"])
        XCTAssertEqual(plugin.shortcutDefinitions.map(\.actionID), ["record"])
        XCTAssertEqual(plugin.permissionRequirementIDs(for: plugin.actionDefinitions[0].key), ["screen-recording"])
        XCTAssertEqual(plugin.actionDefinitions[0].externalInvocationPolicy, .unavailable)
        if #available(macOS 15, *) {
            XCTAssertTrue(plugin.rowState.isAvailable)
        } else {
            XCTAssertFalse(plugin.rowState.isAvailable)
            XCTAssertFalse(plugin.actionAvailability(for: ActionReference(
                key: ActionKey(providerID: "screen-recording", actionID: "record")
            )).isAvailable)
        }
    }

    func testShortcutStartsAndUnknownActionsDoNot() {
        var starts = 0
        let plugin = ScreenRecordingPlugin(
            context: context(RecordingTestStorage()),
            defaults: emptyDefaults(),
            screenAccess: { true },
            toggle: { starts += 1 }
        )
        plugin.handleShortcutAction(id: "capture")
        plugin.handleAction(.invokeAction(controlID: "unknown"))
        XCTAssertEqual(starts, 0)
        guard #available(macOS 15, *) else { return }
        plugin.handleShortcutAction(id: "record")
        plugin.handleAction(.invokeAction(controlID: "execute"))
        XCTAssertEqual(starts, 2)
    }

    private func context(_ storage: RecordingTestStorage) -> PluginRuntimeContext {
        PluginRuntimeContext(pluginID: "screen-recording", storage: storage)
    }

    private func emptyDefaults() -> UserDefaults {
        let name = "ScreenRecordingEmpty-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }
}

@MainActor
private final class RecordingTestStorage: PluginStorage {
    private var values: [String: Any] = [:]
    func object(forKey key: String) -> Any? { values[key] }
    func data(forKey key: String) -> Data? { values[key] as? Data }
    func string(forKey key: String) -> String? { values[key] as? String }
    func stringArray(forKey key: String) -> [String]? { values[key] as? [String] }
    func integer(forKey key: String) -> Int { values[key] as? Int ?? 0 }
    func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
    func removeObject(forKey key: String) { values.removeValue(forKey: key) }
    func migrateValueIfNeeded(fromLegacyKey legacyKey: String, to key: String) {}
}
