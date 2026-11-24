import Foundation
import MacToolsPluginKit

/// Recording preferences previously stored by the Screenshot plugin.
@MainActor
enum ScreenRecordingPreferenceMigration {
    static let marker = "migratedFromScreenshot"
    private static let keys = [
        "saveFolder", "recordingAutoZoom",
    ]

    static func migrate(into storage: any PluginStorage, defaults: UserDefaults) {
        guard storage.object(forKey: marker) == nil else { return }
        for key in keys where storage.object(forKey: key) == nil {
            if let value = defaults.object(forKey: "plugin.screenshot.\(key)") {
                storage.set(value, forKey: key)
            }
        }
        storage.set(true, forKey: marker)
    }
}

/// Screen Recording's capture session. Selection and recording live in this plugin and are not shared with Screenshot.
@MainActor
public final class ScreenRecordingSession {
    public var onStateChange: (() -> Void)? {
        didSet { coordinator.onStateChange = { [weak self] in self?.onStateChange?() } }
    }
    public var onError: ((String) -> Void)? {
        didSet { coordinator.onError = { [weak self] message in self?.onError?(message) } }
    }
    public var onOpenSettings: (() -> Void)? {
        didSet { coordinator.onOpenSettings = { [weak self] in self?.onOpenSettings?() } }
    }

    public var isRecording: Bool { coordinator.isRecording }
    public var isPreparingCapture: Bool { coordinator.isPreparingCapture }
    public var isBusy: Bool { coordinator.isBusy }
    public var saveFolder: URL {
        get { environment.saveFolder }
        set { environment.saveFolder = newValue }
    }
    public var recordingAutoZoom: Bool {
        get { environment.recordingAutoZoom }
        set { environment.recordingAutoZoom = newValue }
    }
    public var onPersistentPreferencesChange: (() -> Void)? {
        get { environment.onPersistentPreferencesChange }
        set { environment.onPersistentPreferencesChange = newValue }
    }
    public var supportsRecording: Bool {
        if #available(macOS 15, *) { return true }
        return false
    }

    private let environment: RecordingEnvironment
    private let coordinator: RecordingCoordinator

    public init(context: PluginRuntimeContext, defaults: UserDefaults = .standard) {
        ScreenRecordingPreferenceMigration.migrate(into: context.storage, defaults: defaults)
        environment = RecordingEnvironment(
            storage: context.storage,
            localization: PluginLocalization(bundle: context.resourceBundle)
        )
        coordinator = RecordingCoordinator(environment: environment)
    }

    public func prepare() { coordinator.prepareCaptureSurfaces() }
    public func refreshDisplayTopology() { coordinator.refreshDisplayTopology() }
    public func cancel() { coordinator.cancel() }
    public func toggle() { coordinator.capture(entry: .record) }
    public func string(_ key: String, _ defaultValue: String) -> String { environment.string(key, defaultValue) }
    public func portableBackup() -> Data? { environment.portableBackup() }
    public func restorePortableBackup(_ data: Data) -> Bool { environment.restorePortableBackup(data) }
}
