import AppKit
import SwiftUI
import MacToolsPluginKit

/// Presents the cleanup review outside the host Settings window.
@MainActor
protocol DiskCleanWorkspacePresenting: AnyObject {
    func present()
    func close()
}

/// Used when the plugin is constructed with a test double that cannot host the SwiftUI workspace.
@MainActor
final class DiskCleanInactiveWorkspacePresenter: DiskCleanWorkspacePresenting {
    func present() {}
    func close() {}
}

/// One activating review window. Cleanup confirmation, search fields, and system
/// authorization need a normal window, so this does not use the nonactivating
/// command-panel style.
@MainActor
final class DiskCleanWorkspacePresenter: DiskCleanWorkspacePresenting {
    private let title: String
    private let makeContent: () -> AnyView
    private var window: DiskCleanWorkspaceWindow?

    init(title: String, makeContent: @escaping () -> AnyView) {
        self.title = title
        self.makeContent = makeContent
    }

    static func make(
        controller: any DiskCleanControlling,
        developerController: DiskCleanController,
        installersController: DiskCleanController,
        applications: DiskCleanApplicationReviewModel,
        leftovers: DiskCleanApplicationReviewModel,
        localization: PluginLocalization,
        history: any DiskCleanCleanupHistoryProviding
    ) -> any DiskCleanWorkspacePresenting {
        guard let controller = controller as? DiskCleanController else {
            return DiskCleanInactiveWorkspacePresenter()
        }
        let title = localization.string("metadata.title", defaultValue: "磁盘清理")
        return DiskCleanWorkspacePresenter(title: title) {
            AnyView(
                DiskCleanWorkspaceView(
                    controller: controller,
                    developerController: developerController,
                    installersController: installersController,
                    applications: applications,
                    leftovers: leftovers,
                    localization: localization,
                    history: history
                )
                .background(.background)
            )
        }
    }

    func present() {
        let isNew = window == nil
        let window = self.window ?? DiskCleanWorkspaceWindow(title: title, content: makeContent())
        if isNew {
            window.onClose = { [weak self] in
                self?.window = nil
            }
            self.window = window
            center(window)
        }
        PluginPresentationSafety.prepareForWindowOrdering(window)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        guard let window else { return }
        window.onClose = nil
        window.orderOut(nil)
        self.window = nil
    }

    private func center(_ window: NSWindow) {
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
        guard let visibleFrame = screen?.visibleFrame else { return }
        let size = window.frame.size
        window.setFrameOrigin(NSPoint(
            x: visibleFrame.midX - size.width / 2,
            y: visibleFrame.midY - size.height / 2
        ))
    }
}

@MainActor
final class DiskCleanWorkspaceWindow: NSWindow {
    var onClose: (() -> Void)?

    init(title: String, content: AnyView) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        self.title = title
        minSize = NSSize(width: 760, height: 520)
        isReleasedWhenClosed = false
        contentView = NSHostingView(rootView: content)
    }

    override func close() {
        orderOut(nil)
        let callback = onClose
        onClose = nil
        callback?()
    }
}
