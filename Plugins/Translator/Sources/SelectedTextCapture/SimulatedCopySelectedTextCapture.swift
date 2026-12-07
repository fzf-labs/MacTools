import AppKit
import MacToolsPluginKit

struct SimulatedCopySelectedTextCapture: SelectedTextCapturing {
    let strategyID: SelectedTextCaptureStrategyID = .simulatedCopy

    private static let gate = SelectedTextSerialTurns()
    private let localization: PluginLocalization
    private let pasteboardProvider: @MainActor () -> NSPasteboard
    private let waitForModifiers: @MainActor () async -> Bool
    private let copyEventSender: @MainActor (pid_t) -> Bool

    init(
        localization: PluginLocalization = PluginLocalization(bundle: .main),
        pasteboardProvider: @escaping @MainActor () -> NSPasteboard = { .general },
        waitForModifiers: @escaping @MainActor () async -> Bool = {
            await SelectedTextCopy.waitForModifiersToClear(timeout: .milliseconds(300))
        },
        copyEventSender: @escaping @MainActor (pid_t) -> Bool = SelectedTextCopy.postCommandC(to:)
    ) {
        self.localization = localization
        self.pasteboardProvider = pasteboardProvider
        self.waitForModifiers = waitForModifiers
        self.copyEventSender = copyEventSender
    }

    func capture(context: SelectedTextCaptureContext) async -> SelectedTextCaptureResult {
        guard !Task.isCancelled else { return .missing(localization: localization) }
        guard AccessibilityCheck.isTrusted() else {
            return .permissionRequired(strategyID: strategyID, context: context, localization: localization)
        }

        guard let targetPID = context.frontmostApplicationProcessIdentifier,
              targetPID > 0,
              await Self.gate.waitTurn()
        else { return .missing(localization: localization) }
        defer { Task { await Self.gate.finishTurn() } }

        guard await waitForModifiers(), !Task.isCancelled else {
            return .missing(localization: localization)
        }

        let pasteboard = pasteboardProvider()
        let baseline = pasteboard.changeCount
        let snapshot = PasteboardSnapshot.capture(from: pasteboard)
        guard !Task.isCancelled, pasteboard.changeCount == baseline else {
            return .missing(localization: localization)
        }
        guard copyEventSender(targetPID) else {
            return .failure(
                strategyID: strategyID,
                context: context,
                reason: localization.string("capture.error.simulatedCopyFailed", defaultValue: "模拟复制失败")
            )
        }

        guard let version = await SelectedTextCopy.firstChange(
            after: baseline,
            on: pasteboard,
            timeout: .milliseconds(800),
            settle: .milliseconds(30)
        ), !Task.isCancelled else {
            return .missing(localization: localization)
        }

        let text = SelectedTextCopy.text(on: pasteboard, at: version)
        guard snapshot.restore(to: pasteboard, ifUnchangedSince: version) else {
            return .failure(
                strategyID: strategyID,
                context: context,
                reason: localization.string("capture.error.restorePasteboardFailed", defaultValue: "无法恢复剪贴板")
            )
        }
        guard let text, !text.isEmpty else {
            return .missing(localization: localization)
        }

        return SelectedTextCaptureResult(
            text: text,
            strategyID: strategyID,
            isEditable: false,
            sourceApplicationBundleID: context.frontmostApplicationBundleID,
            failureReason: nil
        )
    }
}
