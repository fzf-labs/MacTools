import Foundation

enum StageManagerSettings {
    static func toggle() -> Bool {
        let domain = "com.apple.WindowManager"
        let key = "GloballyEnabled"
        guard let defaults = UserDefaults(suiteName: domain) else { return false }

        let enabled = defaults.object(forKey: key) as? Bool ?? false
        defaults.set(!enabled, forKey: key)
        DistributedNotificationCenter.default().postNotificationName(
            .init("\(domain).\(key).changed"),
            object: nil,
            deliverImmediately: true
        )
        return true
    }
}
