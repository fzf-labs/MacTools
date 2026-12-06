import AppKit

struct WindowSnapDragState {
    private struct Sample {
        let windowFrame: CGRect
        let visibleFrame: CGRect
        let result: WindowSnapResult
    }

    let referenceInsets: NSEdgeInsets
    private var sample: Sample?

    init(referenceInsets: NSEdgeInsets = NSEdgeInsets()) {
        self.referenceInsets = referenceInsets
    }

    mutating func resolve(windowFrame: CGRect, visibleFrame: CGRect) -> WindowSnapResult {
        let previous = sample?.visibleFrame == visibleFrame ? sample : nil
        if let previous, previous.windowFrame == windowFrame { return previous.result }
        let unchangedSize = previous?.windowFrame.size == windowFrame.size
        let result = WindowSnapGeometry.calculate(
            proposedFrame: windowFrame,
            contentSize: windowFrame.size,
            visibleFrame: visibleFrame,
            referenceInsets: referenceInsets,
            currentlySnappingX: previous?.result.isSnappingX ?? false,
            currentlySnappingY: previous?.result.isSnappingY ?? false,
            previousResult: unchangedSize ? previous?.result : nil
        )
        sample = Sample(windowFrame: windowFrame, visibleFrame: visibleFrame, result: result)
        return result
    }

    mutating func reset() { sample = nil }
}

struct WindowSnapDragRelease {
    private var releasedPollCount = 0

    mutating func observe(buttons: Int, elapsed: Duration) -> Bool {
        if buttons & 1 != 0 {
            releasedPollCount = 0
            return false
        }
        // AppKit can briefly report a released button during the Window Server handoff.
        guard elapsed >= .milliseconds(120) else { return false }
        releasedPollCount += 1
        return releasedPollCount >= 2
    }
}
