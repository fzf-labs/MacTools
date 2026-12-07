import Foundation
import MacToolsPluginKit

protocol BrowserAppleScriptExecuting: Sendable {
    func execute(_ script: String) async throws -> String?
}

enum BrowserAppleScriptExecutionError: Error, Equatable, Sendable {
    case invalidScript
    case executionFailed
    case timeout
}

struct BrowserAppleScriptSelectedTextCapture: SelectedTextCapturing {
    let strategyID: SelectedTextCaptureStrategyID = .browserAppleScript
    private let executor: any BrowserAppleScriptExecuting
    private let timeout: TimeInterval
    private let localization: PluginLocalization

    init(
        executor: any BrowserAppleScriptExecuting,
        timeout: TimeInterval = 0.2,
        localization: PluginLocalization = PluginLocalization(bundle: .main)
    ) {
        self.executor = executor
        self.timeout = timeout
        self.localization = localization
    }

    func capture(context: SelectedTextCaptureContext) async -> SelectedTextCaptureResult {
        guard let bundleID = context.frontmostApplicationBundleID else {
            return failure(
                context: context,
                reason: localization.string("capture.error.missingApplication", defaultValue: "未找到当前应用")
            )
        }

        guard AppCaptureCompatibility.supportsAppleScriptSelection(bundleID) else {
            return failure(
                context: context,
                reason: localization.string("capture.error.unsupportedBrowserAutomation", defaultValue: "当前浏览器不支持自动化取词")
            )
        }

        guard let script = script(bundleID: bundleID) else {
            return failure(
                context: context,
                reason: localization.string("capture.error.invalidAutomationScript", defaultValue: "自动化脚本无效")
            )
        }

        let selectedText: String?
        do {
            let executor = executor
            selectedText = try await SelectedTextDeadline.run(
                timeout: .seconds(timeout.isFinite ? max(0, timeout) : 0.2),
                timeoutError: BrowserAppleScriptExecutionError.timeout
            ) {
                try await executor.execute(script)
            }
        } catch is CancellationError {
            return .missing(localization: localization)
        } catch BrowserAppleScriptExecutionError.timeout {
            return failure(
                context: context,
                reason: localization.string("capture.error.automationTimeout", defaultValue: "自动化取词超时")
            )
        } catch BrowserAppleScriptExecutionError.invalidScript {
            return failure(
                context: context,
                reason: localization.string("capture.error.invalidAutomationScript", defaultValue: "自动化脚本无效")
            )
        } catch {
            return failure(
                context: context,
                reason: localization.string("capture.error.automationFailed", defaultValue: "自动化取词失败")
            )
        }

        return SelectedTextCaptureResult(
            text: selectedText,
            strategyID: strategyID,
            isEditable: false,
            sourceApplicationBundleID: bundleID,
            failureReason: selectedText == nil
                ? localization.string("capture.error.missingSelection", defaultValue: "未找到选中文本")
                : nil
        )
    }

    private func script(bundleID: String) -> String? {
        if AppCaptureCompatibility.isSafari(bundleID) {
            return """
            tell application id "\(bundleID)"
                do JavaScript "window.getSelection().toString();" in current tab of front window
            end tell
            """
        }

        guard AppCaptureCompatibility.supportsAppleScriptSelection(bundleID) else {
            return nil
        }

        return """
        tell application id "\(bundleID)"
            tell active tab of front window
                execute javascript "window.getSelection().toString();"
            end tell
        end tell
        """
    }

    private func failure(context: SelectedTextCaptureContext, reason: String) -> SelectedTextCaptureResult {
        .failure(strategyID: strategyID, context: context, reason: reason)
    }
}
