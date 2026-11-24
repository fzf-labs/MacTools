import AppKit
import MacToolsPluginKit

@MainActor
final class OverlayWindow: NSPanel {
    var onRecord: ((NSRect, RecordingControlsView.TargetKind) -> Void)?
    var onWindowSelection: (() -> Void)?
    var onRecordingFolder: (() -> Void)?
    var onCancel: (() -> Void)?

    init(screen: NSScreen, environment: RecordingEnvironment) {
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
        // Full-display panels must not use AppKit's inferred ordering animation.
        animationBehavior = .none
        hidesOnDeactivate = false
        sharingType = .none
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        // Reused panels must be able to join other applications' full-screen Spaces.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications, .stationary]
        // Set the final level after panel flags; isFloatingPanel resets it to .floating.
        level = .screenSaver

        let view = OverlayView(frame: NSRect(origin: .zero, size: screen.frame.size),
                               environment: environment)
        contentView = view
        setFrame(screen.frame, display: false)
        view.layoutSubtreeIfNeeded()
    }

    func prepare(screen: NSScreen, frozen: CGImage, windows: [NSRect]) {
        guard let view = contentView as? OverlayView else { return }
        setFrame(screen.frame, display: false)
        colorSpace = frozen.colorSpace.flatMap(NSColorSpace.init(cgColorSpace:)) ?? screen.colorSpace
        view.prepare(frozen: frozen, windows: windows)
        view.onRecord = { [weak self] rect, kind in self?.onRecord?(rect, kind) }
        view.onWindowSelection = { [weak self] in self?.onWindowSelection?() }
        view.onRecordingFolder = { [weak self] in self?.onRecordingFolder?() }
        view.onCancel = { [weak self] in self?.onCancel?() }
        makeFirstResponder(view)
    }

    /// Finish layout and drawing while hidden, before the coordinator orders any display.
    func prepareForPresentation() {
        (contentView as? OverlayView)?.prepareForPresentation()
        contentView?.layoutSubtreeIfNeeded()
        contentView?.displayIfNeeded()
        displayIfNeeded()
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func dismiss() {
        orderOut(nil)
        makeFirstResponder(nil)
        (contentView as? OverlayView)?.stop()
        onRecord = nil
        onWindowSelection = nil
        onRecordingFolder = nil
        onCancel = nil
    }

    override func close() {
        (contentView as? OverlayView)?.stop()
        super.close()
    }
}

private enum Edge { case min, mid, max }

private let handleSpots: [(x: Edge, y: Edge)] = [
    (.min, .min), (.mid, .min), (.max, .min),
    (.min, .mid),               (.max, .mid),
    (.min, .max), (.mid, .max), (.max, .max),
]

private enum Drag {
    case select
    case move
    case resize(Int)
}

struct MagnifierColorValue: Equatable {
    let red: Int
    let green: Int
    let blue: Int
}

@MainActor
final class DragHandle: NSView {
    var color: NSColor = .tertiaryLabelColor
    var onDrag: ((NSSize) -> Void)?
    private var last: NSPoint?

    override var intrinsicContentSize: NSSize { NSSize(width: 18, height: 28) }

    override func draw(_ dirtyRect: NSRect) {
        NSAttributedString(string: "⋮⋮", attributes: [
            .font: NSFont.systemFont(ofSize: 14, weight: .bold), .foregroundColor: color,
        ]).draw(at: NSPoint(x: 2, y: 5))
    }

    override func mouseDown(with event: NSEvent) { last = event.locationInWindow }

    override func mouseDragged(with event: NSEvent) {
        guard let last else { return }
        let p = event.locationInWindow
        self.last = p
        onDrag?(NSSize(width: p.x - last.x, height: p.y - last.y))
    }

    override func mouseUp(with event: NSEvent) { last = nil }
}

@MainActor
final class OverlayView: NSView {
    var onRecord: ((NSRect, RecordingControlsView.TargetKind) -> Void)?
    var onWindowSelection: (() -> Void)?
    var onRecordingFolder: (() -> Void)?
    var onCancel: (() -> Void)?
    var onPointerActivity: (() -> Void)?
    var onSelectionClaim: (() -> Void)?
    var hasSelection: Bool { anchor != nil || (editing && !selection.isEmpty) || isApplicationRecording }
    private var ownsControls = true
    private var dockOrigin: NSPoint?


