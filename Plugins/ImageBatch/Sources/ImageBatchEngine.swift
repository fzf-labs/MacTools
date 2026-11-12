import AppKit
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImageBatchEngineError: LocalizedError, Sendable {
    case fileNotFound(URL)
    case isSymbolicLinkOrPackage(URL)
    case unsupportedFormat(URL)
    case imageTooLarge(width: Int, height: Int)
    case multiFrameImageRejected(URL)
    case cannotDecodeImage(URL)
    case cannotCreateDestination(URL)
    case destinationFinalizeFailed(URL)
    case emptyQueue
    case invalidParameters(String)
    case targetSizeUnreachable(Int)
    case encoderUnavailable(ImageBatchOutputFormat)

    public var errorDescription: String? {
        switch self {
        case let .fileNotFound(url):
            return "文件不存在: \(url.lastPathComponent)"
        case let .isSymbolicLinkOrPackage(url):
            return "不支持符号链接或文件包: \(url.lastPathComponent)"
        case let .unsupportedFormat(url):
            return "无法识别的图片格式: \(url.lastPathComponent)"
        case let .imageTooLarge(width, height):
            return "图片像素过大 (\(width) × \(height) > 6400万像素)，已被跳过"
        case let .multiFrameImageRejected(url):
            return "多帧动图不支持单图变换，请使用其他工具: \(url.lastPathComponent)"
        case let .cannotDecodeImage(url):
            return "无法解码图片: \(url.lastPathComponent)"
        case let .cannotCreateDestination(url):
            return "无法创建输出文件: \(url.lastPathComponent)"
        case let .destinationFinalizeFailed(url):
            return "保存图片失败: \(url.lastPathComponent)"
        case .emptyQueue:
            return "待处理队列为空"
        case let .invalidParameters(message):
            return message
        case let .targetSizeUnreachable(kilobytes):
            return "无法在当前尺寸下压缩到 \(kilobytes) KB，请先缩小图片。"
        case let .encoderUnavailable(format):
            return "当前系统无法导出 \(format.displayName) 格式。"
        }
    }
}

public struct ImageBatchEngine: Sendable {
    public static let maxPixelLimit = 64_000_000 // 64 MP guard

    public init() {}

    // MARK: - Validation & Inspection

    public func inspectImage(at url: URL) throws -> (size: CGSize, isMultiFrame: Bool, format: ImageBatchOutputFormat?) {
        let source = try imageSource(at: url)
        return try inspect(source, at: url)
    }

