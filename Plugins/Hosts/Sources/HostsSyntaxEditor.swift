import AppKit
import MacToolsPluginKit
import SwiftUI

struct HostsSyntaxEditor: NSViewRepresentable {
    @Binding var text: String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        func finite(_ value: CGFloat?, fallback: CGFloat) -> CGFloat {
            guard let value, value.isFinite, value > 0 else { return fallback }
            return value
        }
        return CGSize(width: finite(proposal.width, fallback: 480), height: finite(proposal.height, fallback: 320))
    }

    static func dismantleNSView(_ nsView: NSScrollView, coordinator: Coordinator) {
        coordinator.stopObservingScroll()
        coordinator.ruler?.stopObserving()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        guard let textView = scrollView.documentView as? NSTextView else { return scrollView }
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        scrollView.setContentHuggingPriority(.defaultLow, for: .vertical)
        scrollView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        scrollView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        scrollView.contentView.postsBoundsChangedNotifications = true

        textView.delegate = context.coordinator
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.isRichText = false
        textView.importsGraphics = false
        textView.usesFindBar = true
        textView.usesFontPanel = false
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.font = PluginTypography.code.nsFont
        textView.typingAttributes = Self.baseAttributes
        textView.layoutManager?.allowsNonContiguousLayout = true
        textView.string = text

        let ruler = HostsLineNumberRulerView(textView: textView)
        scrollView.hasVerticalRuler = true
        scrollView.verticalRulerView = ruler
        scrollView.rulersVisible = true
        ruler.startObserving(scrollView: scrollView)
        context.coordinator.ruler = ruler
        context.coordinator.lastApplied = text
        context.coordinator.startObserving(scrollView: scrollView)
        ruler.noteTextChanged()
        context.coordinator.scheduleHighlighting(textView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? NSTextView else { return }
        guard text != context.coordinator.lastApplied else { return }
        if textView.string == text || keepsEditorBuffer(textView, model: text) {
            context.coordinator.lastApplied = text
            context.coordinator.ruler?.noteTextChanged()
            return
        }
        context.coordinator.lastApplied = text
        let ranges = textView.selectedRanges
        textView.undoManager?.disableUndoRegistration()
        textView.string = text
        textView.undoManager?.enableUndoRegistration()
        textView.selectedRanges = Self.clamped(ranges, length: (text as NSString).length)
        textView.typingAttributes = Self.baseAttributes
        context.coordinator.ruler?.noteTextChanged()
        context.coordinator.scheduleHighlighting(textView)
    }

    private func keepsEditorBuffer(_ textView: NSTextView, model: String) -> Bool {
        guard textView.window?.firstResponder == textView else { return false }
        let editor = textView.string
        guard editor.utf8.count < 8_192, model.utf8.count < 8_192 else { return false }
        return HostsDocument.formatted(editor) == HostsDocument.formatted(model)
    }

    private static var baseAttributes: [NSAttributedString.Key: Any] {
        [
            .font: PluginTypography.code.nsFont,
            .foregroundColor: NSColor.labelColor,
        ]
    }

    private static let addressExpression: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?<![\w:])(?:(?:\d{1,3}\.){3}\d{1,3}|(?:[A-Fa-f0-9]{0,4}:){2,7}[A-Fa-f0-9]{0,4})(?![\w:])"#
    )
    private static let commentExpression: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"#.*$"#,
        options: .anchorsMatchLines
    )

    @MainActor
    static func applyVisibleHighlighting(to textView: NSTextView) {
        guard let layoutManager = textView.layoutManager,
              let container = textView.textContainer else { return }
        let nsString = textView.string as NSString
        guard nsString.length > 0 else { return }
        let glyphs = layoutManager.glyphRange(forBoundingRect: textView.visibleRect, in: container)
        let range = visibleLineRange(in: nsString, layoutManager: layoutManager, glyphs: glyphs)
        guard range.length > 0, NSMaxRange(range) <= nsString.length else { return }
        layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
        layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: range)
        let fragment = nsString.substring(with: range)
        let fragmentRange = NSRange(location: 0, length: (fragment as NSString).length)
        addressExpression?.enumerateMatches(in: fragment, range: fragmentRange) { match, _, _ in
            guard let match else { return }
            layoutManager.addTemporaryAttribute(
                .foregroundColor,
                value: NSColor.systemBlue,
                forCharacterRange: NSRange(location: range.location + match.range.location, length: match.range.length)
            )
        }
        commentExpression?.enumerateMatches(in: fragment, range: fragmentRange) { match, _, _ in
            guard let match else { return }
            layoutManager.addTemporaryAttribute(
                .foregroundColor,
                value: NSColor.secondaryLabelColor,
                forCharacterRange: NSRange(location: range.location + match.range.location, length: match.range.length)
            )
        }
        var index = range.location
        let end = NSMaxRange(range)
        while index < end {
            let lineRange = nsString.lineRange(for: NSRange(location: index, length: 0))
            if !HostsDocument.isAcceptable(nsString.substring(with: lineRange)) {
                layoutManager.addTemporaryAttribute(
                    .backgroundColor,
                    value: NSColor.systemOrange.withAlphaComponent(0.18),
                    forCharacterRange: NSIntersectionRange(lineRange, range)
                )
            }
            let next = NSMaxRange(lineRange)
            if next <= index { break }
            index = next
        }
        textView.enclosingScrollView?.verticalRulerView?.needsDisplay = true
    }

    private static func visibleLineRange(in text: NSString, layoutManager: NSLayoutManager, glyphs: NSRange) -> NSRange {
        if glyphs.length == 0 {
            return text.lineRange(for: NSRange(location: 0, length: 0))
        }
        let chars = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let lower = text.lineRange(for: NSRange(location: min(chars.location, text.length), length: 0)).location
        let upperIndex = min(max(NSMaxRange(chars) - 1, 0), max(text.length - 1, 0))
        let upper = NSMaxRange(text.lineRange(for: NSRange(location: upperIndex, length: 0)))
        return NSRange(location: lower, length: max(0, upper - lower))
    }

    private static func clamped(_ ranges: [NSValue], length: Int) -> [NSValue] {
        let restored = ranges.compactMap { value -> NSValue? in
            let range = value.rangeValue
            guard range.location <= length else { return nil }
            let end = min(range.location + range.length, length)
            return NSValue(range: NSRange(location: range.location, length: end - range.location))
        }
        if restored.isEmpty {
            return [NSValue(range: NSRange(location: min(ranges.first?.rangeValue.location ?? length, length), length: 0))]
        }
        return restored
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: HostsSyntaxEditor
        var lastApplied = ""
        weak var ruler: HostsLineNumberRulerView?
        private var highlightScheduled = false
        private var isTornDown = false
        private weak var observedContentView: NSClipView?

        init(_ parent: HostsSyntaxEditor) {
            self.parent = parent
        }

        func startObserving(scrollView: NSScrollView) {
            observedContentView = scrollView.contentView
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(visibleBoundsChanged(_:)),
                name: NSView.boundsDidChangeNotification,
                object: scrollView.contentView
            )
        }

        func stopObservingScroll() {
            isTornDown = true
            highlightScheduled = false
            if let observedContentView {
                NotificationCenter.default.removeObserver(
                    self,
                    name: NSView.boundsDidChangeNotification,
                    object: observedContentView
                )
            }
            observedContentView = nil
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            lastApplied = textView.string
            parent.text = textView.string
            ruler?.noteTextChanged()
            scheduleHighlighting(textView)
        }

        func scheduleHighlighting(_ textView: NSTextView) {
            guard !isTornDown, !highlightScheduled else { return }
            highlightScheduled = true
            Task { @MainActor [weak self, weak textView] in
                guard let self else { return }
                self.highlightScheduled = false
                guard !self.isTornDown, let textView, !textView.hasMarkedText() else { return }
                HostsSyntaxEditor.applyVisibleHighlighting(to: textView)
            }
        }

        @objc private func visibleBoundsChanged(_ notification: Notification) {
            guard let textView = (notification.object as? NSClipView)?.documentView as? NSTextView else { return }
            scheduleHighlighting(textView)
        }
    }
}

