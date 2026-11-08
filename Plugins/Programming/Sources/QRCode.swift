import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

enum QRCorrectionLevel: String, CaseIterable, Identifiable, Sendable {
    case low = "L"
    case medium = "M"
    case quartile = "Q"
    case high = "H"

    var id: String { rawValue }

    /// Byte-mode capacity of the largest QR code. Input beyond this cannot be encoded.
    var maximumBytes: Int {
        switch self {
        case .low: 2_953
        case .medium: 2_331
        case .quartile: 1_663
        case .high: 1_273
        }
    }
}

enum QRWiFiSecurity: String, CaseIterable, Identifiable, Sendable {
    case wpa
    case wep
    case none

    var id: String { rawValue }

    var payloadToken: String {
        switch self {
        case .wpa: "WPA"
        case .wep: "WEP"
        case .none: "nopass"
        }
    }
}

enum QRCodeKind: String, CaseIterable, Identifiable, Sendable {
    case text
    case wifi

    var id: String { rawValue }
}

struct QRCodeRequest: Equatable, Sendable {
    var kind: QRCodeKind = .text
    var text = ""
    var ssid = ""
    var password = ""
    var security: QRWiFiSecurity = .wpa
    var hidden = false

    var payload: String? {
        switch kind {
        case .text:
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        case .wifi:
            return QRWiFiPayload.make(
                ssid: ssid,
                password: password,
                security: security,
                hidden: hidden
            )
        }
    }
}

struct QRWiFiNetwork: Equatable, Sendable {
    var security: String
    var ssid: String
    var password: String
    var hidden: Bool
}

enum QRWiFiPayload {
    static func make(ssid: String, password: String, security: QRWiFiSecurity, hidden: Bool) -> String? {
        let name = ssid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let secret = security == .none ? "" : password
        return "WIFI:T:\(security.payloadToken);S:\(escape(name));P:\(escape(secret));H:\(hidden ? "true" : "false");;"
    }

    static func parse(_ payload: String) -> QRWiFiNetwork? {
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("WIFI:") else { return nil }
        let fields = fields(in: String(trimmed.dropFirst("WIFI:".count)))
        guard let ssid = fields["S"], !ssid.isEmpty else { return nil }
        let hidden = fields["H"]?.caseInsensitiveCompare("true") == .orderedSame
        return QRWiFiNetwork(
            security: fields["T"]?.isEmpty == false ? fields["T"]! : "nopass",
            ssid: ssid,
            password: fields["P"] ?? "",
            hidden: hidden
        )
    }

    /// Escapes the characters reserved by the Wi-Fi QR configuration format.
    static func escape(_ value: String) -> String {
        var result = ""
        result.reserveCapacity(value.count)
        let reserved: Set<Character> = ["\\", ";", ",", ":", "\""]
        for character in value {
            if reserved.contains(character) {
                result.append("\\")
            }
            result.append(character)
        }
        return result
    }

    private static func fields(in body: String) -> [String: String] {
        var fields: [String: String] = [:]
        var key = ""
        var value = ""
        var readingValue = false
        var escaped = false

        func commit() {
            if !key.isEmpty {
                fields[key] = value
            }
            key = ""
            value = ""
            readingValue = false
        }

        for character in body {
            if escaped {
                if readingValue { value.append(character) } else { key.append(character) }
                escaped = false
                continue
            }
            if character == "\\" {
                escaped = true
                continue
            }
            if character == ";" {
                commit()
                continue
            }
            if character == ":", !readingValue {
                readingValue = true
                continue
            }
            if readingValue { value.append(character) } else { key.append(character) }
        }
        commit()
        return fields
    }
}

enum QRCodeLink {
    static func url(in payload: String) -> URL? {
        let trimmed = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.utf8.count < 8_192,
              !trimmed.contains(where: \.isNewline),
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.isEmpty else {
            return nil
        }
        return components.url
    }
}

