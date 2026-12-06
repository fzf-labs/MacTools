import AppKit
import MacToolsPluginKit
import XCTest
@testable import ScreenshotPlugin

@MainActor
final class ScreenshotAnnotationEditingTests: XCTestCase {
    func testRectangleCanBeReselectedMovedResizedAndUndoneWithoutExportingHandles() async throws {
        let editor = try Editor()
        defer { editor.close() }
        let original = NSRect(x: 200, y: 200, width: 120, height: 80)
        try editor.draw("rect", original)
        try editor.drag(from: NSPoint(x: 260, y: 240), to: NSPoint(x: 300, y: 260), attemptUndoDuringDrag: true)
        let moved = original.offsetBy(dx: 40, dy: 20)
        try await assertExport(editor, items: [item(.rect(moved))])

        try editor.drag(from: NSPoint(x: moved.maxX, y: moved.maxY), to: NSPoint(x: 400, y: 340))
        try await assertExport(editor, items: [item(.rect(NSRect(x: 240, y: 220, width: 160, height: 120)))])
        editor.view.undo(nil)
        try await assertExport(editor, items: [item(.rect(moved))])
        editor.view.undo(nil)
        try await assertExport(editor, items: [item(.rect(original))])
        editor.view.undo(nil)
        try await assertExport(editor, items: [])
    }

    func testDrawingCreatesNestedItemsAndSelectionTargetsTheTopmostEditableItem() async throws {
        let editor = try Editor()
        defer { editor.close() }
        let outer = NSRect(x: 180, y: 180, width: 220, height: 180)
        let light = NSRect(x: 230, y: 210, width: 100, height: 80)
        try editor.draw("rect", outer)
        try editor.draw("spotlight", light)
        try editor.drag(from: NSPoint(x: 280, y: 250), to: NSPoint(x: 320, y: 270))
        let movedLight = light.offsetBy(dx: 40, dy: 20)
        let nested = NSRect(x: 290, y: 250, width: 30, height: 30)
        try editor.draw("rect", nested)

        try await assertExport(editor, items: [item(.rect(outer)), item(.spotlight(movedLight)), item(.rect(nested))])
        editor.view.undo(nil)
        editor.view.undo(nil)
        try await assertExport(editor, items: [item(.rect(outer)), item(.spotlight(light))])
    }

    func testSpotlightClampsToCropAndArrowMovementAndNoOpDragsHaveCorrectUndo() async throws {
        let editor = try Editor()
        defer { editor.close() }
        let original = NSRect(x: 200, y: 200, width: 120, height: 80)
        try editor.draw("spotlight", original)
        try editor.drag(from: NSPoint(x: 260, y: 240), to: NSPoint(x: -100, y: -100))
        let corner = NSRect(x: 100, y: 100, width: 120, height: 80)
        try await assertExport(editor, items: [item(.spotlight(corner))])
        try editor.drag(from: NSPoint(x: 160, y: 140), to: NSPoint(x: -100, y: -100))
        editor.view.undo(nil)
        try await assertExport(editor, items: [item(.spotlight(original))])

        try editor.key(124, flags: .shift)
        try await assertExport(editor, items: [item(.spotlight(original.offsetBy(dx: 10, dy: 0)))])
        editor.view.undo(nil)
        try editor.drag(from: NSPoint(x: original.maxX, y: original.maxY), to: NSPoint(x: 1200, y: 900))
        let expanded = NSRect(x: 200, y: 200, width: editor.crop.maxX - 200, height: editor.crop.maxY - 200)
        try await assertExport(editor, items: [item(.spotlight(expanded))])
    }

    func testRecroppingAndReusingOverlayDiscardAnnotationHistory() async throws {
        let editor = try Editor()
        defer { editor.close() }
        try editor.draw("rect", NSRect(x: 200, y: 200, width: 120, height: 80))
        try editor.drag(from: NSPoint(x: 50, y: 50), to: NSPoint(x: 700, y: 500))
        editor.view.undo(nil)
        try await assertExport(editor, items: [], crop: NSRect(x: 50, y: 50, width: 650, height: 450))

        editor.view.prepare(frozen: editor.image, windows: [], quick: false)
        try editor.drag(from: editor.crop.origin, to: NSPoint(x: editor.crop.maxX, y: editor.crop.maxY))
        editor.view.undo(nil)
        try await assertExport(editor, items: [])
    }

