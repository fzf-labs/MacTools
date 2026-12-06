import AppKit
import Combine
import MacToolsPluginKit
import SwiftUI
import XCTest
@testable import ProgrammingPlugin

final class JSONEditorRenderingTests: XCTestCase {
    @MainActor
    func testSourceIsVisibleWhenWorkspaceDrawsItsGutter() throws {
        let source = #"{"display": "visible"}"#
        let session = JSONEditorSession()
        session.edit(source)
        defer { session.reset() }

        let window = makeWorkspace(session: session)
        let content = try XCTUnwrap(window.contentView)

        let editor = try XCTUnwrap(firstTextView(in: content))
        let layout = try XCTUnwrap(editor.layoutManager)
        let container = try XCTUnwrap(editor.textContainer)
        layout.ensureLayout(for: container)
        let tokenRange = (source as NSString).range(of: "visible")
        let glyphRange = layout.glyphRange(forCharacterRange: tokenRange, actualCharacterRange: nil)
        let origin = editor.textContainerOrigin
        let glyphs = layout.boundingRect(forGlyphRange: glyphRange, in: container)
            .offsetBy(dx: origin.x, dy: origin.y)
        let region = content.convert(glyphs, from: editor).intersection(content.bounds)
        XCTAssertFalse(region.isEmpty)

        // Draw the whole workspace so an out-of-bounds gutter can obscure the text.
        let bitmap = try XCTUnwrap(content.bitmapImageRepForCachingDisplay(in: content.bounds))
        content.cacheDisplay(in: content.bounds, to: bitmap)
        let xScale = CGFloat(bitmap.pixelsWide) / content.bounds.width
        let yScale = CGFloat(bitmap.pixelsHigh) / content.bounds.height
        let left = max(0, Int(region.minX * xScale))
        let right = min(bitmap.pixelsWide, Int(ceil(region.maxX * xScale)))
        let topEdge = content.isFlipped ? region.minY : content.bounds.maxY - region.maxY
        let top = max(0, Int(topEdge * yScale))
        let bottom = min(bitmap.pixelsHigh, Int(ceil((topEdge + region.height) * yScale)))
        guard left < right, top < bottom else {
            return XCTFail("The source glyph region should be inside the workspace.")
        }
        let reference = try XCTUnwrap(bitmap.colorAt(x: left, y: top))

        let sourceContainsGlyphs = (top..<bottom).contains { y in
            (left..<right).contains { x in
                bitmap.colorAt(x: x, y: y) != reference
            }
        }
        XCTAssertTrue(sourceContainsGlyphs, "The source glyphs should be visible in the rendered workspace.")
    }

    @MainActor
    func testLongDocumentScrollsToTheLastLine() throws {
        for (lineCount, frameWidth) in [(65, 570), (120, 760), (220, 920)] {
            try assertLastLineCanScrollIntoView(lineCount: lineCount, frameWidth: CGFloat(frameWidth))
        }
    }

    @MainActor
    private func assertLastLineCanScrollIntoView(lineCount: Int, frameWidth: CGFloat) throws {
        let source = "{\n" + (1...lineCount).map { "\"item\($0)\": \($0)" }.joined(separator: ",\n") + "\n}"
        let session = JSONEditorSession()
        session.edit(source)
        defer { session.reset() }

        let window = makeWorkspace(session: session, width: frameWidth)
        let content = try XCTUnwrap(window.contentView)
        let editor = try XCTUnwrap(firstTextView(in: content))
        let layout = try XCTUnwrap(editor.layoutManager)
        let container = try XCTUnwrap(editor.textContainer)
        layout.ensureLayout(for: container)

        let token = "item\(lineCount)"
        let tokenRange = (source as NSString).range(of: token)
        editor.scrollRangeToVisible(tokenRange)
        let origin = editor.textContainerOrigin
        let glyphRange = layout.glyphRange(forCharacterRange: tokenRange, actualCharacterRange: nil)
        let glyphs = layout.boundingRect(forGlyphRange: glyphRange, in: container)
            .offsetBy(dx: origin.x, dy: origin.y)
        XCTAssertFalse(glyphs.isEmpty)
        XCTAssertTrue(
            editor.visibleRect.intersects(glyphs),
            "The last line should scroll into view."
        )
    }

    @MainActor
    func testSourceMarksSyntaxErrorAndClearsItOnEdit() async throws {
        let source = "{\n  \"name\": 1,\n}"
        let session = JSONEditorSession()
        defer { session.reset() }
        let validated = XCTestExpectation(description: "Invalid source parsed")
        let observation = session.$validation.sink { validation in
            if case .invalid = validation { validated.fulfill() }
        }
        session.edit(source)
        await fulfillment(of: [validated], timeout: 5)
        observation.cancel()

        let window = makeWorkspace(session: session)
        let content = try XCTUnwrap(window.contentView)
        let editor = try XCTUnwrap(firstTextView(in: content))
        let layout = try XCTUnwrap(editor.layoutManager)
        let gutter = try XCTUnwrap(editor.enclosingScrollView?.verticalRulerView as? JSONEditorGutter)
        let offset = (source as NSString).range(of: ",").location

        XCTAssertNotNil(layout.temporaryAttribute(.underlineStyle, atCharacterIndex: offset, effectiveRange: nil))
        XCTAssertEqual(gutter.errorLine, 1)

        editor.insertText("", replacementRange: NSRange(location: offset, length: 1))

        XCTAssertEqual(editor.string, "{\n  \"name\": 1\n}")
        XCTAssertNil(layout.temporaryAttribute(.underlineStyle, atCharacterIndex: offset, effectiveRange: nil))
        XCTAssertNil(gutter.errorLine)
    }

    @MainActor
    private func makeWorkspace(session: JSONEditorSession, width: CGFloat = 760) -> NSWindow {
        let frame = NSRect(x: 0, y: 0, width: width, height: 520)
        let content = NSHostingView(rootView: JSONEditorWorkspace(
            session: session, localization: PluginLocalization(bundle: .main)
        ))
        content.sizingOptions = []
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = content
        content.layoutSubtreeIfNeeded()

        return window
    }

    @MainActor
    private func firstTextView(in view: NSView) -> NSTextView? {
        (view as? NSTextView) ?? view.subviews.lazy.compactMap { self.firstTextView(in: $0) }.first
    }
}
