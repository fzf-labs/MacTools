import AppKit

/// Native input and layer lifetime shared by the screenshot and recording overlays.
@MainActor
class CaptureOverlayView: NSView {
    var cgImage: CGImage?
    var onPointerActivity: (() -> Void)?
    var onSelectionClaim: (() -> Void)?
    var hasSelection: Bool { false }

    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { onPointerActivity?() }
    override func mouseExited(with event: NSEvent) { onPointerActivity?() }
    override func mouseMoved(with event: NSEvent) { onPointerActivity?() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        guard cgImage != nil else { return }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways,
                                                            .inVisibleRect, .enabledDuringMouseDrag],
                                       owner: self, userInfo: nil))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard cgImage != nil else { return }
        if window == nil { updatePointer(at: nil) }
        else { onPointerActivity?() }
    }

    func prepareForPresentation() {}
    func updatePointer(at point: NSPoint?) {}
    func setControlsOwner(_ value: Bool) {}
    func discardSelectionForTransfer() {}
    func setPeerProvider(_ peers: (() -> [CaptureOverlayView])?) {}

    func stop() {
        trackingAreas.forEach(removeTrackingArea)
        cgImage = nil
        onPointerActivity = nil
        onSelectionClaim = nil
        setPeerProvider(nil)
    }
}

@MainActor
class CaptureOverlayPanel: NSPanel, CaptureOverlaySurface {
    var captureView: CaptureOverlayView? { contentView as? CaptureOverlayView }

    init(screen: NSScreen, view: CaptureOverlayView) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = false
        isOpaque = true
        // The native backing must also be opaque so screen-edge clicks cannot pass through.
        backgroundColor = .black
        hasShadow = false
        isMovable = false
        isMovableByWindowBackground = false
        animationBehavior = .none
        hidesOnDeactivate = false
        sharingType = .none
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications, .stationary]
        // isFloatingPanel changes the level, so assign the capture level last.
        level = .screenSaver
        contentView = view
        setFrame(screen.frame, display: false)
        view.layoutSubtreeIfNeeded()
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func prepareFrame(screen: NSScreen, frozen: CGImage) {
        setFrame(screen.frame, display: false)
        colorSpace = frozen.colorSpace.flatMap(NSColorSpace.init(cgColorSpace:)) ?? screen.colorSpace
    }

    /// Finish layout and drawing while hidden, before the coordinator orders any display.
    func prepareForPresentation() {
        captureView?.prepareForPresentation()
        contentView?.layoutSubtreeIfNeeded()
        contentView?.displayIfNeeded()
        displayIfNeeded()
    }

    func dismiss() {
        orderOut(nil)
        makeFirstResponder(nil)
        captureView?.stop()
    }

    override func close() {
        captureView?.stop()
        super.close()
    }
}
