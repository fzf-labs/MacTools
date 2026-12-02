import AppKit
import MacToolsPluginKit

@MainActor
final class TranslatorPanelWindow: NSPanel, NSWindowDelegate {
    var onCloseRequest: (() -> Void)?
    var onResizeEnd: ((CGFloat) -> Void)?
    var onRestore: (() -> Void)?
    var onFrameChange: (() -> Void)?

    var isPinned = false
    private var suppressesFocusLossDismissal = false

    init(size: NSSize) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = .floating
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        titlebarSeparatorStyle = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        delegate = self
    }

    /// `setFrame` otherwise keeps the window on its current display. A frame that
    /// already lies on another display must stay there.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        let resolved = PluginWindowPlacement.screen(intersecting: frameRect) ?? screen
        return super.constrainFrameRect(frameRect, to: resolved)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        guard sender.inLiveResize else { return frameSize }
        let maximumWidth = min(960, sender.screen?.visibleFrame.width ?? 960)
        let minimumWidth = min(380, maximumWidth)
        return NSSize(width: min(max(frameSize.width, minimumWidth), maximumWidth), height: sender.frame.height)
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        onResizeEnd?(frame.width)
        onFrameChange?()
    }

    func windowDidMove(_ notification: Notification) {
        guard !inLiveResize else { return }
        onFrameChange?()
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        onRestore?()
    }

    func windowWillUseStandardFrame(_ window: NSWindow, defaultFrame: NSRect) -> NSRect {
        let width = min(960, defaultFrame.width)
        let x = min(max(window.frame.maxX - width, defaultFrame.minX), defaultFrame.maxX - width)
        return NSRect(x: x, y: defaultFrame.minY, width: width, height: defaultFrame.height)
    }

    override func performClose(_ sender: Any?) {
        requestClose()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if modifiers == .command, event.charactersIgnoringModifiers == "w" {
            performClose(self)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func miniaturize(_ sender: Any?) {
        withoutFocusLossDismissal { super.miniaturize(sender) }
    }

    override func cancelOperation(_ sender: Any?) {
        requestClose()
    }

    override func resignKey() {
        super.resignKey()

        guard isVisible, !isMiniaturized, !suppressesFocusLossDismissal, !isPinned else { return }
        requestClose()
    }

    func withoutFocusLossDismissal(_ action: () -> Void) {
        suppressesFocusLossDismissal = true
        defer { suppressesFocusLossDismissal = false }
        action()
    }

    private func requestClose() {
        onCloseRequest?()
    }
}
