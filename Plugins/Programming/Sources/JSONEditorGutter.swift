import AppKit
import MacToolsPluginKit

@MainActor
final class JSONEditorGutter: NSRulerView {
    private weak var editor: NSTextView?
    private var rows: [(line: Int, rect: NSRect)] = []
    private let codeFont = PluginTypography.code.nsFont
    private var collapsedLines: Set<Int> = []
    var errorLine: Int? {
        didSet { needsDisplay = true }
    }
    var toggleFold: ((Int) -> Void)?
    var structure = JSONEditorStructure.empty {
        didSet {
            let digits = max(2, String(structure.lineStarts.count).count)
            ruleThickness = 30 + ceil(("0" as NSString).size(withAttributes: [.font: codeFont]).width) * CGFloat(digits)
            needsDisplay = true
        }
    }

    init(scroll: NSScrollView, editor: NSTextView) {
        self.editor = editor
        super.init(scrollView: scroll, orientation: .verticalRuler)
        clipsToBounds = true
        clientView = editor
        ruleThickness = 48
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var isFlipped: Bool { true }

    func showCollapsedLines(_ lines: Set<Int>) {
        collapsedLines = lines
        needsDisplay = true
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        NSColor.controlBackgroundColor.setFill()
        rect.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: bounds.maxX - 1, y: rect.minY, width: 1, height: rect.height).fill()
        rows.removeAll(keepingCapacity: true)

        guard let editor, let layout = editor.layoutManager, let container = editor.textContainer else { return }
        let origin = editor.textContainerOrigin
        let editorRect = editor.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphs = layout.glyphRange(forBoundingRect: editorRect, in: container)
        func drawLine(_ line: Int, at editorY: CGFloat, height: CGFloat) {
            let y = convert(NSPoint(x: 0, y: editorY + origin.y), from: editor).y
            let hasError = line == errorLine
            let color: NSColor = hasError ? .systemRed : .secondaryLabelColor
            let attributes: [NSAttributedString.Key: Any] = [.font: codeFont, .foregroundColor: color]
            let label = String(line + 1) as NSString
            let size = label.size(withAttributes: attributes)
            label.draw(at: NSPoint(x: bounds.maxX - size.width - 21, y: y + (height - size.height) / 2),
                       withAttributes: attributes)
            guard hasError || structure.fold(on: line) != nil else { return }
            let hit = NSRect(x: bounds.maxX - 20, y: y, width: 19, height: height)
            let symbol: String
            if hasError {
                symbol = "exclamationmark.circle.fill"
            } else {
                rows.append((line, hit))
                symbol = collapsedLines.contains(line) ? "chevron.right" : "chevron.down"
            }
            let configuration = NSImage.SymbolConfiguration(pointSize: hasError ? 10 : 8, weight: .medium)
                .applying(.init(paletteColors: [color]))
            if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration) {
                image.draw(in: NSRect(x: hit.midX - image.size.width / 2,
                                       y: hit.midY - image.size.height / 2,
                                       width: image.size.width, height: image.size.height),
                           from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
        }

        if glyphs.length > 0 {
            layout.enumerateLineFragments(forGlyphRange: glyphs) { lineRect, _, _, glyphRange, _ in
                let offset = layout.characterIndexForGlyph(at: glyphRange.location)
                let line = self.structure.lineIndex(for: offset)
                guard offset == self.structure.lineStarts[line] else { return }
                drawLine(line, at: lineRect.minY, height: lineRect.height)
            }
        }
        if layout.extraLineFragmentTextContainer === container {
            let extra = layout.extraLineFragmentRect
            let last = structure.lineStarts.count - 1
            if structure.lineStarts[last] == editor.textStorage?.length {
                drawLine(last, at: extra.minY, height: extra.height)
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let row = rows.first(where: { $0.rect.contains(point) }) {
            toggleFold?(row.line)
        }
    }
}
