import AppKit
import ScreenCaptureKit

struct RecordingWindowSelection: Sendable {
    let rect: CGRect
    let windowID: CGWindowID
    let processID: pid_t
}

enum RecordingClarity: String, Equatable, Sendable {
    case standard
    case high
    case native
}

enum RecordingBackground: String, Equatable, Sendable {
    case white
    case black
}

struct RecordingCaptureOptions: Equatable, Sendable {
    var clarity: RecordingClarity = .high
    var frameRate = 60
    var showsCursor = true
    var background: RecordingBackground = .white

    /// Output pixels for one capture. High caps the long edge at 2560; standard uses half; native keeps the source.
    static func pixelSize(nativeWidth: CGFloat, nativeHeight: CGFloat, clarity: RecordingClarity) -> (width: Int, height: Int) {
        let longest = max(nativeWidth, nativeHeight, 1)
        let factor: CGFloat
        switch clarity {
        case .native: factor = 1
        case .standard: factor = 0.5
        case .high: factor = min(1, 2560 / longest)
        }
        return (even(nativeWidth * factor), even(nativeHeight * factor))
    }

    private static func even(_ value: CGFloat) -> Int {
        guard value.isFinite else { return 2 }
        let whole = Int(value.rounded())
        return max(2, whole - whole % 2)
    }
}

struct RecordingRequest: Equatable, Sendable {
    let target: RecordingTarget
    var autoZoom = false
    var options = RecordingCaptureOptions()
}

enum RecordingRequestError: Error {
    case targetUnavailable
}

enum RecordingTarget: Equatable, Sendable {
    case region(CaptureRegion)
    case display(CaptureDisplay)
    case window(id: CGWindowID, processID: pid_t, display: CaptureDisplay)
    case application(processID: pid_t, bundleID: String, display: CaptureDisplay)

    var display: CaptureDisplay {
        switch self {
        case .region(let region): region.display
        case .display(let display), .window(_, _, let display), .application(_, _, let display): display
        }
    }

    var supportsAutoZoom: Bool {
        switch self { case .region, .display: true; case .window, .application: false }
    }

    @MainActor
    func controlRegion() throws -> CaptureRegion {
        if case .region(let region) = self { return region }
        return try CaptureRegion(selection: CGRect(origin: .zero, size: display.frame.size), display: display)
    }
}

@MainActor
struct PreparedRecordingTarget {
    let filter: SCContentFilter
    let configuration: SCStreamConfiguration
    let processID: pid_t?
    let windowID: CGWindowID?

    static func prepare(_ request: RecordingRequest, controls: CaptureControls) async throws -> Self {
        let region = try request.target.controlRegion()
        try region.validate()
        controls.prepare()
        let content = try await CaptureSessionPreparation.content()
        try Task.checkCancellation()
        try region.validate()
        guard let display = content.displays.first(where: { $0.displayID == region.display.id }) else {
            throw CaptureFailure.displayChanged
        }
        let excludedIDs = try controls.windowIDs(available: Set(content.windows.map(\.windowID)))
        let excluded = content.windows.filter { excludedIDs.contains($0.windowID) }
        let configuration = CaptureSessionPreparation.configuration(
            region: region, framesPerSecond: request.options.frameRate, showsCursor: request.options.showsCursor)
        let filter: SCContentFilter
        var processID: pid_t?
        var windowID: CGWindowID?
        switch request.target {
        case .region, .display:
            filter = SCContentFilter(display: display, excludingWindows: excluded)
            applyOutputSize(nativeWidth: CGFloat(region.width), nativeHeight: CGFloat(region.height),
                            clarity: request.options.clarity, to: configuration)
        case .window(let id, let pid, _):
            guard pid != ProcessInfo.processInfo.processIdentifier,
                  let window = content.windows.first(where: { $0.windowID == id && $0.owningApplication?.processID == pid })
            else { throw RecordingRequestError.targetUnavailable }
            filter = SCContentFilter(desktopIndependentWindow: window)
            let size = filter.contentRect.size
            let scale = CGFloat(filter.pointPixelScale)
            let pixelWidth = size.width * scale, pixelHeight = size.height * scale
            guard pixelWidth.isFinite, pixelHeight.isFinite, scale.isFinite, scale > 0,
                  pixelWidth > 0, pixelHeight > 0,
                  pixelWidth <= CGFloat(Int32.max - 1), pixelHeight <= CGFloat(Int32.max - 1)
            else { throw RecordingRequestError.targetUnavailable }
            configuration.sourceRect = .zero
            applyOutputSize(nativeWidth: pixelWidth, nativeHeight: pixelHeight, clarity: request.options.clarity, to: configuration)
            applyBackground(request.options.background, to: configuration)
            processID = pid
            windowID = id
        case .application(let pid, let bundleID, _):
            guard pid != ProcessInfo.processInfo.processIdentifier,
                  let app = content.applications.first(where: { $0.processID == pid && $0.bundleIdentifier == bundleID }),
                  content.windows.contains(where: { $0.owningApplication?.processID == pid && $0.frame.intersects(CGDisplayBounds(display.displayID)) })
            else { throw RecordingRequestError.targetUnavailable }
            // Exceptions invert application membership. Never pass our controls here.
            filter = SCContentFilter(display: display, including: [app], exceptingWindows: [])
            applyOutputSize(nativeWidth: CGFloat(region.width), nativeHeight: CGFloat(region.height),
                            clarity: request.options.clarity, to: configuration)
            applyBackground(request.options.background, to: configuration)
            processID = pid
        }
        configuration.capturesAudio = false
        if #available(macOS 15, *) { configuration.captureMicrophone = false }
        configuration.queueDepth = 5
        return Self(filter: filter, configuration: configuration, processID: processID, windowID: windowID)
    }

    private static func applyOutputSize(nativeWidth: CGFloat, nativeHeight: CGFloat, clarity: RecordingClarity, to configuration: SCStreamConfiguration) {
        let native = RecordingCaptureOptions.pixelSize(nativeWidth: nativeWidth, nativeHeight: nativeHeight, clarity: .native)
        let output = RecordingCaptureOptions.pixelSize(nativeWidth: nativeWidth, nativeHeight: nativeHeight, clarity: clarity)
        configuration.width = output.width
        configuration.height = output.height
        guard output != native else { return }
        configuration.scalesToFit = true
        configuration.preservesAspectRatio = true
    }

    /// White matches the opaque window fill. Black uses the stream background so transparent pixels stay dark.
    /// The stream property does not retain its color, so these static colors stay alive for the recording.
    private static let whiteBackground = CGColor(gray: 1, alpha: 1)
    private static let blackBackground = CGColor(gray: 0, alpha: 1)

    private static func applyBackground(_ background: RecordingBackground, to configuration: SCStreamConfiguration) {
        switch background {
        case .white:
            configuration.backgroundColor = whiteBackground
            configuration.shouldBeOpaque = true
        case .black:
            configuration.backgroundColor = blackBackground
            configuration.shouldBeOpaque = false
        }
    }
}
