import AppKit
import MacToolsPluginKit
import QuartzCore

/// Owns the frozen desktop, panel presentation, and cursor for one capture invocation.
@MainActor
final class CaptureOverlaySession<Panel: CaptureOverlayPanel> {
    private let pool: CaptureOverlayPool<Panel>
    private(set) var overlays: [Panel] = []
    private var startTask: Task<Void, Never>?
    private var tracker: CapturePointerTracker?
    private var cursor = CaptureOverlayCursor()
    private var closed = false
    private(set) var isSuspended = false

    var isPreparing: Bool { startTask != nil }

    init(pool: CaptureOverlayPool<Panel>) { self.pool = pool }

    isolated deinit { dismiss() }

    func present(
        scope: CaptureWindowList.Scope,
        configure: @escaping (Panel, NSScreen, CaptureDisplay, CGImage, [CaptureWindowFrame]) -> Void,
        onPresented: @escaping () -> Void = {},
        onError: @escaping (Error) -> Void
    ) {
        guard !closed, !isPreparing, overlays.isEmpty else { return }
        let displays = CaptureDisplay.current()
        let windowTask = Task.detached(priority: .userInitiated) { CaptureWindowList.onScreen(scope: scope) }
        startTask = Task { [weak self] in
            defer { windowTask.cancel(); self?.startTask = nil }
            do {
                let images = try await CapturePipeline.capture(displays)
                try Task.checkCancellation()
                let windows = await windowTask.value
                try Task.checkCancellation()
                guard let self, !closed else { return }
                guard displays == CaptureDisplay.current() else { throw CaptureFailure.displayChanged }

                pool.prepare()
                let screens = NSScreen.screens
                let inputs = try displays.map { display in
                    guard let screen = screens.first(where: { CaptureDisplay.id(for: $0) == display.id }),
                          let image = images[display.id], let panel = pool.window(for: display) else {
                        throw CaptureFailure.displayChanged
                    }
                    return (panel, screen, display, image)
                }
                overlays = inputs.map { $0.0 }
                for (panel, screen, display, image) in inputs {
                    guard !closed else { return }
                    configure(panel, screen, display, image, windows)
                }
                guard !closed else { return }

                cursor.acquire()
                let tracker = CapturePointerTracker(overlays: overlays)
                self.tracker = tracker
                tracker.update()
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                for panel in overlays { panel.prepareForPresentation() }
                CATransaction.commit()
                CATransaction.flush()
                orderWindows()
                tracker.update()
                onPresented()
            } catch {
                guard let self, !closed, !Task.isCancelled else { return }
                onError(error)
                dismiss()
            }
        }
    }

    /// Hides capture surfaces while keeping their frozen images and edits for a modal operation.
    func suspend() {
        guard !closed, !isSuspended, !overlays.isEmpty else { return }
        isSuspended = true
        tracker?.stop()
        tracker = nil
        for panel in overlays { panel.orderOut(nil) }
        cursor.release()
    }

    func resume() {
        guard !closed, isSuspended else { return }
        isSuspended = false
        cursor.acquire()
        orderWindows()
        tracker = CapturePointerTracker(overlays: overlays)
        tracker?.update()
    }

    func focus() {
        guard !closed, !isSuspended else { return }
        tracker?.update()
    }

    func dismiss() {
        guard !closed else { return }
        closed = true
        startTask?.cancel()
        startTask = nil
        tracker?.stop()
        tracker = nil
        for panel in overlays { panel.dismiss() }
        overlays.removeAll()
        cursor.release()
    }

    private func orderWindows() {
        PluginPresentationSafety.prepareForWindowOrdering()
        for panel in overlays { panel.orderFrontRegardless() }
    }
}
