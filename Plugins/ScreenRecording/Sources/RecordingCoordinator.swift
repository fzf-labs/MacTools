import AppKit

/// Serializes capture modes and invalidates pending startup work when the plugin is disabled.
@MainActor
public final class RecordingCoordinator {
    public var onStateChange: (() -> Void)?
    public var onError: ((String) -> Void)?
    public var isBusy: Bool { controller != nil || recorder != nil }
    var isRecording: Bool { recorder != nil }
    public var isPreparingCapture: Bool { controller != nil }

    var onOpenSettings: (() -> Void)?
    private let environment: RecordingEnvironment
    private let overlayPool: CaptureOverlayPool<OverlayWindow>
    private var controller: CaptureController?
    private var recorder: AnyObject?
    /// A recorder whose capture has ended while its movie is processed. It does not block other modes.
    private var processingRecorder: AnyObject?
    private var generation: UInt64 = 0
    /// Changes only when the plugin cancels all work. A finished recording must not depend on `generation`.
    private(set) var sessionToken: UInt64 = 0
    private var holdsCaptureGate = false
    private var occupiesCapture: Bool { controller != nil || recorder != nil }

    public init(environment: RecordingEnvironment) {
        self.environment = environment
        overlayPool = CaptureOverlayPool { OverlayWindow(screen: $0, environment: environment) }
    }

    public func prepareCaptureSurfaces() { overlayPool.prepare() }

    public func refreshDisplayTopology() {
        controller?.dismiss()
        if #available(macOS 15, *), let recorder = recorder as? Recorder { recorder.displayTopologyChanged() }
        overlayPool.prepare()
    }

    public func capture(entry: CaptureEntry) {
        if !holdsCaptureGate {
            guard acquireCaptureGate() else {
                report(environment.string("capture.otherSession", "已有截图或录屏正在进行"))
                return
            }
        }
        if #available(macOS 15, *), let recorder = recorder as? Recorder { recorder.stop(); return }
        if let controller { controller.focus(); return }
        guard !isBusy else {
            releaseCaptureGateIfIdle()
            return
        }
        generation &+= 1
        let requestGeneration = generation
        let controller = CaptureController(environment: environment, pool: overlayPool)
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
        controller.onOpenSettings = { [weak self] in self?.onOpenSettings?() }
        controller.onRecord = { [weak self] request in
            guard let self, generation == requestGeneration else { return }
            startRecording(request)
        }
        onStateChange?()
        controller.start()
    }

    public func cancel() {
        generation &+= 1
        sessionToken &+= 1
        controller?.onFinish = nil
        controller?.dismiss()
        controller = nil
        if #available(macOS 15, *) {
            (recorder as? Recorder)?.cancel()
            (processingRecorder as? Recorder)?.cancel()
        }
        environment.closeAll()
        overlayPool.release()
        releaseCaptureGateIfIdle()
        onStateChange?()
    }

    private func startRecording(_ request: RecordingRequest) {
        guard acquireCaptureGate() else {
            report(environment.string("capture.otherSession", "已有截图或录屏正在进行"))
            return
        }
        guard #available(macOS 15, *) else {
            report(environment.string("record.requiresNewerSystem", "录屏需要 macOS 15 或更高版本"))
            releaseCaptureGateIfIdle()
            return
        }
        guard processingRecorder == nil else {
            report(environment.string("record.processingBusyMovie", "正在处理录屏，请稍后再录制"))
            releaseCaptureGateIfIdle()
            return
        }
        let requestSession = sessionToken
        let session: Recorder
        do { session = try Recorder(request: request, environment: environment) }
        catch {
            report(environment.recordingErrorDescription(error))
            releaseCaptureGateIfIdle()
            return
        }
        recorder = session
        session.onProcessing = { [weak self, weak session] in
            guard let self, let session, recorder === session else { return }
            recorder = nil
            processingRecorder = session
            releaseCaptureGateIfIdle()
            onStateChange?()
        }
        session.onFinish = { [weak self, weak session] result in
            guard let self, let session else { return }
            if recorder === session { recorder = nil }
            else if processingRecorder === session { processingRecorder = nil }
            else { return }
            releaseCaptureGateIfIdle()
            onStateChange?()
            recordingFinished(result, session: requestSession)
        }
        onStateChange?()
        session.start()
    }

    /// Reports a finished recording unless the plugin cancelled its session.
    func recordingFinished(_ result: Result<URL, Error>, session: UInt64) {
        guard session == sessionToken else { return }
        switch result {
        case .success(let url):
            let folderName = FileManager.default.displayName(atPath: url.deletingLastPathComponent().path)
            environment.showRecordingSaved(url, message: environment.format("record.saved", "录屏已保存到「%@」", folderName))
        case .failure(let error as RecordingInterruptedError):
            let message = environment.format("record.interrupted", "录屏已中断，已保留录像：%@", error.original.lastPathComponent)
                + "\n" + environment.recordingErrorDescription(error.cause)
            onError?(message)
            environment.showRecordingSaved(error.original, message: message)
        case .failure(let error as RecordingProcessingError):
            let name = error.original.lastPathComponent
            environment.showRecordingSaved(error.original, message: error.cause is CancellationError
                ? environment.format("record.processingCancelled", "已保留原始录像：%@", name)
                : environment.format("record.processingFailedMovie", "录屏处理失败，已保留原始录像：%@", name))
        case .failure(let error):
            guard !(error is CancellationError) else { return }
            let message: String
            switch error {
            case is RecordingError:
                message = environment.string("record.unsupportedResolution", "当前区域超出硬件编码能力，请缩小录制范围")
            case is RecordingZoomError:
                message = environment.string("record.pointerMonitorUnavailable", "无法读取鼠标操作，请重试或关闭自动缩放")
            default:
                message = environment.recordingErrorDescription(error)
            }
            report(environment.format("record.failed", "录屏失败：%@", message))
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
