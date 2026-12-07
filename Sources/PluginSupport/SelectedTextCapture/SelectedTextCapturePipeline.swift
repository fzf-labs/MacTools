import Foundation
import MacToolsPluginKit

@MainActor
struct SelectedTextCapturePipeline: SelectedTextCaptureProviding {
    let strategies: [any SelectedTextCapturing]
    private let localization: PluginLocalization
    private let allowsSimulatedCopy: () -> Bool

    init(
        strategies: [any SelectedTextCapturing],
        localization: PluginLocalization = PluginLocalization(bundle: .main),
        allowsSimulatedCopy: @escaping @MainActor @Sendable () -> Bool = { false }
    ) {
        self.strategies = strategies
        self.localization = localization
        self.allowsSimulatedCopy = allowsSimulatedCopy
    }

    static func live(
        localization: PluginLocalization,
        allowsSimulatedCopy: @escaping @MainActor @Sendable () -> Bool,
        simulatedCopy: any SelectedTextCapturing
    ) -> SelectedTextCapturePipeline {
        SelectedTextCapturePipeline(strategies: [
            AccessibilitySelectedTextCapture(localization: localization),
            BrowserAppleScriptSelectedTextCapture(executor: BrowserAppleScriptExecutor(), localization: localization),
            simulatedCopy,
        ], localization: localization, allowsSimulatedCopy: allowsSimulatedCopy)
    }

    func capture(context: SelectedTextCaptureContext) async -> SelectedTextCaptureResult {
        guard !Task.isCancelled else { return .missing(localization: localization) }
        let prefersBrowser = AppCaptureCompatibility.supportsAppleScriptSelection(context.frontmostApplicationBundleID)

        if prefersBrowser, let browser = strategies.first(where: { $0.strategyID == .browserAppleScript }) {
            let result = await browser.capture(context: context)
            guard !Task.isCancelled else { return .missing(localization: localization) }
            if let success = successfulResult(from: result) {
                return success
            }
        }

        var permissionRequiredResult: SelectedTextCaptureResult?
        for strategy in strategies {
            guard !Task.isCancelled else { return .missing(localization: localization) }
            if prefersBrowser && strategy.strategyID == .browserAppleScript { continue }
            if strategy.strategyID == .simulatedCopy && !allowsSimulatedCopy() { continue }

            let result = await strategy.capture(context: context)
            guard !Task.isCancelled else { return .missing(localization: localization) }
            if let success = successfulResult(from: result) {
                return success
            }
            if permissionRequiredResult == nil && result.requiresAccessibilityPermission {
                permissionRequiredResult = result
            }
        }

        return permissionRequiredResult ?? .missing(localization: localization)
    }

    private func successfulResult(from result: SelectedTextCaptureResult) -> SelectedTextCaptureResult? {
        let trimmedText = result.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmedText.isEmpty else {
            return nil
        }

        return SelectedTextCaptureResult(
            text: trimmedText,
            strategyID: result.strategyID,
            isEditable: result.isEditable,
            sourceApplicationBundleID: result.sourceApplicationBundleID,
            failureReason: nil
        )
    }
}

/// The serialized runner terminates the script process when the watchdog cancels.
private struct BrowserAppleScriptExecutor: BrowserAppleScriptExecuting {
    func execute(_ script: String) async throws -> String? {
        do {
            return try await SerializedAppleScriptRunner.shared.execute(script)
        } catch let error as SerializedAppleScriptRunner.ExecutionError {
            switch error {
            case .invalidScript:
                throw BrowserAppleScriptExecutionError.invalidScript
            case .executionFailed:
                throw BrowserAppleScriptExecutionError.executionFailed
            case .timeout:
                throw BrowserAppleScriptExecutionError.timeout
            }
        }
    }
}
