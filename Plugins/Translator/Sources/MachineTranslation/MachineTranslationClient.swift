import CryptoKit
import Foundation
import MacToolsPluginKit

/// Official machine-translation endpoints. Requests never follow a profile URL
/// to any other host, so a saved credential cannot be redirected.
enum MachineTranslationEndpoint {
    static let deepLFree = "https://api-free.deepl.com"
    static let deepLPro = "https://api.deepl.com"
    static let baidu = "https://fanyi-api.baidu.com"
    static let youdao = "https://openapi.youdao.com"
    static let azureTranslator = "https://api.cognitive.microsofttranslator.com"
    static let googleCloud = "https://translation.googleapis.com"

    static func canonical(kind: TranslatorProviderKind, baseURL: String) -> String? {
        switch kind {
        case .openAICompatible:
            return nil
        case .deepL:
            switch officialHost(baseURL) {
            case "api-free.deepl.com": return deepLFree
            case "api.deepl.com": return deepLPro
            default: return nil
            }
        case .baidu:
            return officialHost(baseURL) == "fanyi-api.baidu.com" ? baidu : nil
        case .youdao:
            return officialHost(baseURL) == "openapi.youdao.com" ? youdao : nil
        case .azureTranslator:
            return officialHost(baseURL) == "api.cognitive.microsofttranslator.com" ? azureTranslator : nil
        case .googleCloud:
            return officialHost(baseURL) == "translation.googleapis.com" ? googleCloud : nil
        }
    }

    static func normalizedAzureRegion(_ raw: String) -> String? {
        let region = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard region.utf8.count <= 64, region.utf8.allSatisfy({
            (97...122).contains($0) || (48...57).contains($0) || $0 == 45
        }) else { return nil }
        return region
    }

    private static func officialHost(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "https",
              components.user == nil,
              components.password == nil,
              components.port == nil,
              components.query == nil,
              components.fragment == nil,
              components.path.isEmpty || components.path == "/",
              let host = components.host?.lowercased(),
              !host.isEmpty else {
            return nil
        }
        return host
    }
}

struct MachineTranslationSigningContext: Sendable {
    var salt: String
    var unixTime: Int

    static func live(date: Date = Date(), salt: String = UUID().uuidString) -> MachineTranslationSigningContext {
        MachineTranslationSigningContext(salt: salt, unixTime: Int(date.timeIntervalSince1970))
    }
}

enum MachineTranslationLanguageCode {
    static func googleCloud(_ language: TranslatorLanguage) -> String {
        switch language {
        case .simplifiedChinese: "zh-CN"
        case .traditionalChinese: "zh-TW"
        default: language.rawValue
        }
    }

    static func deepLSource(_ language: TranslatorLanguage) -> String {
        switch language {
        case .simplifiedChinese, .traditionalChinese: "ZH"
        case .english: "EN"
        case .japanese: "JA"
        case .korean: "KO"
        case .french: "FR"
        case .german: "DE"
        case .spanish: "ES"
        case .portuguese: "PT"
        case .italian: "IT"
        case .russian: "RU"
        }
    }

    static func deepLTarget(_ language: TranslatorLanguage) -> String {
        switch language {
        case .simplifiedChinese: "ZH-HANS"
        case .traditionalChinese: "ZH-HANT"
        default: deepLSource(language)
        }
    }

    static func baidu(_ language: TranslatorLanguage) -> String {
        switch language {
        case .simplifiedChinese: "zh"
        case .traditionalChinese: "cht"
        case .english: "en"
        case .japanese: "jp"
        case .korean: "kor"
        case .french: "fra"
        case .german: "de"
        case .spanish: "spa"
        case .portuguese: "pt"
        case .italian: "it"
        case .russian: "ru"
        }
    }

    static func youdao(_ language: TranslatorLanguage) -> String {
        switch language {
        case .simplifiedChinese: "zh-CHS"
        case .traditionalChinese: "zh-CHT"
        case .english: "en"
        case .japanese: "ja"
        case .korean: "ko"
        case .french: "fr"
        case .german: "de"
        case .spanish: "es"
        case .portuguese: "pt"
        case .italian: "it"
        case .russian: "ru"
        }
    }
}

