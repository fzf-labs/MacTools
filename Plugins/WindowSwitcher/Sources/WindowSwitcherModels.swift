import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import MacToolsPluginKit

enum WindowSwitcherConstants {
    static let pluginID = "window-switcher"
    static let shortcutDefinitionID = "switcher"
    static let shortcutActionID = "switch"
    static let accessibilityPermissionID = "accessibility"
    static let currentAppShortcutID = "current-app"
    static let currentAppActionID = "switch-current-app"
}

enum WindowSwitcherMode: String, Codable, CaseIterable, Identifiable {
    case keyWindow
    case searchSelect
    case directCycle

    var id: String { rawValue }

    var next: WindowSwitcherMode {
        switch self {
        case .searchSelect: .directCycle
        case .directCycle: .keyWindow
        case .keyWindow: .searchSelect
        }
    }
}

enum WindowSwitcherSortMode: String, Codable, CaseIterable, Identifiable {
    case recentUse
    case fixed

    var id: String { rawValue }
}

enum WindowSwitcherLayout: String, Codable {
    case grid, list
}

struct WindowSwitcherConfiguration: Codable, Equatable {
    var isEnabled: Bool
    var mode: WindowSwitcherMode
    var sortMode: WindowSwitcherSortMode
    var protectsLegacyCommands = false
    var interactionVersion: Int = 2
    var usesCompanionDefaults: Bool = true
    var showsPreview: Bool = true
    var preferredLayout: WindowSwitcherLayout? = nil
    var includesMinimizedWindows = true
    var includesOtherDesktopWindows = true
    var includesFullscreenSpaceWindows = true

    init(
        isEnabled: Bool,
        mode: WindowSwitcherMode,
        sortMode: WindowSwitcherSortMode
    ) {
        self.isEnabled = isEnabled
        self.mode = mode
        self.sortMode = sortMode
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        self.mode = try container.decodeIfPresent(WindowSwitcherMode.self, forKey: .mode) ?? .keyWindow
        // Only the experimental search builds wrote companion-default metadata.
        // Stable keyWindow profiles keep their assigned-key behavior.
        if mode == .keyWindow, !container.contains(.interactionVersion), container.contains(.usesCompanionDefaults) {
            mode = .searchSelect
        }
        protectsLegacyCommands = try container.decodeIfPresent(Bool.self, forKey: .protectsLegacyCommands)
            ?? !container.contains(.interactionVersion)
        self.sortMode = try container.decodeIfPresent(WindowSwitcherSortMode.self, forKey: .sortMode) ?? .recentUse
        // Existing installations keep their inherited Command-Tab binding until
        // they explicitly choose the companion preset. Custom bindings are untouched.
        self.usesCompanionDefaults = try container.decodeIfPresent(Bool.self, forKey: .usesCompanionDefaults) ?? false
        self.showsPreview = try container.decodeIfPresent(Bool.self, forKey: .showsPreview) ?? false
        self.preferredLayout = try container.decodeIfPresent(WindowSwitcherLayout.self, forKey: .preferredLayout)
        self.includesMinimizedWindows = try container.decodeIfPresent(Bool.self, forKey: .includesMinimizedWindows) ?? true
        self.includesOtherDesktopWindows = try container.decodeIfPresent(Bool.self, forKey: .includesOtherDesktopWindows) ?? true
        self.includesFullscreenSpaceWindows = try container.decodeIfPresent(Bool.self, forKey: .includesFullscreenSpaceWindows) ?? true
    }

    var listingPolicy: WindowSwitcherListingPolicy {
        WindowSwitcherListingPolicy(
            includesMinimizedWindows: includesMinimizedWindows,
            includesOtherDesktopWindows: includesOtherDesktopWindows,
            includesFullscreenSpaceWindows: includesFullscreenSpaceWindows
        )
    }

    static let `default` = WindowSwitcherConfiguration(
        isEnabled: true,
        mode: .searchSelect,
        sortMode: .recentUse
    )

