import AppKit
import MacToolsPluginKit
import QuartzCore

/// Selection chrome is composited independently of the CPU-drawn annotation canvas.
@MainActor
final class CaptureSelectionChrome {
    let root = CALayer()
    let shadow = CALayer()
    let outer = CAShapeLayer()
    let inner = CAShapeLayer()
    private let outside = CAShapeLayer()
    private var handles: CALayer?
    private struct Geometry: Equatable {
        let bounds: CGRect
        let rect: CGRect
        let radius: CGFloat
        let shadowSize: CGFloat
        let scale: CGFloat
        let showsHandles: Bool
    }
    private var geometry: Geometry?

    init(parent: CALayer) {
        root.addSublayer(shadow)
        root.addSublayer(outer)
        root.addSublayer(inner)
        shadow.mask = outside
        outside.fillRule = .evenOdd
        outside.fillColor = NSColor.black.cgColor
        for line in [outer, inner] {
            line.fillColor = nil
            line.lineWidth = 1
        }
        root.isHidden = true
        parent.addSublayer(root)
    }

    func update(bounds: CGRect, selection: CGRect?, radius: CGFloat, shadowSize: CGFloat,
                shadowColor: NSColor, scale: CGFloat, showsHandles: Bool = false) {
        guard let rect = selection, !rect.isEmpty else { clear(); return }
        let next = Geometry(bounds: bounds, rect: rect, radius: radius, shadowSize: shadowSize, scale: scale,
                            showsHandles: showsHandles)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        root.isHidden = false
        outer.strokeColor = NSColor.black.withAlphaComponent(0.35).cgColor
        inner.strokeColor = NSColor.controlAccentColor.cgColor
        shadow.shadowColor = shadowColor.cgColor
        guard next != geometry else { return }
        geometry = next
        root.frame = bounds
        for layer in [shadow, outside, outer, inner] {
            layer.frame = bounds
            layer.contentsScale = scale
        }
        outer.path = CGPath(roundedRect: rect.insetBy(dx: -1.5, dy: -1.5),
                            cornerWidth: radius + 1.5, cornerHeight: radius + 1.5, transform: nil)
        inner.path = CGPath(roundedRect: rect.insetBy(dx: -0.5, dy: -0.5),
                            cornerWidth: radius + 0.5, cornerHeight: radius + 0.5, transform: nil)
        shadow.isHidden = shadowSize == 0
        shadow.shadowOpacity = 0.5
        shadow.shadowRadius = shadowSize
        shadow.shadowOffset = CGSize(width: 0, height: -(shadowSize / 3).rounded())
        let shape = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        shadow.shadowPath = shape
        let mask = CGMutablePath()
        mask.addRect(bounds)
        mask.addPath(shape)
        outside.path = mask
        layoutHandles(around: rect, visible: showsHandles)
    }

    private func layoutHandles(around rect: CGRect, visible: Bool) {
        guard visible else { handles?.isHidden = true; return }
        let layer = handles ?? makeHandles()
        layer.isHidden = false
        layer.frame = root.bounds
        for (handle, point) in zip(layer.sublayers ?? [], CaptureSelectionHandles.points(for: rect)) {
            handle.position = point
        }
    }

    private func makeHandles() -> CALayer {
        let layer = CALayer()
        let bounds = CGRect(x: 0, y: 0, width: 10, height: 10)
        let dotPath = CGPath(ellipseIn: bounds, transform: nil)
        let strokeColor = NSColor.black.withAlphaComponent(0.25).cgColor
        for _ in CaptureSelectionHandles.points(for: .zero) {
            let dot = CAShapeLayer()
            dot.bounds = bounds
            dot.path = dotPath
            dot.fillColor = NSColor.white.cgColor
            dot.strokeColor = strokeColor
            dot.lineWidth = 0.5
            dot.shadowColor = NSColor.black.cgColor
            dot.shadowOpacity = 0.4
            dot.shadowRadius = 3
            dot.shadowOffset = CGSize(width: 0, height: -1)
            layer.addSublayer(dot)
        }
        root.addSublayer(layer)
        handles = layer
        return layer
    }

    func clear() {
        guard geometry != nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.isHidden = true
        geometry = nil
        outer.path = nil
        inner.path = nil
        shadow.shadowPath = nil
        outside.path = nil
        handles?.isHidden = true
        CATransaction.commit()
    }
}

/// A small retained badge avoids redrawing the selected image area for a size change.
@MainActor
final class CaptureSizeBadge: NSView {
    private var sizeFormat = ""
    private var radiusFormat = ""
    private var shadowFormat = ""
    private var label = NSAttributedString(string: "")
    private struct Measurement: Equatable {
        let width: Int
        let height: Int
        let radius: Int
        let shadow: Int
    }
    private var measurement: Measurement?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func prepare(sizeFormat: String, radiusFormat: String = "", shadowFormat: String = "") {
        self.sizeFormat = sizeFormat
        self.radiusFormat = radiusFormat
        self.shadowFormat = shadowFormat
        measurement = nil
    }

    func update(selection: NSRect?, radius: CGFloat = 0, shadowSize: CGFloat = 0, in bounds: NSRect) {
        guard let rect = selection, !rect.isEmpty else { isHidden = true; return }
        let next = Measurement(width: Int(rect.width), height: Int(rect.height),
                               radius: Int(radius), shadow: Int(shadowSize))
        if measurement != next {
            measurement = next
            let suffix = (radius > 0 ? String(format: radiusFormat, next.radius) : "")
                + (shadowSize > 0 ? String(format: shadowFormat, next.shadow) : "")
            label = NSAttributedString(string: String(format: sizeFormat, next.width, next.height, suffix),
                                       attributes: [.font: PluginTypography.value.nsFont,
                                                    .foregroundColor: NSColor.white])
            let size = label.size()
            setFrameSize(NSSize(width: size.width + 20, height: size.height + 8))
            needsDisplay = true
        }
        var origin = NSPoint(x: rect.minX, y: rect.maxY + 6)
        if origin.y + frame.height > bounds.maxY {
            origin = NSPoint(x: rect.minX + 6, y: rect.maxY - 6 - frame.height)
        }
        if origin != frame.origin { setFrameOrigin(origin) }
        isHidden = false
    }

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.current?.cgContext.clear(dirtyRect)
        NSColor(white: 0.08, alpha: 0.85).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
        label.draw(at: NSPoint(x: 10, y: 4))
    }
}