    private var cgImage: CGImage?
    private var scale: CGFloat = 1
    private var backdrop: CaptureBackdrop?
    private var selectionChrome: CaptureSelectionChrome?
    private let sizeBadge: CaptureSizeBadge
    private let magnifier: CaptureMagnifierView
    private let environment: RecordingEnvironment

    private var windowRects: [NSRect] = []
    private var hoverRect: NSRect?
    private var lastMouse: NSPoint?
    private var selection: NSRect = .zero
    private var editing = false
    private var anchor: NSPoint?
    private var dragMode: Drag?
    private var origSelection: NSRect = .zero
    private var recordBar: NSView!
    var recordingDisplay: CaptureDisplay?
    var selectedRecordingApplication: RecordingTarget? { recordingControls.applications.selectedTarget }
    var recordingWindows: [RecordingWindowSelection] = []
    private(set) var selectedRecordingWindow: RecordingWindowSelection?
    private var recordingControls: RecordingControlsView!
    private var pointerInside = false

    init(frame: NSRect, environment: RecordingEnvironment) {
        self.environment = environment
        sizeBadge = CaptureSizeBadge(environment: environment)
        magnifier = CaptureMagnifierView(environment: environment)
        super.init(frame: frame)
        wantsLayer = true
        if let layer {
            backdrop = CaptureBackdrop(parent: layer)
            selectionChrome = CaptureSelectionChrome(parent: layer)
        }
        addSubview(sizeBadge)
        addSubview(magnifier)
        buildRecordBar()
    }

    func prepare(frozen image: CGImage, windows: [NSRect]) {
        stop()
        cgImage = image
        scale = CGFloat(image.width) / bounds.width
        magnifier.prepare(image: image, size: bounds.size)
        sizeBadge.prepare()
        windowRects = windows.map { $0.intersection(bounds) }
        recordingWindows = []
        selectedRecordingWindow = nil
        recordingControls.selectTarget(.region, canStart: false)
        recordingControls.setError(nil)
        backdrop?.prepare(image: image, bounds: bounds, scale: scale)
        updateTrackingAreas()
        updateSelectionPresentation()
    }

    func prepareForPresentation() {
        updateSelectionPresentation()
        if ownsControls {
            recordingControls.activate()
            placeRecordingBar()
        }
    }

