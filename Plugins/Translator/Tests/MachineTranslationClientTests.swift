import Foundation
import XCTest
@testable import TranslatorPlugin

final class MachineTranslationClientTests: XCTestCase {
    func testOfficialSignaturesMatchPublishedInputs() {
        XCTAssertEqual(
            MachineTranslationSignature.baidu(
                applicationID: "2015063000000001",
                query: "apple",
                salt: "1435660288",
                secret: "12345678"
            ),
            "f89f9594663708c1605f3d736d01d2d4"
        )
        XCTAssertEqual(
            MachineTranslationSignature.youdaoInput(for: "abcdefghijklmnopqrstuvwxyz"),
            "abcdefghij26qrstuvwxyz"
        )
        XCTAssertEqual(
            MachineTranslationSignature.youdao(
                applicationID: "app-key",
                query: "abcdefghijklmnopqrstuvwxyz",
                salt: "salt",
                unixTime: 1_600_000_000,
                secret: "secret"
            ),
            "7d3d0903696e038b8abb8f2b6744127f1228bae82f7d1c723e2e8eba44add060"
        )
    }

    func testLanguageCodesUseVendorDialects() {
        XCTAssertEqual(MachineTranslationLanguageCode.deepLTarget(.simplifiedChinese), "ZH-HANS")
        XCTAssertEqual(MachineTranslationLanguageCode.deepLTarget(.traditionalChinese), "ZH-HANT")
        XCTAssertEqual(MachineTranslationLanguageCode.deepLSource(.traditionalChinese), "ZH")
        XCTAssertEqual(MachineTranslationLanguageCode.baidu(.japanese), "jp")
        XCTAssertEqual(MachineTranslationLanguageCode.baidu(.korean), "kor")
        XCTAssertEqual(MachineTranslationLanguageCode.baidu(.french), "fra")
        XCTAssertEqual(MachineTranslationLanguageCode.baidu(.spanish), "spa")
        XCTAssertEqual(MachineTranslationLanguageCode.baidu(.traditionalChinese), "cht")
        XCTAssertEqual(MachineTranslationLanguageCode.youdao(.simplifiedChinese), "zh-CHS")
        XCTAssertEqual(MachineTranslationLanguageCode.youdao(.traditionalChinese), "zh-CHT")
        for language in TranslatorLanguage.allCases {
            XCTAssertFalse(MachineTranslationLanguageCode.deepLTarget(language).isEmpty)
            XCTAssertFalse(MachineTranslationLanguageCode.baidu(language).isEmpty)
            XCTAssertFalse(MachineTranslationLanguageCode.youdao(language).isEmpty)
        }
    }

    func testDeepLSendsOfficialRequestAndParsesText() async throws {
        let recorder = RequestRecorder()
        let payload = #"{"translations":[{"detected_source_language":"EN","text":"  你好  "}]}"#
        let client = DeepLTranslationClient(
            httpClient: StubTranslatorHTTPClient(recorder: recorder, result: .success((Data(payload.utf8), httpResponse(200)))),
            baseURL: " HTTPS://API-FREE.DEEPL.COM/ ",
            apiKey: "auth-key",
            title: "DeepL"
        )

        let result = try await client.translate(
            text: "Hello",
            languageSelection: TranslatorLanguageSelection(source: nil, target: .simplifiedChinese)
        )

        XCTAssertEqual(result.text, "你好")
        XCTAssertEqual(result.providerTitle, "DeepL")
        let requests = await recorder.requests
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://api-free.deepl.com/v2/translate")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "DeepL-Auth-Key auth-key")
        let body = try XCTUnwrap(request.httpBody.flatMap { String(data: $0, encoding: .utf8) })
        XCTAssertFalse(body.contains("source_lang"))
        XCTAssertTrue(body.contains("ZH-HANS"))
        XCTAssertFalse(body.contains("auth-key"))
    }

    func testDeepLRejectsForeignHostBeforeSendingTheKey() async {
        let recorder = RequestRecorder()
        let client = DeepLTranslationClient(
            httpClient: StubTranslatorHTTPClient(recorder: recorder, result: .success((Data(), httpResponse(200)))),
            baseURL: "https://evil.example/v2/translate",
            apiKey: "auth-key",
            title: "DeepL"
        )

        do {
            _ = try await client.translate(
                text: "Hello",
                languageSelection: TranslatorLanguageSelection(source: .english, target: .simplifiedChinese)
            )
            XCTFail("Expected the unofficial host to be rejected")
        } catch MachineTranslationClientError.invalidConfiguration {
            let requests = await recorder.requests
            XCTAssertTrue(requests.isEmpty)
        } catch {
            XCTFail("Unexpected error \(error)")
        }
    }

