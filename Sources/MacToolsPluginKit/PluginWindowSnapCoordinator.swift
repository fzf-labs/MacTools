import AppKit

/// Adds the host's centered reference guides and snapping behavior to a plugin-owned window.
/// The current window frame is sampled for every drag update, so guides remain accurate after resizing.
@MainActor
public final class PluginWindowSnapCoordinator {
    private let overlayController: WindowSnapOverlayController
    private let pressedMouseButtonsProvider: () -> Int
    private let dragReleasePollInterval: Duration
    private var dragState: WindowSnapDragState
    private var explicitDragFinished: ((WindowSnapResult, CGRect) -> Void)?

    private weak var window: NSWindow?
    private var moveStartObserver: (any NSObjectProtocol)?
    private var moveObserver: (any NSObjectProtocol)?
    private var resizeObserver: (any NSObjectProtocol)?
    private var dragReleaseTask: Task<Void, Never>?

    public private(set) var isDragging = false

    public init(
        overlayController: WindowSnapOverlayController = WindowSnapOverlayController(),
        pressedMouseButtonsProvider: @escaping () -> Int = {
            CGEventSource.buttonState(.combinedSessionState, button: .left) ? 1 : 0
        },
        dragReleasePollInterval: Duration = .milliseconds(16),
        referenceInsets: NSEdgeInsets = NSEdgeInsets()
    ) {
        self.overlayController = overlayController
        self.pressedMouseButtonsProvider = pressedMouseButtonsProvider
        self.dragReleasePollInterval = dragReleasePollInterval
        self.dragState = WindowSnapDragState(referenceInsets: referenceInsets)
    }

    isolated deinit {
        if let moveStartObserver {
            NotificationCenter.default.removeObserver(moveStartObserver)
        }
        if let moveObserver {
            NotificationCenter.default.removeObserver(moveObserver)
        }
        if let resizeObserver {
            NotificationCenter.default.removeObserver(resizeObserver)
        }
        dragReleaseTask?.cancel()
    }

    public func attach(to window: NSWindow) {
        attach(to: window, observesNativeDragStart: true)
    }

    @_spi(MacToolsHost)
    public func attachForExplicitDragging(
        to window: NSWindow,
        onFinish: @escaping (WindowSnapResult, CGRect) -> Void
    ) {
        attach(to: window, observesNativeDragStart: false)
        explicitDragFinished = onFinish
    }

    private func attach(to window: NSWindow, observesNativeDragStart: Bool) {
        detach()
        self.window = window
        if observesNativeDragStart {
            moveStartObserver = observeMoveStart(for: window)
        }
        moveObserver = observe(NSWindow.didMoveNotification, for: window)
        resizeObserver = observe(NSWindow.didResizeNotification, for: window)
    }

    public func startDragging() {
        guard let window else { return }
        isDragging = true
        dragState.reset()
        updateGuides(for: window)
        monitorDragRelease()
    }

    public func finishDragging() {
        guard isDragging else { return }
        isDragging = false
        dragReleaseTask?.cancel()
        dragReleaseTask = nil
        overlayController.hide()

        defer { dragState.reset() }
        guard let window, let screen = activeScreen(for: window) else { return }

        // A release can arrive after the pointer switches displays and before the next move notification.
        let frame = window.frame
        let visibleFrame = screen.visibleFrame
        let result = dragState.resolve(windowFrame: frame, visibleFrame: visibleFrame)
        if result.snappedFrame != frame {
            window.setFrame(result.snappedFrame, display: true)
        }
        explicitDragFinished?(result, visibleFrame)
    }

    public func cancelDragging() {
        isDragging = false
        dragReleaseTask?.cancel()
        dragReleaseTask = nil
        dragState.reset()
        overlayController.hide()
    }

    private func detach() {
        cancelDragging()
        if let moveStartObserver {
            NotificationCenter.default.removeObserver(moveStartObserver)
            self.moveStartObserver = nil
        }
        if let moveObserver {
            NotificationCenter.default.removeObserver(moveObserver)
            self.moveObserver = nil
        }
        if let resizeObserver {
            NotificationCenter.default.removeObserver(resizeObserver)
            self.resizeObserver = nil
        }
        window = nil
        explicitDragFinished = nil
    }

    private func observeMoveStart(for window: NSWindow) -> any NSObjectProtocol {
        NotificationCenter.default.addObserver(
            forName: NSWindow.willMoveNotification,
            object: window,
            queue: .main
        ) { [weak self, weak window] _ in
            MainActor.assumeIsolated {
                guard let self, let window, self.window === window,
                      !self.isDragging,
                      self.pressedMouseButtonsProvider() & 1 != 0
                else { return }
                self.startDragging()
            }
        }
    }

    private func observe(_ name: Notification.Name, for window: NSWindow) -> any NSObjectProtocol {
        NotificationCenter.default.addObserver(
            forName: name,
            object: window,
            queue: .main
        ) { [weak self, weak window] _ in
            MainActor.assumeIsolated {
                guard let self, let window, self.window === window, self.isDragging else { return }
                self.updateGuides(for: window)
            }
        }
    }

    private func updateGuides(for window: NSWindow) {
        guard let screen = activeScreen(for: window) else { return }
        let result = dragState.resolve(windowFrame: window.frame, visibleFrame: screen.visibleFrame)
        overlayController.showGuides(result.guides, on: screen, relativeTo: window)
    }

    private func monitorDragRelease() {
        dragReleaseTask?.cancel()
        let interval = dragReleasePollInterval
        dragReleaseTask = Task { @MainActor [weak self] in
            let startedAt = ContinuousClock.now
            var release = WindowSnapDragRelease()
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: interval)
                } catch {
                    return
                }
                guard !Task.isCancelled, let self, self.isDragging else { return }
                guard self.window != nil else {
                    self.cancelDragging()
                    return
                }
                if release.observe(buttons: self.pressedMouseButtonsProvider(), elapsed: ContinuousClock.now - startedAt) {
                    self.finishDragging()
                    return
                }
            }
        }
    }

    private func activeScreen(for window: NSWindow) -> NSScreen? {
        let pointer = NSEvent.mouseLocation
        let screens = NSScreen.screens
        return screens.first { $0.frame.contains(pointer) }
            ?? window.screen
            ?? NSScreen.main
            ?? screens.first
    }
}