    private enum CodingKeys: String, CodingKey {
        case isEnabled
        case mode
        case sortMode
        case protectsLegacyCommands
        case interactionVersion
        case usesCompanionDefaults
        case showsPreview
        case preferredLayout
        case includesMinimizedWindows
        case includesOtherDesktopWindows
        case includesFullscreenSpaceWindows
    }
}

@MainActor
final class WindowSwitcherStore: ObservableObject {
    private enum Keys {
        static let configuration = "configuration"
        static let shortcutBindings = "shortcut-bindings"
        static let obsoleteShortcutAssignments = "shortcut-assignments"
    }

    @Published private(set) var configuration: WindowSwitcherConfiguration

    private let storage: PluginStorage
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(storage: PluginStorage) {
        self.storage = storage
        _ = Self.portableStore(storage: storage).recover()
        if let data = storage.data(forKey: Keys.configuration),
           let loaded = try? decoder.decode(WindowSwitcherConfiguration.self, from: data) {
            self.configuration = loaded
        } else if storage.object(forKey: Keys.configuration) != nil || storage.object(forKey: Keys.shortcutBindings) != nil
                    || storage.object(forKey: Keys.obsoleteShortcutAssignments) != nil {
            // Older default-mode users did not necessarily save configuration.
            // Letter assignment storage is evidence of an existing installation.
            var legacy = WindowSwitcherConfiguration.default
            legacy.mode = .keyWindow
            legacy.usesCompanionDefaults = false
            self.configuration = legacy
        } else {
            self.configuration = .default
        }

        if storage.object(forKey: Keys.shortcutBindings) != nil || configuration.mode == .keyWindow {
            configuration.protectsLegacyCommands = true
        }
        // Persist the interaction version so explicit legacy choices cannot be
        // mistaken for experimental search profiles on the next launch.
        persist()
    }

    private struct PortableConfiguration: Codable, Equatable {
        let isEnabled: Bool
        let mode: WindowSwitcherMode
        let sortMode: WindowSwitcherSortMode
        let showsPreview: Bool
        let preferredLayout: WindowSwitcherLayout?
        let includesMinimizedWindows: Bool
        let includesOtherDesktopWindows: Bool
        let includesFullscreenSpaceWindows: Bool
    }
    private struct PortablePreferences: Codable {
        let formatVersion: Int
        let configuration: PortableConfiguration
        // Keep the empty field so older versions can read newly exported preferences.
        let manualAppBindings: [String: String]?
    }
    var onPersistentPreferencesChange: (() -> Void)?
    private static func portableStore(storage: any PluginStorage) -> PortablePreferencesStore {
        PortablePreferencesStore(storage: storage, fields: [
            Keys.configuration: .data(try! JSONEncoder().encode(WindowSwitcherConfiguration.default), maximumBytes: 16_384) {
                (try? JSONDecoder().decode(WindowSwitcherConfiguration.self, from: $0)) != nil
            },
            // Finish any restore journal created before positional keys replaced saved bindings.
            Keys.shortcutBindings: .data(Data(), maximumBytes: 256 * 1_024) { _ in true }
        ])
    }
    private var portableStore: PortablePreferencesStore { Self.portableStore(storage: storage) }
    private func portableConfiguration(_ value: WindowSwitcherConfiguration) -> PortableConfiguration {
        PortableConfiguration(isEnabled: value.isEnabled, mode: value.mode, sortMode: value.sortMode,
            showsPreview: value.showsPreview, preferredLayout: value.preferredLayout,
            includesMinimizedWindows: value.includesMinimizedWindows, includesOtherDesktopWindows: value.includesOtherDesktopWindows,
            includesFullscreenSpaceWindows: value.includesFullscreenSpaceWindows)
    }
    private func decodedPortable(_ data: Data) -> PortablePreferences? {
        guard data.count <= 128 * 1_024, let payload = try? decoder.decode(PortablePreferences.self, from: data), payload.formatVersion == 1 else { return nil }
        return payload
    }
    func portableBackup() -> Data? {
        guard portableStore.backup() != nil else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(PortablePreferences(formatVersion: 1, configuration: portableConfiguration(configuration), manualAppBindings: [:])),
              decodedPortable(data) != nil else { return nil }
        return data
    }
    func restorePortableBackup(_ data: Data) -> Bool {
        guard let payload = decodedPortable(data) else { return false }
        var candidate = configuration
        candidate.isEnabled = payload.configuration.isEnabled
        candidate.mode = payload.configuration.mode
        candidate.sortMode = payload.configuration.sortMode
        candidate.showsPreview = payload.configuration.showsPreview
        candidate.preferredLayout = payload.configuration.preferredLayout
        candidate.includesMinimizedWindows = payload.configuration.includesMinimizedWindows
        candidate.includesOtherDesktopWindows = payload.configuration.includesOtherDesktopWindows
        candidate.includesFullscreenSpaceWindows = payload.configuration.includesFullscreenSpaceWindows
        if candidate.mode == .keyWindow { candidate.protectsLegacyCommands = true }
        guard let configData = try? encoder.encode(candidate),
              portableStore.commit([Keys.configuration: .data(configData)]) else { return false }
        let changed = portableConfiguration(configuration) != payload.configuration
        configuration = candidate
        if changed { onPersistentPreferencesChange?() }
        return true
    }

