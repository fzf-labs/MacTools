import Foundation
import XCTest
@testable import MacTools
import MacToolsPluginKit
import ActivityBarPlugin
import AIAssistantPlugin
import AIPromptsPlugin
import AppHotkeyPlugin
import AppleShortcutsPlugin
import AppVolumePlugin
import AutoInputPlugin
import CalendarPlugin
import ClipboardHistoryPlugin
import CloudflareR2Plugin
import ColorPickerPlugin
import DeviceBatteryPlugin
import DiskCleanPlugin
import DisplayBrightnessPlugin
import DisplayResolutionPlugin
import DisplayVolumePlugin
import DockLockPlugin
import DuoStatusPlugin
import EjectDiskPlugin
import FanControlPlugin
import FixDamagedAppPlugin
import HideNotchPlugin
import HostsPlugin
import ImageBatchPlugin
import InputRemappingPlugin
import InvoiceAssistantPlugin
import IPOverviewPlugin
import KeepAwakePlugin
import KeyStatsPlugin
import KillProcessPlugin
import LANFileSharePlugin
import LaunchControlPlugin
import LaunchpadPlugin
import MenuBarHiddenPlugin
import MiddleClickPlugin
import MouseEnhancerPlugin
import PhysicalCleanModePlugin
import PowerStatusPlugin
import ProgrammingPlugin
import QuitAppsPlugin
import RightClickPlugin
import SavedScriptsPlugin
import ScreenRecordingPlugin
import ScreenshotPlugin
import SidecarPlugin
import StorageExplorerPlugin
import SystemDataPlugin
import SystemSoftRestartPlugin
import SystemStatusPlugin
import TrackpadGesturesPlugin
import TranslatorPlugin
import VoiceControlPlugin
import WallpaperPlugin
import WindowLayoutsPlugin