final class HostsLineNumberRulerView: NSRulerView {
    private weak var observedScrollView: NSScrollView?
    private var lineStarts: [Int] = [0]
    private var invalidCache: [Int: Bool] = [:]

    override var isFlipped: Bool { true }

    init(textView: NSTextView) {
        super.init(scrollView: textView.enclosingScrollView, orientation: .verticalRuler)
        clipsToBounds = true
        clientView = textView
        ruleThickness = 44
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func startObserving(scrollView: NSScrollView) {
        observedScrollView = scrollView
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(redraw),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
    }

    func stopObserving() {
        NotificationCenter.default.removeObserver(self)
        observedScrollView = nil
    }

    func noteTextChanged() {
        guard let textView = clientView as? NSTextView else { return }
        let text = textView.string as NSString
        invalidCache.removeAll(keepingCapacity: true)
        lineStarts = Self.lineStarts(in: text)
        let digits = max(2, String(max(lineStarts.count, 1)).count)
        let sample = String(repeating: "8", count: digits) as NSString
        let width = sample.size(withAttributes: numberAttributes(invalid: false)).width + 18
        let thickness = max(44, ceil(width))
        if ruleThickness != thickness {
            ruleThickness = thickness
            observedScrollView?.tile()
        }
        needsDisplay = true
    }

    @objc private func redraw() {
        needsDisplay = true
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        NSColor.controlBackgroundColor.setFill()
        rect.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: bounds.maxX - 1, y: rect.minY, width: 1, height: rect.height).fill()

        guard let textView = clientView as? NSTextView,
              let layoutManager = textView.layoutManager,
              let container = textView.textContainer else { return }
        let origin = textView.textContainerOrigin
        let visible = textView.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphs = layoutManager.glyphRange(forBoundingRect: visible, in: container)
        if glyphs.length == 0, textView.string.isEmpty {
            draw(line: 1, y: origin.y, lineHeight: textView.font?.boundingRectForFont.height ?? 16)
            return
        }
        if glyphs.length > 0 {
            layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, glyphRange, _ in
                let characterIndex = layoutManager.characterIndexForGlyph(at: glyphRange.location)
                guard let line = self.lineNumberIfStart(characterIndex) else { return }
                let y = self.convert(NSPoint(x: 0, y: fragment.minY + origin.y), from: textView).y
                self.draw(line: line, y: y, lineHeight: fragment.height)
            }
        }
        if layoutManager.extraLineFragmentTextContainer === container,
           lineStarts.last == (textView.string as NSString).length {
            let extra = layoutManager.extraLineFragmentRect
            let y = convert(NSPoint(x: 0, y: extra.minY + origin.y), from: textView).y
            draw(line: lineStarts.count, y: y, lineHeight: extra.height)
        }
    }

    private func draw(line: Int, y: CGFloat, lineHeight: CGFloat) {
        let label = "\(line)" as NSString
        let attributes = numberAttributes(invalid: isInvalidLine(line))
        let size = label.size(withAttributes: attributes)
        let point = NSPoint(x: bounds.width - size.width - 10, y: y + (lineHeight - size.height) / 2)
        label.draw(at: point, withAttributes: attributes)
    }

    private func isInvalidLine(_ line: Int) -> Bool {
        if let cached = invalidCache[line] { return cached }
        guard let textView = clientView as? NSTextView else { return false }
        let text = textView.string as NSString
        guard line > 0, line <= lineStarts.count else { return false }
        let start = lineStarts[line - 1]
        guard start <= text.length else { return false }
        let end = line < lineStarts.count ? min(lineStarts[line], text.length) : text.length
        guard end >= start else { return false }
        let invalid = !HostsDocument.isAcceptable(text.substring(with: NSRange(location: start, length: end - start)))
        invalidCache[line] = invalid
        return invalid
    }

    private func numberAttributes(invalid: Bool) -> [NSAttributedString.Key: Any] {
        [
            .font: NSFont.monospacedDigitSystemFont(ofSize: PluginTypography.caption.nsFont.pointSize, weight: .regular),
            .foregroundColor: invalid ? NSColor.systemOrange : NSColor.secondaryLabelColor,
        ]
    }

    private func lineNumberIfStart(_ characterIndex: Int) -> Int? {
        var low = 0
        var high = lineStarts.count
        while low + 1 < high {
            let mid = (low + high) / 2
            if lineStarts[mid] <= characterIndex {
                low = mid
            } else {
                high = mid
            }
        }
        guard lineStarts[low] == characterIndex else { return nil }
        return low + 1
    }

    private static func lineStarts(in text: NSString) -> [Int] {
        guard text.length > 0 else { return [0] }
        var starts = [0]
        var index = 0
        while index < text.length {
            let range = text.lineRange(for: NSRange(location: index, length: 0))
            let next = NSMaxRange(range)
            if next <= index { break }
            if next < text.length {
                starts.append(next)
            }
            index = next
        }
        if text.character(at: text.length - 1) == 10 {
            starts.append(text.length)
        }
        return starts
    }
}
