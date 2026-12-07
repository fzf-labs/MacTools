import AppKit
import Foundation
import MacToolsPluginKit

/// Captures selected text by simulating a single ⌘C and reading the pasteboard.
///
/// Safety properties required by the capture pipeline:
/// - Concurrent captures are serialized: only one simulated copy is ever in
///   flight, and a cancelled waiter releases the turn instead of wedging it.
/// - Exactly one ⌘C is posted to the host-captured application process.
/// - Clipboard content is never restored automatically: a change count
///   cannot prove which application wrote it.
struct SimulatedCopySelectedTextCapture: SelectedTextCapturing {
    let strategyID: SelectedTextCaptureStrategyID = .simulatedCopy

    /// Posts one simulated ⌘C to the captured application process.
    typealias CopyEventSender = @Sendable (pid_t?) -> Void

    /// Supplies the pasteboard to observe (tests use a private pasteboard).
    typealias PasteboardProvider = @Sendable () -> NSPasteboard

    private static let gate = SelectedTextSerialTurns()

    private let localization: PluginLocalization
    private let copyEventSender: CopyEventSender
    private let pasteboardProvider: PasteboardProvider
    private let pasteboardChangeTimeout: TimeInterval
    private let waitForModifiers: @MainActor @Sendable () async -> Bool
    private let allowsSimulatedCopy: @MainActor @Sendable () -> Bool

    init(
        localization: PluginLocalization = PluginLocalization(bundle: .main),
        copyEventSender: @escaping CopyEventSender = { pid in
            if let pid { SelectedTextCopy.postCommandC(to: pid) }
        },
        pasteboardProvider: @escaping PasteboardProvider = { NSPasteboard.general },
        pasteboardChangeTimeout: TimeInterval = 0.35,
        waitForModifiers: @escaping @MainActor @Sendable () async -> Bool = {
            await SelectedTextCopy.waitForModifiersToClear(timeout: .milliseconds(200))
        },
        allowsSimulatedCopy: @escaping @MainActor @Sendable () -> Bool = { false }
    ) {
        self.localization = localization
        self.copyEventSender = copyEventSender
        self.pasteboardProvider = pasteboardProvider
        self.pasteboardChangeTimeout = pasteboardChangeTimeout
        self.waitForModifiers = waitForModifiers
        self.allowsSimulatedCopy = allowsSimulatedCopy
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

        guard await waitForModifiers(), !Task.isCancelled, allowsSimulatedCopy() else {
            return .missing(localization: localization)
        }

        let pasteboard = pasteboardProvider()
        let baseline = pasteboard.changeCount
        guard !Task.isCancelled else { return .missing(localization: localization) }
        copyEventSender(targetPID)

        // Another application could also have written to the pasteboard.
        // Preserve its contents and require confirmation before using the text.
        guard let version = await SelectedTextCopy.firstChange(
            after: baseline,
            on: pasteboard,
            timeout: .seconds(pasteboardChangeTimeout),
            settle: .milliseconds(20)
        ),
              !Task.isCancelled,
              let text = SelectedTextCopy.text(on: pasteboard, at: version),
              !text.isEmpty
        else { return .missing(localization: localization) }

        return SelectedTextCaptureResult(
            text: text,
            strategyID: strategyID,
            isEditable: false,
            sourceApplicationBundleID: context.frontmostApplicationBundleID,
            failureReason: nil
        )
    }
}