    func testCropMoveResizeAndArrowKeyKeepDockFixedAndExportFinalBounds() async throws {
        let editor = try Editor()
        defer { editor.close() }
        let modeBar = try XCTUnwrap(editor.descendants().first { $0.identifier?.rawValue == "screenshot.modeBar" })
        let drawButton = try XCTUnwrap(editor.descendants().compactMap { $0 as? NSButton }
            .first { $0.accessibilityIdentifier() == "screenshot.tool.rect" })
        editor.view.layoutSubtreeIfNeeded()
        let stableStrip = modeBar.frame
        let stableTool = drawButton.convert(drawButton.bounds, to: editor.view)
        XCTAssertFalse(stableStrip.isEmpty)
        XCTAssertFalse(stableTool.isEmpty)
        XCTAssertFalse(drawButton.isHiddenOrHasHiddenAncestor)

        var expected = editor.crop
        for delta in [CGPoint(x: 28, y: 16), CGPoint(x: -43, y: -31)] {
            let center = CGPoint(x: expected.midX, y: expected.midY)
            try editor.drag(from: center, to: CGPoint(x: center.x + delta.x, y: center.y + delta.y))
            expected = expected.offsetBy(dx: delta.x, dy: delta.y)
            let corner = CGPoint(x: expected.maxX, y: expected.maxY)
            try editor.drag(from: corner, to: CGPoint(x: corner.x - 30, y: corner.y - 22))
            expected.size.width -= 30
            expected.size.height -= 22
            try editor.key(124)
            expected.origin.x += 1
            editor.view.layoutSubtreeIfNeeded()
            XCTAssertEqual(modeBar.frame, stableStrip)
            XCTAssertEqual(drawButton.convert(drawButton.bounds, to: editor.view), stableTool)
            XCTAssertFalse(drawButton.isHiddenOrHasHiddenAncestor)
            try await assertExport(editor, items: [], crop: expected)
        }
    }

    func testFillCanBeSetBeforeDrawingAndToggledOnTheSelectedShapeWithUndo() async throws {
        let editor = try Editor()
        defer { editor.close() }
        let oval = NSRect(x: 200, y: 200, width: 120, height: 80)
        try editor.pick("ellipse")
        try editor.click("screenshot.style.fill")
        try editor.drag(from: oval.origin, to: NSPoint(x: oval.maxX, y: oval.maxY))
        try await assertExport(editor, items: [item(.ellipse(oval), filled: true)])

        // The new ellipse stays selected, so the same control turns it back into an outline.
        try editor.click("screenshot.style.fill")
        try await assertExport(editor, items: [item(.ellipse(oval))])
        editor.view.undo(nil)
        try await assertExport(editor, items: [item(.ellipse(oval), filled: true)])

        try editor.drag(from: NSPoint(x: oval.midX, y: oval.midY), to: NSPoint(x: oval.midX + 30, y: oval.midY))
        try await assertExport(editor, items: [item(.ellipse(oval.offsetBy(dx: 30, dy: 0)), filled: true)])
    }

    func testTextRecognitionFromTheModeBarNeverRevealsTheAnnotationToolbar() throws {
        let editor = try Editor()
        defer { editor.close() }
        var cancelled = false
        editor.view.onCancel = { cancelled = true }
        let annotationTool = try XCTUnwrap(editor.descendants().compactMap { $0 as? NSButton }
            .first { $0.accessibilityIdentifier() == "screenshot.tool.rect" })
        let modeBar = try XCTUnwrap(editor.descendants().first { $0.identifier?.rawValue == "screenshot.modeBar" })
        // Mode-bar order: screenshot, scrolling, text recognition.
        try XCTUnwrap(editor.descendants(of: modeBar).compactMap { $0 as? NSButton }.first { $0.tag == 2 }).performClick(nil)
        XCTAssertTrue(annotationTool.isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(editor.descendants().contains { $0 === annotationTool })

        let close = try XCTUnwrap(editor.descendants().compactMap { $0 as? NSButton }
            .first { $0.action == NSSelectorFromString("closeOcr") })
        try editor.drag(from: NSPoint(x: 500, y: 400), to: NSPoint(x: 520, y: 410))
        XCTAssertTrue(annotationTool.isHiddenOrHasHiddenAncestor, "Moving a text-recognition selection must not show annotation tools")
        close.performClick(nil)
        XCTAssertTrue(cancelled, "Closing recognition chosen from the mode bar ends the capture")
        XCTAssertTrue(annotationTool.isHiddenOrHasHiddenAncestor)
    }

    func testScrollingEntryWaitsForExplicitStartAfterSelection() throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.view.prepare(frozen: editor.image, windows: [], quick: false, initialMode: .scroll)
        editor.view.prepareForPresentation()
        var starts = 0
        editor.view.onScroll = { _ in starts += 1 }
        XCTAssertEqual(editor.view.captureMode, .scroll)
        try editor.key(36)
        XCTAssertEqual(starts, 0)
        try editor.drag(from: editor.crop.origin, to: NSPoint(x: editor.crop.maxX, y: editor.crop.maxY))
        XCTAssertEqual(starts, 0, "Selecting the target only prepares the operation")
        try editor.key(36)
        XCTAssertEqual(starts, 1)
    }

