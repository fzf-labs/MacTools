import AppKit
import MacToolsPluginKit
import SwiftUI
import XCTest
@testable import ProgrammingPlugin

final class TextCodecWorkspaceTests: XCTestCase {
    @MainActor
    func testNativeEditorKeepsInputEditableAndOutputSelectable() throws {
        let localization = PluginLocalization(bundle: .main)
        let base64 = Base64CodecDraft()
        base64.input = "hello"
        let url = URLCodecDraft()
        url.input = "hello world"
        try assertEditorPair(Base64CodecWorkspace(draft: base64, localization: localization),
                             input: "hello", output: "aGVsbG8=")
        try assertEditorPair(URLCodecWorkspace(draft: url, localization: localization),
                             input: "hello world", output: "hello%20world")
    }

    @MainActor
    private func assertEditorPair<Workspace: View>(_ workspace: Workspace, input: String, output: String) throws {
        let frame = NSRect(x: 0, y: 0, width: 760, height: 520)
        let hosted = NSHostingView(rootView: workspace)
        hosted.sizingOptions = []
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = hosted
        hosted.layoutSubtreeIfNeeded()

        let editors = textViews(in: hosted)
        let inputView = try XCTUnwrap(editors.first { $0.string == input })
        let outputView = try XCTUnwrap(editors.first { $0.string == output })
        XCTAssertTrue(inputView.isEditable)
        XCTAssertFalse(outputView.isEditable)
        XCTAssertTrue(outputView.isSelectable)
    }

    @MainActor
    private func textViews(in view: NSView) -> [NSTextView] {
        if let editor = view as? NSTextView { return [editor] }
        return view.subviews.flatMap(textViews(in:))
    }
}
