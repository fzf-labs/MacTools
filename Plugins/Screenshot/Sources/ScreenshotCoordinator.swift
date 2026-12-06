import AppKit

/// Serializes capture modes and invalidates pending startup work when the plugin is disabled.
@MainActor
public final class ScreenshotCoordinator {
    public var onStateChange: (() -> Void)?
    public var onError: ((String) -> Void)?
    public var isBusy: Bool { controller != nil || scrollSession != nil || exportTask != nil }
    public var isScrolling: Bool { scrollSession != nil }
    public var isPreparingCapture: Bool { controller != nil }

    private let environment: ScreenshotEnvironment
    private let overlayPool: CaptureOverlayPool<OverlayWindow>
    private var controller: CaptureController?
    private var scrollSession: ScrollSession?
    private var exportTask: Task<Void, Never>?
    private var generation: UInt64 = 0
    private var holdsCaptureGate = false
    private var occupiesCapture: Bool { controller != nil || scrollSession != nil }

    public init(environment: ScreenshotEnvironment) {
        self.environment = environment
        overlayPool = CaptureOverlayPool { OverlayWindow(screen: $0, environment: environment) }
    }

    public func prepareCaptureSurfaces() { overlayPool.prepare() }

    public func refreshDisplayTopology() {
        controller?.dismiss()
        scrollSession?.displayTopologyChanged()
        overlayPool.prepare()
    }

    public func capture(entry: CaptureEntry) {
        if !holdsCaptureGate {
            guard acquireCaptureGate() else {
                report(environment.string("capture.otherSession", "已有截图或录屏正在进行"))
                return
            }
        }
        if let scrollSession { scrollSession.finish(); return }
        if let controller { controller.focus(); return }
        guard !isBusy else {
            releaseCaptureGateIfIdle()
            return
        }
        generation &+= 1
        let requestGeneration = generation
        let controller = CaptureController(entry: entry, environment: environment, pool: overlayPool)
        self.controller = controller
        controller.onFinish = { [weak self] in
            guard let self, generation == requestGeneration else { return }
            self.controller = nil
            releaseCaptureGateIfIdle()
            onStateChange?()
        }
        controller.onError = { [weak self] message in
            guard let self, generation == requestGeneration else { return }
            report(message)
        }
        controller.onScroll = { [weak self] request in
            guard let self, generation == requestGeneration else { return }
            startScroll(request)
        }
        onStateChange?()
        controller.start()
    }

    public func cancel() {
        generation &+= 1
        exportTask?.cancel()
        exportTask = nil
        controller?.onFinish = nil
        controller?.dismiss()
        controller = nil
        scrollSession?.cancel()
        environment.closeAll()
        overlayPool.release()
        releaseCaptureGateIfIdle()
        onStateChange?()
    }

    private func startScroll(_ request: CaptureRegion) {
        guard acquireCaptureGate() else {
            report(environment.string("capture.otherSession", "已有截图或录屏正在进行"))
            return
        }
        let requestGeneration = generation
        let session = ScrollSession(region: request, environment: environment)
        scrollSession = session
        session.onFinish = { [weak self, weak session] result in
            guard let self, let session, scrollSession === session else { return }
            scrollSession = nil
            releaseCaptureGateIfIdle()
            guard generation == requestGeneration else { onStateChange?(); return }
            switch result {
            case .success(let image):
                if let image {
                    exportTask = Task { [weak self] in
                        guard let self else { return }
                        defer {
                            if generation == requestGeneration { exportTask = nil; onStateChange?() }
                        }
                        await ScreenshotOutput.finishLong(image, scale: request.scale, environment: environment)
                    }
                }
            case .failure(let error):
                if !(error is CancellationError) {
                    report(environment.format("scroll.failed", "滚动截图失败：%@", scrollErrorDescription(error)))
                }
            }
            onStateChange?()
        }
        onStateChange?()
        session.start()
    }

    private func scrollErrorDescription(_ error: Error) -> String {
        switch error {
        case ScrollCaptureError.noFrames:
            return environment.string("scroll.noFrames", "尚未采集到图片，请稍后重试")
        case ScrollCaptureError.outputTooLarge:
            return environment.string("scroll.outputTooLarge", "长截图已达大小上限，请缩小截图范围或分段截取")
        case ScrollCaptureError.compositionFailed:
            return environment.string("scroll.compositionFailed", "无法合成长截图，请缩小截图范围后重试")
        default: return environment.captureErrorDescription(error)
        }
    }

    private func acquireCaptureGate() -> Bool {
        if holdsCaptureGate { return true }
        guard CaptureSessionGate.tryBegin() else { return false }
        holdsCaptureGate = true
        return true
    }

    private func releaseCaptureGateIfIdle() {
        guard holdsCaptureGate, !occupiesCapture else { return }
        holdsCaptureGate = false
        CaptureSessionGate.end()
    }

    private func report(_ message: String) {
        onError?(message)
        environment.showToast(message)
    }
}