    func setMode(_ mode: WindowSwitcherMode) {
        var candidate = configuration
        candidate.mode = mode
        if mode == .keyWindow { candidate.protectsLegacyCommands = true }
        _ = commitConfiguration(candidate)
    }
    func setSortMode(_ value: WindowSwitcherSortMode) { var candidate = configuration; candidate.sortMode = value; _ = commitConfiguration(candidate) }
    func setEnabled(_ value: Bool) { var candidate = configuration; candidate.isEnabled = value; _ = commitConfiguration(candidate) }
    func useCompanionDefaults() { var candidate = configuration; candidate.usesCompanionDefaults = true; _ = commitConfiguration(candidate) }
    func setShowsPreview(_ value: Bool) { var candidate = configuration; candidate.showsPreview = value; _ = commitConfiguration(candidate) }
    func setIncludesMinimizedWindows(_ value: Bool) { var candidate = configuration; candidate.includesMinimizedWindows = value; _ = commitConfiguration(candidate) }
    func setIncludesOtherDesktopWindows(_ value: Bool) { var candidate = configuration; candidate.includesOtherDesktopWindows = value; _ = commitConfiguration(candidate) }
    func setIncludesFullscreenSpaceWindows(_ value: Bool) { var candidate = configuration; candidate.includesFullscreenSpaceWindows = value; _ = commitConfiguration(candidate) }
    func setPreferredLayout(_ value: WindowSwitcherLayout) { var candidate = configuration; candidate.preferredLayout = value; _ = commitConfiguration(candidate) }

    private func persist() { _ = commitConfiguration(configuration) }

    @discardableResult
    private func commitConfiguration(_ candidate: WindowSwitcherConfiguration) -> Bool {
        let previous = storage.data(forKey: Keys.configuration).flatMap { try? decoder.decode(WindowSwitcherConfiguration.self, from: $0) }
        guard let data = try? encoder.encode(candidate), portableStore.commit([Keys.configuration: .data(data)]) else { return false }
        configuration = candidate
        if previous.map({ portableConfiguration($0) != portableConfiguration(candidate) }) ?? true { onPersistentPreferencesChange?() }
        return true
    }


}

struct WindowSwitcherAppEntry: Identifiable {
    var id: String
    var processIdentifier: pid_t
    let bundleIdentifier: String?
    let appName: String
    var windowTitle: String?
    let icon: NSImage?
    let windowElement: AXUIElement?
    let isMinimized: Bool
    var workerWindowID: String? = nil
    var windowNumber: CGWindowID?
    let windowBounds: CGRect?
    let applicationLaunchDate: Date?
    var shortcutToken: String?
    var bounds: CGRect = .zero
    var isHidden: Bool = false
    var metadataUnavailable: Bool = false
    var displayNameContext: String? = nil
    var displayID: UInt32? = nil
    var axWorkerPID: pid_t? = nil
    var windowOwnerPID: pid_t? = nil
    /// Capture candidates may be owned by a compositor helper that differs
    /// from both the host and the AX worker. Only catalog-verified related
    /// processes are allowed to participate in cross-process preview matching.
    var previewProcessIdentifiers: Set<pid_t> = []
    var isOnOtherDesktop: Bool = false
    var isOnFullscreenSpace: Bool = false