@MainActor
final class AllPluginsRuntimeContractTests: XCTestCase {
    func testEveryPluginSatisfiesManifestAndRuntimeContracts() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("AllPluginsRuntimeContractTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let manifestsByID = try loadSourceManifestsByID()
        XCTAssertEqual(
            Set(Self.registrations.map(\.pluginID)),
            Set(manifestsByID.keys),
            "Every Plugins/*/plugin.json must be covered by AllPluginsRuntimeContractTests"
        )

        let itemIDRegex = try NSRegularExpression(pattern: "^[A-Za-z0-9._-]+$")
        for registration in Self.registrations {
            let pluginRoot = tempRoot.appendingPathComponent(registration.pluginID, isDirectory: true)
            let supportDir = pluginRoot.appendingPathComponent("support", isDirectory: true)
            let cacheDir = pluginRoot.appendingPathComponent("cache", isDirectory: true)
            let tmpDir = pluginRoot.appendingPathComponent("tmp", isDirectory: true)
            for dir in [supportDir, cacheDir, tmpDir] {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            let context = PluginRuntimeContext(
                pluginID: registration.pluginID,
                storage: ContractTestStorage(),
                supportDirectory: supportDir,
                cacheDirectory: cacheDir,
                temporaryDirectory: tmpDir
            )
            let provider = try registration.makeProvider(context)
            let plugins = provider.makePlugins()
            XCTAssertEqual(plugins.count, 1, "Each plugin bundle must return one instance: \(registration.pluginID)")
            let plugin = try XCTUnwrap(plugins.first, registration.pluginID)

            let manifest = try XCTUnwrap(manifestsByID[registration.pluginID], registration.pluginID)
            XCTAssertEqual(plugin.metadata.id, registration.pluginID, "plugin.json.id must equal runtime metadata.id")

            let capabilities = try XCTUnwrap(manifest["capabilities"] as? [String: Any], registration.pluginID)
            let declaredPanelKinds = Set(capabilities["panelItems"] as? [String] ?? [])
            let items = plugin.panelItems
            XCTAssertLessThanOrEqual(items.count, 256, "\(registration.pluginID) exceeds 256 panelItems limit")

            var seenItemIDs = Set<String>()
            for item in items {
                XCTAssertFalse(item.id.isEmpty, "\(registration.pluginID) has empty panel item ID")
                XCTAssertLessThanOrEqual(item.id.utf8.count, 128, "\(registration.pluginID)/\(item.id) exceeds 128 bytes")
                let range = NSRange(location: 0, length: item.id.utf16.count)
                XCTAssertNotNil(
                    itemIDRegex.firstMatch(in: item.id, range: range),
                    "\(registration.pluginID)/\(item.id) contains invalid item ID characters"
                )
                XCTAssertTrue(
                    seenItemIDs.insert(item.id).inserted,
                    "\(registration.pluginID) has duplicate panel item ID: \(item.id)"
                )
                XCTAssertTrue(
                    declaredPanelKinds.contains(item.kind.rawValue),
                    "\(registration.pluginID) emitted undeclared panelItem kind '\(item.kind.rawValue)'"
                )
            }

            let declaredSettings = capabilities["settings"] as? String
            switch (declaredSettings, plugin.settingsPage?.body) {
            case ("none", .none):
                break
            case ("form", .some(.form)):
                break
            case (_, .some(.workspace)):
                XCTFail("\(registration.pluginID) returned deprecated PluginSettingsPage.workspace")
            case ("none", .some):
                XCTFail("\(registration.pluginID) declares settings=none but returned a settingsPage")
            case ("form", .none):
                XCTFail("\(registration.pluginID) declares settings=form but returned nil settingsPage")
            default:
                XCTFail("\(registration.pluginID) mismatched capabilities.settings=\(String(describing: declaredSettings))")
            }

            let declaredPermissions = Set(manifest["permissions"] as? [String] ?? [])
            for requirement in plugin.permissionRequirements {
                XCTAssertFalse(requirement.id.isEmpty, "\(registration.pluginID) permission requirement has empty ID")
                if requirement.id == "full-disk-access" {
                    XCTAssertTrue(
                        declaredPermissions.contains("full-disk-access"),
                        "\(registration.pluginID) missing full-disk-access in plugin.json \(declaredPermissions)"
                    )
                    continue
                }
                switch requirement.kind {
                case .accessibility:
                    XCTAssertTrue(
                        declaredPermissions.contains("accessibility")
                            || declaredPermissions.contains("full-disk-access"),
                        "\(registration.pluginID) missing accessibility/full-disk-access in plugin.json \(declaredPermissions)"
                    )
                case .inputMonitoring:
                    XCTAssertTrue(
                        declaredPermissions.contains("inputMonitoring"),
                        "\(registration.pluginID) missing inputMonitoring in plugin.json \(declaredPermissions)"
                    )
                case .calendarFullAccess:
                    XCTAssertTrue(
                        declaredPermissions.contains("calendarFullAccess"),
                        "\(registration.pluginID) missing calendarFullAccess in plugin.json \(declaredPermissions)"
                    )
                case .automation:
                    XCTAssertTrue(
                        declaredPermissions.contains("automation"),
                        "\(registration.pluginID) missing automation in plugin.json \(declaredPermissions)"
                    )
                case .screenRecording:
                    XCTAssertTrue(
                        declaredPermissions.contains("screen-recording")
                            || declaredPermissions.contains("system-audio-recording"),
                        "\(registration.pluginID) missing screen-recording/system-audio-recording in plugin.json \(declaredPermissions)"
                    )
                case .microphone:
                    XCTAssertTrue(
                        declaredPermissions.contains("microphone"),
                        "\(registration.pluginID) missing microphone in plugin.json \(declaredPermissions)"
                    )
                case .finderExtension:
                    break
                }
            }

            if manifest["deferredWorkspace"] != nil {
                XCTAssertTrue(items.isEmpty, "\(registration.pluginID) deferredWorkspace must declare no panelItems")
                XCTAssertTrue(plugin.permissionRequirements.isEmpty, "\(registration.pluginID) deferredWorkspace must declare no permissions")
                XCTAssertTrue(plugin.shortcutDefinitions.isEmpty, "\(registration.pluginID) deferredWorkspace must declare no shortcuts")
                let actions = (plugin as? any PluginActionProviding)?.actionDefinitions ?? []
                XCTAssertTrue(actions.isEmpty, "\(registration.pluginID) deferredWorkspace must declare no actions")
                XCTAssertFalse(plugin is any PluginPortablePreferencesProviding, "\(registration.pluginID) deferredWorkspace must not provide backup")
            }
        }
    }

    private func loadSourceManifestsByID() throws -> [String: [String: Any]] {
        let repositoryRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let pluginDirs = try FileManager.default.contentsOfDirectory(
            at: repositoryRoot.appendingPathComponent("Plugins", isDirectory: true),
            includingPropertiesForKeys: nil
        )
        var result: [String: [String: Any]] = [:]
        for dir in pluginDirs {
            let manifestURL = dir.appendingPathComponent("plugin.json")
            guard FileManager.default.fileExists(atPath: manifestURL.path) else { continue }
            let data = try Data(contentsOf: manifestURL)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let id = try XCTUnwrap(json["id"] as? String)
            result[id] = json
        }
        return result
    }

    private struct Registration {
        let pluginID: String
        let makeProvider: (PluginRuntimeContext) throws -> any PluginProvider
    }

    private static let registrations: [Registration] = [
        .init(pluginID: "activity-bar", makeProvider: ActivityBarPluginFactory.makeProvider),
        .init(pluginID: "ai-assistant", makeProvider: AIAssistantPluginFactory.makeProvider),
        .init(pluginID: "ai-prompts", makeProvider: AIPromptsPluginFactory.makeProvider),
        .init(pluginID: "app-hotkey", makeProvider: AppHotkeyPluginFactory.makeProvider),
        .init(pluginID: "app-volume", makeProvider: AppVolumePluginFactory.makeProvider),
        .init(pluginID: "apple-shortcuts", makeProvider: AppleShortcutsPluginFactory.makeProvider),
        .init(pluginID: "auto-input", makeProvider: AutoInputPluginFactory.makeProvider),
        .init(pluginID: "calendar", makeProvider: CalendarPluginFactory.makeProvider),
        .init(pluginID: "clipboard", makeProvider: ClipboardHistoryPluginFactory.makeProvider),
        .init(pluginID: "cloudflare-r2", makeProvider: CloudflareR2PluginFactory.makeProvider),
        .init(pluginID: "color-picker", makeProvider: ColorPickerPluginFactory.makeProvider),
        .init(pluginID: "device-battery", makeProvider: DeviceBatteryPluginFactory.makeProvider),
        .init(pluginID: "disk-clean", makeProvider: DiskCleanPluginFactory.makeProvider),
        .init(pluginID: "display-brightness", makeProvider: DisplayBrightnessPluginFactory.makeProvider),
        .init(pluginID: "display-resolution", makeProvider: DisplayResolutionPluginFactory.makeProvider),
        .init(pluginID: "display-volume", makeProvider: DisplayVolumePluginFactory.makeProvider),
        .init(pluginID: "dock-lock", makeProvider: DockLockPluginFactory.makeProvider),
        .init(pluginID: "duo-status", makeProvider: DuoStatusPluginFactory.makeProvider),
        .init(pluginID: "eject-disk", makeProvider: EjectDiskPluginFactory.makeProvider),
        .init(pluginID: "fan-control", makeProvider: FanControlPluginFactory.makeProvider),
        .init(pluginID: "fix-damaged-app", makeProvider: FixDamagedAppPluginFactory.makeProvider),
        .init(pluginID: "hide-notch", makeProvider: HideNotchPluginFactory.makeProvider),
        .init(pluginID: "hosts", makeProvider: HostsPluginFactory.makeProvider),
        .init(pluginID: "image-batch", makeProvider: ImageBatchPluginFactory.makeProvider),
        .init(pluginID: "input-remapping", makeProvider: InputRemappingPluginFactory.makeProvider),
        .init(pluginID: "invoice-assistant", makeProvider: InvoiceAssistantPluginFactory.makeProvider),
        .init(pluginID: "ip-overview", makeProvider: IPOverviewPluginFactory.makeProvider),
        .init(pluginID: "keep-awake", makeProvider: KeepAwakePluginFactory.makeProvider),
        .init(pluginID: "key-stats", makeProvider: KeyStatsPluginFactory.makeProvider),
        .init(pluginID: "kill-process", makeProvider: KillProcessPluginFactory.makeProvider),
        .init(pluginID: "lan-file-share", makeProvider: LANFileSharePluginFactory.makeProvider),
        .init(pluginID: "launch-control", makeProvider: LaunchControlPluginFactory.makeProvider),
        .init(pluginID: "launchpad", makeProvider: LaunchpadPluginFactory.makeProvider),
        .init(pluginID: "menu-bar-hidden", makeProvider: MenuBarHiddenPluginFactory.makeProvider),
        .init(pluginID: "middle-click", makeProvider: MiddleClickPluginFactory.makeProvider),
        .init(pluginID: "mouse-enhancer", makeProvider: MouseEnhancerPluginFactory.makeProvider),
        .init(pluginID: "physical-clean-mode", makeProvider: PhysicalCleanModePluginFactory.makeProvider),
        .init(pluginID: "power-status", makeProvider: PowerStatusPluginFactory.makeProvider),
        .init(pluginID: "com.mactools.plugin.programming", makeProvider: ProgrammingPluginFactory.makeProvider),
        .init(pluginID: "quit-apps", makeProvider: QuitAppsPluginFactory.makeProvider),
        .init(pluginID: "right-click", makeProvider: RightClickPluginFactory.makeProvider),
        .init(pluginID: "saved-scripts", makeProvider: SavedScriptsPluginFactory.makeProvider),
        .init(pluginID: "screen-recording", makeProvider: ScreenRecordingPluginFactory.makeProvider),
        .init(pluginID: "screenshot", makeProvider: ScreenshotPluginFactory.makeProvider),
        .init(pluginID: "sidecar", makeProvider: SidecarPluginFactory.makeProvider),
        .init(pluginID: "com.mactools.plugin.storage-explorer", makeProvider: StorageExplorerPluginFactory.makeProvider),
        .init(pluginID: "system-data", makeProvider: SystemDataPluginFactory.makeProvider),
        .init(pluginID: "system-soft-restart", makeProvider: SystemSoftRestartPluginFactory.makeProvider),
        .init(pluginID: "system-status", makeProvider: SystemStatusPluginFactory.makeProvider),
        .init(pluginID: "trackpad-gestures", makeProvider: TrackpadGesturesPluginFactory.makeProvider),
        .init(pluginID: "translator", makeProvider: TranslatorPluginFactory.makeProvider),
        .init(pluginID: "voice-control", makeProvider: VoiceControlPluginFactory.makeProvider),
        .init(pluginID: "wallpaper", makeProvider: WallpaperPluginFactory.makeProvider),
        .init(pluginID: "window-layouts", makeProvider: WindowLayoutsPluginFactory.makeProvider),
    ]
}

@MainActor
private final class ContractTestStorage: PluginStorage {
    private var values: [String: Any] = [:]

    func object(forKey key: String) -> Any? { values[key] }
    func data(forKey key: String) -> Data? { values[key] as? Data }
    func string(forKey key: String) -> String? { values[key] as? String }
    func stringArray(forKey key: String) -> [String]? { values[key] as? [String] }
    func integer(forKey key: String) -> Int { values[key] as? Int ?? 0 }
    func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
    func removeObject(forKey key: String) { values.removeValue(forKey: key) }
    func migrateValueIfNeeded(fromLegacyKey legacyKey: String, to key: String) {
        guard values[key] == nil, let value = values.removeValue(forKey: legacyKey) else { return }
        values[key] = value
    }
}
