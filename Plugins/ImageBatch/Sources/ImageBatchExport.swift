import Foundation

struct ImageBatchExport: Sendable {
    let operation: ImageBatchOperationKind
    let parameters: ImageBatchParameters
    let customDirectory: URL?
    let suffix: String

    func transform(_ item: ImageBatchItem, cropRect: CGRect? = nil, using engine: ImageBatchEngine) throws -> URL {
        let source = item.sourceURL
        let accessed = source.startAccessingSecurityScopedResource()
        defer { if accessed { source.stopAccessingSecurityScopedResource() } }

        let input = try engine.inspectImage(at: source)
        guard !input.isMultiFrame else { throw ImageBatchEngineError.multiFrameImageRejected(source) }
        let format = outputFormat(for: input.format)
        return try export(for: source, adjacentTo: source, fileExtension: format.fileExtension, using: engine) { destination in
            switch operation {
            case .compress:
                try engine.compress(
                    sourceURL: source, destinationURL: destination,
                    quality: parameters.compressQuality, targetKB: parameters.compressTargetKB
                )
            case .convert:
                try engine.convert(sourceURL: source, destinationURL: destination, format: format)
            case .resize:
                try engine.resize(
                    sourceURL: source, destinationURL: destination, mode: parameters.resizeMode,
                    targetWidth: parameters.resizeWidth, targetHeight: parameters.resizeHeight,
                    percentage: parameters.resizePercentage, preserveAspect: parameters.resizePreserveAspect,
                    outputFormat: format
                )
            case .watermark:
                try engine.watermark(sourceURL: source, destinationURL: destination, params: parameters, outputFormat: format)
            case .roundedCorners:
                try engine.roundedCorners(
                    sourceURL: source, destinationURL: destination,
                    radiusPercentage: parameters.roundedCornerRadiusPercentage, outputFormat: format
                )
            case .padding:
                try engine.padding(sourceURL: source, destinationURL: destination, params: parameters, outputFormat: format)
            case .crop:
                try engine.crop(
                    sourceURL: source, destinationURL: destination, ratio: parameters.cropRatio,
                    customWidth: parameters.cropCustomWidth, customHeight: parameters.cropCustomHeight, outputFormat: format
                )
            case .rotate:
                let degrees: Double = switch parameters.rotatePreset {
                case .deg90: 90
                case .deg180: 180
                case .deg270: 270
                case .custom: parameters.rotateCustomDegrees
                }
                try engine.rotate(sourceURL: source, destinationURL: destination, degrees: degrees, outputFormat: format)
            case .flip:
                try engine.flip(
                    sourceURL: source, destinationURL: destination, direction: parameters.flipDirection, outputFormat: format
                )
            case .manualCrop:
                guard let cropRect else { throw ImageBatchEngineError.invalidParameters("请先选择裁剪区域。") }
                try engine.manualCrop(sourceURL: source, destinationURL: destination, cropRect: cropRect, outputFormat: format)
            case .mergeImages, .mergePDF, .mergeGIF:
                throw ImageBatchEngineError.invalidParameters("请选择单图处理功能。")
            }
        }
    }

    private func outputFormat(for original: ImageBatchOutputFormat?) -> ImageBatchOutputFormat {
        let supportedOriginal = original.flatMap { $0.isEncoderAvailable ? $0 : nil }
        switch operation {
        case .convert: return parameters.convertFormat
        case .manualCrop: return parameters.manualCropFormat
        case .roundedCorners, .rotate: return .png
        case .padding where parameters.paddingOpacity < 1: return .png
        case .compress where parameters.compressTargetKB != nil:
            return supportedOriginal.flatMap { $0.supportsLossyQuality ? $0 : nil } ?? .jpeg
        default: return supportedOriginal ?? .png
        }
    }

    func merge(_ items: [ImageBatchItem], using engine: ImageBatchEngine) throws -> URL {
        guard let first = items.first else { throw ImageBatchEngineError.emptyQueue }
        let urls = items.map(\.sourceURL)
        let accessed = urls.filter { $0.startAccessingSecurityScopedResource() }
        defer { accessed.forEach { $0.stopAccessingSecurityScopedResource() } }

        let filename: String
        let fileExtension: String
        switch operation {
        case .mergeImages: (filename, fileExtension) = ("合并图片", parameters.mergeFormat.fileExtension)
        case .mergePDF: (filename, fileExtension) = ("合并文件", "pdf")
        case .mergeGIF: (filename, fileExtension) = ("合并动图", "gif")
        default: throw ImageBatchEngineError.invalidParameters("请选择合并功能。")
        }
        let base = first.sourceURL.deletingLastPathComponent().appendingPathComponent(filename)
        return try export(for: base, adjacentTo: first.sourceURL, fileExtension: fileExtension, using: engine) { destination in
            switch operation {
            case .mergeImages:
                try engine.mergeImages(
                    sourceURLs: urls, destinationURL: destination, direction: parameters.mergeDirection,
                    spacing: parameters.mergeSpacing, backgroundColorHex: parameters.mergeBackgroundColorHex,
                    outputFormat: parameters.mergeFormat
                )
            case .mergePDF:
                try engine.mergeToPDF(sourceURLs: urls, destinationURL: destination)
            case .mergeGIF:
                try engine.mergeToGIF(
                    sourceURLs: urls, destinationURL: destination,
                    frameDelay: parameters.gifFrameDelay, loopCount: parameters.gifLoopCount
                )
            default:
                throw ImageBatchEngineError.invalidParameters("请选择合并功能。")
            }
        }
    }

    private func export(
        for source: URL, adjacentTo original: URL, fileExtension: String,
        using engine: ImageBatchEngine, encode: (URL) throws -> Void
    ) throws -> URL {
        let directory = customDirectory ?? original.deletingLastPathComponent().appendingPathComponent("已处理", isDirectory: true)
        let accessed = directory.startAccessingSecurityScopedResource()
        defer { if accessed { directory.stopAccessingSecurityScopedResource() } }

        if customDirectory == nil {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey])
        guard values.isDirectory == true, values.isSymbolicLink != true, values.isPackage != true else {
            throw ImageBatchEngineError.invalidParameters("输出位置不可用，请选择其他文件夹。")
        }
        return try engine.export(for: source, in: directory, suffix: suffix, fileExtension: fileExtension, encode: encode)
    }
}
