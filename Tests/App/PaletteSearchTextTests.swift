import Foundation
import XCTest
@testable import MacTools

final class PaletteSearchTextTests: XCTestCase {
    func testSelectionMapsToTheSameWordAcrossCollapsedWhitespace() {
        for left in ["a", "中", "👩🏽‍💻"] {
            for separator in [" ", "  ", "\t", "\r\n"] {
                for leading in ["", "   "] {
                    let prefix = leading + left + separator
                    let text = prefix + "b\nc"
                    let selection = NSRange(location: prefix.utf16.count, length: 1)
                    let normalized = PaletteSearchText.normalizedSingleLineText(text)
                    let mapped = PaletteSearchText.normalizedSelection(selection, in: text)
                    XCTAssertEqual(normalized, "\(left) b c")
                    XCTAssertEqual(mapped, NSRange(location: left.utf16.count + 1, length: 1))
                }
            }
        }
    }
}
