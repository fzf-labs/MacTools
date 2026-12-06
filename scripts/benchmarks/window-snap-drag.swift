import AppKit
@testable import MacToolsPluginKit

@main
struct WindowSnapDragBenchmark {
    static func main() {
        let display = CGRect(x: -1_440, y: 24, width: 1_440, height: 850)
        let frame = CGRect(x: -932, y: 282, width: 432, height: 336)
        run("Repeated sample", visibleFrame: display) { _ in frame }
        run("Moving frame", visibleFrame: display) {
            frame.offsetBy(dx: CGFloat($0 % 31) - 15, dy: CGFloat($0 % 23) - 11)
        }
    }

    private static func run(_ name: String, visibleFrame: CGRect, frame: (Int) -> CGRect) {
        #if LEGACY_WINDOW_SNAP
        var snappingX = false
        var snappingY = false
        #else
        var drag = WindowSnapDragState()
        #endif
        var checksum = 0.0
        let start = DispatchTime.now().uptimeNanoseconds
        for index in 0..<500_000 {
            let windowFrame = frame(index)
            #if LEGACY_WINDOW_SNAP
            let result = WindowSnapGeometry.calculate(
                proposedFrame: windowFrame, contentSize: windowFrame.size, visibleFrame: visibleFrame,
                currentlySnappingX: snappingX, currentlySnappingY: snappingY
            )
            snappingX = result.isSnappingX
            snappingY = result.isSnappingY
            #else
            let result = drag.resolve(windowFrame: windowFrame, visibleFrame: visibleFrame)
            #endif
            checksum += result.snappedFrame.minX + result.snappedFrame.minY
        }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        print(String(format: "%@: %.3f ms, checksum %.0f", name, elapsed, checksum))
    }
}
