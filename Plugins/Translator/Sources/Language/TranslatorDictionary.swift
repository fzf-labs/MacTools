import CoreServices
import Foundation

enum TranslatorDictionary {
    static func term(from text: String) -> String? {
        let term = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty, term.utf16.count <= 80,
              term.rangeOfCharacter(from: .newlines) == nil else { return nil }
        return term
    }

    static func definition(for term: String) async -> String? {
        await Task.detached(priority: .userInitiated) {
            let range = CFRange(location: 0, length: term.utf16.count)
            return DCSCopyTextDefinition(nil, term as CFString, range)?.takeRetainedValue() as String?
        }.value
    }
}