enum MachineTranslationSignature {
    static func baidu(applicationID: String, query: String, salt: String, secret: String) -> String {
        hex(Insecure.MD5.hash(data: Data((applicationID + query + salt + secret).utf8)))
    }

    /// Youdao v3 signs a UTF-16 length prefix, matching its Java sample.
    static func youdao(applicationID: String, query: String, salt: String, unixTime: Int, secret: String) -> String {
        let source = applicationID + youdaoInput(for: query) + salt + String(unixTime) + secret
        return hex(SHA256.hash(data: Data(source.utf8)))
    }

    static func youdaoInput(for query: String) -> String {
        let units = Array(query.utf16)
        guard units.count > 20 else { return query }
        let head = String(decoding: units.prefix(10), as: UTF16.self)
        let tail = String(decoding: units.suffix(10), as: UTF16.self)
        return head + String(units.count) + tail
    }

    private static func hex<Digest: Sequence>(_ digest: Digest) -> String where Digest.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}

enum MachineTranslationClientError: Error, Equatable, Sendable {
    case invalidConfiguration
    case requestFailed
    case unauthorized
    case unsupportedLanguage
    case quotaExceeded
    case queryTooLong
    case emptyResponse
    case parseFailed
}

extension MachineTranslationClientError: LocalizedError {
    var errorDescription: String? {
        errorDescription()
    }

    func errorDescription(localization: PluginLocalization = PluginLocalization(bundle: .main)) -> String {
        switch self {
        case .invalidConfiguration:
            return localization.string("machineTranslation.error.invalidConfiguration", defaultValue: "翻译服务配置无效。")
        case .requestFailed:
            return localization.string("machineTranslation.error.requestFailed", defaultValue: "翻译请求失败。")
        case .unauthorized:
            return localization.string("machineTranslation.error.unauthorized", defaultValue: "授权失败，请检查密钥。")
        case .unsupportedLanguage:
            return localization.string("machineTranslation.error.unsupportedLanguage", defaultValue: "不支持此语言组合。")
        case .quotaExceeded:
            return localization.string("machineTranslation.error.quotaExceeded", defaultValue: "翻译额度不足。")
        case .queryTooLong:
            return localization.string("machineTranslation.error.queryTooLong", defaultValue: "文本超出长度限制。")
        case .emptyResponse:
            return localization.string("machineTranslation.error.emptyResponse", defaultValue: "翻译结果为空。")
        case .parseFailed:
            return localization.string("machineTranslation.error.parseFailed", defaultValue: "无法读取翻译结果。")
        }
    }
}

struct DeepLTranslationClient: TranslationProviding {
    var httpClient: any TranslatorHTTPClient = URLSession.shared
    var baseURL: String
    var apiKey: String
    var title: String
    var localization: PluginLocalization = PluginLocalization(bundle: .main)
    var timeout: TimeInterval = 30

    func translate(text: String, languageSelection: TranslatorLanguageSelection) async throws -> TranslationResult {
        if let unchanged = unchangedResult(text: text, languageSelection: languageSelection, title: title) {
            return unchanged
        }
        let key = try validatedToken(apiKey)
        guard let origin = MachineTranslationEndpoint.canonical(kind: .deepL, baseURL: baseURL),
              let url = URL(string: origin + "/v2/translate") else {
            throw MachineTranslationClientError.invalidConfiguration
        }

        let payload = DeepLRequest(
            text: [text],
            targetLang: MachineTranslationLanguageCode.deepLTarget(languageSelection.target),
            sourceLang: languageSelection.source.map(MachineTranslationLanguageCode.deepLSource)
        )
        var request = baseRequest(url: url, timeout: timeout)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("DeepL-Auth-Key \(key)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(payload)

        let (data, response) = try await perform(request, httpClient: httpClient)
        if let failure = deepLFailure(statusCode: response.statusCode) {
            TranslatorLog.provider.error("DeepL request failed with status \(response.statusCode, privacy: .public)")
            throw failure
        }
        return try decodedText(DeepLResponse.self, from: data, text: text, languageSelection: languageSelection, title: title) {
            $0.translations.map(\.text).joined(separator: "\n")
        }
    }
}

struct AzureTranslationClient: TranslationProviding {
    var httpClient: any TranslatorHTTPClient = URLSession.shared
    var region: String
    var apiKey: String
    var title: String

