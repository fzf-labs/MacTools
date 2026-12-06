import AppKit

/// Resolves one pointer owner for the capture session, independently of tracking-event order.
@MainActor
final class CapturePointerTracker {
    private let overlays: [CaptureOverlayPanel]
    private let mouseLocation: () -> NSPoint
    private weak var activeOverlay: CaptureOverlayPanel?
    private weak var controlsOwner: CaptureOverlayPanel?
    private(set) weak var selectionOwner: CaptureOverlayPanel?
    private var controlsInitialized = false
    private var stopped = false

    init(overlays: [CaptureOverlayPanel], mouseLocation: @escaping () -> NSPoint = { NSEvent.mouseLocation }) {
        self.overlays = overlays
        self.mouseLocation = mouseLocation
        selectionOwner = overlays.first { $0.captureView?.hasSelection == true }
        for overlay in overlays {
            guard let view = overlay.captureView else { continue }
            view.onPointerActivity = { [weak self] in self?.update() }
            view.onSelectionClaim = { [weak self, weak overlay] in
                guard let self, let overlay else { return }
                claimSelection(on: overlay)
            }
            view.setPeerProvider { [weak self, weak overlay] in
                self?.overlays.compactMap { $0 === overlay ? nil : $0.captureView } ?? []
            }
        }
    }

    private func claimSelection(on overlay: CaptureOverlayPanel) {
        guard !stopped else { return }
        if selectionOwner !== overlay {
            for other in overlays where other !== overlay { other.captureView?.discardSelectionForTransfer() }
            selectionOwner = overlay
        }
        setControlsOwner(overlay)
        if overlay.isVisible { overlay.makeKey() }
    }

    func update() {
        guard !stopped else { return }
        // Tracking events can arrive late; their type and saved coordinates are not ownership.
        let point = mouseLocation()
        let next = overlays.first { NSMouseInRect(point, $0.frame, false) }
        if let selectionOwner, selectionOwner.captureView?.hasSelection != true { self.selectionOwner = nil }
        let keyboardOwner = selectionOwner ?? next
        setControlsOwner(keyboardOwner)
        if activeOverlay !== next {
            activeOverlay?.captureView?.updatePointer(at: nil)
            activeOverlay = next
        }
        guard let next, let view = next.captureView else { return }
        if let keyboardOwner, keyboardOwner.isVisible, !keyboardOwner.isKeyWindow { keyboardOwner.makeKey() }
        view.updatePointer(at: view.convert(next.convertPoint(fromScreen: point), from: nil))
    }

    private func setControlsOwner(_ owner: CaptureOverlayPanel?) {
        if !controlsInitialized {
            controlsInitialized = true
            controlsOwner = owner
            for overlay in overlays { overlay.captureView?.setControlsOwner(overlay === owner) }
        } else if controlsOwner !== owner {
            let previous = controlsOwner
            controlsOwner = owner
            previous?.captureView?.setControlsOwner(false)
            owner?.captureView?.setControlsOwner(true)
        }
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        for overlay in overlays {
            guard let view = overlay.captureView else { continue }
            view.onPointerActivity = nil
            view.onSelectionClaim = nil
            view.setPeerProvider(nil)
            view.updatePointer(at: nil)
        }
        activeOverlay = nil
    }
}
