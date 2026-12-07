import AppKit
import XCTest
@testable import TranslatorPlugin

@MainActor
final class SimulatedCopySelectedTextCaptureTests: XCTestCase {
    func testCopyRequiresReleasedModifiersAndTargetsTheCapturedApplication() async {
        let originalProbe = AccessibilityCheck.trustProbe
        AccessibilityCheck.trustProbe = { true }
        defer { AccessibilityCheck.trustProbe = originalProbe }

        let cases = [(released: true, cancelled: false), (released: true, cancelled: true), (released: false, cancelled: false)]
        for (released, cancelled) in cases {
            let pasteboard = NSPasteboard(name: .init("translator.tests.\(UUID().uuidString)"))
            pasteboard.clearContents()
            pasteboard.setString("original", forType: .string)

            var postedTargets: [pid_t] = []
            let capture = SimulatedCopySelectedTextCapture(
                pasteboardProvider: { pasteboard },
                waitForModifiers: { released },
                copyEventSender: { target in
                    postedTargets.append(target)
                    XCTAssertEqual(pasteboard.string(forType: .string), "original")
                    pasteboard.clearContents()
                    pasteboard.setString("selection", forType: .string)
                    if cancelled { withUnsafeCurrentTask { $0?.cancel() } }
                    return true
                }
            )

            let result = await Task {
                await capture.capture(context: .init(frontmostApplicationProcessIdentifier: 4242))
            }.value

            XCTAssertEqual(postedTargets, released ? [4242] : [])
            XCTAssertEqual(result.text, released && !cancelled ? "selection" : nil)
            XCTAssertEqual(pasteboard.string(forType: .string), cancelled ? "selection" : "original")
        }
    }
}
