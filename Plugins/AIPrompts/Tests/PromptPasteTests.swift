@testable import AIPromptsPlugin
import AppKit
import ApplicationServices
import XCTest

@MainActor
final class PromptPasteTests: XCTestCase {
    func testPasteReturnsToOriginalFieldAndOnlySendsToItsApplication() async {
        let access = FakePasteAccess()
        let paste = PromptPaste(access: access)
        let target = await paste.captureTarget()
        access.frontmostPID = access.hostPID
        let outcome = await paste.output("Prompt", target: target, isCurrent: { true }, isTargetCurrent: { true })
        XCTAssertEqual(outcome, .pasted)
        XCTAssertEqual(access.frontmostPID, 2)
        XCTAssertEqual(access.pastedTo, [2])
        XCTAssertEqual(access.clipboard, "Prompt")
    }

    func testUninterruptedNativeCaretAcceptsPasteWithoutAnAccessibilityTextRange() async {
        let access = FakePasteAccess()
        let paste = PromptPaste(access: access)
        var pickerVisible = true
        access.nativePasteAllowed = { !pickerVisible }

        let outcome = await paste.output(
            "Prompt", target: nil, nativeOrigin: 2,
            isNativeOriginCurrent: { true }, releaseKeyboardFocus: { pickerVisible = false },
            isCurrent: { true }, isTargetCurrent: { false }
        )

        XCTAssertEqual(outcome, .pasteDispatched)
        XCTAssertFalse(pickerVisible)
        XCTAssertEqual(access.pastedTo, [2])
        XCTAssertEqual(access.clipboard, "Prompt")
    }

    func testNativeCaretPasteActivatesAndWaitsForSettlingEditorFocus() async {
        let access = FakePasteAccess()
        let paste = PromptPaste(access: access)
        let target = await paste.captureTarget()
        access.nativeFocusStates = [.settling, .settling, .matched]
        access.caretConfirmed = false

        let outcome = await paste.output(
            "Prompt", target: target, nativeOrigin: 2,
            isNativeOriginCurrent: { true },
            isCurrent: { true }, isTargetCurrent: { true }
        )

        XCTAssertEqual(outcome, .pasteDispatched)
        XCTAssertEqual(access.activatedPIDs, [2])
        XCTAssertEqual(access.pastedTo, [2])
        XCTAssertEqual(access.clipboard, "Prompt")
    }

    func testNativeCaretPasteProceedsWhenUninterruptedWindowSettlesWithoutElementFocus() async {
        let access = FakePasteAccess()
        let paste = PromptPaste(access: access)
        let target = await paste.captureTarget()
        access.nativeFocusStates = [.settling]

        let outcome = await paste.output(
            "Prompt", target: target, nativeOrigin: 2,
            isNativeOriginCurrent: { true },
            isCurrent: { true }, isTargetCurrent: { true }
        )

        XCTAssertEqual(outcome, .pasteDispatched)
        XCTAssertEqual(access.pastedTo, [2])
    }

    func testNativeCaretPasteAbortsWhenFocusMovesToDifferentInput() async {
        let access = FakePasteAccess()
        let paste = PromptPaste(access: access)
        let target = await paste.captureTarget()
        access.nativeFocusStates = [.mismatched]

        let outcome = await paste.output(
            "Prompt", target: target, nativeOrigin: 2,
            isNativeOriginCurrent: { true },
            isCurrent: { true }, isTargetCurrent: { true }
        )

        XCTAssertEqual(outcome, .copied)
        XCTAssertTrue(access.pastedTo.isEmpty)
        XCTAssertEqual(access.clipboard, "Prompt")
    }

    func testOutsideInputDuringNativeHandoffLeavesOnlyCopyAvailable() async {
        let access = FakePasteAccess()
        let paste = PromptPaste(access: access)
        var originCurrent = true
        access.onWrite = { originCurrent = false }

        let outcome = await paste.output(
            "Prompt", target: nil, nativeOrigin: 2,
            isNativeOriginCurrent: { originCurrent }, isCurrent: { true }, isTargetCurrent: { false }
        )

        XCTAssertEqual(outcome, .copied)
        XCTAssertTrue(access.pastedTo.isEmpty)
        XCTAssertEqual(access.clipboard, "Prompt")
    }

    func testProtectedNativeDestinationNeverReceivesPaste() async {
        let access = FakePasteAccess()
        access.nativePasteAllowed = { false }
        let paste = PromptPaste(access: access)

        let outcome = await paste.output(
            "Prompt", target: nil, nativeOrigin: 2,
            isNativeOriginCurrent: { true }, isCurrent: { true }, isTargetCurrent: { false }
        )

        XCTAssertEqual(outcome, .copied)
        XCTAssertTrue(access.pastedTo.isEmpty)
    }

