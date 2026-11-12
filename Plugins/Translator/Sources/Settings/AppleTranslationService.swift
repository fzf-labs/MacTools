import Foundation
import MacToolsPluginKit
import SwiftUI
import Translation

enum AppleTranslationAvailability {
    static var isAvailable: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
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
        let availability: LanguageAvailability
        let session: TranslationSession
        if #available(macOS 26.4, *) {
            availability = LanguageAvailability(preferredStrategy: .lowLatency)
            session = TranslationSession(installedSource: sourceLocale, target: targetLocale, preferredStrategy: .lowLatency)
        } else {
            availability = LanguageAvailability()
            session = TranslationSession(installedSource: sourceLocale, target: targetLocale)
        }
        switch await availability.status(from: sourceLocale, to: targetLocale) {
        case .installed:
            try Task.checkCancellation()
            let response = try await session.translate(text)
            return TranslationResult(providerTitle: title, text: response.targetText, sourceText: text, languageSelection: languageSelection)
        case .supported:
            throw Failure(message: localization.string("appleTranslation.error.download", defaultValue: "请将这两种语言设为偏好语言，再下载语种。"))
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

@available(macOS 26.0, *)
struct AppleTranslationDownloadControl: View {
    let pair: TranslatorLanguagePair
    let localization: PluginLocalization
    @State private var configuration: TranslationSession.Configuration?
    @State private var isPreparing = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .trailing, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
            Button(localization.string("settings.appleTranslation.download", defaultValue: "下载偏好语种")) {
                isPreparing = true
                message = nil
                if configuration != nil {
                    configuration?.invalidate()
                } else {
                    let source = Locale.Language(identifier: pair.first.rawValue)
                    let target = Locale.Language(identifier: pair.second.rawValue)
                    if #available(macOS 26.4, *) {
                        configuration = .init(source: source, target: target, preferredStrategy: .lowLatency)
                    } else {
                        configuration = .init(source: source, target: target)
                    }
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(isPreparing)

            if isPreparing {
                ProgressView().controlSize(.small)
            } else if let message {
                Text(message)
                    .font(PluginSettingsTheme.Typography.rowDescription)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
            }
        }
        .translationTask(configuration) { @Sendable session in
            let feedback: String?
            do {
                try await session.prepareTranslation()
                feedback = localization.string("settings.appleTranslation.ready", defaultValue: "语种已就绪")
            } catch is CancellationError {
                feedback = nil
            } catch {
                feedback = error.localizedDescription
            }
            guard !Task.isCancelled else { return }
            await MainActor.run {
                message = feedback
                isPreparing = false
            }
        }
    }
}
