import AppKit
import CoreText
import MacToolsPluginKit
import SwiftUI

struct JSONSourceEditor: NSViewRepresentable {
    @ObservedObject var session: JSONEditorSession
    let accessibilityLabel: String
    let copyNodeTitle: String
    let copyPathTitle: String

    func makeCoordinator() -> Coordinator { Coordinator(session: session) }

    func makeNSView(context: Context) -> NSView {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        layout.allowsNonContiguousLayout = true
        container.widthTracksTextView = true
        let editor = PasteEditor(frame: .zero, textContainer: container)
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = .width
        // init(frame:textContainer:) starts maxSize at zero. The scroll view then
        // adopts the visible height as the maximum, so a longer document cannot scroll.
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.onWholePaste = { [weak session] in session?.convertPastedSource($0) }
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = editor
        editor.delegate = context.coordinator
        editor.isRichText = false
        editor.textColor = .textColor
        editor.backgroundColor = .textBackgroundColor
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticLinkDetectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.baseWritingDirection = .leftToRight
        editor.font = PluginTypography.code.nsFont
        editor.textContainerInset = NSSize(width: 8, height: 8)
        editor.string = session.text
        scroll.contentView.postsBoundsChangedNotifications = true
        let gutter = JSONEditorGutter(scroll: scroll, editor: editor)
        scroll.verticalRulerView = gutter
        scroll.hasVerticalRuler = true
        scroll.rulersVisible = true
        context.coordinator.connect(editor: editor, scroll: scroll, gutter: gutter)
        return FocusContainer(scroll: scroll, editor: editor)
    }

    func updateNSView(_ view: NSView, context: Context) {
        if let editor = (view as? FocusContainer)?.editor as? PasteEditor {
            editor.setAccessibilityLabel(accessibilityLabel)
            editor.nodeMenuItems = { [weak coordinator = context.coordinator] offset in
                coordinator?.nodeMenuItems(at: offset, copyNodeTitle: copyNodeTitle, copyPathTitle: copyPathTitle) ?? []
            }
        }
        context.coordinator.show(document: session.document, structure: session.structure, error: session.sourceError)
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
    }

    private final class PasteEditor: NSTextView {
        var onWholePaste: ((String) -> Void)?
        var nodeMenuItems: ((Int) -> [NSMenuItem])?

        override func menu(for event: NSEvent) -> NSMenu? {
            let original = super.menu(for: event)
            let point = convert(event.locationInWindow, from: nil)
            let items = nodeMenuItems?(characterIndexForInsertion(at: point)) ?? []
            guard !items.isEmpty else { return original }
            let menu = original?.copy() as? NSMenu ?? NSMenu()
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            items.forEach(menu.addItem)
            return menu
        }

        override func drawBackground(in rect: NSRect) {
            super.drawBackground(in: rect)
            guard let layout = layoutManager, let container = textContainer, let textStorage else { return }
            let origin = textContainerOrigin
            let glyphs = layout.glyphRange(forBoundingRect: rect.offsetBy(dx: -origin.x, dy: -origin.y),
                                           in: container)
            guard glyphs.length > 0 else { return }
            let text = textStorage.string as NSString
            NSColor.separatorColor.withAlphaComponent(0.55).setFill()
            layout.enumerateLineFragments(forGlyphRange: glyphs) { line, _, _, range, _ in
                let start = layout.characterIndexForGlyph(at: range.location)
                guard start == 0 || text.character(at: start - 1) == 0x0A
                    || text.character(at: start - 1) == 0x0D else { return }
                let end = NSMaxRange(layout.characterRange(forGlyphRange: range, actualGlyphRange: nil))
                var offset = start
                while offset < min(end, text.length), text.character(at: offset) == 0x20 {
                    if (offset - start).isMultiple(of: 2) {
                        let glyph = layout.glyphIndexForCharacter(at: offset)
                        let x = origin.x + line.minX + layout.location(forGlyphAt: glyph).x
                        NSRect(x: floor(x), y: origin.y + line.minY, width: 1, height: line.height).fill()
                    }
                    offset += 1
                }
            }
        }