    func testCannotPasteIntoAnUnrestorableCaretAfterActivation() async {
        let access = FakePasteAccess()
        let paste = PromptPaste(access: access)
        let target = await paste.captureTarget()
        access.frontmostPID = access.hostPID
        access.caretConfirmed = false

        let outcome = await paste.output("Prompt", target: target, isCurrent: { true }, isTargetCurrent: { true })

        XCTAssertEqual(outcome, .copied)
        XCTAssertTrue(access.pastedTo.isEmpty)
        XCTAssertEqual(access.clipboard, "Prompt")
    }

    func testCanPasteIntoVerifiedOriginalFieldWhenMacToolsOwnsFocusAtOpen() async {
        let access = FakePasteAccess()
        access.frontmostPID = access.hostPID
        let paste = PromptPaste(access: access)
        let target = await paste.captureTarget(in: 2)

        let outcome = await paste.output("Prompt", target: target, isCurrent: { true }, isTargetCurrent: { true })

        XCTAssertEqual(outcome, .pasted)
        XCTAssertEqual(access.pastedTo, [2])
    }

    func testAnotherApplicationTakingFocusDuringCaptureLeavesOnlyCopyAvailable() async {
        let access = FakePasteAccess()
        let paste = PromptPaste(access: access)
        access.onVerifyCapturedFocus = { [weak access] in access?.frontmostPID = 3 }
        let target = await paste.captureTarget(in: 2)

        let outcome = await paste.output("Prompt", target: target, isCurrent: { true }, isTargetCurrent: { true })

        XCTAssertNil(target)
        XCTAssertEqual(outcome, .copied)
        XCTAssertEqual(access.frontmostPID, 3)
        XCTAssertTrue(access.pastedTo.isEmpty)
    }

    func testRichWebEditorUsesKeyboardPasteWhenOnlyItsSelectionIsWritable() {
        let attributes = [kAXNumberOfCharactersAttribute, "AXSelectedTextMarkerRange"]
        let writable = [kAXSelectedTextRangeAttribute]
        XCTAssertEqual(PromptInputMethod.resolve(
            role: kAXGroupRole,
            isUnprotected: { true },
            isSettable: writable.contains,
            webAttributes: { attributes }
        ), .keyboardPaste)

        XCTAssertNil(PromptInputMethod.resolve(
            role: kAXGroupRole,
            isUnprotected: { true },
            isSettable: { _ in false },
            webAttributes: { attributes }
        ))
        XCTAssertNil(PromptInputMethod.resolve(
            role: kAXGroupRole,
            isUnprotected: { false },
            isSettable: writable.contains,
            webAttributes: { attributes }
        ))
    }

    func testPermissionDeniedCopiesWithoutActivatingOrPasting() async {
        let access = FakePasteAccess()
        let paste = PromptPaste(access: access)
        let target = await paste.captureTarget()
        access.frontmostPID = access.hostPID
        access.isTrusted = false
        let outcome = await paste.output("Prompt", target: target, isCurrent: { true }, isTargetCurrent: { true })
        XCTAssertEqual(outcome, .copied)
        XCTAssertEqual(access.frontmostPID, access.hostPID)
        XCTAssertTrue(access.pastedTo.isEmpty)
        XCTAssertEqual(access.clipboard, "Prompt")
    }

    func testChangedFieldOrApplicationOnlyCopies() async {
        let access = FakePasteAccess()
        let paste = PromptPaste(access: access)
        let target = await paste.captureTarget()
        access.focus = "Different input"
        let changedField = await paste.output("Prompt", target: target, isCurrent: { true }, isTargetCurrent: { true })
        XCTAssertEqual(changedField, .copied)
        access.frontmostPID = 3
        let switchedApp = await paste.output("Next", target: target, isCurrent: { true }, isTargetCurrent: { false })
        XCTAssertEqual(switchedApp, .copied)
        XCTAssertEqual(access.frontmostPID, 3)
        XCTAssertTrue(access.pastedTo.isEmpty)
        XCTAssertEqual(access.clipboard, "Next")
    }

    func testTerminatedApplicationFallsBackToCopy() async {
        let access = FakePasteAccess()
        let paste = PromptPaste(access: access)
        let target = await paste.captureTarget()
        access.frontmostPID = access.hostPID
        access.canActivate = false
        let outcome = await paste.output("Prompt", target: target, isCurrent: { true }, isTargetCurrent: { true })
        XCTAssertEqual(outcome, .copied)
        XCTAssertEqual(access.frontmostPID, access.hostPID)
        XCTAssertTrue(access.pastedTo.isEmpty)
        XCTAssertEqual(access.clipboard, "Prompt")
    }

