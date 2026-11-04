import AppKit
import XCTest
@testable import MacTools

@MainActor
final class LauncherInteractionTests: XCTestCase {
    func testRightArrowRequiresUnmodifiedTrailingCaretWithoutComposition() {
        let text = "Safari 👨‍👩‍👧‍👦 中文"
        let end = text.utf16.count
        XCTAssertTrue(CommandPaletteSearchField.canOpenTrailingActions(text: text,
            selection: NSRange(location: end, length: 0), hasMarkedText: false, modifiers: []))
        for selection in [NSRange(location: end - 1, length: 0), NSRange(location: 0, length: end)] {
            XCTAssertFalse(CommandPaletteSearchField.canOpenTrailingActions(text: text,
                selection: selection, hasMarkedText: false, modifiers: []))
        }
        XCTAssertFalse(CommandPaletteSearchField.canOpenTrailingActions(text: text,
            selection: NSRange(location: end, length: 0), hasMarkedText: true, modifiers: []))
        for modifier: NSEvent.ModifierFlags in [.command, .option, .control, .shift] {
            XCTAssertFalse(CommandPaletteSearchField.canOpenTrailingActions(text: text,
                selection: NSRange(location: end, length: 0), hasMarkedText: false, modifiers: modifier))
        }
        XCTAssertTrue(CommandPaletteSearchField.canOpenTrailingActions(text: "",
            selection: NSRange(location: 0, length: 0), hasMarkedText: false, modifiers: []))
    }
    func testFrameCentersWithinEachDisplayAndFitsSmallVisibleAreas() {
        for visible in [CGRect(x: 0, y: 32, width: 1512, height: 910),
                        CGRect(x: -1920, y: 1080, width: 1920, height: 1020),
                        CGRect(x: 500, y: -300, width: 420, height: 280)] {
            let frame = LauncherWindowLayout.frame(in: visible)
            XCTAssertEqual(frame.midX, visible.midX, accuracy: 0.001)
            XCTAssertEqual(frame.midY, visible.midY, accuracy: 0.001)
            XCTAssertTrue(visible.contains(frame))
        }
    }
}
