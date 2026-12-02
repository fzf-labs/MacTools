import AppKit

/// Chooses a screen and frame for a panel that should appear where the user is working.
public enum PluginWindowPlacement {
    public enum Anchor: Equatable, Sendable {
        /// Upper-right corner, inset from the visible frame.
        case topTrailing(CGFloat)
        /// Horizontally centered, inset from the top of the visible frame.
        case topCenter(CGFloat)
        case center
        /// Horizontally centered, inset from the bottom of the visible frame.
        case bottomCenter(CGFloat)
        /// Centered under a status-item rectangle, then kept inside the visible frame.
        case belowAnchor(CGRect, gap: CGFloat, margin: CGFloat)
    }

    /// Places `size` on `visibleFrame`.
    ///
    /// A remembered frame that intersects `screenFrame` stays there and is clamped into
    /// `visibleFrame`, keeping its top-right corner when the size changes. A frame remembered
    /// on another display is ignored so the window can open at `anchor` on this display.
    public static func presentationFrame(
        remembered: CGRect?,
        size: CGSize,
        screenFrame: CGRect,
        visibleFrame: CGRect,
        anchor: Anchor
    ) -> CGRect {
        let fitted = fittedSize(size, in: visibleFrame)
        let proposed: CGRect
        if let remembered, screenFrame.intersects(remembered) {
            proposed = CGRect(
                x: remembered.maxX - fitted.width,
                y: remembered.maxY - fitted.height,
                width: fitted.width,
                height: fitted.height
            )
        } else {
            proposed = CGRect(
                origin: origin(for: fitted, in: visibleFrame, anchor: anchor),
                size: fitted
            )
        }
        return clamped(proposed, in: clampBounds(visibleFrame, size: fitted, anchor: anchor))
    }

    @MainActor
    public static func frame(
        size: CGSize,
        anchor: Anchor,
        remembered: CGRect? = nil,
        on screen: NSScreen
    ) -> CGRect {
        presentationFrame(
            remembered: remembered,
            size: size,
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame,
            anchor: anchor
        )
    }

    /// The display under the pointer, or the key window's screen when the pointer is off every display.
    @MainActor
    public static func screenUnderPointer() -> NSScreen? {
        screenUnderPointer(screens: NSScreen.screens, pointer: NSEvent.mouseLocation)
    }

    @MainActor
    public static func screenUnderPointer(screens: [NSScreen], pointer: CGPoint) -> NSScreen? {
        screens.first { $0.frame.contains(pointer) }
            ?? NSScreen.main
            ?? screens.first
    }

    /// The display with the largest overlap of `rect`.
    @MainActor
    public static func screen(intersecting rect: CGRect) -> NSScreen? {
        screen(intersecting: rect, screens: NSScreen.screens)
    }

    @MainActor
    public static func screen(intersecting rect: CGRect, screens: [NSScreen]) -> NSScreen? {
        var bestScreen: NSScreen?
        var bestArea: CGFloat = 0
        for screen in screens {
            let overlap = screen.frame.intersection(rect)
            guard !overlap.isNull else { continue }
            let area = overlap.width * overlap.height
            guard area > bestArea else { continue }
            bestArea = area
            bestScreen = screen
        }
        return bestScreen
    }

    @MainActor
    public static func displayID(of screen: NSScreen) -> UInt32? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    private static func fittedSize(_ size: CGSize, in visibleFrame: CGRect) -> CGSize {
        guard visibleFrame.width > 0, visibleFrame.height > 0 else { return size }
        return CGSize(
            width: min(size.width, visibleFrame.width),
            height: min(size.height, visibleFrame.height)
        )
    }

    private static func origin(for size: CGSize, in visibleFrame: CGRect, anchor: Anchor) -> CGPoint {
        switch anchor {
        case let .topTrailing(padding):
            CGPoint(
                x: visibleFrame.maxX - size.width - padding,
                y: visibleFrame.maxY - size.height - padding
            )
        case let .topCenter(inset):
            CGPoint(
                x: visibleFrame.midX - size.width / 2,
                y: visibleFrame.maxY - size.height - inset
            )
        case .center:
            CGPoint(
                x: visibleFrame.midX - size.width / 2,
                y: visibleFrame.midY - size.height / 2
            )
        case let .bottomCenter(inset):
            CGPoint(
                x: visibleFrame.midX - size.width / 2,
                y: visibleFrame.minY + inset
            )
        case let .belowAnchor(anchorRect, gap, _):
            CGPoint(
                x: anchorRect.midX - size.width / 2,
                y: anchorRect.minY - size.height - gap
            )
        }
    }

    private static func clampBounds(_ visibleFrame: CGRect, size: CGSize, anchor: Anchor) -> CGRect {
        guard case let .belowAnchor(_, _, margin) = anchor, margin > 0 else { return visibleFrame }
        let inset = visibleFrame.insetBy(dx: margin, dy: margin)
        guard inset.width >= size.width, inset.height >= size.height else { return visibleFrame }
        return inset
    }

    private static func clamped(_ frame: CGRect, in bounds: CGRect) -> CGRect {
        guard bounds.width > 0, bounds.height > 0 else { return frame }
        let size = CGSize(
            width: min(frame.width, bounds.width),
            height: min(frame.height, bounds.height)
        )
        return CGRect(
            x: min(max(frame.minX, bounds.minX), bounds.maxX - size.width),
            y: min(max(frame.minY, bounds.minY), bounds.maxY - size.height),
            width: size.width,
            height: size.height
        )
    }
}