    /// Remove session state while keeping the native controls available for reuse.
    func stop() {
        trackingAreas.forEach(removeTrackingArea)
        recordBar?.isHidden = true
        pointerInside = false
        hoverRect = nil
        lastMouse = nil
        anchor = nil
        dragMode = nil
        origSelection = .zero
        selection = .zero
        editing = false
        dockOrigin = nil
        ownsControls = true
        windowRects.removeAll()
        recordingDisplay = nil
        recordingWindows.removeAll()
        selectedRecordingWindow = nil
        recordingControls?.deactivate()
        cgImage = nil
        backdrop?.clear()
        selectionChrome?.clear()
        sizeBadge.isHidden = true
        magnifier.clear()
        onRecord = nil
        onWindowSelection = nil
        onRecordingFolder = nil
        onCancel = nil
        onPointerActivity = nil
        onSelectionClaim = nil
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private var isApplicationRecording: Bool { recordingControls.targetKind == .application }

    private func updateSelectionPresentation() {
        guard cgImage != nil else { return }
        let hole = isApplicationRecording ? nil : (selection.isEmpty ? (pointerInside ? hoverRect : nil) : selection)
        backdrop?.update(bounds: bounds, selection: hole, radius: 0)
        selectionChrome?.update(bounds: bounds, selection: hole, radius: 0,
                                shadowSize: 0, shadowColor: .clear,
                                scale: window?.backingScaleFactor ?? 1,
                                showsHandles: editing && !isApplicationRecording && !selection.isEmpty)
        sizeBadge.update(selection: hole, in: bounds)
        updateMagnifier()
    }

    private func updateMagnifier() {
        magnifier.update(at: pointerInside && !editing && !isApplicationRecording ? lastMouse : nil, in: bounds)
    }

    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseEntered(with event: NSEvent) {
        onPointerActivity?()
    }

    override func mouseExited(with event: NSEvent) {
        onPointerActivity?()
    }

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

    override func mouseMoved(with event: NSEvent) {
        onPointerActivity?()
    }

    /// Only the session's pointer tracker supplies a location; nil clears transient hover UI.
    func updatePointer(at point: NSPoint?) {
        guard cgImage != nil else { return }
        guard let p = point, isMousePoint(p, in: bounds) else {
            setPointerInside(false)
            lastMouse = nil
            setHoverRect(nil)
            updateMagnifier()
            return
        }
        let wasInside = pointerInside
        setPointerInside(true)
        guard dragMode == nil, !wasInside || lastMouse != p else { return }
        lastMouse = p
        updateHover(at: p)
        updateMagnifier()
        cursor(at: p).set()
    }

    private func updateHover(at p: NSPoint) {
        guard pointerInside, !editing, !isApplicationRecording else { return }
        guard recordingControls.targetKind == .window else {
            setHoverRect(nil)
            return
        }
        setHoverRect(recordingWindows.first { $0.rect.contains(p) }?.rect)
    }

    private func setHoverRect(_ rect: NSRect?) {
        guard rect != hoverRect else { return }
        hoverRect = rect
        updateSelectionPresentation()
    }

    private func setPointerInside(_ isInside: Bool) {
        guard pointerInside != isInside else { return }
        pointerInside = isInside
        if !editing || isApplicationRecording { placeRecordingBar() }
    }

    private func cursor(at p: NSPoint) -> NSCursor {
        if !recordBar.isHidden, recordBar.frame.contains(p) { return .arrow }
        if isApplicationRecording { return .arrow }
        guard editing else { return .crosshair }
        if let i = handleIndex(at: p, in: selection) { return resizeCursor(for: handleSpots[i]) }
        return selection.contains(p) ? .openHand : .crosshair
    }

    private func resizeCursor(for handle: (x: Edge, y: Edge)) -> NSCursor {
        if #available(macOS 15, *) {
            let position: NSCursor.FrameResizePosition
            switch (handle.x, handle.y) {
            case (.min, .max): position = .topLeft
            case (.mid, .max): position = .top
            case (.max, .max): position = .topRight
            case (.min, .mid): position = .left
            case (.max, .mid): position = .right
            case (.min, .min): position = .bottomLeft
            case (.mid, .min): position = .bottom
            default:           position = .bottomRight
            }
            return .frameResize(position: position, directions: .all)
        }
        if handle.x == .mid { return .resizeUpDown }
        if handle.y == .mid { return .resizeLeftRight }
        return .crosshair
    }

    private func handlePoints(for rect: NSRect) -> [NSPoint] {
        handleSpots.map { NSPoint(x: coord($0.x, rect.minX, rect.maxX),
                                  y: coord($0.y, rect.minY, rect.maxY)) }
    }

