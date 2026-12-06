import AppKit
import MacToolsPluginKit

/// Shared native presentation for capture confirmation and active-session controls.
@MainActor
enum CaptureActionBar {
    static let insets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)

    static func configure(_ button: NSButton, isPrimary: Bool = false) {
        button.bezelStyle = .rounded
        button.controlSize = .regular
        button.font = (isPrimary ? PluginTypography.sectionTitle : .body).nsFont
        if #available(macOS 26.0, *) {
            button.borderShape = .capsule
        }
    }

    static func make(_ views: [NSView], blending: NSVisualEffectView.BlendingMode = .withinWindow) -> NSView {
        let body = content(views)
        return Glass.wrap(body, radius: body.fittingSize.height / 2, blending: blending)
    }

    static func content(_ views: [NSView]) -> NSView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8

        let container = NSView()
        container.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: insets.left),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -insets.right),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: insets.top),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -insets.bottom),
        ])
        return container
    }
}

/// The overlay places these controls by frame. Keep inactive glass surfaces
/// out of its hierarchy so AppKit has no backing surface to composite.
@MainActor
enum CaptureDock {
    static func place(_ view: NSView, at frame: NSRect, in overlay: NSView) {
        view.frame = frame
        if view.superview !== overlay { overlay.addSubview(view) }
        view.layoutSubtreeIfNeeded()
    }

    static func hide(_ view: NSView?) {
        view?.isHidden = true
        view?.removeFromSuperview()
    }
}

@MainActor
final class CaptureDockDragHandle: NSView {
    var color: NSColor = .tertiaryLabelColor
    var onDrag: ((NSSize) -> Void)?
    private var last: NSPoint?

    override var intrinsicContentSize: NSSize { NSSize(width: 18, height: 28) }

    override func draw(_ dirtyRect: NSRect) {
        NSAttributedString(string: "⋮⋮", attributes: [
            .font: NSFont.systemFont(ofSize: 14, weight: .bold), .foregroundColor: color,
        ]).draw(at: NSPoint(x: 2, y: 5))
    }

    override func mouseDown(with event: NSEvent) { last = event.locationInWindow }

    override func mouseDragged(with event: NSEvent) {
        guard let last else { return }
        let p = event.locationInWindow
        self.last = p
        onDrag?(NSSize(width: p.x - last.x, height: p.y - last.y))
    }

    override func mouseUp(with event: NSEvent) { last = nil }
}
