import MacToolsPluginKit

enum DisplayShortcutDirection: CaseIterable {
    case decrease
    case increase

    var multiplier: Double { self == .decrease ? -1 : 1 }

    func title(localization: PluginLocalization) -> String {
        switch self {
        case .decrease: localization.string("shortcut.direction.decrease", defaultValue: "降低")
        case .increase: localization.string("shortcut.direction.increase", defaultValue: "增加")
        }
    }
}

struct DisplayShortcutControl: Sendable {
    static let brightness = DisplayShortcutControl(
        decreaseID: "display-brightness.decrease", increaseID: "display-brightness.increase",
        decreaseIcon: "sun.min.fill", increaseIcon: "sun.max.fill"
    )
    static let volume = DisplayShortcutControl(
        decreaseID: "display-volume.decrease", increaseID: "display-volume.increase",
        decreaseIcon: "speaker.wave.1.fill", increaseIcon: "speaker.wave.3.fill"
    )

    private let decreaseID: String
    private let increaseID: String
    private let decreaseIcon: String
    private let increaseIcon: String

    func actionID(for direction: DisplayShortcutDirection) -> String {
        direction == .decrease ? decreaseID : increaseID
    }

    func icon(for direction: DisplayShortcutDirection) -> String {
        direction == .decrease ? decreaseIcon : increaseIcon
    }

    func direction(for actionID: String) -> DisplayShortcutDirection? {
        switch actionID {
        case decreaseID: .decrease
        case increaseID: .increase
        default: nil
        }
    }
}
