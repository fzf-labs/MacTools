import AppKit
import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import Vision

enum InvoiceFileCollector {
    static let allowedExtensions: Set<String> = [
        "pdf", "ofd", "xml", "jpg", "jpeg", "png", "tif", "tiff", "heic", "heif",
    ]
    static let fileLimit = 400

    static func collect(urls: [URL], limit: Int = fileLimit) -> [URL] {
        var result: [URL] = []
        var seen = Set<String>()
        func append(_ url: URL) {
            guard result.count < limit else { return }
            let path = url.standardizedFileURL.resolvingSymlinksInPath().path
            guard seen.insert(path).inserted, isAllowedFile(url) else { return }
            result.append(url)
        }
        for url in urls where result.count < limit {
            if isDirectory(url), !isPackage(url) {
                for child in descendants(of: url) {
                    append(child)
                    if result.count >= limit { break }
                }
            } else {
                append(url)
            }
        }
        return result
    }

    private static func isAllowedFile(_ url: URL) -> Bool {
        guard !isDirectory(url), !isSymbolicLink(url) else { return false }
        let name = url.lastPathComponent
        guard !name.hasPrefix(".") else { return false }
        return allowedExtensions.contains(url.pathExtension.lowercased())
    }

    private static func descendants(of directory: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey, .isHiddenKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }
        var files: [URL] = []
        for case let url as URL in enumerator {
            let skipsChildren = url.lastPathComponent.hasPrefix(".") || isSymbolicLink(url) || isPackage(url)
            if skipsChildren {
                // Calling skipDescendants() on a file makes this enumerator skip the next directory.
                if isDirectory(url) { enumerator.skipDescendants() }
                continue
            }
            if isAllowedFile(url) { files.append(url) }
        }
        return files.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    private static func isPackage(_ url: URL) -> Bool {
        let packaged = ["app", "bundle", "plugin", "framework", "kext", "appex"]
        if packaged.contains(url.pathExtension.lowercased()) { return true }
        return (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) == true
    }

    private static func isSymbolicLink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
    }
}

enum InvoiceFileReader {
    static let maximumFileBytes = 40 * 1024 * 1024

    static func load(
        urls: [URL],
        excluding: Set<String> = [],
        allowsOCR: Bool = true,
        isCancelled: @Sendable () -> Bool = { false }
    ) -> (files: [InvoiceLoadedFile], skippedLarge: Int) {
        var files: [InvoiceLoadedFile] = []
        var skippedLarge = 0
        for url in InvoiceFileCollector.collect(urls: urls) {
            if isCancelled() { break }
            let path = url.standardizedFileURL.path
            if excluding.contains(path) { continue }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if size > maximumFileBytes {
                skippedLarge += 1
                continue
            }
            if let file = loadOne(url, allowsOCR: allowsOCR) {
                files.append(file)
            }
        }
        return (files, skippedLarge)
    }

    static func loadOne(_ url: URL, allowsOCR: Bool) -> InvoiceLoadedFile? {
        switch url.pathExtension.lowercased() {
        case "pdf":
            return loadPDF(url, allowsOCR: allowsOCR)
        case "ofd":
            return loadOFD(url)
        case "xml":
            return loadXML(url)
        case "jpg", "jpeg", "png", "tif", "tiff", "heic", "heif":
            return loadImage(url, allowsOCR: allowsOCR)
        default:
            return nil
        }
    }

    private static func loadPDF(_ url: URL, allowsOCR: Bool) -> InvoiceLoadedFile? {
        guard let document = PDFDocument(url: url) else { return nil }
        if document.isLocked {
            return makeFile(url: url, kind: .pdf, pageCount: 0, record: noted("文件已加密，无法读取"), canPrint: false, usedOCR: false)
        }
        let pageCount = document.pageCount
        var parts: [String] = []
        for index in 0..<pageCount {
            if let text = document.page(at: index)?.string, !text.isEmpty {
                parts.append(text)
            }
        }
        var record = InvoiceTextParser.parse(parts.joined(separator: "\n"))
        var usedOCR = false
        if allowsOCR, record.recognition != .recognized, parts.joined().count < 80 {
            let ocr = recognizePDF(document, limit: min(pageCount, 2))
            if !ocr.isEmpty {
                record = record.fillingMissing(from: InvoiceTextParser.parse(ocr))
                if record.note == nil { record.note = "由本地文字识别得到，请核对" }
                usedOCR = true
            }
        }
        return makeFile(url: url, kind: .pdf, pageCount: pageCount, record: record, canPrint: pageCount > 0, usedOCR: usedOCR)
    }

