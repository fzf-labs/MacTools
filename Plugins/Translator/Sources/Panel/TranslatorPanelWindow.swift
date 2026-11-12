import AppKit
import MacToolsPluginKit

@MainActor
final class TranslatorPanelWindow: NSPanel, NSWindowDelegate {
    var onCloseRequest: (() -> Void)?
    var onResizeEnd: ((CGFloat) -> Void)?

    weak var preferencesNavigation: PluginWindowPageNavigation?
    var isPinned = false
    private var isProgrammaticClose = false

    init(size: NSSize) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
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
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        delegate = self
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        guard preferencesNavigation?.isShowingPreferences != true else { return sender.frame.size }
        let maximumWidth = min(960, sender.screen?.visibleFrame.width ?? 960)
        let minimumWidth = min(380, maximumWidth)
        return NSSize(width: min(max(frameSize.width, minimumWidth), maximumWidth), height: sender.frame.height)
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        guard preferencesNavigation?.isShowingPreferences != true else { return }
        onResizeEnd?(frame.width)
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

        guard isVisible, !isProgrammaticClose, !isPinned,
              preferencesNavigation?.isShowingPreferences != true else { return }
        requestClose()
    }

    func performProgrammaticClose(_ close: () -> Void) {
        isProgrammaticClose = true
        close()
        isProgrammaticClose = false
    }

    private func requestClose() {
        onCloseRequest?()
    }
}
