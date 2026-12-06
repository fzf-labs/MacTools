import AppKit

@MainActor
protocol CaptureOverlaySurface: AnyObject {
    var isOnActiveSpace: Bool { get }
    func dismiss()
    func close()
}

extension OverlayWindow: CaptureOverlaySurface {}

/// Owns one hidden, reusable native surface per display. Idle surfaces retain no captured pixels.
@MainActor
final class CaptureOverlayPool<Surface: CaptureOverlaySurface> {
    struct Screen {
        let id: CGDirectDisplayID
        let makeWindow: () -> Surface
    }

    private let snapshot: () -> (displays: [CaptureDisplay], screens: [Screen])
    private var windows: [CGDirectDisplayID: Surface] = [:]
    private var topology: [CaptureDisplay] = []

    init(snapshot: @escaping () -> (displays: [CaptureDisplay], screens: [Screen])) {
        self.snapshot = snapshot
    }

    convenience init(makeWindow: @escaping (NSScreen) -> Surface) {
        self.init {
            let displays = CaptureDisplay.current()
            let screens = NSScreen.screens.compactMap { screen -> Screen? in
                guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
                return Screen(id: id.uint32Value, makeWindow: { makeWindow(screen) })
            }
            return (displays, screens)
        }
    }

    func prepare() {
        let current = snapshot()
        if topology != current.displays {
            release()
            topology = current.displays
        }
        for screen in current.screens {
            // Geometry can stay the same when a hidden panel gets stuck in an inactive Space.
            if let window = windows[screen.id] {
                guard !window.isOnActiveSpace else { continue }
                window.dismiss()
                window.close()
            }
            windows[screen.id] = screen.makeWindow()
        }
    }

    func window(for display: CaptureDisplay) -> Surface? { windows[display.id] }

    func release() {
        for window in windows.values { window.dismiss(); window.close() }
        windows.removeAll()
        topology.removeAll()
    }
}