enum QRCodeMeaning: Equatable, Sendable {
    case wifi(QRWiFiNetwork)
    case link(URL)
    case text(String)

    static func interpret(_ payload: String) -> QRCodeMeaning {
        if let network = QRWiFiPayload.parse(payload) {
            return .wifi(network)
        }
        if let url = QRCodeLink.url(in: payload) {
            return .link(url)
        }
        return .text(payload)
    }
}

enum QRCodeFilename {
    static func make(for request: QRCodeRequest, fallback: String) -> String {
        let base: String
        switch request.kind {
        case .wifi:
            base = sanitize(request.ssid, fallback: fallback)
        case .text:
            let trimmed = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let host = QRCodeLink.url(in: trimmed)?.host, !host.isEmpty {
                base = sanitize(host, fallback: fallback)
            } else {
                let line = trimmed.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
                base = sanitize(line, fallback: fallback)
            }
        }
        return base + ".png"
    }

    private static func sanitize(_ raw: String, fallback: String) -> String {
        let illegal = CharacterSet(charactersIn: "/\\:?%*|\"<>")
            .union(.controlCharacters)
            .union(.newlines)
        let collapsed = raw
            .components(separatedBy: illegal)
            .joined(separator: " ")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        var name = String(collapsed.prefix(40)).trimmingCharacters(in: CharacterSet.whitespaces.union(.init(charactersIn: ".")))
        if name.isEmpty {
            name = usableFallback(fallback)
        }
        if name.lowercased().hasSuffix(".png") {
            name = String(name.dropLast(4)).trimmingCharacters(in: .whitespaces)
            if name.isEmpty { name = usableFallback(fallback) }
        }
        return name
    }

    private static func usableFallback(_ fallback: String) -> String {
        let trimmed = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "QR Code" : trimmed
    }
}

enum QRCodeFailure: Error, Equatable, Sendable {
    case empty
    case tooLong
    case encodeFailed
}

struct QRCodeImage: Equatable, Sendable {
    var png: Data
    var pixelSize: Int
    var moduleCount: Int
}

struct QRCodeScan: Equatable, Sendable {
    var previewJPEG: Data?
    var values: [String]
}

enum QRCodeScanError: Error, Equatable, Sendable {
    case unreadable
}

enum QRCodeCodec {
    static let quietZoneModules = 4
    static let maximumImageBytes = 30 * 1024 * 1024
    private static let exportMinimumPixels = 1_024

    static func generate(_ payload: String, correction: QRCorrectionLevel) -> Result<QRCodeImage, QRCodeFailure> {
        let bytes = Data(payload.utf8)
        guard !bytes.isEmpty else { return .failure(.empty) }
        guard bytes.count <= correction.maximumBytes else { return .failure(.tooLong) }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = bytes
        filter.correctionLevel = correction.rawValue
        guard let output = filter.outputImage else { return .failure(.encodeFailed) }
        let extent = output.extent.integral
        let moduleCount = Int(extent.width)
        guard moduleCount > 0, Int(extent.height) == moduleCount, !extent.isInfinite else {
            return .failure(.encodeFailed)
        }
        guard let modules = QRCodeRenderer.shared.context.createCGImage(output, from: extent) else {
            return .failure(.encodeFailed)
        }
        let span = moduleCount + quietZoneModules * 2
        let scale = max(1, Int((Double(exportMinimumPixels) / Double(span)).rounded(.up)))
        guard let raster = rasterize(modules: modules, moduleCount: moduleCount, pixelsPerModule: scale),
              let png = pngData(raster) else {
            return .failure(.encodeFailed)
        }
        return .success(QRCodeImage(png: png, pixelSize: span * scale, moduleCount: moduleCount))
    }