    func translate(text: String, languageSelection: TranslatorLanguageSelection) async throws -> TranslationResult {
        if let unchanged = unchangedResult(text: text, languageSelection: languageSelection, title: title) {
            return unchanged
        }
        let key = try validatedToken(apiKey)
        guard let region = MachineTranslationEndpoint.normalizedAzureRegion(region),
              var components = URLComponents(string: MachineTranslationEndpoint.azureTranslator + "/translate") else {
            throw MachineTranslationClientError.invalidConfiguration
        }
        var query = [
            URLQueryItem(name: "api-version", value: "3.0"),
            URLQueryItem(name: "to", value: languageSelection.target.rawValue),
        ]
        if let source = languageSelection.source {
            query.append(URLQueryItem(name: "from", value: source.rawValue))
        }
        components.queryItems = query
        guard let url = components.url else { throw MachineTranslationClientError.invalidConfiguration }

        var request = baseRequest(url: url, timeout: 30)
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "Ocp-Apim-Subscription-Key")
        if !region.isEmpty {
            request.setValue(region, forHTTPHeaderField: "Ocp-Apim-Subscription-Region")
        }
        request.httpBody = try JSONEncoder().encode([["Text": text]])

        let data = try await cloudTranslationData(for: request, httpClient: httpClient)
        return try decodedText([Response].self, from: data, text: text, languageSelection: languageSelection, title: title) {
            $0.first?.translations.first?.text
        }
    }

    private struct Response: Decodable {
        let translations: [Translation]

        struct Translation: Decodable {
            let text: String
        }
    }
}

struct GoogleCloudTranslationClient: TranslationProviding {
    var httpClient: any TranslatorHTTPClient = URLSession.shared
    var apiKey: String
    var title: String

    func translate(text: String, languageSelection: TranslatorLanguageSelection) async throws -> TranslationResult {
        if let unchanged = unchangedResult(text: text, languageSelection: languageSelection, title: title) {
            return unchanged
        }
        let key = try validatedToken(apiKey)
        guard let url = URL(string: MachineTranslationEndpoint.googleCloud + "/language/translate/v2") else {
            throw MachineTranslationClientError.invalidConfiguration
        }
        var payload = [
            "q": text,
            "format": "text",
            "target": MachineTranslationLanguageCode.googleCloud(languageSelection.target),
        ]
        if let source = languageSelection.source {
            payload["source"] = MachineTranslationLanguageCode.googleCloud(source)
        }
        var request = baseRequest(url: url, timeout: 30)
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "X-Goog-Api-Key")
        request.httpBody = try JSONEncoder().encode(payload)

        let data = try await cloudTranslationData(for: request, httpClient: httpClient)
        return try decodedText(Response.self, from: data, text: text, languageSelection: languageSelection, title: title) {
            $0.data.translations.first?.translatedText
        }
    }

    private struct Response: Decodable {
        let data: Payload

        struct Payload: Decodable {
            let translations: [Translation]
        }

        struct Translation: Decodable {
            let translatedText: String
        }
    }
}

struct BaiduTranslationClient: TranslationProviding {
    var httpClient: any TranslatorHTTPClient = URLSession.shared
    var applicationID: String
    var secret: String
    var title: String
    var localization: PluginLocalization = PluginLocalization(bundle: .main)
    var makeSigningContext: @Sendable () -> MachineTranslationSigningContext = { .live() }
    var timeout: TimeInterval = 30

