import AppKit

/// Owns one frame of the cursor stack for a visible capture session.
@MainActor
struct CaptureOverlayCursor {
    private var isPushed = false

    mutating func acquire(push: () -> Void = { NSCursor.crosshair.push() }) {
        guard !isPushed else { return }
        push()
        isPushed = true
    }

    mutating func release(pop: () -> Void = { NSCursor.pop() }) {
        guard isPushed else { return }
        pop()
        isPushed = false
    }
}