    private func coord(_ edge: Edge, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat {
        switch edge {
        case .min: return lo
        case .mid: return (lo + hi) / 2
        case .max: return hi
        }
    }

    private func handleIndex(at p: NSPoint, in rect: NSRect) -> Int? {
        handlePoints(for: rect).firstIndex { hypot($0.x - p.x, $0.y - p.y) <= 8 }
    }

    private func resized(_ r: NSRect, handle: (x: Edge, y: Edge), dx: CGFloat, dy: CGFloat) -> NSRect {
        var left = r.minX, right = r.maxX, bottom = r.minY, top = r.maxY
        switch handle.x {
        case .min: left += dx
        case .max: right += dx
        case .mid: break
        }
        switch handle.y {
        case .min: bottom += dy
        case .max: top += dy
        case .mid: break
        }
        return NSRect(x: min(left, right), y: min(bottom, top), width: abs(right - left), height: abs(top - bottom))
    }

    private func clamped(_ r: NSRect, to limits: NSRect) -> NSRect {
        var r = r
        r.size.width = min(r.width, limits.width)
        r.size.height = min(r.height, limits.height)
        r.origin.x = min(max(limits.minX, r.minX), limits.maxX - r.width)
        r.origin.y = min(max(limits.minY, r.minY), limits.maxY - r.height)
        return r
    }

    override func mouseDown(with event: NSEvent) {
        onPointerActivity?()
        onSelectionClaim?()
        let p = convert(event.locationInWindow, from: nil)
        lastMouse = p
        anchor = p
        origSelection = selection
        if isApplicationRecording { dragMode = nil; return }
        if recordingControls.targetKind == .window {
            selectedRecordingWindow = recordingWindows.first { $0.rect.contains(p) }
            selection = selectedRecordingWindow?.rect ?? .zero
            editing = selectedRecordingWindow != nil
            hoverRect = nil
            dragMode = nil
            updateSelectionPresentation()
            placeRecordingBar()
            return
        }
        guard editing else { dragMode = .select; return }
        if let i = handleIndex(at: p, in: selection) {
            dragMode = .resize(i)
        } else if selection.contains(p) {
            dragMode = .move
            NSCursor.closedHand.set()
        } else {
            dragMode = .select
        }
        updateSelectionPresentation()
    }

    override func mouseDragged(with event: NSEvent) {
        onPointerActivity?()
        updateDrag(at: convert(event.locationInWindow, from: nil))
    }

    private func updateDrag(at p: NSPoint) {
        guard let a = anchor, let mode = dragMode else { return }
        lastMouse = p
        let dx = p.x - a.x, dy = p.y - a.y
        switch mode {
        case .move:
            selection = clamped(origSelection.offsetBy(dx: dx, dy: dy), to: bounds)
            placeRecordingBar()
        case .resize(let i):
            let r = resized(origSelection, handle: handleSpots[i], dx: dx, dy: dy)
            if r.width >= 8, r.height >= 8 { selection = r }
            placeRecordingBar()
        case .select:
            guard hypot(dx, dy) > 4 else { return }
            if editing {
                editing = false
                recordBar.isHidden = true
            }
            hoverRect = nil
            selection = NSRect(x: min(a.x, p.x), y: min(a.y, p.y), width: abs(dx), height: abs(dy))
        }
        updateSelectionPresentation()
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            anchor = nil
            dragMode = nil
            onPointerActivity?()
        }
        let p = convert(event.locationInWindow, from: nil)
        guard let mode = dragMode else { return }
        if lastMouse != p { updateDrag(at: p) }

        switch mode {
        case .move:
            if event.clickCount == 2 { startRecord() }
        case .resize:
            break
        case .select:
            if editing { break }
            if selection.width >= 3, selection.height >= 3 {
                confirmSelection()
            } else if let hover = hoverRect, !hover.isEmpty {
                selection = hover
                confirmSelection()
            } else {
                selection = .zero
                updateHover(at: p)
            }
        }
        guard cgImage != nil else { return }
        cursor(at: p).set()
        updateSelectionPresentation()
    }

    private func confirmSelection() {
        onSelectionClaim?()
        if recordingControls.targetKind != .window, !isApplicationRecording, selection != bounds {
            recordingControls.selectTarget(.region, canStart: true)
        }
        hoverRect = nil
        editing = true
        placeRecordingBar()
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags
        switch event.keyCode {
        case 53: onCancel?(); return
        case 36, 76: if editing || isApplicationRecording { startRecord() }; return
        case 48:
            recordingControls.moveKeyboardFocus(backwards: flags.contains(.shift))
            return
        case 123, 124, 125, 126:
            if recordingControls.targetKind == .window || isApplicationRecording { return }
            guard editing, dragMode == nil else { return }
            let step: CGFloat = flags.contains(.shift) ? 10 : 1
            let delta: [UInt16: (CGFloat, CGFloat)] = [123: (-step, 0), 124: (step, 0), 125: (0, -step), 126: (0, step)]
            let (dx, dy) = delta[event.keyCode]!
            selection = clamped(selection.offsetBy(dx: dx, dy: dy), to: bounds)
            placeRecordingBar()
            updateSelectionPresentation()
            return
        default: break
        }
        super.keyDown(with: event)
    }

    private var dockAnchor: NSPoint { dockOrigin ?? NSPoint(x: bounds.midX, y: 24) }

    private func moveDock(by delta: NSSize) {
        dockOrigin = NSPoint(x: min(max(8, dockAnchor.x + delta.width), bounds.width - 8),
                             y: min(max(8, dockAnchor.y + delta.height), bounds.height - 80))
        placeRecordingBar()
    }

    func setControlsOwner(_ value: Bool) {
        guard ownsControls != value else { return }
        ownsControls = value
        if value { recordingControls.activate() }
        guard value else {
            recordBar.isHidden = true
            return
        }
        placeRecordingBar()
    }

    /// Clears the old display's editable state without releasing its frozen desktop or callbacks.
    func discardSelectionForTransfer() {
        selection = .zero
        editing = false
        anchor = nil
        dragMode = nil
        selectedRecordingWindow = nil
        recordingControls.deactivate()
        recordingControls.selectTarget(.region, canStart: false)
        recordBar.isHidden = true
        updateSelectionPresentation()
    }