    func translate(text: String, languageSelection: TranslatorLanguageSelection) async throws -> TranslationResult {
        if let unchanged = unchangedResult(text: text, languageSelection: languageSelection, title: title) {
            return unchanged
        }
        let appID = try validatedToken(applicationID)
        let key = try validatedToken(secret)
        guard let url = URL(string: MachineTranslationEndpoint.baidu + "/api/trans/vip/translate") else {
            throw MachineTranslationClientError.invalidConfiguration
        }
        let salt = makeSigningContext().salt
        let sign = MachineTranslationSignature.baidu(applicationID: appID, query: text, salt: salt, secret: key)
        var request = baseRequest(url: url, timeout: timeout)
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = FormBody.encode([
            ("q", text),
            ("from", languageSelection.source.map(MachineTranslationLanguageCode.baidu) ?? "auto"),
            ("to", MachineTranslationLanguageCode.baidu(languageSelection.target)),
            ("appid", appID),
            ("salt", salt),
            ("sign", sign),
        ])

        let (data, response) = try await perform(request, httpClient: httpClient)
        guard (200 ... 299).contains(response.statusCode) else {
            TranslatorLog.provider.error("Baidu request failed with status \(response.statusCode, privacy: .public)")
            throw response.statusCode == 401 || response.statusCode == 403
                ? MachineTranslationClientError.unauthorized
                : MachineTranslationClientError.requestFailed
        }
        let decoded: BaiduResponse
        do {
            decoded = try JSONDecoder().decode(BaiduResponse.self, from: data)
        } catch {
            throw MachineTranslationClientError.parseFailed
        }
        if let code = decoded.errorCode?.value, !code.isEmpty {
            TranslatorLog.provider.error("Baidu rejected the translation request")
            throw baiduFailure(code: code)
        }
        return try finishedText(
            decoded.transResult?.map(\.dst).joined(separator: "\n"),
            text: text,
            languageSelection: languageSelection,
            title: title
        )
    }
}

struct YoudaoTranslationClient: TranslationProviding {
    var httpClient: any TranslatorHTTPClient = URLSession.shared
    var applicationID: String
    var secret: String
    var title: String
    var localization: PluginLocalization = PluginLocalization(bundle: .main)
    var makeSigningContext: @Sendable () -> MachineTranslationSigningContext = { .live() }
    var timeout: TimeInterval = 30

    func translate(text: String, languageSelection: TranslatorLanguageSelection) async throws -> TranslationResult {
        if let unchanged = unchangedResult(text: text, languageSelection: languageSelection, title: title) {
            return unchanged
        }
        let appKey = try validatedToken(applicationID)
        let key = try validatedToken(secret)
        guard let url = URL(string: MachineTranslationEndpoint.youdao + "/api") else {
            throw MachineTranslationClientError.invalidConfiguration
        }
        let signingContext = makeSigningContext()
        let salt = signingContext.salt
        let sign = MachineTranslationSignature.youdao(
            applicationID: appKey,
            query: text,
            salt: salt,
            unixTime: signingContext.unixTime,
            secret: key
        )
        var request = baseRequest(url: url, timeout: timeout)
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = FormBody.encode([
            ("q", text),
            ("from", languageSelection.source.map(MachineTranslationLanguageCode.youdao) ?? "auto"),
            ("to", MachineTranslationLanguageCode.youdao(languageSelection.target)),
            ("appKey", appKey),
            ("salt", salt),
            ("sign", sign),
            ("signType", "v3"),
            ("curtime", String(signingContext.unixTime)),
        ])

        let (data, response) = try await perform(request, httpClient: httpClient)
        guard (200 ... 299).contains(response.statusCode) else {
            TranslatorLog.provider.error("Youdao request failed with status \(response.statusCode, privacy: .public)")
            throw response.statusCode == 401 || response.statusCode == 403
                ? MachineTranslationClientError.unauthorized
                : MachineTranslationClientError.requestFailed
        }
        let decoded: YoudaoResponse
        do {
            decoded = try JSONDecoder().decode(YoudaoResponse.self, from: data)
        } catch {
            throw MachineTranslationClientError.parseFailed
        }
        guard decoded.errorCode.value == "0" else {
            TranslatorLog.provider.error("Youdao rejected the translation request")
            throw youdaoFailure(code: decoded.errorCode.value)
        }
        return try finishedText(
            decoded.translation?.joined(separator: "\n"),
            text: text,
            languageSelection: languageSelection,
            title: title
        )
    }
}

private struct DeepLRequest: Encodable {
    let text: [String]
    let targetLang: String
    let sourceLang: String?

    enum CodingKeys: String, CodingKey {
        case text
        case targetLang = "target_lang"
        case sourceLang = "source_lang"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(text, forKey: .text)
        try container.encode(targetLang, forKey: .targetLang)
        try container.encodeIfPresent(sourceLang, forKey: .sourceLang)
    }
}

private struct DeepLResponse: Decodable {
    struct Item: Decodable { let text: String }
    let translations: [Item]
}

private struct BaiduResponse: Decodable {
    struct Item: Decodable { let dst: String }
    let transResult: [Item]?
    let errorCode: FlexibleCode?

