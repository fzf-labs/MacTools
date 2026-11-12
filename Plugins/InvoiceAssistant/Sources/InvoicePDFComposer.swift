import CoreGraphics
import Foundation
import ImageIO

enum InvoicePDFComposer {
    static let pageRect = CGRect(x: 0, y: 0, width: 595.28, height: 841.89)
    static let margin: CGFloat = 28
    static let gap: CGFloat = 10
    static let maximumPages = 200

    struct Input: Sendable {
        var url: URL
        var kind: InvoiceFileKind
        var pageCount: Int
    }

    static func compose(
        inputs: [Input],
        layout: InvoicePrintLayout,
        showsCutGuides: Bool,
        maximumSheets: Int? = nil
    ) throws -> Data {
        let pages = try collectPages(inputs)
        guard !pages.isEmpty else { throw InvoiceComposerError.nothingToPrint }
        guard pages.count <= maximumPages else { throw InvoiceComposerError.tooManyPages }

        let content = pageRect.insetBy(dx: margin, dy: margin)
        var groups: [[PrintPage]] = []
        var current: [PrintPage] = []
        var currentSlots = 0
        for page in pages {
            let slots = slotCount(for: page.size, layout: layout, content: content.size)
            if current.isEmpty {
                currentSlots = slots
            }
            if slots != currentSlots || current.count == currentSlots {
                if !current.isEmpty { groups.append(current) }
                current = [page]
                currentSlots = slots
            } else {
                current.append(page)
            }
            if let maximumSheets, groups.count >= maximumSheets { break }
        }
        let canAppend = maximumSheets.map { groups.count < $0 } ?? true
        if !current.isEmpty, canAppend {
            groups.append(current)
        }
        guard !groups.isEmpty else { throw InvoiceComposerError.nothingToPrint }

        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else {
            throw InvoiceComposerError.cannotCreate
        }
        var mediaBox = pageRect
        guard let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw InvoiceComposerError.cannotCreate
        }
        for group in groups {
            context.beginPDFPage(nil)
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(pageRect)
            let rects = slots(count: max(group.count, slotCount(for: group[0].size, layout: layout, content: content.size)), content: content)
            for (page, rect) in zip(group, rects) {
                draw(page, in: rect, context: context)
            }
            if showsCutGuides, rects.count > 1 {
                drawGuides(count: rects.count, content: content, context: context)
            }
            context.endPDFPage()
        }
        context.closePDF()
        guard data.length > 0 else { throw InvoiceComposerError.cannotCreate }
        return data as Data
    }

    private struct PrintPage {
        var size: CGSize
        var draw: (CGContext, CGRect) -> Void
    }

    private static func collectPages(_ inputs: [Input]) throws -> [PrintPage] {
        var pages: [PrintPage] = []
        for input in inputs {
            switch input.kind {
            case .pdf:
                guard let document = CGPDFDocument(input.url as CFURL), document.numberOfPages > 0 else { continue }
                for index in 1...document.numberOfPages {
                    guard let page = document.page(at: index) else { continue }
                    let size = displayedSize(page)
                    pages.append(PrintPage(size: size) { context, rect in
                        guard let page = document.page(at: index) else { return }
                        context.saveGState()
                        context.concatenate(page.getDrawingTransform(.cropBox, rect: rect, rotate: 0, preserveAspectRatio: true))
                        context.drawPDFPage(page)
                        context.restoreGState()
                    })
                }
            case .image:
                guard let image = thumbnail(at: input.url) else { continue }
                let size = CGSize(width: image.width, height: image.height)
                pages.append(PrintPage(size: size) { context, rect in
                    let scale = min(rect.width / size.width, rect.height / size.height)
                    let width = size.width * scale
                    let height = size.height * scale
                    let fitted = CGRect(
                        x: rect.midX - width / 2,
                        y: rect.midY - height / 2,
                        width: width,
                        height: height
                    )
                    context.interpolationQuality = .high
                    context.draw(image, in: fitted)
                })
            case .ofd, .xml:
                continue
            }
            if pages.count > maximumPages { break }
        }
        return pages
    }

    private static func displayedSize(_ page: CGPDFPage) -> CGSize {
        let box = page.getBoxRect(.cropBox)
        let rotation = page.rotationAngle % 360
        if rotation == 90 || rotation == 270 {
            return CGSize(width: box.height, height: box.width)
        }
        return box.size
    }

    private static func slotCount(for pageSize: CGSize, layout: InvoicePrintLayout, content: CGSize) -> Int {
        switch layout {
        case .one: return 1
        case .two: return 2
        case .four: return 4
        case .automatic:
            let quarter = CGSize(width: (content.width - gap) / 2, height: (content.height - gap) / 2)
            if fit(pageSize, in: quarter) >= 0.72 { return 4 }
            let half = CGSize(width: content.width, height: (content.height - gap) / 2)
            if fit(pageSize, in: half) >= 0.42 { return 2 }
            return 1
        }
    }

    private static func fit(_ page: CGSize, in slot: CGSize) -> CGFloat {
        guard page.width > 1, page.height > 1 else { return 0 }
        return min(slot.width / page.width, slot.height / page.height)
    }

    private static func slots(count: Int, content: CGRect) -> [CGRect] {
        switch count {
        case 2:
            let height = (content.height - gap) / 2
            return [
                CGRect(x: content.minX, y: content.minY + height + gap, width: content.width, height: height),
                CGRect(x: content.minX, y: content.minY, width: content.width, height: height),
            ]
        case 4:
            let width = (content.width - gap) / 2
            let height = (content.height - gap) / 2
            return [
                CGRect(x: content.minX, y: content.minY + height + gap, width: width, height: height),
                CGRect(x: content.minX + width + gap, y: content.minY + height + gap, width: width, height: height),
                CGRect(x: content.minX, y: content.minY, width: width, height: height),
                CGRect(x: content.minX + width + gap, y: content.minY, width: width, height: height),
            ]
        default:
            return [content]
        }
    }

    private static func draw(_ page: PrintPage, in rect: CGRect, context: CGContext) {
        page.draw(context, rect)
    }

    private static func drawGuides(count: Int, content: CGRect, context: CGContext) {
        context.saveGState()
        context.setStrokeColor(CGColor(gray: 0.65, alpha: 1))
        context.setLineWidth(0.6)
        context.setLineDash(phase: 0, lengths: [3, 3])
        if count >= 2 {
            let y = content.midY
            context.move(to: CGPoint(x: content.minX, y: y))
            context.addLine(to: CGPoint(x: content.maxX, y: y))
        }
        if count >= 4 {
            let x = content.midX
            context.move(to: CGPoint(x: x, y: content.minY))
            context.addLine(to: CGPoint(x: x, y: content.maxY))
        }
        context.strokePath()
        context.restoreGState()
    }

    private static func thumbnail(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}

enum InvoiceComposerError: Error, Equatable {
    case nothingToPrint
    case tooManyPages
    case cannotCreate
}
