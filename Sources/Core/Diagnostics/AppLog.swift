import Foundation
import OSLog

enum AppLog {
    private static let subsystem = Bundle.main.bundleIdentifier ?? "com.example.mactools"

    static let trackpadSensor = Logger(subsystem: subsystem, category: "TrackpadSensor")
    static let accessibilityPermissionObserver = Logger(subsystem: subsystem, category: "AccessibilityPermissionObserver")
    static let launcher = Logger(subsystem: subsystem, category: "Launcher")
    static let actionExecution = Logger(subsystem: subsystem, category: "ActionExecution")
    static let appIntents = Logger(subsystem: subsystem, category: "AppIntents")
    static let appLifecycle = Logger(subsystem: subsystem, category: "AppLifecycle")
    static let applicationActivity = Logger(subsystem: subsystem, category: "ApplicationActivity")
    static let appURLRouter = Logger(subsystem: subsystem, category: "AppURLRouter")
    static let cliInstallation = Logger(subsystem: subsystem, category: "CLIInstallation")
    static let instanceCoordination = Logger(subsystem: subsystem, category: "InstanceCoordination")
    static let displayConfigurationObserver = Logger(subsystem: subsystem, category: "DisplayConfigurationObserver")
    static let autoHideDockPlugin = Logger(subsystem: subsystem, category: "AutoHideDockPlugin")
    static let pluginHost = Logger(subsystem: subsystem, category: "PluginHost")
    static let panelLayout = Logger(subsystem: subsystem, category: "PanelLayout")
    static let preferencesBackup = Logger(subsystem: subsystem, category: "PreferencesBackup")
    static let launchAtLogin = Logger(subsystem: subsystem, category: "LaunchAtLogin")
    static let appUpdates = Logger(subsystem: subsystem, category: "AppUpdates")
    static let performance = OSSignposter(subsystem: subsystem, category: .pointsOfInterest)

    static var isVerboseLoggingEnabled: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["MACTOOLS_VERBOSE_LOGS"] == "1"
        #else
        false
        #endif
    }
}
