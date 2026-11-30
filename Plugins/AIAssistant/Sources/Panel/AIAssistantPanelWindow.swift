import AppKit
import MacToolsPluginKit

@MainActor
final class AIAssistantPanelWindow: NSPanel, NSWindowDelegate {
    /// Closes the panel and keeps the session available for reopening.
    var onDismissRequest: (() -> Void)?
    var onMiniaturize: (() -> Void)?

    weak var preferencesNavigation: PluginWindowPageNavigation?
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
        let titlebarHeight = max(0, frame.height - contentLayoutRect.maxY)
        let windowSize = NSSize(width: size.width, height: size.height + titlebarHeight)
        contentMinSize = windowSize
        setContentSize(windowSize)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        delegate = self
    }

    private var presentationTime: Date = .distantPast

    func markPresented() {
        presentationTime = Date()
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performClose(_ sender: Any?) {
        requestClose()
    }

    override func miniaturize(_ sender: Any?) {
        withoutFocusLossDismissal { super.miniaturize(sender) }
    }

    func windowWillMiniaturize(_ notification: Notification) {
        onMiniaturize?()
    }

    override func cancelOperation(_ sender: Any?) {
        if let preferencesNavigation, preferencesNavigation.isShowingPreferences {
            preferencesNavigation.showWorkspace()
        } else {
            requestClose()
        }
    }

    override func resignKey() {
        super.resignKey()

        guard isVisible, !isMiniaturized, !suppressesFocusLossDismissal,
              preferencesNavigation?.isShowingPreferences != true else { return }
        guard Date().timeIntervalSince(presentationTime) > 0.4 else { return }
        requestClose()
    }

    func withoutFocusLossDismissal(_ action: () -> Void) {
        suppressesFocusLossDismissal = true
        defer { suppressesFocusLossDismissal = false }
        action()
    }

    private func requestClose() {
        onDismissRequest?()
    }
}
