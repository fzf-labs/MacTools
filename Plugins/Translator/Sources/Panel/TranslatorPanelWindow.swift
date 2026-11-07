import AppKit
import MacToolsPluginKit

@MainActor
final class TranslatorPanelWindow: NSPanel {
    var onCloseRequest: (() -> Void)?

    weak var preferencesNavigation: PluginWindowPageNavigation?
    private var isProgrammaticClose = false

    init(size: NSSize) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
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
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        if let preferencesNavigation, preferencesNavigation.isShowingPreferences {
            preferencesNavigation.showWorkspace()
        } else {
            requestClose()
        }
    }

    override func resignKey() {
        super.resignKey()

        guard isVisible, !isProgrammaticClose, preferencesNavigation?.isShowingPreferences != true else { return }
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
