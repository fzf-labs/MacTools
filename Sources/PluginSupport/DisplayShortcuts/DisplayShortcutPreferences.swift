import Combine
import Foundation
import MacToolsPluginKit

@MainActor
final class DisplayShortcutPreferences: ObservableObject {
    enum TargetMode: String, CaseIterable, Identifiable {
        case followsMouse
        case allDisplays

        var id: String { rawValue }

        func title(localization: PluginLocalization) -> String {
            switch self {
            case .followsMouse:
                localization.string("settings.shortcutTarget.followsMouse", defaultValue: "跟随鼠标")
            case .allDisplays:
                localization.string("settings.shortcutTarget.allDisplays", defaultValue: "所有显示器")
            }
        }

        func description(localization: PluginLocalization) -> String {
            switch self {
            case .followsMouse:
                localization.string(
                    "settings.shortcutTarget.followsMouseDescription",
                    defaultValue: "只调整光标所在屏幕。"
                )
            case .allDisplays:
                localization.string(
                    "settings.shortcutTarget.allDisplaysDescription",
                    defaultValue: "同步调整所有可控显示器。"
                )
            }
        }
    }

    @Published var targetMode: TargetMode {
        didSet {
            guard !isRestoring, targetMode != oldValue else { return }
            guard portableStore.commit([Self.targetModeKey: .string(targetMode.rawValue)]) else {
                isRestoring = true
                targetMode = oldValue
                isRestoring = false
                return
            }
            onPersistentPreferencesChange?()
        }
    }

    private var isRestoring = false
    var onPersistentPreferencesChange: (() -> Void)?

    private static let fields: [String: PortablePreferenceField] = [
        targetModeKey: .choice(TargetMode.followsMouse.rawValue, allowed: TargetMode.allCases.map(\.rawValue))
    ]
    private static let targetModeKey = "shortcutTargetMode"
    private let portableStore: PortablePreferencesStore

    func portableBackup() -> Data? { portableStore.backup() }

    func restorePortableBackup(_ data: Data) -> Bool {
        guard portableStore.restore(data) else { return false }
        let oldValue = targetMode
        isRestoring = true
        targetMode = Self.readTargetMode(from: portableStore.storage)
        isRestoring = false
        if targetMode != oldValue { onPersistentPreferencesChange?() }
        return true
    }

    init(storage: PluginStorage) {
        let store = PortablePreferencesStore(storage: storage, fields: Self.fields)
        _ = store.recover()
        self.portableStore = store
        self.targetMode = Self.readTargetMode(from: storage)
    }

    private static func readTargetMode(from storage: any PluginStorage) -> TargetMode {
        TargetMode(rawValue: storage.string(forKey: targetModeKey) ?? "") ?? .followsMouse
    }
}
