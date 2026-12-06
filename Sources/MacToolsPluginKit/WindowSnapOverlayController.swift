import AppKit
import QuartzCore

final class WindowSnapOverlayView: NSView {
    private let halo = CAShapeLayer()
    private let accent = CAShapeLayer()
    private var renderedGuide: WindowSnapGuide?
    private var renderedFrame = CGRect.null

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureLayers()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureLayers()
    }

    private func configureLayers() {
        wantsLayer = true
        layer = CALayer()
        layer?.backgroundColor = NSColor.clear.cgColor
        autoresizingMask = [.width, .height]
        for guideLayer in [halo, accent] {
            guideLayer.fillColor = nil
            guideLayer.lineCap = .round
            layer?.addSublayer(guideLayer)
        }
    }

    func render(_ guide: WindowSnapGuide, in panelFrame: CGRect) {
        guard renderedGuide != guide || renderedFrame != panelFrame else { return }
        let wasHighlighted = renderedGuide?.isHighlighted == true
        renderedGuide = guide
        renderedFrame = panelFrame
        let path = CGMutablePath()
        path.move(to: localPoint(for: guide.start, panelFrame: panelFrame))
        path.addLine(to: localPoint(for: guide.end, panelFrame: panelFrame))

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        halo.frame = bounds
        halo.path = path
        halo.lineWidth = guide.isHighlighted ? 7 : 1
        halo.strokeColor = guide.isHighlighted
            ? NSColor.controlAccentColor.withAlphaComponent(0.24).cgColor
            : NSColor.clear.cgColor
        halo.lineDashPattern = guide.isHighlighted ? [3, 4] : nil

        accent.frame = bounds
        accent.path = path
        accent.lineWidth = guide.isHighlighted ? 2.5 : 1
        accent.lineDashPattern = guide.isHighlighted ? [3, 4] : [7, 6]
        accent.strokeColor = guide.isHighlighted
            ? NSColor.controlAccentColor.withAlphaComponent(0.96).cgColor
            : NSColor.separatorColor.withAlphaComponent(0.58).cgColor
        accent.shadowColor = guide.isHighlighted ? NSColor.controlAccentColor.cgColor : nil
        accent.shadowOpacity = guide.isHighlighted ? 0.5 : 0
        accent.shadowRadius = guide.isHighlighted ? 3 : 0
        accent.shadowOffset = .zero

        if guide.isHighlighted, !wasHighlighted {
            let emphasis = CABasicAnimation(keyPath: "opacity")
            emphasis.fromValue = 0.35
            emphasis.toValue = 1
            emphasis.duration = 0.14
            accent.add(emphasis, forKey: "snapEmphasis")
        }
    }

    func clear() {
        renderedGuide = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        halo.path = nil
        accent.path = nil
        accent.removeAllAnimations()
        CATransaction.commit()
    }

    private func localPoint(for point: CGPoint, panelFrame: CGRect) -> CGPoint {
        CGPoint(x: point.x - panelFrame.minX, y: point.y - panelFrame.minY)
    }
}

final class WindowSnapOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
public final class WindowSnapOverlayController {
    private struct GuidePanel {
        let window: WindowSnapOverlayPanel
        let frame: CGRect
    }

    private var panelsByGuideID: [String: GuidePanel] = [:]
    private var renderedGuides: [WindowSnapGuide] = []
    private var renderedScreenFrame = CGRect.null

    public init() {}

    public func showGuides(
        _ guides: [WindowSnapGuide],
        on screen: NSScreen,
        relativeTo window: NSWindow?
    ) {
        let screenFrame = screen.frame
        if renderedGuides == guides, renderedScreenFrame == screenFrame,
           guides.allSatisfy({ guide in
               guard let panel = panelsByGuideID[guide.id] else { return false }
               return panel.window.isVisible && panel.window.frame == panel.frame
           }) {
            return
        }
        renderedGuides = guides
        renderedScreenFrame = screenFrame
        let liveIDs = Set(guides.map(\.id))
        for id in Array(panelsByGuideID.keys) where !liveIDs.contains(id) {
            panelsByGuideID.removeValue(forKey: id)?.window.orderOut(nil)
        }

        for guide in guides {
            let panel = panelsByGuideID[guide.id]?.window ?? makeOverlayPanel()
            let frame = panelFrame(for: guide, on: screenFrame)
            panelsByGuideID[guide.id] = GuidePanel(window: panel, frame: frame)
            if panel.frame != frame {
                panel.setFrame(frame, display: true)
            }
            (panel.contentView as? WindowSnapOverlayView)?.render(guide, in: frame)

            // A small dedicated window avoids the compositing and coordinate-space failures
            // seen with a transparent full-screen overlay during AppKit's tracking loop.
            if !panel.isVisible {
                let restoration = PluginPresentationSafety.prepareForWindowOrdering(
                    panel,
                    restoringTextEditingIn: window
                )
                panel.orderFrontRegardless()
                restoration?.restore()
            }
        }
    }

    public func hide() {
        panelsByGuideID.values.forEach {
            $0.window.orderOut(nil)
            ($0.window.contentView as? WindowSnapOverlayView)?.clear()
        }
        renderedGuides = []
        renderedScreenFrame = .null
    }

    private func panelFrame(for guide: WindowSnapGuide, on screenFrame: CGRect) -> CGRect {
        let haloThickness: CGFloat = guide.isHighlighted ? 9 : 5
        let start = guide.start
        let end = guide.end

        let frame: CGRect
        switch guide.orientation {
        case .vertical:
            frame = CGRect(
                x: start.x - haloThickness / 2,
                y: min(start.y, end.y),
                width: haloThickness,
                height: max(1, abs(end.y - start.y))
            )
        case .horizontal:
            frame = CGRect(
                x: min(start.x, end.x),
                y: start.y - haloThickness / 2,
                width: max(1, abs(end.x - start.x)),
                height: haloThickness
            )
        }

        return frame.intersection(screenFrame)
    }

    private func makeOverlayPanel() -> WindowSnapOverlayPanel {
        let panel = WindowSnapOverlayPanel(
            contentRect: .zero,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isFloatingPanel = true
        // Setting isFloatingPanel can reset the level to .floating, so assign the higher
        // level afterward. The dragged command palette can otherwise cover this overlay
        // when AppKit raises it again during performDrag.
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let view = WindowSnapOverlayView(frame: panel.contentView?.bounds ?? .zero)
        panel.contentView = view
        return panel
    }
}
