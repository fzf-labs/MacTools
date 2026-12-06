import AppKit

enum PaletteSearchText {
    static func normalizedSingleLineText(_ text: String) -> String {
        guard needsSingleLineNormalization(text) else {
            return text
        }
        return text.split(whereSeparator: \Character.isWhitespace).joined(separator: " ")
    }

    static func normalizedSelection(
        _ selection: NSRange,
        in originalText: String
    ) -> NSRange {
        let string = originalText as NSString
        let location = min(max(0, selection.location), string.length)
        let length = min(max(0, selection.length), string.length - location)
        guard needsSingleLineNormalization(originalText) else {
            return NSRange(location: location, length: length)
        }
        let upperBound = location + length
        let normalizedLocation = normalizedOffset(location, in: string)
        let normalizedUpperBound = normalizedOffset(upperBound, in: string)
        return NSRange(
            location: normalizedLocation,
            length: max(0, normalizedUpperBound - normalizedLocation)
        )
    }

    private static func normalizedOffset(_ offset: Int, in text: NSString) -> Int {
        let prefix = text.substring(to: offset)
        let normalizedPrefix = prefix.split(whereSeparator: \Character.isWhitespace).joined(separator: " ")
        guard prefix.last?.isWhitespace == true,
              text.substring(from: offset).contains(where: { !$0.isWhitespace }),
              !normalizedPrefix.isEmpty else {
            return normalizedPrefix.utf16.count
        }
        return normalizedPrefix.utf16.count + 1
    }

    private static func needsSingleLineNormalization(_ text: String) -> Bool {
        text.unicodeScalars.contains { CharacterSet.newlines.contains($0) || $0 == "\t" }
    }
}

@MainActor
final class PaletteSearchFocus {
    private static let maximumAttempts = 25
    private static let retryDelay = Duration.milliseconds(20)

    private let claim: @MainActor (NSTextField) -> Bool
    private var completedID: UInt?
    private var pendingID: UInt?
    private weak var pendingField: NSTextField?
    private var task: Task<Void, Never>?

    init(claim: @escaping @MainActor (NSTextField) -> Bool) {
        self.claim = claim
    }

    func request(_ field: NSTextField, id: UInt) {
        guard completedID != id, pendingID != id || pendingField !== field else { return }

        cancel()
        pendingID = id
        pendingField = field
        task = Task { @MainActor [weak self, weak field] in
            guard let self else { return }
            defer {
                if !Task.isCancelled {
                    pendingID = nil
                    pendingField = nil
                    task = nil
                }
            }
            guard let field else { return }
            for attempt in 0..<Self.maximumAttempts {
                guard !Task.isCancelled else { return }
                if claim(field) {
                    if !Task.isCancelled { completedID = id }
                    return
                }
                guard attempt + 1 < Self.maximumAttempts else { return }
                if attempt == 0 {
                    await Task.yield()
                } else {
                    try? await Task.sleep(for: Self.retryDelay)
                }
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        pendingID = nil
        pendingField = nil
    }
}
