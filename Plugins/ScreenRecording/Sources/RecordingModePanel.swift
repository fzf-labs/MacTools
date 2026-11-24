import AppKit
import MacToolsPluginKit

/// Compact chooser shown before any frozen desktop. Picking a target starts that selection.
@MainActor
final class RecordingModePanel: NSPanel {
    var onChoose: ((RecordingControlsView.TargetKind) -> Void)?
    var onCancel: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    let displayID: CGDirectDisplayID
    private(set) var committed = false

    private let bar: RecordingModeBar

    init(environment: RecordingEnvironment, screen: NSScreen) {
        displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
            ?? CGMainDisplayID()
        bar = RecordingModeBar(environment: environment)
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        // A utility animation leaves a rectangular shadow in the rounded corners until the next click.
        animationBehavior = .none
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        sharingType = .none
        level = .statusBar

        let glass = Glass.wrap(bar, radius: RecordingModeMetrics.radius, blending: .behindWindow)
        glass.clipsToBounds = true
        let clip = RoundedClipView(radius: RecordingModeMetrics.radius)
        glass.translatesAutoresizingMaskIntoConstraints = false
        clip.addSubview(glass)
        NSLayoutConstraint.activate([
            glass.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
            glass.topAnchor.constraint(equalTo: clip.topAnchor),
            glass.bottomAnchor.constraint(equalTo: clip.bottomAnchor),
        ])
        contentView = clip
        hasShadow = false
        bar.widthAnchor.constraint(equalToConstant: bar.intrinsicContentSize.width).isActive = true
        bar.heightAnchor.constraint(equalToConstant: bar.intrinsicContentSize.height).isActive = true
        wireActions()
        clip.layoutSubtreeIfNeeded()
        var size = clip.fittingSize
        if size.width < 200 || size.height < 40 { size = bar.intrinsicContentSize }
        let visible = screen.visibleFrame
        let origin = NSPoint(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2)
        setFrame(NSRect(origin: origin, size: size), display: false)
        settleShape()
    }

    /// Clicking the panel makes it key, and AppKit turns the rectangular shadow back on.
    override var hasShadow: Bool {
        get { super.hasShadow }
        set { super.hasShadow = false }
    }

    override func orderFrontRegardless() {
        settleShape()
        super.orderFrontRegardless()
        settleShape()
        DispatchQueue.main.async { [weak self] in
            self?.contentView?.displayIfNeeded()
            self?.settleShape()
        }
    }

    /// The first composite can keep a rectangular shadow in the transparent corners. Clear it before the bar is seen.
    private func settleShape() {
        hasShadow = false
        contentView?.layoutSubtreeIfNeeded()
        if isVisible { displayIfNeeded() }
        invalidateShadow()
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func becomeKey() {
        super.becomeKey()
        makeFirstResponder(bar)
        settleShape()
    }

    override func sendEvent(_ event: NSEvent) {
        super.sendEvent(event)
        guard event.type == .leftMouseDown || event.type == .leftMouseUp else { return }
        settleShape()
        DispatchQueue.main.async { [weak self] in self?.settleShape() }
    }

    override func keyDown(with event: NSEvent) {
        if committed || !bar.handleKey(event) { super.keyDown(with: event) }
    }

    override func cancelOperation(_ sender: Any?) {
        guard !committed else { return }
        onCancel?()
    }

    func commit() { committed = true }

    private func wireActions() {
        bar.onClose = { [weak self] in self?.closeChooser() }
        bar.onChoose = { [weak self] kind in self?.choose(kind) }
        bar.onOpenSettings = { [weak self] in self?.openSettings() }
    }

    private func choose(_ kind: RecordingControlsView.TargetKind) {
        guard !committed else { return }
        committed = true
        onChoose?(kind)
    }

    private func openSettings() {
        guard !committed else { return }
        committed = true
        onOpenSettings?()
    }

    private func closeChooser() {
        guard !committed else { return }
        onCancel?()
    }
}

/// Keeps the glass inside the rounded shape so a click cannot reveal a square shadow in the corners.
@MainActor
private final class RoundedClipView: NSView {
    private let radius: CGFloat

