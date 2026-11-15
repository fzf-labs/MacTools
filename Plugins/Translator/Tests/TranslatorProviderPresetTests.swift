import XCTest
@testable import TranslatorPlugin

@MainActor
final class TranslatorProviderPresetTests: XCTestCase {
    func testKnownHostsMatchPresetsAndExposeSuggestedModels() {
        XCTAssertEqual(TranslatorProviderPreset.matching(baseURL: " https://api.openai.com/v1 "), .openAI)
        XCTAssertEqual(TranslatorProviderPreset.matching(baseURL: "HTTPS://API.OPENAI.COM/v1/chat/completions"), .openAI)
        XCTAssertEqual(TranslatorProviderPreset.openAI.suggestedModels.first, OpenAICompatibleConfiguration.defaultModel)
        XCTAssertEqual(TranslatorProviderPreset.openAI.documentationURL?.host, "platform.openai.com")

        XCTAssertEqual(TranslatorProviderPreset.matching(baseURL: "https://api.deepseek.com"), .deepSeek)
        XCTAssertEqual(TranslatorProviderPreset.deepSeek.suggestedModels, ["deepseek-chat", "deepseek-reasoner"])
        XCTAssertEqual(TranslatorProviderPreset.deepSeek.documentationURL?.host, "platform.deepseek.com")

        XCTAssertNil(TranslatorProviderPreset.matching(baseURL: "https://gateway.example.com/v1"))
        XCTAssertNil(TranslatorProviderPreset.matching(baseURL: "https://api-free.deepl.com"))
        XCTAssertNil(TranslatorProviderPreset.matching(baseURL: "not a url"))
    }

    func testMatchingPresetDoesNotReplaceAnExistingModel() {
        let profile = TranslatorProviderProfile(
            name: "Custom",
            baseURL: "https://api.openai.com/v1",
            model: "custom-model"
        )
        let preset = TranslatorProviderPreset.matching(baseURL: profile.baseURL)

        XCTAssertEqual(preset, .openAI)
        XCTAssertEqual(
            TranslatorProviderPreset.model(current: profile.model, selectedSuggestion: nil),
            "custom-model"
        )
        XCTAssertEqual(
            TranslatorProviderPreset.model(current: profile.model, selectedSuggestion: "  "),
            "custom-model"
        )
        XCTAssertEqual(
            TranslatorProviderPreset.model(current: profile.model, selectedSuggestion: preset?.suggestedModels.first),
            OpenAICompatibleConfiguration.defaultModel
        )
        XCTAssertEqual(profile.model, "custom-model")
    }

    func testTencentHunyuanPresetUsesTheTokenHubChatCompletionsEndpoint() throws {
        let preset = try XCTUnwrap(TranslatorProviderPreset.catalog.first { $0.id == "tencent-hunyuan" })
        let profile = preset.makeProfile(existingProfiles: [])

        XCTAssertNil(profile.validationError)
        XCTAssertEqual(try profile.configuration.endpointURL().absoluteString,
                       "https://tokenhub.tencentmaas.com/v1/chat/completions")
        XCTAssertEqual(profile.model, "hy-mt2-plus")
        XCTAssertEqual(TranslatorProviderPreset.matching(baseURL: profile.baseURL), preset)
    }

    func testPresetProfileStartsDisabledWithSuggestedModelAndUniqueName() {
        let existing = TranslatorProviderProfile(name: "OpenAI", baseURL: "https://gateway.example.com", model: "kept-model")
        let created = TranslatorProviderPreset.openAI.makeProfile(existingProfiles: [existing])

        XCTAssertFalse(created.isEnabled)
        XCTAssertEqual(created.baseURL, TranslatorProviderPreset.openAI.baseURL)
        XCTAssertEqual(created.model, TranslatorProviderPreset.openAI.suggestedModels[0])
        XCTAssertEqual(created.name, "OpenAI 2")
        XCTAssertTrue(created.promptTemplate.contains("{{text}}"))
        XCTAssertEqual(existing.model, "kept-model")
    }
}
