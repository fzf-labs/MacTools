import ApplicationServices
import Foundation
import MacToolsPluginKit

/// Outcome of one synchronous Accessibility probe. Sendable so it can cross
/// from a detached probe task back to the main actor.
private struct AXProbeOutcome: Sendable {
    let text: String?
    let isEditable: Bool
}

struct AccessibilitySelectedTextCapture: SelectedTextCapturing {
    let strategyID: SelectedTextCaptureStrategyID = .accessibility

    /// Per-element AX messaging timeout applied to every element this probe
    /// creates, so a blocked AX call self-terminates natively instead of being
    /// abandoned behind the watchdog. Only per-element timeouts are used:
    /// setting the timeout on the system-wide element would make it the
    /// process-wide default and also bound other plugins' AX calls.
    private nonisolated static let axMessagingTimeout: Float = 0.8

    private let localization: PluginLocalization

    init(localization: PluginLocalization = PluginLocalization(bundle: .main)) {
        self.localization = localization
    }

    func capture(context: SelectedTextCaptureContext) async -> SelectedTextCaptureResult {
        guard AccessibilityCheck.isTrusted() else {
            return .permissionRequired(
                strategyID: strategyID,
                context: context,
                localization: localization
            )
        }

        let outcome: AXProbeOutcome
        do {
            outcome = try await SelectedTextDeadline.run(timeout: .seconds(1), timeoutError: AXProbeError.timeout) {
                Self.probeSelection(context: context)
            }
        } catch is CancellationError {
            return .missing(localization: localization)
        } catch {
            return failure(
                context: context,
                reason: localization.string("capture.error.axTimeout", defaultValue: "辅助功能取词超时")
            )
        }

        guard let selectedText = outcome.text, !selectedText.isEmpty else {
            return failure(
                context: context,
                reason: localization.string("capture.error.missingSelection", defaultValue: "未找到选中文本")
            )
        }

        return SelectedTextCaptureResult(
            text: selectedText,
            strategyID: strategyID,
            isEditable: outcome.isEditable,
            sourceApplicationBundleID: context.frontmostApplicationBundleID,
            failureReason: nil
        )
    }

    /// Synchronous Accessibility probe. Must stay off the main actor because
    /// every AXUIElementCopyAttributeValue call below can block.
    nonisolated private static func probeSelection(context: SelectedTextCaptureContext) -> AXProbeOutcome {
        guard !Task.isCancelled, let pid = context.frontmostApplicationProcessIdentifier, pid > 0 else {
            return AXProbeOutcome(text: nil, isEditable: false)
        }

        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, axMessagingTimeout)

        guard let focusedElement = findFocusedElement(in: application) else {
            return AXProbeOutcome(text: nil, isEditable: false)
        }
        AXUIElementSetMessagingTimeout(focusedElement, axMessagingTimeout)

        let selectedText = selectedTextAttribute(of: focusedElement)
            ?? selectedTextFromValueAndRange(focusedElement)
            ?? selectedTextAttribute(of: application)
        guard let selectedText else {
            return AXProbeOutcome(text: nil, isEditable: false)
        }
        return AXProbeOutcome(text: selectedText, isEditable: isEditableTextElement(focusedElement))
    }

    // Pure AX C-API helpers below are `nonisolated`: the struct inherits main
    // actor isolation from the @MainActor SelectedTextCapturing protocol, but
    // these probes must run on the detached probe task instead.

    nonisolated private static func findFocusedElement(in application: AXUIElement) -> AXUIElement? {
        guard let value = attribute(kAXFocusedUIElementAttribute, from: application),
              CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return (value as! AXUIElement)
    }

    nonisolated private static func selectedTextAttribute(of element: AXUIElement) -> String? {
        guard let text = attribute(kAXSelectedTextAttribute, from: element) as? String, !text.isEmpty else {
            return nil
        }
        return text
    }

    nonisolated private static func attribute(_ name: String, from element: AXUIElement) -> CFTypeRef? {
        guard !Task.isCancelled else { return nil }
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, name as CFString, &value)
        guard status == .success else { return nil }
        return value
    }

    nonisolated private static func isEditableTextElement(_ element: AXUIElement) -> Bool {
        guard let role = attribute(kAXRoleAttribute, from: element) as? String else {
            return false
        }

        return role == kAXTextFieldRole as String || role == kAXTextAreaRole as String
    }

    nonisolated private static func selectedTextFromValueAndRange(_ element: AXUIElement) -> String? {
        guard let selectedRange = selectedTextRange(from: element), selectedRange.length > 0,
              let value = attribute(kAXValueAttribute, from: element) as? String else {
            return nil
        }

        return Self.substring(in: value, utf16Range: selectedRange)
    }

    nonisolated static func substring(in value: String, utf16Range selectedRange: CFRange) -> String? {
        let utf16View = value.utf16
        let location = selectedRange.location
        let length = selectedRange.length

        guard location >= 0,
              length > 0,
              location <= utf16View.count,
              length <= utf16View.count - location else {
            return nil
        }

        let upperOffset = location + length
        let utf16Lower = utf16View.index(utf16View.startIndex, offsetBy: location)
        let utf16Upper = utf16View.index(utf16View.startIndex, offsetBy: upperOffset)

        guard let lower = String.Index(utf16Lower, within: value),
              let upper = String.Index(utf16Upper, within: value) else {
            return nil
        }

        return String(value[lower..<upper])
    }

    nonisolated private static func selectedTextRange(from element: AXUIElement) -> CFRange? {
        guard let axValue = attribute(kAXSelectedTextRangeAttribute, from: element),
              CFGetTypeID(axValue) == AXValueGetTypeID() else {
            return nil
        }

        let typedValue = axValue as! AXValue
        guard AXValueGetType(typedValue) == .cfRange else {
            return nil
        }

        var range = CFRange()
        guard AXValueGetValue(typedValue, .cfRange, &range) else {
            return nil
        }

        return range
    }

    private func failure(context: SelectedTextCaptureContext, reason: String) -> SelectedTextCaptureResult {
        .failure(strategyID: strategyID, context: context, reason: reason)
    }
}

private enum AXProbeError: Error {
    case timeout
}