    private static func loadXML(_ url: URL) -> InvoiceLoadedFile? {
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]) else { return nil }
        let record = InvoiceXMLParser.parse(data) ?? InvoiceTextParser.parse(String(decoding: data, as: UTF8.self))
        return makeFile(url: url, kind: .xml, pageCount: 0, record: record, canPrint: false, usedOCR: false)
    }

    private static func loadOFD(_ url: URL) -> InvoiceLoadedFile? {
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]),
              let entries = try? InvoiceArchive.extractDocuments(from: data) else {
            return makeFile(url: url, kind: .ofd, pageCount: 0, record: noted("无法读取 OFD"), canPrint: false, usedOCR: false)
        }
        var structured = InvoiceRecord.empty
        var textParts: [String] = []
        var pageCount = 0
        for entry in entries {
            let lower = entry.name.lowercased()
            if lower.hasSuffix(".xml") {
                if lower.contains("content.xml") { pageCount += 1 }
                if let parsed = InvoiceXMLParser.parse(entry.data) {
                    structured = structured.recognition == .unrecognized ? parsed : structured.fillingMissing(from: parsed)
                }
                if let text = String(data: entry.data, encoding: .utf8) {
                    textParts.append(strippedTags(text))
                }
            }
        }
        let fromText = InvoiceTextParser.parse(textParts.joined(separator: "\n"))
        let record = structured.recognition == .unrecognized ? fromText : structured.fillingMissing(from: fromText)
        return makeFile(url: url, kind: .ofd, pageCount: pageCount, record: record, canPrint: false, usedOCR: false)
    }

    private static func loadImage(_ url: URL, allowsOCR: Bool) -> InvoiceLoadedFile? {
        guard CGImageSourceCreateWithURL(url as CFURL, nil) != nil else { return nil }
        var record = InvoiceRecord.empty
        var usedOCR = false
        if allowsOCR, let image = image(at: url) {
            let text = recognize(image)
            if !text.isEmpty {
                record = InvoiceTextParser.parse(text)
                if record.note == nil { record.note = "由本地文字识别得到，请核对" }
                usedOCR = true
            }
        }
        return makeFile(url: url, kind: .image, pageCount: 1, record: record, canPrint: true, usedOCR: usedOCR)
    }

    private static func makeFile(
        url: URL,
        kind: InvoiceFileKind,
        pageCount: Int,
        record: InvoiceRecord,
        canPrint: Bool,
        usedOCR: Bool
    ) -> InvoiceLoadedFile {
        InvoiceLoadedFile(
            sourceURL: url,
            displayName: url.lastPathComponent,
            kind: kind,
            pageCount: pageCount,
            record: record,
            canPrint: canPrint,
            usedOCR: usedOCR
        )
    }

    private static func noted(_ note: String) -> InvoiceRecord {
        var record = InvoiceRecord.empty
        record.note = note
        return record
    }

    private static func strippedTags(_ xml: String) -> String {
        xml.replacingOccurrences(of: #"<[^>]+>"#, with: "\n", options: .regularExpression)
    }

    private static func recognizePDF(_ document: PDFDocument, limit: Int) -> String {
        var lines: [String] = []
        for index in 0..<limit {
            guard let page = document.page(at: index) else { continue }
            let bounds = page.bounds(for: .mediaBox)
            let longest = max(bounds.width, bounds.height)
            let scale = longest > 0 ? min(2, 1800 / longest) : 1
            let size = CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
            let image = page.thumbnail(of: size, for: .mediaBox)
            if let cgImage = cgImage(from: image) {
                let text = recognize(cgImage)
                if !text.isEmpty { lines.append(text) }
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func image(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1800] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }

    private static func cgImage(from image: NSImage) -> CGImage? {
        var rect = CGRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    private static func recognize(_ image: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            request.recognitionLanguages = []
            do {
                try handler.perform([request])
            } catch {
                return ""
            }
        }
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}
