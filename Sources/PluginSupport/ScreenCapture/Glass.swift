import AppKit

@MainActor
enum Glass {
    /// Uses native glass when available and a visual-effect fallback on older systems.
    static func wrap(_ content: NSView, radius: CGFloat, tint: NSColor? = nil,
                     blending: NSVisualEffectView.BlendingMode = .withinWindow) -> NSView {
        content.translatesAutoresizingMaskIntoConstraints = false
        if #available(macOS 26, *) {
            // Native glass manages its content edges. Let the caller place the
            // surface without pinning its previous frame during measurement.
            let glass = NSGlassEffectView()
            glass.translatesAutoresizingMaskIntoConstraints = false
            glass.cornerRadius = radius
            glass.style = .regular
            glass.tintColor = tint
            glass.contentView = content
            return glass
        }

        let effect = NSVisualEffectView()
        effect.translatesAutoresizingMaskIntoConstraints = false
        effect.material = .popover
        effect.blendingMode = blending
        effect.state = .active
        let diameter = radius * 2 + 1
        let mask = NSImage(size: NSSize(width: diameter, height: diameter), flipped: false) { rect in
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        mask.resizingMode = .stretch
        effect.maskImage = mask
        if let tint {
            let layer = NSView(frame: effect.bounds)
            layer.wantsLayer = true
            layer.layer?.backgroundColor = tint.withAlphaComponent(0.85).cgColor
            layer.autoresizingMask = [.width, .height]
            effect.addSubview(layer)
        }
        effect.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            content.topAnchor.constraint(equalTo: effect.topAnchor),
            content.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])
        return effect
    }

    static func container(_ content: NSView, spacing: CGFloat) -> NSView {
        guard #available(macOS 26, *) else { return content }
        let container = NSGlassEffectContainerView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.spacing = spacing
        content.translatesAutoresizingMaskIntoConstraints = false
        container.contentView = content
        return container
    }
}
