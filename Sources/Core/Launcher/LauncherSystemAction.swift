import Foundation
import MacToolsPluginKit

/// Host-owned macOS commands are independent of plugin discovery and lifecycle.
enum LauncherSystemAction: String, CaseIterable, Sendable {
    case lockScreen = "lock-screen", sleep, sleepDisplays = "sleep-displays"
    case restart, shutDown = "shut-down", logOut = "log-out"
    case screenSaver = "screen-saver", showDesktop = "show-desktop", missionControl = "mission-control"
    case playPause = "play-pause", nextTrack = "next-track", previousTrack = "previous-track"
    case toggleMute = "toggle-mute", toggleMicrophoneMute = "toggle-microphone-mute"
    case volumeUp = "volume-up", volumeDown = "volume-down"
    case volume0 = "volume-0", volume25 = "volume-25", volume50 = "volume-50", volume75 = "volume-75", volume100 = "volume-100"
    case toggleAppearance = "toggle-appearance", openTrash = "open-trash", emptyTrash = "empty-trash"
    case appearanceAuto = "appearance-auto", appearanceLight = "appearance-light", appearanceDark = "appearance-dark"
    case toggleStageManager = "toggle-stage-manager", toggleNightShift = "toggle-night-shift"
    case toggleTrueTone = "toggle-true-tone", toggleDockAutoHide = "toggle-dock-auto-hide"
    case menuBarAutoHideAlways = "menu-bar-auto-hide-always", menuBarAutoHideDesktop = "menu-bar-auto-hide-desktop"
    case menuBarAutoHideFullScreen = "menu-bar-auto-hide-full-screen", menuBarAutoHideNever = "menu-bar-auto-hide-never"
    case hideOtherApps = "hide-other-apps", unhideAllApps = "unhide-all-apps"

    static let providerID = "mactools-system-actions"
    var reference: ActionReference { .init(key: .init(providerID: Self.providerID, actionID: rawValue)) }
    var identity: String { "system-action." + rawValue }
    var englishTitle: String {
        switch self {
        case .lockScreen: "Lock Screen"
        case .sleep: "Sleep"
        case .sleepDisplays: "Sleep Displays"
        case .restart: "Restart"
        case .shutDown: "Shut Down"
        case .logOut: "Log Out"
        case .screenSaver: "Start Screen Saver"
        case .showDesktop: "Show Desktop"
        case .missionControl: "Mission Control"
        case .playPause: "Play / Pause"
        case .nextTrack: "Next Track"
        case .previousTrack: "Previous Track"
        case .toggleMute: "Toggle Mute"
        case .toggleMicrophoneMute: "Toggle Microphone Mute"
        case .volumeUp: "Volume Up"
        case .volumeDown: "Volume Down"
        case .volume0: "Set Volume to 0%"
        case .volume25: "Set Volume to 25%"
        case .volume50: "Set Volume to 50%"
        case .volume75: "Set Volume to 75%"
        case .volume100: "Set Volume to 100%"
        case .toggleAppearance: "Toggle Light / Dark Appearance"
        case .appearanceAuto: "System Appearance: Auto"
        case .appearanceLight: "System Appearance: Light"
        case .appearanceDark: "System Appearance: Dark"
        case .toggleStageManager: "Toggle Stage Manager"
        case .toggleNightShift: "Toggle Night Shift"
        case .toggleTrueTone: "Toggle True Tone"
        case .toggleDockAutoHide: "Toggle Dock Auto-Hide"
        case .menuBarAutoHideAlways: "Auto-Hide Menu Bar: Always"
        case .menuBarAutoHideDesktop: "Auto-Hide Menu Bar: On Desktop Only"
        case .menuBarAutoHideFullScreen: "Auto-Hide Menu Bar: In Full Screen Only"
        case .menuBarAutoHideNever: "Auto-Hide Menu Bar: Never"
        case .openTrash: "Open Trash"
        case .emptyTrash: "Empty Trash"
        case .hideOtherApps: "Hide Other Apps"
        case .unhideAllApps: "Show All Hidden Apps"
        }
    }
    var title: String { LauncherText.systemActionTitle(self) }
    var keywords: [String] {
        let aliases: [String]
        switch self {
        case .toggleAppearance, .appearanceDark: aliases = ["Dark Mode", "深色模式"]
        case .appearanceLight: aliases = ["Light Mode", "浅色模式", "淺色模式"]
        case .appearanceAuto: aliases = ["Automatic Appearance", "自动外观", "自動外觀"]
        case .toggleDockAutoHide: aliases = ["Auto-Hide Dock", "自动隐藏程序坞", "自動隱藏 Dock", "自動隱藏程式塢"]
        default: aliases = []
        }
        return [englishTitle] + aliases
    }

    var systemImage: String {
        switch self {
        case .lockScreen: "lock"
        case .sleep: "moon.zzz"
        case .sleepDisplays: "display"
        case .restart: "arrow.clockwise"
        case .shutDown: "power"
        case .logOut: "rectangle.portrait.and.arrow.right"
        case .screenSaver: "sparkles.rectangle.stack"
        case .showDesktop: "macwindow"
        case .missionControl: "rectangle.3.group"
        case .playPause: "playpause"
        case .nextTrack: "forward.end"
        case .previousTrack: "backward.end"
        case .toggleMute: "speaker.slash"
        case .toggleMicrophoneMute: "mic.slash"
        case .volumeUp: "speaker.plus"
        case .volumeDown: "speaker.minus"
        case .volume0, .volume25, .volume50, .volume75, .volume100: "speaker.wave.2"
        case .toggleAppearance, .appearanceAuto, .appearanceLight, .appearanceDark: "circle.lefthalf.filled"
        case .toggleStageManager: "sidebar.squares.leading"
        case .toggleNightShift: "moon.stars"
        case .toggleTrueTone: "circle.righthalf.filled"
        case .toggleDockAutoHide: "dock.rectangle"
        case .menuBarAutoHideAlways, .menuBarAutoHideDesktop, .menuBarAutoHideFullScreen, .menuBarAutoHideNever: "menubar.rectangle"
        case .openTrash: "trash"
        case .emptyTrash: "trash.slash"
        case .hideOtherApps: "eye.slash"
        case .unhideAllApps: "eye"
        }
    }

    var affectedPluginID: String? {
        switch self {
        case .toggleAppearance, .appearanceAuto, .appearanceLight, .appearanceDark: "appearance"
        case .toggleStageManager: "stage-manager"
        case .toggleNightShift: "night-shift"
        case .toggleTrueTone: "display-true-color"
        case .toggleDockAutoHide: "auto-hide-dock"
        case .menuBarAutoHideAlways, .menuBarAutoHideDesktop, .menuBarAutoHideFullScreen, .menuBarAutoHideNever: "auto-hide-menu-bar"
        default: nil
        }
    }

    var requiresConfirmation: Bool { [.restart, .shutDown, .logOut, .emptyTrash].contains(self) }
    var definition: ActionDefinition {
        .init(key: reference.key, title: title, description: LauncherText.systemOperations,
              keywords: keywords, systemImage: systemImage,
              risk: requiresConfirmation ? .confirmationRequired : .safe,
              confirmation: requiresConfirmation ? .init(title: title,
                  message: self == .emptyTrash ? LauncherText.trashWarning : LauncherText.sessionWarning,
                  confirmButtonTitle: title) : nil,
              externalInvocationPolicy: .unavailable, capabilities: [.foregroundInteractive, .cancellable])
    }
}