    enum CodingKeys: String, CodingKey {
        case transResult = "trans_result"
        case errorCode = "error_code"
    }
}

private struct YoudaoResponse: Decodable {
    let errorCode: FlexibleCode
    let translation: [String]?
}

private struct FlexibleCode: Decodable {
    let value: String

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(String.self) {
            self.value = value
            return
        }
        if let value = try? container.decode(Int.self) {
            self.value = String(value)
            return
        }
        throw DecodingError.typeMismatch(
            String.self,
            DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Expected a string or integer code.")
        )
    }
}

private enum FormBody {
    static func encode(_ fields: [(String, String)]) -> Data {
        let body = fields.map { key, value in
            "\(percentEncode(key))=\(percentEncode(value))"
        }.joined(separator: "&")
        return Data(body.utf8)
    }

    private static func percentEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }
}

private func unchangedResult(
    text: String,
    languageSelection: TranslatorLanguageSelection,
    title: String
) -> TranslationResult? {
    guard let source = languageSelection.source, source == languageSelection.target else { return nil }
    return TranslationResult(providerTitle: title, text: text, sourceText: text, languageSelection: languageSelection)
}

private func validatedToken(_ value: String) throws -> String {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, !trimmed.contains(where: \.isNewline) else {
        throw MachineTranslationClientError.invalidConfiguration
    }
    return trimmed
}

private func baseRequest(url: URL, timeout: TimeInterval) -> URLRequest {
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
    request.httpMethod = "POST"
    return request
}

private func perform(
    _ request: URLRequest,
    httpClient: any TranslatorHTTPClient
) async throws -> (Data, HTTPURLResponse) {
    do {
        return try await httpClient.data(for: request)
    } catch let error as MachineTranslationClientError {
        throw error
    } catch {
        TranslatorLog.provider.error("machine translation transport error")
        throw MachineTranslationClientError.requestFailed
    }
}

private func cloudTranslationData(for request: URLRequest, httpClient: any TranslatorHTTPClient) async throws -> Data {
    let (data, response) = try await perform(request, httpClient: httpClient)
    switch response.statusCode {
    case 200 ... 299: return data
    case 401, 403: throw MachineTranslationClientError.unauthorized
    case 413: throw MachineTranslationClientError.queryTooLong
    case 429: throw MachineTranslationClientError.quotaExceeded
    default: throw MachineTranslationClientError.requestFailed
    }
}

private func deepLFailure(statusCode: Int) -> MachineTranslationClientError? {
    switch statusCode {
    case 200 ... 299: return nil
    case 401, 403: return .unauthorized
    case 413, 414: return .queryTooLong
    case 429: return .requestFailed
    case 456: return .quotaExceeded
    default: return .requestFailed
    }
}

private func baiduFailure(code: String) -> MachineTranslationClientError {
    switch code {
    case "52003", "54001", "90107": .unauthorized
    case "54004": .quotaExceeded
    case "54005": .queryTooLong
    case "58001": .unsupportedLanguage
    default: .requestFailed
    }
}

private func youdaoFailure(code: String) -> MachineTranslationClientError {
    switch code {
    case "108", "110", "202": .unauthorized
    case "102": .unsupportedLanguage
    case "103", "412": .queryTooLong
    case "401": .quotaExceeded
    default: .requestFailed
    }
}

private func decodedText<Response: Decodable>(
    _ type: Response.Type,
    from data: Data,
    text: String,
    languageSelection: TranslatorLanguageSelection,
    title: String,
    content: (Response) -> String?
) throws -> TranslationResult {
    let decoded: Response
    do {
        decoded = try JSONDecoder().decode(Response.self, from: data)
    } catch {
        throw MachineTranslationClientError.parseFailed
    }
    return try finishedText(content(decoded), text: text, languageSelection: languageSelection, title: title)
}

private func finishedText(
    _ content: String?,
    text: String,
    languageSelection: TranslatorLanguageSelection,
    title: String
) throws -> TranslationResult {
    let trimmed = content?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard !trimmed.isEmpty else { throw MachineTranslationClientError.emptyResponse }
    return TranslationResult(providerTitle: title, text: trimmed, sourceText: text, languageSelection: languageSelection)
}