    init(radius: CGFloat) {
        self.radius = radius
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = nil
        layer?.masksToBounds = true
        layer?.cornerRadius = radius
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        layer?.cornerRadius = radius
        layer?.masksToBounds = true
    }
}

private enum RecordingModeMetrics {
    static let radius: CGFloat = 26
    static let inset = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
    static let close: CGFloat = 34
    static let closeSymbol: CGFloat = 15
    static let itemWidth: CGFloat = 102
    static let contentHeight: CGFloat = 108
    static let icon: CGFloat = 32
    static let titleHeight: CGFloat = 38
    static let iconTitleGap: CGFloat = 8
    static let dividerInset: CGFloat = 22
    static let closeGap: CGFloat = 10
    static let hoverRadius: CGFloat = 12
}

@MainActor
private final class RecordingModeBar: NSView {
    var onClose: (() -> Void)?
    var onChoose: ((RecordingControlsView.TargetKind) -> Void)?
    var onOpenSettings: (() -> Void)?

    private let close = CircleIconButton(symbol: "xmark", accessibilityIdentifier: "screen-recording.launcher.close")
    private let modes: [ModeButton]
    private let settings: ModeButton
    private let dividers: [Hairline]

    init(environment: RecordingEnvironment) {
        let modes: [(String, String, String, RecordingControlsView.TargetKind)] = [
            ("display", "record.launcher.display", "录制全屏画面", .display),
            ("viewfinder", "record.launcher.region", "录制屏幕区域", .region),
            ("app.badge", "record.launcher.application", "录制应用程序", .application),
            ("macwindow", "record.launcher.window", "录制窗口内容", .window),
        ]
        self.modes = modes.map { symbol, key, fallback, kind in
            ModeButton(symbol: symbol, title: environment.string(key, fallback),
                       accessibilityIdentifier: "screen-recording.launcher.\(kind.identifier)")
        }
        settings = ModeButton(symbol: "gearshape", title: environment.string("record.launcher.settings", "偏好设置"),
                              accessibilityIdentifier: "screen-recording.launcher.settings")
        dividers = (0..<modes.count + 1).map { _ in Hairline() }
        super.init(frame: NSRect(origin: .zero, size: Self.preferredSize))
        close.toolTip = environment.string("record.launcher.close", "关闭")
        close.setAccessibilityLabel(close.toolTip)
        for view in [close] + dividers + self.modes + [settings] { addSubview(view) }
        close.onClick = { [weak self] in self?.onClose?() }
        for (button, kind) in zip(self.modes, modes.map(\.3)) {
            button.onClick = { [weak self] in self?.onChoose?(kind) }
        }
        settings.onClick = { [weak self] in self?.onOpenSettings?() }
        for (index, item) in items.enumerated() {
            item.onPointerEntered = { [weak self] in self?.select(index) }
        }
        items[0].showsSelection = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize { Self.preferredSize }
    override var acceptsFirstResponder: Bool { true }

    private var items: [HoverButton] { modes + [settings, close] }
    private var selection = 0

    /// Left and Right move the same highlight the pointer uses. Return and Space confirm it.
    func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.function, .numericPad])
        guard modifiers.isEmpty else { return false }
        switch event.specialKey {
        case .leftArrow:
            select(selection - 1)
            return true
        case .rightArrow:
            select(selection + 1)
            return true
        case .carriageReturn, .enter:
            items[selection].onClick?()
            return true
        default:
            break
        }
        guard event.charactersIgnoringModifiers == " " else { return false }
        items[selection].onClick?()
        return true
    }

    private func select(_ index: Int) {
        let next = min(max(index, 0), items.count - 1)
        guard next != selection else { return }
        items[selection].showsSelection = false
        selection = next
        items[next].showsSelection = true
    }

    override func keyDown(with event: NSEvent) {
        if !handleKey(event) { super.keyDown(with: event) }
    }

    private static var preferredSize: NSSize {
        let count = 5
        let width = RecordingModeMetrics.inset.left
            + CGFloat(count) * RecordingModeMetrics.itemWidth
            + CGFloat(count) + RecordingModeMetrics.closeGap + RecordingModeMetrics.close
            + RecordingModeMetrics.inset.right
        let height = RecordingModeMetrics.inset.top + RecordingModeMetrics.contentHeight + RecordingModeMetrics.inset.bottom
        return NSSize(width: width, height: height)
    }

    override func layout() {
        super.layout()
        let height = RecordingModeMetrics.contentHeight
        let y = RecordingModeMetrics.inset.bottom
        var x = RecordingModeMetrics.inset.left
        let buttons = modes + [settings]
        for index in buttons.indices {
            if index > 0 {
                dividers[index - 1].frame = dividerFrame(x: x, y: y, height: height)
                x += 1
            }
            buttons[index].frame = NSRect(x: x, y: y, width: RecordingModeMetrics.itemWidth, height: height)
            x += RecordingModeMetrics.itemWidth
        }
        dividers[buttons.count - 1].frame = dividerFrame(x: x, y: y, height: height)
        x += 1 + RecordingModeMetrics.closeGap
        let side = RecordingModeMetrics.close
        close.frame = NSRect(x: x, y: y + (height - side) / 2, width: side, height: side)
    }

    private func dividerFrame(x: CGFloat, y: CGFloat, height: CGFloat) -> NSRect {
        let inset = RecordingModeMetrics.dividerInset
        return NSRect(x: x, y: y + inset, width: 1, height: height - inset * 2)
    }
}