    func testCrossDisplaySelectionReplacesTheOldCropAndKeepsKeyboardOwnership() throws {
        for origin in [CGPoint(x: -1000, y: 0), CGPoint(x: 0, y: -760), CGPoint(x: 0, y: 760)] {
            try assertCrossDisplaySelection(from: origin)
        }
    }

    private func assertCrossDisplaySelection(from origin: CGPoint) throws {
        let fixture = try Editor()
        defer { fixture.close() }
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let environment = ScreenshotEnvironment(context: PluginRuntimeContext(pluginID: "screenshot", storage: ScreenshotTestStorage()))
        func overlay(at origin: CGPoint) -> OverlayWindow {
            let window = OverlayWindow(screen: screen, environment: environment)
            window.setFrame(NSRect(origin: origin, size: NSSize(width: 1000, height: 760)), display: false)
            (window.contentView as? OverlayView)?.prepare(frozen: fixture.image, windows: [], quick: false)
            return window
        }
        let first = overlay(at: origin)
        let second = overlay(at: .zero)
        defer { first.close(); second.close() }
        let a = try XCTUnwrap(first.contentView as? OverlayView)
        let b = try XCTUnwrap(second.contentView as? OverlayView)
        let firstPoint = NSPoint(x: origin.x + 100, y: origin.y + 100)
        var pointer = firstPoint
        let tracker = CapturePointerTracker(overlays: [first, second], mouseLocation: { pointer })
        defer { tracker.stop() }
        tracker.update()
        func select(_ view: OverlayView, in window: NSWindow) throws {
            func event(_ type: NSEvent.EventType, _ point: NSPoint) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
            }
            view.mouseDown(with: try event(.leftMouseDown, NSPoint(x: 100, y: 100)))
            view.mouseUp(with: try event(.leftMouseUp, NSPoint(x: 500, y: 400)))
        }
        try select(a, in: first)
        XCTAssertTrue(a.hasSelection)
        XCTAssertTrue(tracker.selectionOwner === first)
        pointer = NSPoint(x: 100, y: 100)
        tracker.update()
        XCTAssertTrue(a.hasSelection)
        XCTAssertTrue(tracker.selectionOwner === first, "Moving the pointer must not steal the selected display's keyboard focus")
        try select(b, in: second)
        XCTAssertFalse(a.hasSelection)
        XCTAssertTrue(b.hasSelection)
        XCTAssertTrue(tracker.selectionOwner === second)
        func descendants(_ view: NSView) -> [NSView] { view.subviews.flatMap { [$0] + descendants($0) } }
        let modes = try XCTUnwrap(descendants(b).first { $0.identifier?.rawValue == "screenshot.modeBar" })
        try XCTUnwrap(descendants(modes).compactMap { $0 as? NSButton }.first { $0.tag == 2 }).performClick(nil)
        XCTAssertEqual(a.captureMode, b.captureMode)
        tracker.stop()
        pointer = firstPoint
        let resumed = CapturePointerTracker(overlays: [first, second], mouseLocation: { pointer })
        defer { resumed.stop() }
        resumed.update()
        XCTAssertTrue(resumed.selectionOwner === second, "Returning from a save or permission panel preserves selection ownership")
        try select(a, in: first)
        XCTAssertTrue(a.hasSelection)
        XCTAssertFalse(b.hasSelection)
    }

    private func item(_ shape: Shape, filled: Bool = false) -> Item {
        Item(shape: shape, stroke: Stroke(color: .systemRed, width: 2, filled: filled))
    }

    private func assertExport(_ editor: Editor, items: [Item], crop: NSRect? = nil,
                              file: StaticString = #filePath, line: UInt = #line) async throws {
        let finished = expectation(description: "Screenshot encoded")
        var result: Data?
        editor.view.onComplete = { png, _ in result = png; finished.fulfill() }
        editor.view.copy(nil)
        await fulfillment(of: [finished], timeout: 3)
        let image = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(result))?.cgImage)
        let renderer = AnnotationRenderer(image: editor.image, scale: 1, size: editor.view.bounds.size)
        let expected = try XCTUnwrap(renderer.render(selection: crop ?? editor.crop, items: items,
                                                     radius: 0, shadowSize: 0, shadowColor: .black))
        XCTAssertEqual(image.width, expected.image.width, file: file, line: line)
        XCTAssertEqual(image.height, expected.image.height, file: file, line: line)
        let actualPixels = try pixels(image)
        let expectedPixels = try pixels(expected.image)
        XCTAssertTrue(actualPixels == expectedPixels, "Export changed geometry, stroke, crop, or included editing handles",
                      file: file, line: line)
    }

    private func pixels(_ image: CGImage) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height,
                                             bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Data(bytes: try XCTUnwrap(context.data), count: context.bytesPerRow * context.height)
    }
}