    init(
        id: String,
        processIdentifier: pid_t,
        bundleIdentifier: String?,
        appName: String,
        windowTitle: String?,
        icon: NSImage?,
        windowElement: AXUIElement?,
        isMinimized: Bool,
        windowNumber: CGWindowID? = nil,
        windowBounds: CGRect? = nil,
        applicationLaunchDate: Date? = nil,
        shortcutToken: String?,
        bounds: CGRect = .zero,
        isHidden: Bool = false,
        metadataUnavailable: Bool = false,
        displayNameContext: String? = nil,
        displayID: UInt32? = nil
    ) {
        self.id = id
        self.processIdentifier = processIdentifier
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.windowTitle = windowTitle
        self.icon = icon
        self.windowElement = windowElement
        self.isMinimized = isMinimized
        self.windowNumber = windowNumber
        self.windowBounds = windowBounds
        self.applicationLaunchDate = applicationLaunchDate
        self.shortcutToken = shortcutToken
        self.bounds = bounds == .zero ? windowBounds ?? .zero : bounds
        self.isHidden = isHidden
        self.metadataUnavailable = metadataUnavailable
        self.displayNameContext = displayNameContext
        self.displayID = displayID
    }

    var displayName: String {
        guard let title = cleanWindowTitle else {
            return isWindowEntry ? "\(appName) — 无标题窗口" : appName
        }

        return title
    }

    func localizedGridTitle(using localization: PluginLocalization) -> String {
        if let title = cleanWindowTitle { return title }
        return appName
    }

    func localizedDisplayName(using localization: PluginLocalization) -> String {
        guard let title = cleanWindowTitle else {
            return isWindowEntry ? localization.format("window.untitled", defaultValue: "%@ — 无标题窗口", appName) : appName
        }
        return title
    }

    var displaySubtitle: String? {
        guard let title = cleanWindowTitle,
              title.caseInsensitiveCompare(appName) != .orderedSame
        else {
            return nil
        }

        return appName
    }

    var shortcutDisplay: String? {
        shortcutToken.flatMap(WindowSwitcherSelectionShortcut.init(storageValue:))?.displayValue
    }

    var isWindowEntry: Bool {
        windowElement != nil || windowNumber != nil
    }

    var owningProcessIdentifier: pid_t {
        windowOwnerPID ?? processIdentifier
    }

    var appIdentifier: String {
        if let bundleIdentifier, !bundleIdentifier.isEmpty {
            return "bundle:\(bundleIdentifier)"
        }

        return "pid:\(processIdentifier)"
    }

    private var cleanWindowTitle: String? {
        guard let title = windowTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty
        else {
            return nil
        }

        return title
    }
}

struct WindowSwitcherSelectionShortcut: Equatable {
    private static let commandPrefix = "cmd+"

    let key: String
    let usesCommand: Bool

    init?(key: String, usesCommand: Bool) {
        let normalizedKey = key.lowercased()
        guard Self.isAllowedKey(normalizedKey) else {
            return nil
        }

        self.key = normalizedKey
        self.usesCommand = usesCommand
    }

    init?(storageValue: String) {
        let normalized = storageValue.lowercased()
        let usesCommand = normalized.hasPrefix(Self.commandPrefix)
        let key = usesCommand
            ? String(normalized.dropFirst(Self.commandPrefix.count))
            : normalized
        self.init(key: key, usesCommand: usesCommand)
    }

    var storageValue: String {
        usesCommand ? Self.commandPrefix + key : key
    }