    func testInterveningClipboardChangesArePreserved() async {
        let access = FakePasteAccess()
        let paste = PromptPaste(access: access)
        let target = await paste.captureTarget()
        access.frontmostPID = access.hostPID
        access.onActivate = { access.externalCopy() }
        let duringActivation = await paste.output(
            "Prompt", target: target, isCurrent: { true }, isTargetCurrent: { true }
        )
        XCTAssertEqual(duringActivation, .clipboardChanged)
        XCTAssertEqual(access.clipboard, "External")

        access.onActivate = nil
        access.onWrite = { access.externalCopy() }
        let afterWrite = await paste.output("Next", target: target, isCurrent: { true }, isTargetCurrent: { true })
        XCTAssertEqual(afterWrite, .clipboardChanged)
        XCTAssertEqual(access.clipboard, "External")
        XCTAssertTrue(access.pastedTo.isEmpty)
    }

    func testClosingDuringHandoffDoesNotWriteOrPaste() async {
        let access = FakePasteAccess()
        let paste = PromptPaste(access: access)
        let target = await paste.captureTarget()
        access.frontmostPID = access.hostPID
        var sessionOpen = true
        access.onActivate = { sessionOpen = false }
        let outcome = await paste.output(
            "Prompt", target: target, isCurrent: { sessionOpen }, isTargetCurrent: { true }
        )
        XCTAssertEqual(outcome, .cancelled)
        XCTAssertNil(access.clipboard)
        XCTAssertTrue(access.pastedTo.isEmpty)
    }

    func testKeyboardFallbackDoesNotPasteClipboardTextCopiedDuringInsertion() async {
        let access = FakePasteAccess()
        let paste = PromptPaste(access: access)
        let target = await paste.captureTarget()
        access.frontmostPID = access.hostPID
        access.onInsert = { [weak access] in access?.externalCopy() }

        let outcome = await paste.output("Prompt", target: target, isCurrent: { true }, isTargetCurrent: { true })

        XCTAssertEqual(outcome, .clipboardChanged)
        XCTAssertEqual(access.clipboard, "External")
        XCTAssertTrue(access.pastedTo.isEmpty)
    }

    func testUnconfirmedPasteStaysCopied() async {
        let access = FakePasteAccess()
        let paste = PromptPaste(access: access)
        let target = await paste.captureTarget()
        access.frontmostPID = access.hostPID
        access.confirmInsertion = false
        let outcome = await paste.output("Prompt", target: target, isCurrent: { true }, isTargetCurrent: { true })
        XCTAssertEqual(outcome, .copied)
        XCTAssertEqual(access.pastedTo, [2])
        XCTAssertEqual(access.clipboard, "Prompt")
    }

    func testAccessibilityInsertConfirmsPasteWithoutSendingKeys() async {
        let access = FakePasteAccess()
        access.acceptAccessibilityInsert = true
        let paste = PromptPaste(access: access)
        let target = await paste.captureTarget()
        access.frontmostPID = access.hostPID
        let outcome = await paste.output("Prompt", target: target, isCurrent: { true }, isTargetCurrent: { true })
        XCTAssertEqual(outcome, .pasted)
        XCTAssertTrue(access.pastedTo.isEmpty)
        XCTAssertEqual(access.clipboard, "Prompt")
    }

    func testFailedClipboardWriteRestoresThePreviousText() async {
        let access = FakePasteAccess()
        access.clipboard = "Keep"
        let paste = PromptPaste(access: access)
        let target = await paste.captureTarget()
        access.frontmostPID = access.hostPID
        access.failWrite = true
        let outcome = await paste.output("Prompt", target: target, isCurrent: { true }, isTargetCurrent: { true })
        XCTAssertEqual(outcome, .writeFailed)
        XCTAssertEqual(access.clipboard, "Keep")
        XCTAssertTrue(access.pastedTo.isEmpty)
    }

    func testRefocusesTheOriginalFieldBeforeInserting() async {
        let access = FakePasteAccess()
        let paste = PromptPaste(access: access)
        let target = await paste.captureTarget()
        access.needsRefocus = true
        access.acceptAccessibilityInsert = true
        access.frontmostPID = access.hostPID
        let outcome = await paste.output("Prompt", target: target, isCurrent: { true }, isTargetCurrent: { true })
        XCTAssertEqual(outcome, .pasted)
        XCTAssertTrue(access.pastedTo.isEmpty)
    }

