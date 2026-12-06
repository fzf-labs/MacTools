import Foundation

/// Decides whether a launcher query is worth offering to content-matching plugins.
///
/// Name searches stay on the keyword path. This gate only skips work; it does not
/// decide which plugin or action should open.
enum LauncherContentQuery {
    static let maximumUTF8Bytes = 256 * 1024

    static func normalized(_ query: String) -> String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func canConsultPlugins(_ query: String) -> Bool {
        let text = normalized(query)
        guard !text.isEmpty, text.utf8.count <= maximumUTF8Bytes else { return false }
        if text.unicodeScalars.prefix(8).count < 8, !text.unicodeScalars.contains(where: isPayloadSignal) {
            return false
        }
        return true
    }

    private static func isPayloadSignal(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "0"..."9", "{", "}", "[", "]", "/", "=", "%", "+", ".", ":", "*", "-", ",", "&", "?", "#":
            return true
        default:
            return false
        }
    }
}