    private func imageSource(at url: URL) throws -> CGImageSource {
        let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isPackageKey, .isRegularFileKey])
        guard values.isSymbolicLink != true, values.isPackage != true, values.isRegularFile == true else {
            throw ImageBatchEngineError.isSymbolicLinkOrPackage(url)
        }
        guard let source = CGImageSourceCreateWithURL(
            url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary
        ), let identifier = CGImageSourceGetType(source) as String?,
           let type = UTType(identifier), type.conforms(to: .image),
           identifier != UTType.svg.identifier, identifier != UTType.ico.identifier else {
            throw ImageBatchEngineError.unsupportedFormat(url)
        }
        return source
    }

    private func inspect(
        _ source: CGImageSource, at url: URL
    ) throws -> (size: CGSize, isMultiFrame: Bool, format: ImageBatchOutputFormat?) {
        let count = CGImageSourceGetCount(source)
        guard count > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(
                source, CGImageSourceGetPrimaryImageIndex(source), nil
              ) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else {
            throw ImageBatchEngineError.cannotDecodeImage(url)
        }

        try Self.validatePixelSize(width: width, height: height)
        let orientation = (properties[kCGImagePropertyOrientation] as? UInt32) ?? 1
        let size = (5...8).contains(orientation)
            ? CGSize(width: height, height: width)
            : CGSize(width: width, height: height)
        let identifier = CGImageSourceGetType(source) as String?
        let format = ImageBatchOutputFormat.allCases.first { $0.typeIdentifier == identifier }
        return (size, count > 1, format)
    }

    public func loadUprightCGImage(from url: URL) throws -> CGImage {
        let source = try imageSource(at: url)
        let info = try inspect(source, at: url)
        guard !info.isMultiFrame else {
            throw ImageBatchEngineError.multiFrameImageRejected(url)
        }
        return try thumbnail(from: source, at: url, maxPixelSize: Int(max(info.size.width, info.size.height)))
    }

    func previewImage(from url: URL, maxPixelSize: Int) throws -> CGImage {
        let source = try imageSource(at: url)
        _ = try inspect(source, at: url)
        return try thumbnail(from: source, at: url, maxPixelSize: maxPixelSize)
    }

    private func thumbnail(from source: CGImageSource, at url: URL, maxPixelSize: Int) throws -> CGImage {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(
            source, CGImageSourceGetPrimaryImageIndex(source), options as CFDictionary
        ) else {
            throw ImageBatchEngineError.cannotDecodeImage(url)
        }
        return image
    }

    private static func validatePixelSize(width: Int, height: Int) throws {
        guard width > 0, height > 0, width <= maxPixelLimit / height else {
            throw ImageBatchEngineError.imageTooLarge(width: width, height: height)
        }
    }

    // MARK: - Path Resolution

    static let defaultFilenameSuffix = "_processed"

    static func effectiveFilenameSuffix(_ suffix: String) -> String {
        let sanitized = suffix.replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: "\0", with: "_")
        return sanitized.isEmpty ? defaultFilenameSuffix : sanitized
    }

    /// Resolves an unused destination URL in `outputDirectory` preserving original files without overwriting.
    public func resolveDestinationURL(
        for sourceURL: URL,
        in outputDirectory: URL,
        suffix: String,
        targetExtension: String
    ) -> URL {
        let fm = FileManager.default
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let effectiveSuffix = Self.effectiveFilenameSuffix(suffix)
        let candidateName = "\(baseName)\(effectiveSuffix).\(targetExtension)"
        var destination = outputDirectory.appendingPathComponent(candidateName)

        if !fm.fileExists(atPath: destination.path) && (try? fm.destinationOfSymbolicLink(atPath: destination.path)) == nil {
            return destination
        }

        var counter = 1
        while true {
            let numberedName = "\(baseName)\(effectiveSuffix)_\(counter).\(targetExtension)"
            destination = outputDirectory.appendingPathComponent(numberedName)
            if !fm.fileExists(atPath: destination.path) && (try? fm.destinationOfSymbolicLink(atPath: destination.path)) == nil {
                return destination
            }
            counter += 1
        }
    }

    /// Publishes a complete export only after encoding succeeds.
    func export(
        for sourceURL: URL,
        in directory: URL,
        suffix: String,
        fileExtension: String,
        encode: (URL) throws -> Void
    ) throws -> URL {
        let fileManager = FileManager.default
        let stagingDirectory = directory.appendingPathComponent(".image-batch-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: stagingDirectory, withIntermediateDirectories: false)
        defer { try? fileManager.removeItem(at: stagingDirectory) }
        let stagedFile = stagingDirectory.appendingPathComponent("output").appendingPathExtension(fileExtension)
        try Task.checkCancellation()
        try encode(stagedFile)
        while true {
            try Task.checkCancellation()
            let destination = resolveDestinationURL(
                for: sourceURL, in: directory, suffix: suffix, targetExtension: fileExtension
            )
            do {
                try fileManager.moveItem(at: stagedFile, to: destination)
                return destination
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                continue
            }
        }
    }

    // MARK: - Writing

    public func write(
        image: CGImage,
        to destinationURL: URL,
        format: ImageBatchOutputFormat,
        quality: Double? = nil,
        flattenTransparency: Bool = false
    ) throws {
        guard format.isEncoderAvailable else { throw ImageBatchEngineError.encoderUnavailable(format) }
        let finalImage = imageForEncoding(image, format: format, flattenTransparency: flattenTransparency)
        guard let destination = CGImageDestinationCreateWithURL(
            destinationURL as CFURL,
            format.typeIdentifier as CFString,
            1,
            nil
        ) else {
            throw ImageBatchEngineError.cannotCreateDestination(destinationURL)
        }

        try finalize(destination, image: finalImage, format: format, quality: quality, url: destinationURL)
    }

    private func imageForEncoding(
        _ image: CGImage, format: ImageBatchOutputFormat, flattenTransparency: Bool = false
    ) -> CGImage {
        let hasAlpha = image.alphaInfo == .premultipliedFirst || image.alphaInfo == .premultipliedLast
            || image.alphaInfo == .first || image.alphaInfo == .last || image.alphaInfo == .alphaOnly
        if hasAlpha, flattenTransparency || format == .jpeg || format == .bmp {
            return flattenAlpha(image, backgroundColor: .white) ?? image
        }
        return image
    }

    private func finalize(
        _ destination: CGImageDestination, image: CGImage, format: ImageBatchOutputFormat, quality: Double?, url: URL
    ) throws {
        var properties: [CFString: Any] = [:]
        if let quality, format.supportsLossyQuality {
            properties[kCGImageDestinationLossyCompressionQuality] = max(0.01, min(1.0, quality / 100.0))
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ImageBatchEngineError.destinationFinalizeFailed(url)
        }
    }

    // MARK: - Compression

    public func compress(
        sourceURL: URL,
        destinationURL: URL,
        quality: Double,
        targetKB: Int?
    ) throws {
        let image = try loadUprightCGImage(from: sourceURL)
        guard let format = ImageBatchOutputFormat(filenameExtension: destinationURL.pathExtension),
              format.isEncoderAvailable else {
            throw ImageBatchEngineError.cannotCreateDestination(destinationURL)
        }
        guard let targetKB else {
            try write(image: image, to: destinationURL, format: format, quality: quality)
            return
        }
        guard targetKB > 0, targetKB <= Int.max / 1024, format.supportsLossyQuality else {
            throw ImageBatchEngineError.invalidParameters("请输入有效的目标大小，并选择有损格式。")
        }

        let finalImage = imageForEncoding(image, format: format)
        let limit = targetKB * 1024
        func encode(quality: Double) throws -> Data {
            try Task.checkCancellation()
            let data = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(data, format.typeIdentifier as CFString, 1, nil) else {
                throw ImageBatchEngineError.cannotCreateDestination(destinationURL)
            }
            try finalize(destination, image: finalImage, format: format, quality: quality, url: destinationURL)
            return data as Data
        }

        let maximumQuality = min(100, max(1, quality))
        var best = try encode(quality: maximumQuality)
        if best.count > limit {
            best = try encode(quality: 1)
            guard best.count <= limit else { throw ImageBatchEngineError.targetSizeUnreachable(targetKB) }
            var low = 1.0
            var high = maximumQuality
            for _ in 0..<8 where high - low >= 1 {
                let middle = (low + high) / 2
                let candidate = try encode(quality: middle)
                if candidate.count <= limit {
                    best = candidate
                    low = middle
                } else {
                    high = middle
                }
            }
        }
        try Task.checkCancellation()
        try best.write(to: destinationURL, options: .atomic)
    }

    // MARK: - 2. Convert

    public func convert(
        sourceURL: URL,
        destinationURL: URL,
        format: ImageBatchOutputFormat
    ) throws {
        let image = try loadUprightCGImage(from: sourceURL)
        try write(image: image, to: destinationURL, format: format, quality: 90)
    }

    // MARK: - 3. Resize

    public func resize(
        sourceURL: URL,
        destinationURL: URL,
        mode: ResizeMode,
        targetWidth: Int,
        targetHeight: Int,
        percentage: Double,
        preserveAspect: Bool,
        outputFormat: ImageBatchOutputFormat
    ) throws {
        let image = try loadUprightCGImage(from: sourceURL)
        let originalWidth = Double(image.width)
        let originalHeight = Double(image.height)

        let newWidth: Double
        let newHeight: Double

        switch mode {
        case .percentage:
            let scale = max(0.01, percentage / 100.0)
            newWidth = max(1.0, round(originalWidth * scale))
            newHeight = max(1.0, round(originalHeight * scale))
        case .fixedPixels:
            if preserveAspect {
                let aspect = originalWidth / originalHeight
                if targetWidth > 0 && targetHeight > 0 {
                    let scaleW = Double(targetWidth) / originalWidth
                    let scaleH = Double(targetHeight) / originalHeight
                    let scale = min(scaleW, scaleH)
                    newWidth = max(1.0, round(originalWidth * scale))
                    newHeight = max(1.0, round(originalHeight * scale))
                } else if targetWidth > 0 {
                    newWidth = Double(targetWidth)
                    newHeight = max(1.0, round(Double(targetWidth) / aspect))
                } else if targetHeight > 0 {
                    newHeight = Double(targetHeight)
                    newWidth = max(1.0, round(Double(targetHeight) * aspect))
                } else {
                    newWidth = originalWidth
                    newHeight = originalHeight
                }
            } else {
                newWidth = max(1.0, Double(targetWidth > 0 ? targetWidth : Int(originalWidth)))
                newHeight = max(1.0, Double(targetHeight > 0 ? targetHeight : Int(originalHeight)))
            }
        }

        guard newWidth.isFinite, newHeight.isFinite, newWidth >= 1, newHeight >= 1,
              newWidth * newHeight <= Double(Self.maxPixelLimit) else {
            throw ImageBatchEngineError.invalidParameters("输出尺寸须在 6400 万像素以内。")
        }
        let context = CGContext(
            data: nil,
            width: Int(newWidth),
            height: Int(newHeight),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        guard let context else { throw ImageBatchEngineError.cannotDecodeImage(sourceURL) }

        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: newWidth, height: newHeight))

        guard let scaledImage = context.makeImage() else {
            throw ImageBatchEngineError.cannotDecodeImage(sourceURL)
        }

        try write(image: scaledImage, to: destinationURL, format: outputFormat, quality: 90)
    }

    // MARK: - 4. Watermark

    public func watermark(
        sourceURL: URL,
        destinationURL: URL,
        params: ImageBatchParameters,
        outputFormat: ImageBatchOutputFormat
    ) throws {
        let image = try loadUprightCGImage(from: sourceURL)
        let width = image.width
        let height = image.height

        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        guard let context else { throw ImageBatchEngineError.cannotDecodeImage(sourceURL) }

        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        context.saveGState()
        context.setAlpha(CGFloat(max(0.05, min(1.0, params.watermarkOpacity))))

        if params.watermarkKind == .text {
            guard !params.watermarkText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ImageBatchEngineError.invalidParameters("请输入水印文字。")
            }
            drawTextWatermark(in: context, canvasWidth: width, canvasHeight: height, params: params)
        } else {
            guard !params.watermarkImagePath.isEmpty else {
                throw ImageBatchEngineError.invalidParameters("请选择水印图片。")
            }
            let watermark = try loadUprightCGImage(from: URL(fileURLWithPath: params.watermarkImagePath))
            drawImageWatermark(watermark, in: context, canvasWidth: width, canvasHeight: height, params: params)
        }

        context.restoreGState()

        guard let resultImage = context.makeImage() else {
            throw ImageBatchEngineError.cannotDecodeImage(sourceURL)
        }
        try write(image: resultImage, to: destinationURL, format: outputFormat, quality: 90)
    }

    // MARK: - 5. Rounded Corners

    public func roundedCorners(
        sourceURL: URL,
        destinationURL: URL,
        radiusPercentage: Double,
        outputFormat: ImageBatchOutputFormat
    ) throws {
        let image = try loadUprightCGImage(from: sourceURL)
        let width = image.width
        let height = image.height
        let minDim = min(Double(width), Double(height))
        let radius = minDim * max(0, min(0.5, radiusPercentage / 100))

        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        guard let context else { throw ImageBatchEngineError.cannotDecodeImage(sourceURL) }

        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        context.addPath(path)
        context.clip()
        context.draw(image, in: rect)

        guard let result = context.makeImage() else {
            throw ImageBatchEngineError.cannotDecodeImage(sourceURL)
        }
        try write(image: result, to: destinationURL, format: outputFormat, quality: 90)
    }

    // MARK: - 6. Padding & Border

    public func padding(
        sourceURL: URL,
        destinationURL: URL,
        params: ImageBatchParameters,
        outputFormat: ImageBatchOutputFormat
    ) throws {
        let image = try loadUprightCGImage(from: sourceURL)
        let padT = params.paddingUniform ? params.paddingValue : params.paddingTop
        let padL = params.paddingUniform ? params.paddingValue : params.paddingLeading
        let padB = params.paddingUniform ? params.paddingValue : params.paddingBottom
        let padR = params.paddingUniform ? params.paddingValue : params.paddingTrailing

        guard [padT, padL, padB, padR, params.paddingBorderWidth].allSatisfy({ (0...Self.maxPixelLimit).contains($0) }) else {
            throw ImageBatchEngineError.invalidParameters("留白和边框宽度须为非负数。")
        }
        let newWidth = image.width + padL + padR
        let newHeight = image.height + padT + padB
        try Self.validatePixelSize(width: newWidth, height: newHeight)

        let context = CGContext(
            data: nil,
            width: newWidth,
            height: newHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        guard let context else { throw ImageBatchEngineError.cannotDecodeImage(sourceURL) }

        let bgColor = Self.parseHexColor(params.paddingColorHex, alpha: params.paddingOpacity)
        context.setFillColor(bgColor)
        context.fill(CGRect(x: 0, y: 0, width: newWidth, height: newHeight))

        context.draw(image, in: CGRect(x: padL, y: padB, width: image.width, height: image.height))

        if params.paddingBorderWidth > 0 {
            let borderColor = Self.parseHexColor(params.paddingBorderColorHex, alpha: 1.0)
            context.setStrokeColor(borderColor)
            context.setLineWidth(CGFloat(params.paddingBorderWidth))
            let borderRect = CGRect(
                x: CGFloat(padL),
                y: CGFloat(padB),
                width: CGFloat(image.width),
                height: CGFloat(image.height)
            )
            context.stroke(borderRect)
        }

        guard let result = context.makeImage() else {
            throw ImageBatchEngineError.cannotDecodeImage(sourceURL)
        }
        try write(image: result, to: destinationURL, format: outputFormat, quality: 90)
    }

    // MARK: - 7. Crop Ratio (Centered)

    public func crop(
        sourceURL: URL,
        destinationURL: URL,
        ratio: CropRatio,
        customWidth: Double,
        customHeight: Double,
        outputFormat: ImageBatchOutputFormat
    ) throws {
        let image = try loadUprightCGImage(from: sourceURL)
        let origW = Double(image.width)
        let origH = Double(image.height)

        let targetAspect: Double
        if let multiplier = ratio.aspectMultiplier {
            targetAspect = multiplier.width / multiplier.height
        } else {
            targetAspect = customWidth / customHeight
            guard customWidth > 0, customHeight > 0, targetAspect.isFinite, targetAspect > 0 else {
                throw ImageBatchEngineError.invalidParameters("请输入大于零的裁剪宽高比。")
            }
        }

        var cropW = origW
        var cropH = origW / targetAspect
        if cropH > origH {
            cropH = origH
            cropW = origH * targetAspect
        }

        cropW = max(1, cropW.rounded())
        cropH = max(1, cropH.rounded())
        let originX = floor((origW - cropW) / 2.0)
        let originY = floor((origH - cropH) / 2.0)
        let cropRect = CGRect(x: originX, y: originY, width: cropW, height: cropH)

        guard let cropped = image.cropping(to: cropRect) else {
            throw ImageBatchEngineError.cannotDecodeImage(sourceURL)
        }
        try write(image: cropped, to: destinationURL, format: outputFormat, quality: 90)
    }

    // MARK: - 8. Rotate (Arbitrary angle without clipping)

    public func rotate(
        sourceURL: URL,
        destinationURL: URL,
        degrees: Double,
        outputFormat: ImageBatchOutputFormat
    ) throws {
        let image = try loadUprightCGImage(from: sourceURL)
        guard degrees.isFinite else {
            throw ImageBatchEngineError.invalidParameters("请输入有效的旋转角度。")
        }
        let radians = -degrees.truncatingRemainder(dividingBy: 360) * .pi / 180.0

        let origW = Double(image.width)
        let origH = Double(image.height)

        // Bounding box of rotated rectangle
        var cosA = abs(cos(radians))
        var sinA = abs(sin(radians))
        if cosA < 1e-10 {
            cosA = 0
            sinA = 1
        }
        if sinA < 1e-10 {
            sinA = 0
            cosA = 1
        }
        let newW = max(1, Int(ceil(origW * cosA + origH * sinA)))
        let newH = max(1, Int(ceil(origW * sinA + origH * cosA)))
        try Self.validatePixelSize(width: newW, height: newH)

        let context = CGContext(
            data: nil,
            width: newW,
            height: newH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        guard let context else { throw ImageBatchEngineError.cannotDecodeImage(sourceURL) }

        context.translateBy(x: CGFloat(newW) / 2.0, y: CGFloat(newH) / 2.0)
        context.rotate(by: CGFloat(radians))
        context.draw(image, in: CGRect(x: -origW / 2.0, y: -origH / 2.0, width: origW, height: origH))

        guard let result = context.makeImage() else {
            throw ImageBatchEngineError.cannotDecodeImage(sourceURL)
        }
        try write(image: result, to: destinationURL, format: outputFormat, quality: 90)
    }

    // MARK: - 9. Flip

    public func flip(
        sourceURL: URL,
        destinationURL: URL,
        direction: FlipDirection,
        outputFormat: ImageBatchOutputFormat
    ) throws {
        let image = try loadUprightCGImage(from: sourceURL)
        let width = image.width
        let height = image.height

        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        guard let context else { throw ImageBatchEngineError.cannotDecodeImage(sourceURL) }

        switch direction {
        case .horizontal:
            context.translateBy(x: CGFloat(width), y: 0)
            context.scaleBy(x: -1.0, y: 1.0)
        case .vertical:
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1.0, y: -1.0)
        }

        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let result = context.makeImage() else {
            throw ImageBatchEngineError.cannotDecodeImage(sourceURL)
        }
        try write(image: result, to: destinationURL, format: outputFormat, quality: 90)
    }

    // MARK: - 10. Merge to Single Image

    public func mergeImages(
        sourceURLs: [URL],
        destinationURL: URL,
        direction: MergeDirection,
        spacing: Int,
        backgroundColorHex: String,
        outputFormat: ImageBatchOutputFormat
    ) throws {
        guard !sourceURLs.isEmpty else { throw ImageBatchEngineError.emptyQueue }

        guard (0...Self.maxPixelLimit).contains(spacing) else {
            throw ImageBatchEngineError.invalidParameters("拼接间距须为非负数。")
        }
        var totalWidth = 0
        var totalHeight = 0
        for (index, url) in sourceURLs.enumerated() {
            try Task.checkCancellation()
            let info = try inspectImage(at: url)
            guard !info.isMultiFrame else { throw ImageBatchEngineError.multiFrameImageRejected(url) }
            let gap = index == 0 ? 0 : spacing
            switch direction {
            case .vertical:
                totalWidth = max(totalWidth, Int(info.size.width))
                totalHeight += Int(info.size.height) + gap
            case .horizontal:
                totalWidth += Int(info.size.width) + gap
                totalHeight = max(totalHeight, Int(info.size.height))
            }
            try Self.validatePixelSize(width: totalWidth, height: totalHeight)
        }

        let context = CGContext(
            data: nil,
            width: totalWidth,
            height: totalHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        guard let context else { throw ImageBatchEngineError.cannotCreateDestination(destinationURL) }

        let bgColor = Self.parseHexColor(backgroundColorHex, alpha: 1.0)
        context.setFillColor(bgColor)
        context.fill(CGRect(x: 0, y: 0, width: totalWidth, height: totalHeight))

        var offset = 0
        for url in sourceURLs {
            try Task.checkCancellation()
            try autoreleasepool {
                let image = try loadUprightCGImage(from: url)
                let origin: CGPoint
                switch direction {
                case .vertical:
                    origin = CGPoint(x: (totalWidth - image.width) / 2, y: totalHeight - offset - image.height)
                    offset += image.height + spacing
                case .horizontal:
                    origin = CGPoint(x: offset, y: (totalHeight - image.height) / 2)
                    offset += image.width + spacing
                }
                let frame = CGRect(origin: origin, size: CGSize(width: image.width, height: image.height))
                guard CGRect(x: 0, y: 0, width: totalWidth, height: totalHeight).contains(frame) else {
                    throw ImageBatchEngineError.cannotDecodeImage(url)
                }
                context.draw(image, in: frame)
            }
        }

        guard let result = context.makeImage() else {
            throw ImageBatchEngineError.cannotCreateDestination(destinationURL)
        }
        try write(image: result, to: destinationURL, format: outputFormat, quality: 90)
    }

    // MARK: - 11. Merge to PDF

    public func mergeToPDF(sourceURLs: [URL], destinationURL: URL) throws {
        guard !sourceURLs.isEmpty else { throw ImageBatchEngineError.emptyQueue }

        guard let pdf = CGContext(destinationURL as CFURL, mediaBox: nil, nil) else {
            throw ImageBatchEngineError.cannotCreateDestination(destinationURL)
        }
        do {
            defer { pdf.closePDF() }
            try appendPDFPages(sourceURLs, to: pdf)
        }
        guard CGPDFDocument(destinationURL as CFURL)?.numberOfPages == sourceURLs.count else {
            throw ImageBatchEngineError.destinationFinalizeFailed(destinationURL)
        }
    }

    private func appendPDFPages(_ sourceURLs: [URL], to pdf: CGContext) throws {
        for url in sourceURLs {
            try Task.checkCancellation()
            try autoreleasepool {
                let image = try loadUprightCGImage(from: url)
                var bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
                let mediaBox = withUnsafeBytes(of: &bounds) { Data($0) }
                pdf.beginPDFPage([kCGPDFContextMediaBox: mediaBox] as CFDictionary)
                pdf.draw(image, in: bounds)
                pdf.endPDFPage()
            }
        }
    }

    // MARK: - 12. Merge to GIF

    public func mergeToGIF(
        sourceURLs: [URL],
        destinationURL: URL,
        frameDelay: Double,
        loopCount: Int
    ) throws {
        guard !sourceURLs.isEmpty else { throw ImageBatchEngineError.emptyQueue }

        guard frameDelay.isFinite, loopCount >= 0 else {
            throw ImageBatchEngineError.invalidParameters("请输入有效的帧间隔和循环次数。")
        }
        let size = try inspectImage(at: sourceURLs[0]).size
        let targetWidth = Int(size.width)
        let targetHeight = Int(size.height)

        guard let destination = CGImageDestinationCreateWithURL(
            destinationURL as CFURL,
            UTType.gif.identifier as CFString,
            sourceURLs.count,
            nil
        ) else {
            throw ImageBatchEngineError.cannotCreateDestination(destinationURL)
        }

        let fileProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFLoopCount: loopCount
            ]
        ]
        CGImageDestinationSetProperties(destination, fileProperties as CFDictionary)

        let frameProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: max(0.02, frameDelay)
            ]
        ]

        for url in sourceURLs {
            try Task.checkCancellation()
            try autoreleasepool {
                let image = try loadUprightCGImage(from: url)
                if image.width == targetWidth, image.height == targetHeight {
                    CGImageDestinationAddImage(destination, image, frameProperties as CFDictionary)
                    return
                }
                guard let context = CGContext(
                    data: nil, width: targetWidth, height: targetHeight, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else {
                    throw ImageBatchEngineError.cannotCreateDestination(destinationURL)
                }
                let scale = min(size.width / CGFloat(image.width), size.height / CGFloat(image.height))
                let width = CGFloat(image.width) * scale
                let height = CGFloat(image.height) * scale
                context.interpolationQuality = .high
                context.draw(image, in: CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height))
                guard let frame = context.makeImage() else {
                    throw ImageBatchEngineError.cannotDecodeImage(url)
                }
                CGImageDestinationAddImage(destination, frame, frameProperties as CFDictionary)
            }
        }

        guard CGImageDestinationFinalize(destination) else {
            throw ImageBatchEngineError.destinationFinalizeFailed(destinationURL)
        }
    }

    // MARK: - 13. Manual Crop (Direct Execution on given rect)

    public func manualCrop(
        sourceURL: URL,
        destinationURL: URL,
        cropRect: CGRect,
        outputFormat: ImageBatchOutputFormat
    ) throws {
        let image = try loadUprightCGImage(from: sourceURL)
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard cropRect.width > 0, cropRect.height > 0, bounds.contains(cropRect),
              let cropped = image.cropping(to: cropRect) else {
            throw ImageBatchEngineError.invalidParameters("裁剪选区超出图片范围。")
        }
        try write(image: cropped, to: destinationURL, format: outputFormat, quality: 90)
    }

    // MARK: - Helpers

    private func flattenAlpha(_ image: CGImage, backgroundColor: NSColor) -> CGImage? {
        let width = image.width
        let height = image.height
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )
        guard let context else { return nil }
        context.setFillColor(backgroundColor.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    private func drawTextWatermark(
        in context: CGContext,
        canvasWidth: Int,
        canvasHeight: Int,
        params: ImageBatchParameters
    ) {
        let font = NSFont.systemFont(ofSize: CGFloat(params.watermarkTextSize), weight: .bold)
        let textColor = NSColor(cgColor: Self.parseHexColor(params.watermarkTextColorHex, alpha: 1.0)) ?? .white
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor
        ]
        let attrString = NSAttributedString(string: params.watermarkText, attributes: attributes)
        let line = CTLineCreateWithAttributedString(attrString)
        let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)

        if params.watermarkIsTiled {
            let stepX = bounds.width + 120
            let stepY = bounds.height + 80
            var y: CGFloat = 0
            while y < CGFloat(canvasHeight) + stepY {
                var x: CGFloat = 0
                while x < CGFloat(canvasWidth) + stepX {
                    context.saveGState()
                    context.translateBy(x: x, y: y)
                    context.rotate(by: CGFloat(params.watermarkRotation * .pi / 180.0))
                    context.textPosition = CGPoint(x: -bounds.width / 2.0, y: -bounds.height / 2.0)
                    CTLineDraw(line, context)
                    context.restoreGState()
                    x += stepX
                }
                y += stepY
            }
        } else {
            let pos = computeWatermarkAnchor(
                position: params.watermarkPosition,
                canvasWidth: CGFloat(canvasWidth),
                canvasHeight: CGFloat(canvasHeight),
                contentWidth: bounds.width,
                contentHeight: bounds.height
            )
            context.saveGState()
            context.translateBy(x: pos.x + bounds.width / 2.0, y: pos.y + bounds.height / 2.0)
            context.rotate(by: CGFloat(params.watermarkRotation * .pi / 180.0))
            context.textPosition = CGPoint(x: -bounds.width / 2.0, y: -bounds.height / 2.0)
            CTLineDraw(line, context)
            context.restoreGState()
        }
    }

    private func drawImageWatermark(
        _ watermarkImg: CGImage,
        in context: CGContext,
        canvasWidth: Int,
        canvasHeight: Int,
        params: ImageBatchParameters
    ) {
        let w = CGFloat(watermarkImg.width)
        let h = CGFloat(watermarkImg.height)

        if params.watermarkIsTiled {
            let stepX = w + 120
            let stepY = h + 80
            var y: CGFloat = 0
            while y < CGFloat(canvasHeight) + stepY {
                var x: CGFloat = 0
                while x < CGFloat(canvasWidth) + stepX {
                    context.saveGState()
                    context.translateBy(x: x, y: y)
                    context.rotate(by: CGFloat(params.watermarkRotation * .pi / 180.0))
                    context.draw(watermarkImg, in: CGRect(x: -w / 2.0, y: -h / 2.0, width: w, height: h))
                    context.restoreGState()
                    x += stepX
                }
                y += stepY
            }
        } else {
            let pos = computeWatermarkAnchor(
                position: params.watermarkPosition,
                canvasWidth: CGFloat(canvasWidth),
                canvasHeight: CGFloat(canvasHeight),
                contentWidth: w,
                contentHeight: h
            )
            context.saveGState()
            context.translateBy(x: pos.x + w / 2.0, y: pos.y + h / 2.0)
            context.rotate(by: CGFloat(params.watermarkRotation * .pi / 180.0))
            context.draw(watermarkImg, in: CGRect(x: -w / 2.0, y: -h / 2.0, width: w, height: h))
            context.restoreGState()
        }
    }

    private func computeWatermarkAnchor(
        position: WatermarkPosition,
        canvasWidth: CGFloat,
        canvasHeight: CGFloat,
        contentWidth: CGFloat,
        contentHeight: CGFloat,
        margin: CGFloat = 32.0
    ) -> CGPoint {
        let left = margin
        let centerX = (canvasWidth - contentWidth) / 2.0
        let right = canvasWidth - contentWidth - margin

        let bottom = margin
        let centerY = (canvasHeight - contentHeight) / 2.0
        let top = canvasHeight - contentHeight - margin

        switch position {
        case .topLeft: return CGPoint(x: left, y: top)
        case .topCenter: return CGPoint(x: centerX, y: top)
        case .topRight: return CGPoint(x: right, y: top)
        case .centerLeft: return CGPoint(x: left, y: centerY)
        case .center: return CGPoint(x: centerX, y: centerY)
        case .centerRight: return CGPoint(x: right, y: centerY)
        case .bottomLeft: return CGPoint(x: left, y: bottom)
        case .bottomCenter: return CGPoint(x: centerX, y: bottom)
        case .bottomRight: return CGPoint(x: right, y: bottom)
        }
    }

    static func parseHexColor(_ hex: String, alpha: Double = 1.0) -> CGColor {
        var clean = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        if clean.count == 3 {
            clean = clean.map { "\($0)\($0)" }.joined()
        }
        guard clean.count == 6, let intVal = UInt64(clean, radix: 16) else {
            return CGColor(srgbRed: 1, green: 1, blue: 1, alpha: CGFloat(alpha))
        }
        let r = CGFloat((intVal >> 16) & 0xFF) / 255.0
        let g = CGFloat((intVal >> 8) & 0xFF) / 255.0
        let b = CGFloat(intVal & 0xFF) / 255.0
        return CGColor(srgbRed: r, green: g, blue: b, alpha: CGFloat(alpha))
    }
}
