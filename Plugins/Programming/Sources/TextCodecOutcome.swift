enum TextCodecOutcome: Equatable, Sendable {
    case empty
    case value(String)
    case invalid
    case tooLarge

    var text: String? {
        guard case .value(let text) = self else { return nil }
        return text
    }
}