    func testCaretRestoreKeepsTheOriginalInsertionPointWhenTheFieldIsUnchanged() {
        let saved = CFRange(location: 4, length: 0)
        XCTAssertEqual(
            PromptCaretRestore.range(saved: saved, savedValue: "Hello", currentValue: "Hello")?.location,
            4
        )
        XCTAssertNil(PromptCaretRestore.range(saved: saved, savedValue: "Hello", currentValue: "Hello!"))
        XCTAssertNil(PromptCaretRestore.range(
            saved: CFRange(location: 8, length: 0), savedValue: "Hello", currentValue: "Hello"
        ))
    }

    func testClipboardWriteRestoresAStringWhenTheCommitFails() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("Keep", forType: .string)
        let version = board.changeCount
        let outcome = PromptClipboardEditor.write("Prompt", to: board, replacing: version) { board, _ in
            _ = board.clearContents()
            return false
        }
        XCTAssertEqual(outcome, .failed)
        XCTAssertEqual(board.string(forType: .string), "Keep")
    }
}

@MainActor
private final class FakePasteAccess: PromptPasteAccess {
    let hostPID: pid_t = 1
    var frontmostPID: pid_t? = 2
    var isTrusted = true
    var clipboardVersion = 0
    var clipboard: String?
    var modifiersHeld = false
    var canActivate = true
    var focus = "Original input"
    var pastedTo: [pid_t] = []
    var activatedPIDs: [pid_t] = []
    var nativeFocusStates: [PromptNativeFocusState] = []
    var onActivate: (() -> Void)?
    var onVerifyCapturedFocus: (() -> Void)?
    var onWrite: (() -> Void)?
    var onInsert: (() -> Void)?
    var acceptAccessibilityInsert = false
    var confirmInsertion = true
    var failWrite = false
    var caretConfirmed = true
    var nativePasteAllowed: () -> Bool = { true }
    private var didInsert = false
    private var didPaste = false

    func focusedInput(in pid: pid_t) async -> String? { focus }

    func elementStillFocused(_ focus: String, in pid: pid_t) async -> Bool {
        onVerifyCapturedFocus?()
        return self.focus == focus
    }

    func discard(_ focus: String) {}

    var needsRefocus = false
    private var didRefocus = false

    func refocus(_ focus: String) async { didRefocus = true }

    func focusStillMatches(_ focus: String, in pid: pid_t) async -> Bool {
        let focused = !needsRefocus || didRefocus
        return isTrusted && frontmostPID == pid && !modifiersHeld && self.focus == focus && focused
    }

    func nativeFocusState(_ focus: String, in pid: pid_t) async -> PromptNativeFocusState {
        if !nativeFocusStates.isEmpty {
            return nativeFocusStates.count > 1 ? nativeFocusStates.removeFirst() : nativeFocusStates[0]
        }
        return await focusStillMatches(focus, in: pid) ? .matched : .mismatched
    }

    func textValue(_ focus: String) async -> String? { "before" }

    func insert(_ text: String, into focus: String) async -> PromptInsertionAttempt {
        guard caretConfirmed else { return .caretUnavailable }
        onInsert?()
        didInsert = acceptAccessibilityInsert
        return .ready(previous: "before", accepted: didInsert)
    }

    func originalCaretMatches(_ focus: String, allowingUnreportedSelection: Bool) async -> Bool { caretConfirmed }

    func insertionLanded(_ text: String, in focus: String, previous: String?) async -> Bool {
        confirmInsertion && (didInsert || didPaste)
    }

    func activate(_ pid: pid_t) -> Bool {
        guard canActivate else { return false }
        activatedPIDs.append(pid)
        frontmostPID = pid
        onActivate?()
        return true
    }

    func allowsNativePaste(in pid: pid_t) async -> Bool {
        isTrusted && frontmostPID == pid && nativePasteAllowed()
    }

    func writeClipboard(_ text: String, replacing version: Int) -> PromptClipboardWrite {
        guard clipboardVersion == version else { return .changed }
        guard !failWrite else { return .failed }
        clipboard = text
        clipboardVersion += 1
        let writtenVersion = clipboardVersion
        onWrite?()
        return .written(version: writtenVersion)
    }

    func sendPaste(to pid: pid_t) -> Bool {
        pastedTo.append(pid)
        didPaste = true
        return true
    }

    func externalCopy() {
        clipboard = "External"
        clipboardVersion += 1
    }
}
