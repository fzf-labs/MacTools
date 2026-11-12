@testable import AIPromptsPlugin
import XCTest

@MainActor
final class PromptPasteTests: XCTestCase {
    func testPasteReturnsToOriginalFieldAndOnlySendsToItsApplication() async {
        let access = FakePasteAccess()
        let paste = PromptPaste(access: access)
        let target = paste.captureTarget()
        access.frontmostPID = access.hostPID
        let outcome = await paste.output("Prompt", target: target, isCurrent: { true }, isTargetCurrent: { true })
        XCTAssertEqual(outcome, .pasted)
        XCTAssertEqual(access.frontmostPID, 2)
        XCTAssertEqual(access.pastedTo, [2])
        XCTAssertEqual(access.clipboard, "Prompt")
    }

    func testPermissionDeniedCopiesWithoutActivatingOrPasting() async {
        let access = FakePasteAccess()
        let paste = PromptPaste(access: access)
        let target = paste.captureTarget()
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
        let target = paste.captureTarget()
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
        let target = paste.captureTarget()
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
        let target = paste.captureTarget()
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
        let target = paste.captureTarget()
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
    var onActivate: (() -> Void)?
    var onWrite: (() -> Void)?

    func focusedInput(in pid: pid_t) -> String? { focus }

    func activate(_ pid: pid_t) -> Bool {
        guard canActivate else { return false }
        frontmostPID = pid
        onActivate?()
        return true
    }

    func writeClipboard(_ text: String, replacing version: Int) -> PromptClipboardWrite {
        guard clipboardVersion == version else { return .changed }
        clipboard = text
        clipboardVersion += 1
        let writtenVersion = clipboardVersion
        onWrite?()
        return .written(version: writtenVersion)
    }

    func sendPaste(to pid: pid_t) -> Bool {
        pastedTo.append(pid)
        return true
    }

    func externalCopy() {
        clipboard = "External"
        clipboardVersion += 1
    }
}