@MainActor
private final class Editor {
    let view: OverlayView
    let window: NSWindow
    let image: CGImage
    let crop = NSRect(x: 100, y: 100, width: 800, height: 560)

    init() throws {
        _ = NSApplication.shared
        let bounds = NSRect(x: 0, y: 0, width: 1000, height: 760)
        let context = try XCTUnwrap(CGContext(data: nil, width: 1000, height: 760, bitsPerComponent: 8,
                                             bytesPerRow: 4000, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor.white)
        context.fill(bounds)
        image = try XCTUnwrap(context.makeImage())
        let environment = ScreenshotEnvironment(context: PluginRuntimeContext(pluginID: "screenshot", storage: ScreenshotTestStorage()))
        view = OverlayView(frame: bounds, environment: environment)
        window = NSWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.prepare(frozen: image, windows: [], quick: false)
        try drag(from: crop.origin, to: NSPoint(x: crop.maxX, y: crop.maxY))
    }

    func close() { view.stop(); window.close() }

    func draw(_ tool: String, _ rect: NSRect) throws {
        try pick(tool)
        try drag(from: rect.origin, to: NSPoint(x: rect.maxX, y: rect.maxY))
    }

    func pick(_ tool: String) throws {
        try click("screenshot.tool.\(tool)")
    }

    func descendants(of parent: NSView? = nil) -> [NSView] {
        (parent ?? view).subviews.flatMap { [$0] + descendants(of: $0) }
    }

    func click(_ identifier: String) throws {
        let button = try XCTUnwrap(descendants().compactMap { $0 as? NSButton }
            .first { $0.accessibilityIdentifier() == identifier })
        button.performClick(nil)
    }

    func drag(from start: NSPoint, to end: NSPoint, attemptUndoDuringDrag: Bool = false) throws {
        view.mouseDown(with: try mouse(.leftMouseDown, at: start))
        if attemptUndoDuringDrag {
            view.mouseDragged(with: try mouse(.leftMouseDragged, at: NSPoint(x: (start.x + end.x) / 2,
                                                                           y: (start.y + end.y) / 2)))
            view.undo(nil)
            try key(124)
        }
        // Final mouse-up coordinates must apply even when AppKit coalesces drag samples.
        view.mouseUp(with: try mouse(.leftMouseUp, at: end))
    }

    func key(_ code: UInt16, flags: NSEvent.ModifierFlags = []) throws {
        view.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                                       timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                       characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)))
    }

    private func mouse(_ type: NSEvent.EventType, at point: NSPoint) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                                       windowNumber: window.windowNumber, context: nil,
                                       eventNumber: 0, clickCount: 1, pressure: 0))
    }
}
