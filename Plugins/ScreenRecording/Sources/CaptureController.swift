import AppKit
import MacToolsPluginKit

public enum CaptureEntry: String, Sendable {
    case record
}

/// Shows the mode bar on the live desktop, then the capture UI for the chosen target.
@MainActor
final class CaptureController {
    var onFinish: (() -> Void)?
    var onError: ((String) -> Void)?
    var onRecord: ((RecordingRequest) -> Void)?

    private let environment: RecordingEnvironment
    private let overlaySession: CaptureOverlaySession<OverlayWindow>
    var onOpenSettings: (() -> Void)?

    private var modePanel: RecordingModePanel?
    private var targetPicker: RecordingTargetPickerPanel?
    private var finished = false
    private let recordingGate = RecordingStartGate()

    init(environment: RecordingEnvironment, pool: CaptureOverlayPool<OverlayWindow>) {
        self.environment = environment
        overlaySession = CaptureOverlaySession(pool: pool)
    }

    func start() {
        guard !finished, !overlaySession.isPreparing, modePanel == nil else { return }
        guard let screen = Self.screenUnderPointer() else {
            dismiss()
            return
        }
        let panel = RecordingModePanel(environment: environment, screen: screen)
        panel.onCancel = { [weak self] in self?.dismiss() }
        panel.onOpenSettings = { [weak self] in
            guard let self else { return }
            let open = onOpenSettings
            dismiss()
            open?()
        }
        panel.onChoose = { [weak self, weak panel] kind in
            guard let self, let panel else { return }
            let displayID = panel.displayID
            panel.commit()
            modePanel = nil
            panel.orderOut(nil)
            switch kind {
            case .window:
                presentTargetPicker(kind: .window, displayID: displayID)
            case .application:
                presentTargetPicker(kind: .application, displayID: displayID)
            case .display:
                presentTargetPicker(kind: .display, displayID: displayID)
            case .region:
                presentRegionCapture(displayID: displayID)
            }
        }
        modePanel = panel
        PluginPresentationSafety.prepareForWindowOrdering(panel)
        NSApp.activate()
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    private func presentTargetPicker(kind: RecordingPickerKind, displayID: CGDirectDisplayID) {
        let screen = NSScreen.screens.first {
            CaptureDisplay.id(for: $0) == displayID
        }
        let picker = RecordingTargetPickerPanel(environment: environment, kind: kind, displayID: displayID, screen: screen)
        picker.onCancel = { [weak self] in self?.dismiss() }
        picker.onBack = { [weak self] in
            guard let self else { return }
            targetPicker?.dismissQuietly()
            targetPicker = nil
            start()
        }
        picker.onStart = { [weak self] target in self?.beginChosenTarget(target) }
        targetPicker = picker
        PluginPresentationSafety.prepareForWindowOrdering(picker)
        NSApp.activate()
        picker.orderFrontRegardless()
        picker.makeKey()
    }

    private func beginChosenTarget(_ target: RecordingTarget) {
        guard !finished, !recordingGate.isPreparing else { return }
        let request = RecordingRequest(target: target, autoZoom: target.supportsAutoZoom && environment.recordingAutoZoom,
                                       options: environment.recordingOptions)
        targetPicker?.orderOut(nil)
        recordingGate.start(request) { [weak self] result in
            guard let self, !finished else { return }
            switch result {
            case .success(let request):
                dismiss()
                onRecord?(request)
            case .failure(let error):
                let message = environment.recordingErrorDescription(error)
                if targetPicker != nil {
                    targetPicker?.showError(message)
                } else {
                    onError?(message)
                    dismiss()
                }
            }
        }
    }

    private func presentRegionCapture(displayID: CGDirectDisplayID) {
        guard !finished else { return }
        overlaySession.present(scope: .recording(excluding: ProcessInfo.processInfo.processIdentifier)) {
            [weak self] overlay, screen, display, image, windows in
            guard let self, !finished else { return }
            overlay.prepare(screen: screen, frozen: image)
            configure(overlay, display: display)
            (overlay.captureView as? OverlayView)?.recordingWindows = windows.compactMap { window in
                guard let id = window.id, let pid = window.processID, let rect = window.localFrame(on: display)
                else { return nil }
                return RecordingWindowSelection(rect: rect, windowID: id, processID: pid)
            }
        } onPresented: { [weak self] in
            guard let self, !finished else { return }
            let overlays = overlaySession.overlays
            let chosen = overlays.first {
                ($0.captureView as? OverlayView)?.recordingDisplay?.id == displayID
            } ?? overlays.first
            (chosen?.captureView as? OverlayView)?.beginRegionSelection()
        } onError: { [weak self] error in
            guard let self, !finished else { return }
            onError?(environment.format("record.failed", "录屏失败：%@", environment.captureErrorDescription(error)))
            dismiss()
        }
    }

    private func configure(_ overlay: OverlayWindow, display: CaptureDisplay) {
        (overlay.contentView as? OverlayView)?.recordingDisplay = display
        overlay.onCancel = { [weak self] in self?.dismiss() }
        overlay.onRecord = { [weak self, weak overlay] rect, kind in
            guard let self, !finished, let region = makeRegion(rect, display: display) else { return }
            let target: RecordingTarget
            if kind == .window {
                guard let window = (overlay?.contentView as? OverlayView)?.selectedRecordingWindow else { return }
                target = .window(id: window.windowID, processID: window.processID, display: display)
            } else if kind == .application {
                guard let application = (overlay?.contentView as? OverlayView)?.selectedRecordingApplication else { return }
                target = application
            } else { target = kind == .display ? .display(display) : .region(region) }
            beginRecording(RecordingRequest(target: target, autoZoom: environment.recordingAutoZoom,
                                            options: environment.recordingOptions), overlay: overlay)
        }
        overlay.onWindowSelection = { [weak self] in
            guard let self, !finished else { return }
            for overlay in overlaySession.overlays { (overlay.captureView as? OverlayView)?.beginWindowSelection() }
        }
        overlay.onRecordingFolder = { [weak self] in self?.chooseRecordingFolder() }
    }

    private func beginRecording(_ request: RecordingRequest, overlay: OverlayWindow?) {
        guard !finished, !recordingGate.isPreparing else { return }
        overlaySession.suspend()
        // The system permission prompt must not be covered by a screen-saver-level overlay.
        recordingGate.start(request) { [weak self, weak overlay] result in
            guard let self, !finished else { return }
            switch result {
            case .success(let request):
                dismiss()
                onRecord?(request)
            case .failure(let error):
                let message = environment.recordingErrorDescription(error)
                (overlay?.contentView as? OverlayView)?.showRecordingError(message)
                overlaySession.resume()
            }
        }
    }

    private func chooseRecordingFolder() {
        guard !finished, !recordingGate.isPreparing, environment.savePanel == nil else { return }
        overlaySession.suspend()
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = environment.saveFolder
        environment.savePanel = panel
        PluginPresentationSafety.prepareForWindowOrdering(panel)
        panel.begin { [weak self] response in
            guard let self, !finished else { return }
            environment.savePanel = nil
            if response == .OK, let url = panel.url { environment.saveFolder = url }
            overlaySession.resume()
        }
    }

    func focus() {
        guard !finished, !overlaySession.isSuspended else { return }
        if let modePanel {
            modePanel.orderFrontRegardless()
            modePanel.makeKey()
            return
        }
        if let targetPicker {
            if targetPicker.isMiniaturized { targetPicker.deminiaturize(nil) }
            targetPicker.orderFrontRegardless()
            targetPicker.makeKey()
            return
        }
        overlaySession.focus()
    }

    func dismiss() {
        guard !finished else { return }
        finished = true
        recordingGate.cancel()
        modePanel?.orderOut(nil)
        modePanel = nil
        targetPicker?.dismissQuietly()
        targetPicker = nil
        environment.savePanel?.cancel(nil)
        environment.savePanel = nil
        overlaySession.dismiss()
        onFinish?()
    }

    private static func screenUnderPointer() -> NSScreen? {
        let point = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    private func makeRegion(_ rect: NSRect, display: CaptureDisplay) -> CaptureRegion? {
        do { return try CaptureRegion(selection: rect, display: display) }
        catch { onError?(environment.captureErrorDescription(error)); return nil }
    }
}