    func testDeepLMapsAuthorizationAndQuotaFailures() async {
        await assertDeepLStatus(403, equals: .unauthorized)
        await assertDeepLStatus(456, equals: .quotaExceeded)
        await assertDeepLStatus(413, equals: .queryTooLong)
    }

    func testAzureSendsRegionAndOmitsSourceForAutoDetection() async throws {
        let recorder = RequestRecorder()
        let response = #"[{"translations":[{"text":"你好","to":"zh-Hant"}]}]"#
        let client = AzureTranslationClient(
            httpClient: StubTranslatorHTTPClient(recorder: recorder, result: .success((Data(response.utf8), httpResponse(200)))),
            region: " EastUS ", apiKey: "azure-key", title: "Azure"
        )

        let result = try await client.translate(text: "Hello", languageSelection: .init(source: nil, target: .traditionalChinese))
        XCTAssertEqual(result.text, "你好")
        let requests = await recorder.requests
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://api.cognitive.microsofttranslator.com/translate?api-version=3.0&to=zh-Hant")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Ocp-Apim-Subscription-Region"), "eastus")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Ocp-Apim-Subscription-Key"), "azure-key")
        let body = try JSONDecoder().decode([[String: String]].self, from: XCTUnwrap(request.httpBody))
        XCTAssertEqual(body, [["Text": "Hello"]])
    }

