import Foundation

/// Classifies launcher text into an existing programming tool.
///
/// Shape checks run before any parser. A miss returns without decoding the text.
enum ProgrammingLauncherMatch {
    static func toolID(for query: String) -> String? {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= 256 * 1024 else { return nil }
        if jwtID(text) { return "jwt" }
        if urlID(text) { return "url" }
        if cronID(text) { return "cron" }
        if timestampID(text) { return "time" }
        if jsonID(text) { return "json" }
        if base64ID(text) { return "base64" }
        return nil
    }

    static func base64Alphabet(for text: String) -> Base64Alphabet {
        if text.contains("+") || text.contains("/") { return .standard }
        if text.contains("-") || text.contains("_") { return .url }
        return .standard
    }

    private static func jwtID(_ text: String) -> Bool {
        let token = JWTCodec.normalizedToken(text)
        guard !token.isEmpty, !token.contains(where: \.isWhitespace) else { return false }
        let segments = token.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count == 3 || segments.count == 5 else { return false }
        guard segments.allSatisfy({ !$0.isEmpty && $0.unicodeScalars.allSatisfy(isBase64URL) }) else { return false }
        do {
            _ = try JWTCodec.decode(text)
            return true
        } catch JWTCodec.Failure.encryptedToken {
            return true
        } catch {
            return false
        }
    }

    private static func urlID(_ text: String) -> Bool {
        guard !text.contains(where: \.isWhitespace) else { return false }
        let lower = text.lowercased()
        let isHTTP = lower.hasPrefix("http://") || lower.hasPrefix("https://")
        guard isHTTP || text.contains("=") else { return false }
        guard let document = try? URLParameterDocument.parse(text, form: false) else { return false }
        if isHTTP { return document.isAddress }
        if !text.contains("&"), isEncodedToken(text) { return false }
        return !document.parameters.isEmpty
    }

    private static func cronID(_ text: String) -> Bool {
        let tokens = text.split(whereSeparator: \.isWhitespace)
        guard tokens.count == 5 || tokens.count == 6 else { return false }
        let allowed = CharacterSet(charactersIn: "*?,/-").union(.alphanumerics)
        guard tokens.allSatisfy({ token in token.unicodeScalars.allSatisfy { allowed.contains($0) } }) else { return false }
        guard case .value = CronExpression.parse(text) else { return false }
        return true
    }

    private static func timestampID(_ text: String) -> Bool {
        guard text.count == 10 || text.count == 13 else { return false }
        guard text.unicodeScalars.allSatisfy({ $0 >= "0" && $0 <= "9" }) else { return false }
        return text.count == 13 || text >= "1000000000"
    }

    private static func jsonID(_ text: String) -> Bool {
        guard let first = text.first(where: { !$0.isWhitespace }), first == "{" || first == "[" else { return false }
        guard let document = try? JSONParser.parse(text),
              document.root.kind == .object || document.root.kind == .array else { return false }
        return true
    }

    private static func base64ID(_ text: String) -> Bool {
        if text.split(whereSeparator: \.isWhitespace).contains(where: isShortWord) { return false }
        let compact = text.unicodeScalars.filter { !isASCIISpace($0) }
        guard compact.count >= 16, compact.allSatisfy(isBase64Character) else { return false }
        let compactText = String(String.UnicodeScalarView(compact))
        if Base64Codec.looksLikeEncoded(text, alphabet: .standard),
           let decoded = Base64Codec.decode(compactText, alphabet: .standard), isReadable(decoded) {
            return true
        }
        if Base64Codec.looksLikeEncoded(text, alphabet: .url),
           let decoded = Base64Codec.decode(compactText, alphabet: .url), isReadable(decoded) {
            return true
        }
        return false
    }

    /// A single encoded token uses `=` only as trailing padding, so it is not a query string.
    private static func isEncodedToken(_ text: String) -> Bool {
        let scalars = Array(text.unicodeScalars)
        guard scalars.count >= 16 else { return false }
        var padding = 0
        while padding < scalars.count, scalars[scalars.count - 1 - padding] == "=" {
            padding += 1
        }
        guard padding <= 2 else { return false }
        return scalars.dropLast(padding).allSatisfy { isBase64Character($0) && $0 != "=" }
    }

    private static func isBase64URL(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "A"..."Z", "a"..."z", "0"..."9", "-", "_": return true
        default: return false
        }
    }

    private static func isBase64Character(_ scalar: Unicode.Scalar) -> Bool {
        isBase64URL(scalar) || scalar == "+" || scalar == "/" || scalar == "="
    }

    private static func isShortWord(_ token: Substring) -> Bool {
        guard token.count < 16, !token.isEmpty else { return false }
        return token.unicodeScalars.allSatisfy { ($0 >= "A" && $0 <= "Z") || ($0 >= "a" && $0 <= "z") }
    }

    private static func isASCIISpace(_ scalar: Unicode.Scalar) -> Bool {
        scalar == " " || scalar == "\n" || scalar == "\r" || scalar == "\t"
    }

    private static func isReadable(_ text: String) -> Bool {
        var total = 0
        var readable = 0
        for scalar in text.unicodeScalars {
            total += 1
            if scalar == "\n" || scalar == "\r" || scalar == "\t" || (scalar >= " " && scalar != "\u{7F}") {
                readable += 1
            }
        }
        return total > 0 && readable * 10 >= total * 9
    }
}

/// Writes launcher text into the draft for one programming tool.
enum ProgrammingLauncherSeed {
    @MainActor
    static func apply(
        _ text: String,
        toolID: String,
        session: JSONEditorSession,
        jwt: JWTCodecDraft,
        url: URLCodecDraft,
        time: TimeConverterDraft,
        cron: CronExpressionDraft,
        base64: Base64CodecDraft
    ) {
        switch toolID {
        case "jwt":
            jwt.mode = .decode
            jwt.session.token = text
        case "json":
            session.edit(text)
            session.replaceEditorText?(text)
        case "url":
            let lower = text.lowercased()
            url.direction = .decode
            url.mode = lower.hasPrefix("http://") || lower.hasPrefix("https://") ? .uri : .component
            url.input = text
        case "time":
            time.input = text
        case "cron":
            cron.input = text
        case "base64":
            base64.direction = .decode
            base64.alphabet = ProgrammingLauncherMatch.base64Alphabet(for: text)
            base64.input = text
        default:
            break
        }
    }
}