    var displayValue: String {
        (usesCommand ? "⌘" : "") + key.uppercased()
    }

    private static func isAllowedKey(_ key: String) -> Bool {
        guard key.unicodeScalars.count == 1,
              let scalar = key.unicodeScalars.first
        else {
            return false
        }

        return (scalar.value >= 97 && scalar.value <= 122)
            || (scalar.value >= 48 && scalar.value <= 57)
    }
}

extension WindowSwitcherAppEntry: Equatable {
    static func == (lhs: WindowSwitcherAppEntry, rhs: WindowSwitcherAppEntry) -> Bool {
        lhs.id == rhs.id
            && lhs.displayName == rhs.displayName
            && lhs.displaySubtitle == rhs.displaySubtitle
            && lhs.shortcutToken == rhs.shortcutToken
            && lhs.isMinimized == rhs.isMinimized
            && lhs.isHidden == rhs.isHidden
            && lhs.metadataUnavailable == rhs.metadataUnavailable
            && lhs.bounds == rhs.bounds
            && lhs.windowNumber == rhs.windowNumber
            && lhs.displayNameContext == rhs.displayNameContext
            && lhs.displayID == rhs.displayID
            && lhs.axWorkerPID == rhs.axWorkerPID
            && lhs.windowOwnerPID == rhs.windowOwnerPID
            && lhs.previewProcessIdentifiers == rhs.previewProcessIdentifiers
            && lhs.isOnOtherDesktop == rhs.isOnOtherDesktop
            && lhs.isOnFullscreenSpace == rhs.isOnFullscreenSpace
    }
}

enum WindowSwitcherPositionKeys {
    private static let letters = Array("fjdkslagheiruwoqpcmvnxbzty").map(String.init)
    private static let plain = letters + Array("1234567890").map(String.init)
    private static let tokens = plain + plain.filter { $0 != "f" }.map { "cmd+\($0)" }

    static func label(_ entries: [WindowSwitcherAppEntry]) -> [WindowSwitcherAppEntry] {
        entries.enumerated().map { index, entry in
            var entry = entry
            entry.shortcutToken = tokens.indices.contains(index) ? tokens[index] : nil
            return entry
        }
    }
}

enum WindowSwitcherShortcutBindingStore {
    static let defaultBinding = ShortcutBinding(
        keyCode: UInt16(kVK_Tab),
        modifiers: .option
    )
    static let legacyBinding = ShortcutBinding(keyCode: UInt16(kVK_Tab), modifiers: .command)
    static let currentAppBinding = ShortcutBinding(keyCode: UInt16(kVK_ANSI_Grave), modifiers: .command)

    private static let defaultsKey = "shortcut.customization.\(itemID)"

    static var itemID: String {
        "\(WindowSwitcherConstants.pluginID).shortcut.\(WindowSwitcherConstants.shortcutDefinitionID)"
    }

    static func resolvedBinding(userDefaults: UserDefaults = .standard) -> ShortcutBinding? {
        resolvedBinding(id: WindowSwitcherConstants.shortcutDefinitionID, defaultBinding: defaultBinding, userDefaults: userDefaults)
    }

    static func resolvedBinding(id: String, defaultBinding: ShortcutBinding?, userDefaults: UserDefaults = .standard) -> ShortcutBinding? {
        let key = "shortcut.customization.\(WindowSwitcherConstants.pluginID).shortcut.\(id)"
        guard let data = userDefaults.data(forKey: key) else {
            return defaultBinding
        }

        do {
            let customization = try JSONDecoder().decode(ShortcutCustomization.self, from: data)
            return ShortcutStoreResolve.resolve(customization: customization, defaultBinding: defaultBinding)
        } catch {
            return defaultBinding
        }
    }
}

private enum ShortcutStoreResolve {
    static func resolve(customization: ShortcutCustomization, defaultBinding: ShortcutBinding?) -> ShortcutBinding? {
        switch customization {
        case .inheritDefault:
            return defaultBinding
        case let .custom(binding):
            return binding
        case .cleared:
            return nil
        }
    }
}
