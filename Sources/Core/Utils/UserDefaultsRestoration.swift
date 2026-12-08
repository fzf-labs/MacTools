import Foundation

enum UserDefaultsRestoration {
    /// Restores a UserDefaults entry to `value` (or removes it when nil) and reports whether read-back matches.
    static func restore(
        _ value: Any?,
        forKey key: String,
        set: (Any?, String) -> Void,
        removeObject: (String) -> Void,
        object: (String) -> Any?
    ) -> Bool {
        if let value {
            set(value, key)
        } else {
            removeObject(key)
        }
        return valuesMatch(object(key), value)
    }

    static func valuesMatch(_ lhs: Any?, _ rhs: Any?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil):
            true
        case let (lhs as NSObject, rhs as NSObject):
            lhs.isEqual(rhs)
        default:
            false
        }
    }
}