/// Icon-over-title cell. Titles wrap onto two centered lines inside a fixed box so every icon lines up.
@MainActor
private final class ModeButton: HoverButton {
    private let iconView = NSImageView()
    private let titleField = NSTextField(labelWithString: "")

    init(symbol: String, title: String, accessibilityIdentifier: String) {
        super.init()
        iconView.image = BarSymbol.image(symbol, pointSize: RecordingModeMetrics.icon)
        iconView.contentTintColor = .labelColor
        iconView.imageScaling = .scaleProportionallyDown
        titleField.stringValue = BarSymbol.displayTitle(title)
        titleField.font = PluginTypography.body.nsFont
        titleField.textColor = .labelColor
        titleField.alignment = .center
        titleField.lineBreakMode = .byWordWrapping
        titleField.maximumNumberOfLines = 2
        titleField.cell?.wraps = true
        titleField.cell?.truncatesLastVisibleLine = true
        titleField.usesSingleLineMode = false
        titleField.setAccessibilityElement(false)
        toolTip = title.replacingOccurrences(of: "\n", with: "")
        setAccessibilityLabel(toolTip)
        setAccessibilityIdentifier(accessibilityIdentifier)
        addSubview(iconView)
        addSubview(titleField)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let titleHeight = RecordingModeMetrics.titleHeight
        let icon = RecordingModeMetrics.icon
        let gap = RecordingModeMetrics.iconTitleGap
        let block = titleHeight + gap + icon
        let y = max(4, (bounds.height - block) / 2)
        titleField.frame = NSRect(x: 2, y: y, width: bounds.width - 4, height: titleHeight)
        iconView.frame = NSRect(x: (bounds.width - icon) / 2, y: y + titleHeight + gap, width: icon, height: icon)
    }
}

@MainActor
private class HoverButton: NSView {
    var onClick: (() -> Void)?
    var onPointerEntered: (() -> Void)?
    var isEnabled = true
    var cornerRadius: CGFloat = RecordingModeMetrics.hoverRadius
    var hoverInsets = NSEdgeInsets(top: 6, left: 4, bottom: 6, right: 4)
    var showsSelection = false {
        didSet {
            guard showsSelection != oldValue else { return }
            setAccessibilitySelected(showsSelection)
            refreshHighlight(animated: window != nil)
        }
    }
    private let hover = NSView()
    private var tracking: NSTrackingArea?
    private var isPressed = false