    func testGoogleCloudUsesPlainTextAndKeepsAPIKeyOutOfURL() async throws {
        let recorder = RequestRecorder()
        let response = #"{"data":{"translations":[{"translatedText":"<Hello> & welcome"}]}}"#
        let client = GoogleCloudTranslationClient(
            httpClient: StubTranslatorHTTPClient(recorder: recorder, result: .success((Data(response.utf8), httpResponse(200)))),
            apiKey: "google-key", title: "Google"
        )

        let result = try await client.translate(
            text: "<你好>", languageSelection: .init(source: .simplifiedChinese, target: .english)
        )
        XCTAssertEqual(result.text, "<Hello> & welcome")
        let requests = await recorder.requests
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://translation.googleapis.com/language/translate/v2")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Goog-Api-Key"), "google-key")
        let body = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(request.httpBody))
        XCTAssertEqual(body, ["q": "<你好>", "source": "zh-CN", "target": "en", "format": "text"])
    }

    func testBaiduSignsRawTextAndJoinsParagraphs() async throws {
        let recorder = RequestRecorder()
        let payload = #"{"from":"en","to":"zh","trans_result":[{"src":"a&b","dst":"甲"},{"src":"c","dst":"乙"}]}"#
        let client = BaiduTranslationClient(
            httpClient: StubTranslatorHTTPClient(recorder: recorder, result: .success((Data(payload.utf8), httpResponse(200)))),
            applicationID: "app-id",
            secret: "top-secret-value",
            title: "百度翻译",
            makeSigningContext: { .init(salt: "salt-1", unixTime: 1) }
        )

        let result = try await client.translate(
            text: "a&b\nc",
            languageSelection: TranslatorLanguageSelection(source: .english, target: .simplifiedChinese)
        )

        XCTAssertEqual(result.text, "甲\n乙")
        let requests = await recorder.requests
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://fanyi-api.baidu.com/api/trans/vip/translate")
        let body = try XCTUnwrap(request.httpBody.flatMap { String(data: $0, encoding: .utf8) })
        XCTAssertTrue(body.contains("q=a%26b%0Ac"))
        XCTAssertTrue(body.contains("sign=" + MachineTranslationSignature.baidu(
            applicationID: "app-id", query: "a&b\nc", salt: "salt-1", secret: "top-secret-value"
        )))
        XCTAssertFalse(body.contains("top-secret-value"))
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
    }

    func testBaiduServiceErrorDoesNotSurfaceTheResponseBody() async {
        let payload = #"{"error_code":"54005","error_msg":"LONG QUERY secret text"}"#
        let client = BaiduTranslationClient(
            httpClient: StubTranslatorHTTPClient(
                recorder: RequestRecorder(),
                result: .success((Data(payload.utf8), httpResponse(200)))
            ),
            applicationID: "app-id",
            secret: "secret",
            title: "百度翻译"
        )

        do {
            _ = try await client.translate(
                text: "Hello",
                languageSelection: TranslatorLanguageSelection(source: .english, target: .simplifiedChinese)
            )
            XCTFail("Expected a length failure")
        } catch let error as MachineTranslationClientError {
            XCTAssertEqual(error, .queryTooLong)
            XCTAssertFalse(error.localizedDescription.contains("secret text"))
        } catch {
            XCTFail("Unexpected error \(error)")
        }
    }

    func testYoudaoUsesV3SignatureAndOfficialHost() async throws {
        let recorder = RequestRecorder()
        let payload = #"{"errorCode":"0","translation":["你好"]}"#
        let context = MachineTranslationSigningContext(salt: "salt", unixTime: 1_600_000_000)
        let client = YoudaoTranslationClient(
            httpClient: StubTranslatorHTTPClient(recorder: recorder, result: .success((Data(payload.utf8), httpResponse(200)))),
            applicationID: "app-key",
            secret: "secret",
            title: "有道智云",
            makeSigningContext: { context }
        )

        let result = try await client.translate(
            text: "Hello",
            languageSelection: TranslatorLanguageSelection(source: .english, target: .simplifiedChinese)
        )

        XCTAssertEqual(result.text, "你好")
        let requests = await recorder.requests
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://openapi.youdao.com/api")
        let body = try XCTUnwrap(request.httpBody.flatMap { String(data: $0, encoding: .utf8) })
        XCTAssertTrue(body.contains("signType=v3"))
        XCTAssertTrue(body.contains("curtime=1600000000"))
        XCTAssertTrue(body.contains("to=zh-CHS"))
        XCTAssertTrue(body.contains("sign=" + MachineTranslationSignature.youdao(
            applicationID: "app-key", query: "Hello", salt: "salt", unixTime: 1_600_000_000, secret: "secret"
        )))
        XCTAssertFalse(body.contains("secret"))
    }

    func testReusedYoudaoClientSignsEachRequestWithAFreshSalt() async throws {
        let recorder = RequestRecorder()
        let payload = Data(#"{"errorCode":"0","translation":["你好"]}"#.utf8)
        let client = YoudaoTranslationClient(
            httpClient: StubTranslatorHTTPClient(recorder: recorder, result: .success((payload, httpResponse(200)))),
            applicationID: "app-key",
            secret: "secret",
            title: "Youdao"
        )
        let selection = TranslatorLanguageSelection(source: .english, target: .simplifiedChinese)

        for _ in 0..<2 {
            _ = try await client.translate(text: "Hello", languageSelection: selection)
        }

        let requests = await recorder.requests
        let salts = requests.compactMap { request in
            request.httpBody.flatMap { String(data: $0, encoding: .utf8) }?
                .split(separator: "&").first { $0.hasPrefix("salt=") }
        }
        XCTAssertEqual(salts.count, 2)
        XCTAssertEqual(Set(salts).count, 2)
    }

    func testIdenticalLanguagesSkipTheNetwork() async {
        let recorder = RequestRecorder()
        let client = BaiduTranslationClient(
            httpClient: StubTranslatorHTTPClient(recorder: recorder, result: .success((Data(), httpResponse(500)))),
            applicationID: "app-id",
            secret: "secret",
            title: "百度翻译"
        )
        let selection = TranslatorLanguageSelection(source: .english, target: .english)

        let result = try? await client.translate(text: "Hello", languageSelection: selection)

        XCTAssertEqual(result?.text, "Hello")
        let requests = await recorder.requests
        XCTAssertTrue(requests.isEmpty)
    }

    private func assertDeepLStatus(
        _ statusCode: Int,
        equals expected: MachineTranslationClientError
    ) async {
        let client = DeepLTranslationClient(
            httpClient: StubTranslatorHTTPClient(
                recorder: RequestRecorder(),
                result: .success((Data("{}".utf8), httpResponse(statusCode)))
            ),
            baseURL: MachineTranslationEndpoint.deepLPro,
            apiKey: "auth-key",
            title: "DeepL"
        )
        do {
            _ = try await client.translate(
                text: "Hello",
                languageSelection: TranslatorLanguageSelection(source: .english, target: .japanese)
            )
            XCTFail("Expected status \(statusCode) to fail")
        } catch let error as MachineTranslationClientError {
            XCTAssertEqual(error, expected)
        } catch {
            XCTFail("Unexpected error \(error)")
        }
    }

    private func httpResponse(_ statusCode: Int) -> HTTPURLResponse {
        HTTPURLResponse(
            url: URL(string: "https://example.com")!,
            statusCode: statusCode,
            httpVersion: nil,
            headerFields: nil
        )!
    }
}

private actor RequestRecorder {
    private(set) var requests: [URLRequest] = []

    func record(_ request: URLRequest) {
        requests.append(request)
    }
}

private struct StubTranslatorHTTPClient: TranslatorHTTPClient {
    let recorder: RequestRecorder
    let result: Result<(Data, HTTPURLResponse), Error>

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        await recorder.record(request)
        return try result.get()
    }
}
