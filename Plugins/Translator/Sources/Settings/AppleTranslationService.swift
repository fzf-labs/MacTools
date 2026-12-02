import AppKit
import Foundation
import MacToolsPluginKit
import Translation

enum AppleTranslationAvailability {
    static var isAvailable: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }

    @available(macOS 26.0, *)
    static func languageAvailability() -> LanguageAvailability {
        if #available(macOS 26.4, *) {
            return LanguageAvailability(preferredStrategy: .lowLatency)
        }
        return LanguageAvailability()
    }
}

@available(macOS 26.0, *)
struct AppleTranslationService: TranslationProviding {
    static let id = "system:apple-translation"
    let title: String
    let localization: PluginLocalization

    func translate(text: String, languageSelection: TranslatorLanguageSelection) async throws -> TranslationResult {
        guard let source = languageSelection.source else {
            throw Failure(message: localization.string("appleTranslation.error.source", defaultValue: "请手动选择原文语言。"))
        }
        let target = languageSelection.target
        if source == target {
            return TranslationResult(providerTitle: title, text: text, sourceText: text, languageSelection: languageSelection)
        }

        let sourceLocale = Locale.Language(identifier: source.rawValue)
        let targetLocale = Locale.Language(identifier: target.rawValue)
        let session: TranslationSession
        if #available(macOS 26.4, *) {
            session = TranslationSession(installedSource: sourceLocale, target: targetLocale, preferredStrategy: .lowLatency)
        } else {
            session = TranslationSession(installedSource: sourceLocale, target: targetLocale)
        }
        switch await AppleTranslationAvailability.languageAvailability().status(from: sourceLocale, to: targetLocale) {
        case .installed:
            try Task.checkCancellation()
            let response = try await session.translate(text)
            return TranslationResult(providerTitle: title, text: response.targetText, sourceText: text, languageSelection: languageSelection)
        case .supported:
            throw Failure(message: localization.format(
                "appleTranslation.error.download",
                defaultValue: "尚未安装「%1$@ → %2$@」的离线语言包。请在系统设置的「翻译语言」中下载。",
                source.displayName(localization: localization), target.displayName(localization: localization)
            ))
        case .unsupported:
            throw Failure(message: localization.string("appleTranslation.error.unsupported", defaultValue: "Apple 翻译不支持此语言组合。"))
        @unknown default:
            throw Failure(message: localization.string("appleTranslation.error.unsupported", defaultValue: "Apple 翻译不支持此语言组合。"))
        }
    }

    private struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }
}

enum AppleTranslationLanguagePackStatus {
    case installed, supported, unsupported

    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension")!

    @available(macOS 26.0, *)
    static func check(_ pair: TranslatorLanguagePair) async -> Self {
        let source = Locale.Language(identifier: pair.first.rawValue)
        let target = Locale.Language(identifier: pair.second.rawValue)
        let availability = AppleTranslationAvailability.languageAvailability()
        let forward = await availability.status(from: source, to: target)
        let reverse = await availability.status(from: target, to: source)
        if forward == .installed && reverse == .installed { return .installed }
        if forward == .unsupported || reverse == .unsupported { return .unsupported }
        return forward == .supported || reverse == .supported ? .supported : .unsupported
    }

    func title(localization: PluginLocalization) -> String {
        switch self {
        case .installed:
            return localization.string("settings.appleTranslation.ready", defaultValue: "语种已就绪")
        case .supported:
            return localization.string("settings.appleTranslation.notInstalled", defaultValue: "语言包尚未安装")
        case .unsupported:
            return localization.string("appleTranslation.error.unsupported", defaultValue: "Apple 翻译不支持此语言组合。")
        }
    }
}
