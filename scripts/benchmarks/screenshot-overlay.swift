import AppKit
import MacToolsPluginKit
@testable import ScreenshotPlugin

@main
struct ScreenshotOverlayBenchmark {
    @MainActor
    static func main() {
        _ = NSApplication.shared
        let suite = "MacToolsScreenshotBenchmark-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let environment = ScreenshotEnvironment(context: PluginRuntimeContext(
            pluginID: "screenshot", storage: UserDefaultsPluginStorage(pluginID: "screenshot", userDefaults: defaults)
        ))
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 760)
        let context = CGContext(data: nil, width: Int(bounds.width), height: Int(bounds.height),
                                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(NSColor.white.cgColor)
        context.fill(bounds)
        let image = context.makeImage()!
        var setup: [Double] = []
        var moves: [Double] = []
        for trial in 0..<9 {
            let window = NSWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let started = ContinuousClock.now
            let overlay = OverlayView(frame: bounds, environment: environment)
            window.contentView = overlay
            defer { overlay.stop(); window.close() }
            overlay.prepare(frozen: image, windows: [], quick: false)
            overlay.layoutSubtreeIfNeeded()
            let setupTime = milliseconds(since: started)

            let cropOrigin = CGPoint(x: 100, y: 120)
            let cropCorner = CGPoint(x: 760, y: 560)
            overlay.mouseDown(with: event(.leftMouseDown, at: cropOrigin, window: window))
            overlay.mouseUp(with: event(.leftMouseUp, at: cropCorner, window: window))
            precondition(overlay.hasSelection)
            let modeBar = overlay.subviews.first { $0.identifier?.rawValue == "screenshot.modeBar" }!
            let originalFrame = modeBar.frame
            let midpoint = CGPoint(x: 350, y: 340)
            let samples = (1...200).map {
                event(.leftMouseDragged, at: CGPoint(x: 350 + $0 % 140, y: 340 + $0 % 120), window: window)
            }
            overlay.mouseDown(with: event(.leftMouseDown, at: midpoint, window: window))
            let moveStarted = ContinuousClock.now
            for sample in samples { overlay.mouseDragged(with: sample) }
            let moveTime = milliseconds(since: moveStarted)
            overlay.mouseUp(with: event(.leftMouseUp, at: samples.last!.locationInWindow, window: window))
            precondition(overlay.hasSelection && !originalFrame.isEmpty && modeBar.frame == originalFrame)
            if trial > 1 {
                setup.append(setupTime)
                moves.append(moveTime)
            }
        }
        print(String(format: "overlay setup %.3f ms, 200 crop drag events %.3f ms",
                     setup.sorted()[3], moves.sorted()[3]))
    }

    @MainActor
    private static func event(_ type: NSEvent.EventType, at point: CGPoint, window: NSWindow) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                           windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                           clickCount: 1, pressure: 0)!
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Double {
        let elapsed = start.duration(to: .now).components
        return Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1e15
    }
}