        override func paste(_ sender: Any?) {
            let wholeDocument = selectedRange() == NSRange(location: 0, length: textStorage?.length ?? 0)
            let original = wholeDocument ? string : nil
            super.paste(sender)
            if let original, original != string { onWholePaste?(string) }
        }
    }

    private final class FocusContainer: NSView {
        weak var editor: NSTextView?

        init(scroll: NSScrollView, editor: NSTextView) {
            self.editor = editor
            super.init(frame: .zero)
            scroll.translatesAutoresizingMaskIntoConstraints = false
            addSubview(scroll)
            NSLayoutConstraint.activate([
                scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
                scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
                scroll.topAnchor.constraint(equalTo: topAnchor),
                scroll.bottomAnchor.constraint(equalTo: bottomAnchor)
            ])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, let editor else { return }
            window.initialFirstResponder = editor
            DispatchQueue.main.async { [weak window, weak editor] in
                guard let window, let editor, editor.window === window else { return }
                window.makeFirstResponder(editor)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate, @preconcurrency NSLayoutManagerDelegate {
        private weak var session: JSONEditorSession?
        private weak var editor: NSTextView?
        private let undoHistory = UndoManager()
        private weak var gutter: JSONEditorGutter?
        private var structure = JSONEditorStructure.empty
        private var collapsedLines: Set<Int> = []
        private var hidden: [NSRange] = []
        private var document: JSONDocument?
        private var highlightedRange: NSRange?
        private var sourceError: JSONParseError?
        private var markedErrorRange: NSRange?

        init(session: JSONEditorSession) {
            self.session = session
        }

        func connect(editor: NSTextView, scroll: NSScrollView, gutter: JSONEditorGutter) {
            self.editor = editor
            self.gutter = gutter
            editor.layoutManager?.delegate = self
            gutter.toggleFold = { [weak self] in self?.toggleFold(on: $0) }
            session?.setAllFolds = { [weak self] collapse in
                guard let self else { return }
                self.updateFolds(collapse ? Set(self.structure.folds.map(\.line)) : [])
            }
            session?.focusEditor = { [weak editor] in
                guard let editor else { return }
                editor.window?.makeFirstResponder(editor)
            }
            session?.replaceEditorText = { [weak self] text in self?.replaceText(text) }
            session?.selectInEditor = { [weak self, weak editor] range in
                guard let self, let editor, NSMaxRange(range) <= editor.string.utf16.count else { return }
                self.reveal(range)
                editor.setSelectedRange(range)
                editor.scrollRangeToVisible(range)
            }
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(updateHighlighting),
                name: NSView.boundsDidChangeNotification,
                object: scroll.contentView
            )
        }

        func undoManager(for view: NSTextView) -> UndoManager? {
            undoHistory
        }

        private func replaceText(_ text: String) {
            guard let editor, editor.string != text else { return }
            editor.window?.makeFirstResponder(editor)
            editor.breakUndoCoalescing()
            // Close the editor's pending typing group so a toolbar edit is undone on its own.
            if undoHistory.groupingLevel == 1 { undoHistory.endUndoGrouping() }
            undoHistory.beginUndoGrouping()
            editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
            editor.breakUndoCoalescing()
            undoHistory.endUndoGrouping()
        }

        private final class NodeMenuTarget: NSObject {
            let node: JSONNode
            let document: JSONDocument

            init(node: JSONNode, document: JSONDocument) {
                self.node = node
                self.document = document
            }
        }

        func nodeMenuItems(at offset: Int, copyNodeTitle: String, copyPathTitle: String) -> [NSMenuItem] {
            guard let document, let node = document.node(at: offset) else { return [] }
            let target = NodeMenuTarget(node: node, document: document)
            let copyNode = NSMenuItem(title: copyNodeTitle, action: #selector(copyMenuNode(_:)), keyEquivalent: "")
            let copyPath = NSMenuItem(title: copyPathTitle, action: #selector(copyMenuPath(_:)), keyEquivalent: "")
            for item in [copyNode, copyPath] {
                item.target = self
                item.representedObject = target
            }
            return [copyNode, copyPath]
        }

        @objc private func copyMenuNode(_ item: NSMenuItem) {
            guard let target = item.representedObject as? NodeMenuTarget else { return }
            session?.copyNode(target.node, in: target.document)
        }

        @objc private func copyMenuPath(_ item: NSMenuItem) {
            guard let target = item.representedObject as? NodeMenuTarget else { return }
            session?.copyPath(target.node, in: target.document)
        }

        func textDidChange(_ notification: Notification) {
            guard let editor else { return }
            show(document: nil, structure: structure, error: nil)
            session?.edit(editor.string)
        }

        func show(document: JSONDocument?, structure: JSONEditorStructure, error: JSONParseError?) {
            if self.structure.id != structure.id {
                self.structure = structure
                gutter?.structure = structure
            }
            showError(error)
            guard self.document?.root !== document?.root else { return }
            self.document = document
            updateFolds([])
            updateHighlighting()
        }

        private func showError(_ error: JSONParseError?) {
            guard sourceError != error else { return }
            sourceError = error
            gutter?.errorLine = error.map { $0.line - 1 }

            guard let editor, let storage = editor.textStorage, let layout = editor.layoutManager else { return }
            if let markedErrorRange {
                let range = NSIntersectionRange(markedErrorRange, NSRange(location: 0, length: storage.length))
                if range.length > 0 {
                    layout.removeTemporaryAttribute(.underlineStyle, forCharacterRange: range)
                    layout.removeTemporaryAttribute(.underlineColor, forCharacterRange: range)
                }
            }
            markedErrorRange = error?.markedRange(in: storage.string as NSString)
            if let markedErrorRange {
                layout.addTemporaryAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue,
                                             forCharacterRange: markedErrorRange)
                layout.addTemporaryAttribute(.underlineColor, value: NSColor.systemRed,
                                             forCharacterRange: markedErrorRange)
            }
        }

        func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange,
                      replacementString: String?) -> Bool {
            if replacementString != nil {
                showError(nil)
                reveal(affectedCharRange)
            }
            return true
        }

        private func reveal(_ range: NSRange) {
            let covering = collapsedLines.filter { line in
                guard let fold = structure.fold(on: line) else { return false }
                return NSIntersectionRange(fold.hidden, range).length > 0
                    || NSLocationInRange(range.location, fold.hidden)
            }
            if !covering.isEmpty { updateFolds(collapsedLines.subtracting(covering)) }
        }

        private func toggleFold(on line: Int) {
            guard let fold = structure.fold(on: line) else { return }
            var lines = collapsedLines
            if lines.remove(line) == nil {
                lines.insert(line)
                if let editor, NSIntersectionRange(fold.hidden, editor.selectedRange()).length > 0
                    || NSLocationInRange(editor.selectedRange().location, fold.hidden) {
                    editor.setSelectedRange(NSRange(location: fold.hidden.location - 1, length: 0))
                }
            }
            updateFolds(lines)
        }

        private func updateFolds(_ lines: Set<Int>) {
            guard lines != collapsedLines else { return }
            collapsedLines = lines
            var ranges: [NSRange] = []
            for fold in structure.folds where lines.contains(fold.line) {
                if let previous = ranges.last, NSLocationInRange(fold.hidden.location, previous) { continue }
                ranges.append(fold.hidden)
            }
            hidden = ranges
            if let editor, let layout = editor.layoutManager, let storage = editor.textStorage {
                let fullRange = NSRange(location: 0, length: storage.length)
                layout.invalidateGlyphs(forCharacterRange: fullRange, changeInLength: 0, actualCharacterRange: nil)
                layout.invalidateLayout(forCharacterRange: fullRange, actualCharacterRange: nil)
                editor.needsDisplay = true
            }
            gutter?.showCollapsedLines(lines)
        }

        func layoutManager(
            _ layoutManager: NSLayoutManager,
            shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
            properties: UnsafePointer<NSLayoutManager.GlyphProperty>,
            characterIndexes: UnsafePointer<Int>,
            font: NSFont,
            forGlyphRange glyphRange: NSRange
        ) -> Int {
            guard !hidden.isEmpty, glyphRange.length > 0 else { return 0 }
            var index = 0
            var high = hidden.count
            while index < high {
                let mid = (index + high) / 2
                if NSMaxRange(hidden[mid]) <= characterIndexes[0] {
                    index = mid + 1
                } else {
                    high = mid
                }
            }
            guard index < hidden.count, hidden[index].location <= characterIndexes[glyphRange.length - 1] else {
                return 0
            }
            var modified = Array(UnsafeBufferPointer(start: properties, count: glyphRange.length))
            var replacement = Array(UnsafeBufferPointer(start: glyphs, count: glyphRange.length))
            var ellipsis: UniChar = 0x2026
            var ellipsisGlyph: CGGlyph = 0
            let ctFont = CTFontCreateWithName(font.fontName as CFString, font.pointSize, nil)
            let hasEllipsis = CTFontGetGlyphsForCharacters(ctFont, &ellipsis, &ellipsisGlyph, 1)
            for glyph in modified.indices {
                let offset = characterIndexes[glyph]
                while index < hidden.count, NSMaxRange(hidden[index]) <= offset { index += 1 }
                if index < hidden.count, NSLocationInRange(offset, hidden[index]) {
                    if hasEllipsis, offset == hidden[index].location {
                        replacement[glyph] = ellipsisGlyph
                        modified[glyph] = []
                    } else {
                        modified[glyph] = .null
                    }
                }
            }
            replacement.withUnsafeBufferPointer { replacement in
                modified.withUnsafeBufferPointer { properties in
                    guard let glyphs = replacement.baseAddress, let properties = properties.baseAddress else { return }
                    layoutManager.setGlyphs(glyphs, properties: properties, characterIndexes: characterIndexes,
                                            font: font, forGlyphRange: glyphRange)
                }
            }
            return glyphRange.length
        }

        @objc private func updateHighlighting() {
            gutter?.needsDisplay = true
            guard let editor, let layout = editor.layoutManager else { return }
            if let highlightedRange {
                let length = max(0, min(highlightedRange.length, editor.string.utf16.count - highlightedRange.location))
                if length > 0 {
                    layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: NSRange(
                        location: highlightedRange.location, length: length
                    ))
                }
                self.highlightedRange = nil
            }

            guard let document, let container = editor.textContainer else { return }
            let origin = editor.textContainerOrigin
            let visible = editor.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
            let glyphs = layout.glyphRange(forBoundingRect: visible, in: container)
            let range = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            guard range.length > 0 else { return }
            highlightedRange = range

            let tokens = document.tokens
            var low = 0
            var high = tokens.count
            while low < high {
                let mid = (low + high) / 2
                if NSMaxRange(tokens[mid].range) <= range.location {
                    low = mid + 1
                } else {
                    high = mid
                }
            }
            for token in tokens[low...] {
                guard token.range.location < NSMaxRange(range) else { break }
                let color: NSColor
                switch token.kind {
                case .punctuation: continue
                case .key: color = .systemPurple
                case .string: color = .systemGreen
                case .number: color = .systemBlue
                case .literal: color = .systemOrange
                }
                layout.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: NSIntersectionRange(token.range, range))
            }
        }
    }
}
