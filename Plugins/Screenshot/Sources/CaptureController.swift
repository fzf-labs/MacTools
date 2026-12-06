import AppKit
import MacToolsPluginKit

public enum CaptureEntry: String, CaseIterable, Sendable {
    case capture, quickCapture = "quick-capture", text = "extract-text", scroll = "scrolling-capture"

    var mode: Mode {
        switch self {
        case .capture, .quickCapture: .shot
        case .text: .ocr
        case .scroll: .scroll
        }
    }
}

/// Acquires a fresh desktop before presenting any capture UI, without activating the host.
@MainActor
final class CaptureController {
    var onFinish: (() -> Void)?
    var onError: ((String) -> Void)?
    var onScroll: ((CaptureRegion) -> Void)?

    private let entry: CaptureEntry
    private let environment: ScreenshotEnvironment
    private let overlaySession: CaptureOverlaySession<OverlayWindow>
    private var finished = false

    init(entry: CaptureEntry, environment: ScreenshotEnvironment, pool: CaptureOverlayPool<OverlayWindow>) {
        self.entry = entry
        self.environment = environment
        overlaySession = CaptureOverlaySession(pool: pool)
    }

    func start() {
        guard !finished else { return }
        overlaySession.present(scope: .selection) { [weak self] overlay, screen, display, image, windows in
            guard let self, !finished else { return }
            overlay.prepare(screen: screen, frozen: image, windows: windows.compactMap { $0.localFrame(on: display) },
                            quick: entry == .quickCapture, initialMode: entry.mode)
            configure(overlay, display: display)
        } onError: { [weak self] error in
            guard let self, !finished else { return }
            onError?(environment.format("capture.failed", "截图失败：%@", environment.captureErrorDescription(error)))
            dismiss()
        }
    }

    private func configure(_ overlay: OverlayWindow, display: CaptureDisplay) {
        overlay.onComplete = { [weak self] png, mode in
            guard let self, !finished else { return }
            guard mode == .ask else {
                dismiss()
                ScreenshotOutput.save(png, mode: mode, environment: environment)
                return
            }
            // Keep the selection and annotations until the file is written; cancelling or a write
            // failure returns to them.
            overlaySession.suspend()
            let chosen = ScreenshotOutput.saveAs(png, suggestedName: ScreenshotOutput.suggestedScreenshotName(environment),
                                                 environment: environment) { [weak self] written in
                guard let self, !finished else { return }
                if written {
                    ScreenshotOutput.copyToPasteboard(png)
                    dismiss()
                } else {
                    overlaySession.resume()
                }
            }
            if !chosen, !finished { overlaySession.resume() }
        }
        overlay.onCancel = { [weak self] in self?.dismiss() }
        overlay.onScroll = { [weak self] rect in
            guard let self, !finished else { return }
            guard let request = makeRegion(rect, display: display) else { return }
            dismiss()
            onScroll?(request)
        }
        overlay.onPin = { [weak self] png, frame, shadowed in
            guard let self, !finished else { return }
            dismiss()
            environment.pin(png, at: frame, bakedShadow: shadowed,
                            name: "\(environment.string("output.screenshotName", "截图")) \(environment.stamp()).png")
            environment.showToast(environment.string("pin.created", "已钉在屏幕上，双击或 Esc 关闭"))
        }
    }

    func focus() {
        guard !finished else { return }
        overlaySession.focus()
    }

    func dismiss() {
        guard !finished else { return }
        finished = true
        environment.savePanel?.cancel(nil)
        environment.savePanel = nil
        overlaySession.dismiss()
        onFinish?()
    }

    private func makeRegion(_ rect: NSRect, display: CaptureDisplay) -> CaptureRegion? {
        do { return try CaptureRegion(selection: rect, display: display) }
        catch { onError?(environment.captureErrorDescription(error)); return nil }
    }
}
