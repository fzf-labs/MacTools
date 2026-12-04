import AppKit

@MainActor
final class AIAssistantPanelWindow: NSPanel, NSWindowDelegate {
    /// Hides the panel and keeps the session available for reopening.
    var onDismissRequest: (() -> Void)?
    var onMiniaturize: (() -> Void)?
    var onResizeEnd: (() -> Void)?
    private(set) var hasUserResized = false

    init(size: NSSize) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        toolbarStyle = .unifiedCompact
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        delegate = self
    }

    var titlebarHeight: CGFloat {
        max(0, frame.height - contentLayoutRect.maxY)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performClose(_ sender: Any?) {
        onDismissRequest?()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if modifiers == .command, event.charactersIgnoringModifiers == "w" {
            performClose(self)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    func windowWillMiniaturize(_ notification: Notification) {
        onMiniaturize?()
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        hasUserResized = true
        onResizeEnd?()
    }

    override func cancelOperation(_ sender: Any?) {
        onDismissRequest?()
    }
}
