import CoreFoundation
import Foundation

enum DockAutoHideSettings {
    static func script(enabled: Bool) -> String {
        """
        tell application id "com.apple.systemevents"
            tell dock preferences
                set autohide to \(enabled ? "true" : "false")
            end tell
        end tell
        """
    }

    static func readEnabled() -> Bool {
        let domain = "com.apple.dock" as CFString
        _ = CFPreferencesAppSynchronize(domain)
        return (CFPreferencesCopyAppValue("autohide" as CFString, domain) as? NSNumber)?
            .boolValue ?? false
    }
}