    private func buildRecordBar() {
        recordingControls = RecordingControlsView(environment: environment)
        recordingControls.onStart = { [weak self] in self?.startRecord() }
        recordingControls.onCancel = { [weak self] in self?.onCancel?() }
        recordingControls.onChooseFolder = { [weak self] in self?.onRecordingFolder?() }
        recordingControls.onTargetChange = { [weak self] kind in self?.selectRecordingTarget(kind) }
        recordingControls.onLayoutChange = { [weak self] in self?.placeRecordingBar() }
        let handle = DragHandle()
        handle.setAccessibilityLabel(environment.string("overlay.toolbar.move", "移动工具栏"))
        handle.onDrag = { [weak self] delta in self?.moveDock(by: delta) }
        let row = NSStackView(views: [handle, recordingControls])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 4
        row.edgeInsets = NSEdgeInsets(top: 4, left: 6, bottom: 4, right: 8)
        recordBar = Glass.wrap(row, radius: 24, blending: .withinWindow)
        recordBar.isHidden = true
        addSubview(recordBar)
    }

    func beginPreparedTarget(_ kind: RecordingControlsView.TargetKind) {
        recordingControls.activate()
        if kind == .window {
            beginWindowSelection()
            return
        }
        selectRecordingTarget(kind)
    }

    func beginWindowSelection() {
        recordingControls.activate()
        editing = false
        selection = .zero
        selectedRecordingWindow = nil
        recordingControls.selectTarget(.window, canStart: false)
        recordingControls.setError(nil)
        if let lastMouse { updateHover(at: lastMouse) }
        updateSelectionPresentation()
        placeRecordingBar()
    }

    func selectRecordingTarget(_ kind: RecordingControlsView.TargetKind) {
        onSelectionClaim?()
        if kind == .window {
            onWindowSelection?()
            return
        }
        if kind == .application {
            guard let recordingDisplay else { return }
            hoverRect = nil
            recordingControls.showApplications(displayID: recordingDisplay.id)
            updateSelectionPresentation()
            placeRecordingBar()
            return
        }
        if kind == .display {
            selection = bounds
            confirmSelection()
        }
        selectedRecordingWindow = nil
        recordingControls.selectTarget(kind, canStart: editing && !selection.isEmpty)
        recordingControls.setError(nil)
        updateSelectionPresentation()
        placeRecordingBar()
    }

    func showRecordingError(_ text: String) {
        recordingControls.setError(text)
        placeRecordingBar()
    }

    private func placeRecordingBar() {
        guard ownsControls else { recordBar.isHidden = true; return }
        let valid = isApplicationRecording ? selectedRecordingApplication != nil
            : editing && !selection.isEmpty && (recordingControls.targetKind != .window || selectedRecordingWindow != nil)
        recordingControls.selectTarget(recordingControls.targetKind, canStart: valid)
        recordingControls.constrain(to: NSSize(width: bounds.width - 48, height: bounds.height - 60))
        if pointerInside || hasSelection { place(recordBar) }
        else { recordBar.isHidden = true }
    }

    @objc private func startRecord() {
        guard isApplicationRecording ? selectedRecordingApplication != nil : (editing && !selection.isEmpty) else { return }
        guard #available(macOS 15, *) else {
            showRecordingError(environment.string("overlay.record.unavailable", "录屏需要 macOS 15 或更高版本"))
            return
        }
        onRecord?(isApplicationRecording ? bounds : selection, recordingControls.targetKind)
    }


    private func place(_ bar: NSView) {
        guard ownsControls else { bar.isHidden = true; return }
        bar.layoutSubtreeIfNeeded()
        let size = bar.fittingSize
        var origin = NSPoint(x: dockAnchor.x - size.width / 2, y: dockAnchor.y)
        origin.x = max(8, min(origin.x, bounds.width - size.width - 8))
        origin.y = max(8, min(origin.y, bounds.height - size.height - 8))
        bar.frame = NSRect(origin: origin, size: size)
        reveal(bar)
    }

    private func reveal(_ bar: NSView) {
        guard bar.isHidden else { return }
        bar.alphaValue = 0
        bar.isHidden = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            bar.animator().alphaValue = 1
        }
    }
}