    init() {
        super.init(frame: .zero)
        hover.wantsLayer = true
        hover.layer?.cornerRadius = cornerRadius
        hover.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
        hover.alphaValue = 0
        addSubview(hover, positioned: .below, relativeTo: nil)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override func layout() {
        super.layout()
        hover.frame = bounds.insetBy(dx: hoverInsets.left, dy: hoverInsets.top)
        hover.layer?.cornerRadius = cornerRadius
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        onPointerEntered?()
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        refreshHighlight(animated: false)
    }

    override func mouseUp(with event: NSEvent) {
        isPressed = false
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        refreshHighlight(animated: true)
        guard isEnabled, inside else { return }
        onClick?()
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        onClick?()
        return true
    }

    private func refreshHighlight(animated: Bool) {
        let visible = isEnabled && (showsSelection || isPressed)
        hover.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isPressed ? 0.14 : 0.08).cgColor
        let alpha: CGFloat = visible ? 1 : 0
        guard animated else {
            hover.alphaValue = alpha
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            hover.animator().alphaValue = alpha
        }
    }
}

@MainActor
private final class CircleIconButton: HoverButton {
    private let iconView = NSImageView()

    init(symbol: String, accessibilityIdentifier: String) {
        super.init()
        cornerRadius = RecordingModeMetrics.close / 2
        hoverInsets = NSEdgeInsets(top: 1, left: 1, bottom: 1, right: 1)
        iconView.image = BarSymbol.image(symbol, pointSize: RecordingModeMetrics.closeSymbol)
        iconView.contentTintColor = .secondaryLabelColor
        setAccessibilityIdentifier(accessibilityIdentifier)
        addSubview(iconView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setStroke()
        let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.8, dy: 0.8))
        ring.lineWidth = 1
        ring.stroke()
    }

    override func layout() {
        super.layout()
        let side = RecordingModeMetrics.closeSymbol
        iconView.frame = NSRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side)
    }
}

@MainActor
private final class Hairline: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.separatorColor.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        layer?.backgroundColor = NSColor.separatorColor.cgColor
    }
}

private enum BarSymbol {
    static func image(_ name: String, pointSize: CGFloat) -> NSImage? {
        if name == "app.badge" { return appBadge(pointSize: pointSize) }
        let base = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        base?.isTemplate = true
        return base?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular))
    }

    /// Rounded square reading “App”, matching the application target in the reference bar.
    private static func appBadge(pointSize: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: pointSize, height: pointSize), flipped: false) { rect in
            let path = NSBezierPath(roundedRect: rect.insetBy(dx: 1.1, dy: 1.1), xRadius: pointSize * 0.22, yRadius: pointSize * 0.22)
            NSColor.black.setStroke()
            path.lineWidth = 1.35
            path.stroke()
            let text = "App" as NSString
            let font = NSFont.systemFont(ofSize: pointSize * 0.34, weight: .medium)
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
            let size = text.size(withAttributes: attributes)
            text.draw(at: NSPoint(x: (rect.width - size.width) / 2, y: (rect.height - size.height) / 2 - 0.5), withAttributes: attributes)
            return true
        }
        image.isTemplate = true
        return image
    }

    static func displayTitle(_ title: String) -> String {
        let chars = Array(title)
        guard chars.count == 6, chars.allSatisfy(\.isCJK) else { return title }
        return String(chars.prefix(4)) + "\n" + String(chars.suffix(2))
    }
}

private extension Character {
    var isCJK: Bool {
        guard let scalar = unicodeScalars.first else { return false }
        return (0x4E00...0x9FFF).contains(scalar.value) || (0x3400...0x4DBF).contains(scalar.value)
    }
}

private extension RecordingControlsView.TargetKind {
    var identifier: String {
        switch self {
        case .region: "region"
        case .display: "display"
        case .window: "window"
        case .application: "application"
        }
    }
}
