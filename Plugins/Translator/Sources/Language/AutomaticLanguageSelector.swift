import Foundation
import MacToolsPluginKit

struct TranslatorLanguageSelection: Equatable, Sendable {
    var source: TranslatorLanguage?
    var target: TranslatorLanguage

    var sourceIsAutomatic: Bool {
        source == nil
    }

    var sourceDisplayName: String {
        sourceDisplayName()
    }

    func sourceDisplayName(localization: PluginLocalization = PluginLocalization(bundle: .main)) -> String {
        source?.displayName(localization: localization)
            ?? localization.string("language.automatic", defaultValue: "自动检测")
    }
}

struct AutomaticLanguageSelector: Sendable {
    private let detector: any LanguageDetecting
    private let preferredPair: TranslatorLanguagePair

    init(
        detector: any LanguageDetecting = LanguageDetector(),
        preferredPair: TranslatorLanguagePair
    ) {
        self.detector = detector
        self.preferredPair = preferredPair
    }

    func select(
        text: String, source: TranslatorLanguage? = nil, target: TranslatorLanguage? = nil
    ) -> TranslatorLanguageSelection {
        let resolvedSource = source ?? detector.detect(text)
        let preferredTarget = resolvedSource == preferredPair.first ? preferredPair.second : preferredPair.first
        return TranslatorLanguageSelection(source: resolvedSource, target: target ?? preferredTarget)
    }

    func select(for text: String) -> TranslatorLanguageSelection {
        select(text: text)
    }
}
