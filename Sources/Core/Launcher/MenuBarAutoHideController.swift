import Foundation

enum MenuBarAutoHideMode: CaseIterable, Equatable, Sendable {
    case always
    case desktopOnly
    case fullScreenOnly
    case never

    init(hideOnDesktop: Bool, visibleInFullScreen: Bool) {
        switch (hideOnDesktop, visibleInFullScreen) {
        case (true, false): self = .always
        case (true, true): self = .desktopOnly
        case (false, false): self = .fullScreenOnly
        case (false, true): self = .never
        }
    }

    var hidesOnDesktop: Bool { self == .always || self == .desktopOnly }
    var isVisibleInFullScreen: Bool { self == .desktopOnly || self == .never }
}

enum MenuBarAutoHideError: Error {
    case updateFailed(restored: Bool, cause: (any Error)? = nil)
}

/// Applies the two preferences used by macOS to represent all four menu-bar
/// visibility policies, then verifies both values before reporting success.
final class MenuBarAutoHideController {
    struct Access {
        let readDesktopAutoHide: () -> Bool
        let readVisibleInFullScreen: () -> Bool
        let writeDesktopAutoHide: (Bool) throws -> Void
        let writeVisibleInFullScreen: (Bool) throws -> Void
    }

    private let access: Access

    init(access: Access) {
        self.access = access
    }

    convenience init(
        runScript: @escaping (String) throws -> Void,
        runDefaults: @escaping ([String]) throws -> Void
    ) {
        self.init(access: .init(
            readDesktopAutoHide: Self.readDesktopAutoHide,
            readVisibleInFullScreen: Self.readVisibleInFullScreen,
            writeDesktopAutoHide: { try Self.writeDesktopAutoHide($0, runScript: runScript) },
            writeVisibleInFullScreen: { try Self.writeVisibleInFullScreen($0, runDefaults: runDefaults) }
        ))
    }

    func read() throws -> MenuBarAutoHideMode {
        MenuBarAutoHideMode(
            hideOnDesktop: access.readDesktopAutoHide(),
            visibleInFullScreen: access.readVisibleInFullScreen()
        )
    }

    func setMode(_ mode: MenuBarAutoHideMode) throws {
        let previous = try read()
        guard previous != mode else { return }

        do {
            try write(mode)
            guard try read() == mode else { throw MenuBarAutoHideError.updateFailed(restored: false) }
        } catch {
            restore(previous)
            throw MenuBarAutoHideError.updateFailed(restored: (try? read()) == previous, cause: error)
        }
    }

    private func restore(_ mode: MenuBarAutoHideMode) {
        guard let current = try? read() else { return }
        if current.isVisibleInFullScreen != mode.isVisibleInFullScreen {
            try? access.writeVisibleInFullScreen(mode.isVisibleInFullScreen)
        }
        if current.hidesOnDesktop != mode.hidesOnDesktop {
            try? access.writeDesktopAutoHide(mode.hidesOnDesktop)
        }
    }

    private func write(_ mode: MenuBarAutoHideMode) throws {
        // Write full-screen visibility first. If Automation is denied while
        // updating the desktop policy, setMode restores this value.
        try access.writeVisibleInFullScreen(mode.isVisibleInFullScreen)
        try access.writeDesktopAutoHide(mode.hidesOnDesktop)
    }

    private nonisolated static func readDesktopAutoHide() -> Bool {
        let global = CFPreferencesCopyValue(
            "_HIHideMenuBar" as CFString,
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
        if let value = boolValue(from: global) { return value }
        let legacy = CFPreferencesCopyAppValue("autohide-menubar" as CFString, "com.apple.dock" as CFString)
        return boolValue(from: legacy) ?? false
    }

    private nonisolated static func readVisibleInFullScreen() -> Bool {
        let value = CFPreferencesCopyValue(
            "AppleMenuBarVisibleInFullscreen" as CFString,
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
        return boolValue(from: value) ?? false
    }

    private nonisolated static func boolValue(from value: Any?) -> Bool? {
        switch value {
        case let value as Bool: value
        case let value as NSNumber: value.boolValue
        default: nil
        }
    }

    private static func writeDesktopAutoHide(_ enabled: Bool, runScript: (String) throws -> Void) throws {
        try runScript("""
        tell application id "com.apple.systemevents"
            tell dock preferences
                set autohide menu bar to \(enabled ? "true" : "false")
            end tell
        end tell
        """)
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        _ = CFPreferencesAppSynchronize("com.apple.dock" as CFString)
        DistributedNotificationCenter.default().postNotificationName(
            .init("AppleInterfaceMenuBarHidingChangedNotification"),
            object: nil,
            deliverImmediately: true
        )
    }

    private static func writeVisibleInFullScreen(
        _ visible: Bool,
        runDefaults: ([String]) throws -> Void
    ) throws {
        try runDefaults(["write", "NSGlobalDomain", "AppleMenuBarVisibleInFullscreen",
                         "-bool", visible ? "true" : "false"])
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        DistributedNotificationCenter.default().postNotificationName(
            .init("AppleInterfaceFullScreenMenuBarVisibilityChangedNotification"),
            object: nil,
            deliverImmediately: true
        )
    }
}