    static func scan(_ data: Data) -> Result<QRCodeScan, QRCodeScanError> {
        guard !data.isEmpty, data.count <= maximumImageBytes, var image = thumbnail(from: data, maxPixel: 1_600) else {
            return .failure(.unreadable)
        }
        let longestSide = max(image.width, image.height)
        if longestSide < 720 {
            let factor = max(2, Int((720.0 / Double(longestSide)).rounded(.up)))
            if let scaled = scale(image, factor: factor) {
                image = scaled
            }
        }
        return .success(QRCodeScan(previewJPEG: jpegData(image), values: barcodes(in: image)))
    }

    static func imageData(at url: URL) -> Data? {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size > 0,
              size <= maximumImageBytes else {
            return nil
        }
        return try? Data(contentsOf: url, options: .mappedIfSafe)
    }

    /// Draws an integer quiet zone so cameras can find the code against any background.
    private static func rasterize(modules: CGImage, moduleCount: Int, pixelsPerModule: Int) -> CGImage? {
        let span = moduleCount + quietZoneModules * 2
        let pixels = span * pixelsPerModule
        guard let context = CGContext(
            data: nil,
            width: pixels,
            height: pixels,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .none
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: pixels, height: pixels))
        let origin = CGFloat(quietZoneModules * pixelsPerModule)
        let side = CGFloat(moduleCount * pixelsPerModule)
        context.draw(modules, in: CGRect(x: origin, y: origin, width: side, height: side))
        return context.makeImage()
    }

    private static func thumbnail(from data: Data, maxPixel: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private static func scale(_ image: CGImage, factor: Int) -> CGImage? {
        guard factor > 1 else { return image }
        let width = image.width * factor
        let height = image.height * factor
        guard width <= 4_096, height <= 4_096, let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    private static func barcodes(in image: CGImage) -> [String] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        let observations = (request.results ?? []).sorted { lhs, rhs in
            if lhs.boundingBox.minY != rhs.boundingBox.minY {
                return lhs.boundingBox.minY > rhs.boundingBox.minY
            }
            return lhs.boundingBox.minX < rhs.boundingBox.minX
        }
        var seen = Set<String>()
        var values: [String] = []
        for observation in observations {
            let value = observation.payloadStringValue
                ?? String(data: observation.payloadData ?? Data(), encoding: .utf8)
            guard let value, !value.isEmpty, seen.insert(value).inserted else { continue }
            values.append(value)
        }
        return values
    }

    private static func pngData(_ image: CGImage) -> Data? {
        imageData(image, type: .png, properties: nil)
    }

    private static func jpegData(_ image: CGImage) -> Data? {
        imageData(
            image,
            type: .jpeg,
            properties: [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary
        )
    }

    private static func imageData(_ image: CGImage, type: UTType, properties: CFDictionary?) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, properties)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}

/// Shared because `CIContext` can render concurrently and is not marked `Sendable`.
private final class QRCodeRenderer: @unchecked Sendable {
    static let shared = QRCodeRenderer()
    let context = CIContext(options: [.cacheIntermediates: false])
}

@MainActor
enum QRCodeClipboard {
    @discardableResult
    static func writePNG(_ png: Data, to pasteboard: NSPasteboard = .general) -> Bool {
        guard NSImage(data: png) != nil else { return false }
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        if let tiff = NSImage(data: png)?.tiffRepresentation {
            item.setData(tiff, forType: .tiff)
        }
        return pasteboard.writeObjects([item])
    }

    static func imageData(from pasteboard: NSPasteboard = .general) -> Data? {
        if let png = pasteboard.data(forType: .png), !png.isEmpty { return png }
        if let tiff = pasteboard.data(forType: .tiff), !tiff.isEmpty { return tiff }
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingContentsConformToTypes: [UTType.image.identifier],
        ]
        if let url = pasteboard.readObjects(forClasses: [NSURL.self], options: options)?.first as? URL,
           let data = QRCodeCodec.imageData(at: url) {
            return data
        }
        if let image = NSImage(pasteboard: pasteboard), let tiff = image.tiffRepresentation, !tiff.isEmpty {
            return tiff
        }
        return nil
    }
}
