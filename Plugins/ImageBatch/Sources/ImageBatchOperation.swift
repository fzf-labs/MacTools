import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Represents the output file format supported by the system CGImageDestination encoders.
public enum ImageBatchOutputFormat: String, CaseIterable, Identifiable, Sendable {
    case jpeg = "jpeg"
    case png = "png"
    case heic = "heic"
    case tiff = "tiff"
    case gif = "gif"
    case bmp = "bmp"
    case webp = "webp"
    case avif = "avif"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .jpeg: "JPEG"
        case .png: "PNG"
        case .heic: "HEIC"
        case .tiff: "TIFF"
        case .gif: "GIF"
        case .bmp: "BMP"
        case .webp: "WebP"
        case .avif: "AVIF"
        }
    }

    public var typeIdentifier: String {
        switch self {
        case .jpeg: UTType.jpeg.identifier
        case .png: UTType.png.identifier
        case .heic: UTType.heic.identifier
        case .tiff: UTType.tiff.identifier
        case .gif: UTType.gif.identifier
        case .bmp: UTType.bmp.identifier
        case .webp: UTType.webP.identifier
        case .avif: "public.avif"
        }
    }

    init?(filenameExtension: String) {
        switch filenameExtension.lowercased() {
        case "jpg": self = .jpeg
        case "tif": self = .tiff
        case let name: self.init(rawValue: name)
        }
    }

    public var fileExtension: String {
        switch self {
        case .jpeg: "jpg"
        case .png: "png"
        case .heic: "heic"
        case .tiff: "tiff"
        case .gif: "gif"
        case .bmp: "bmp"
        case .webp: "webp"
        case .avif: "avif"
        }
    }

    public var isEncoderAvailable: Bool {
        Self.availableFormats.contains(self)
    }

    public static let availableFormats: [ImageBatchOutputFormat] = {
        let identifiers = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        return allCases.filter { identifiers.contains($0.typeIdentifier) }
    }()

    /// Whether this format supports lossy quality compression setting.
    public var supportsLossyQuality: Bool {
        switch self {
        case .jpeg, .heic, .webp, .avif:
            return true
        case .png, .tiff, .gif, .bmp:
            return false
        }
    }
}

public enum ResizeMode: String, CaseIterable, Identifiable, Sendable {
    case fixedPixels = "fixedPixels"
    case percentage = "percentage"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .fixedPixels: "固定像素"
        case .percentage: "百分比"
        }
    }
}

public enum WatermarkTypeKind: String, CaseIterable, Identifiable, Sendable {
    case text = "text"
    case image = "image"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .text: "文字水印"
        case .image: "图片水印"
        }
    }
}

public enum WatermarkPosition: String, CaseIterable, Identifiable, Sendable {
    case topLeft = "topLeft"
    case topCenter = "topCenter"
    case topRight = "topRight"
    case centerLeft = "centerLeft"
    case center = "center"
    case centerRight = "centerRight"
    case bottomLeft = "bottomLeft"
    case bottomCenter = "bottomCenter"
    case bottomRight = "bottomRight"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .topLeft: "左上"
        case .topCenter: "中上"
        case .topRight: "右上"
        case .centerLeft: "左中"
        case .center: "居中"
        case .centerRight: "右中"
        case .bottomLeft: "左下"
        case .bottomCenter: "中下"
        case .bottomRight: "右下"
        }
    }
}

public enum CropRatio: String, CaseIterable, Identifiable, Sendable {
    case ratio1x1 = "1:1"
    case ratio4x3 = "4:3"
    case ratio3x4 = "3:4"
    case ratio16x9 = "16:9"
    case ratio9x16 = "9:16"
    case ratio3x2 = "3:2"
    case ratio2x3 = "2:3"
    case custom = "自定义"

    public var id: String { rawValue }

    public var aspectMultiplier: (width: Double, height: Double)? {
        switch self {
        case .ratio1x1: (1, 1)
        case .ratio4x3: (4, 3)
        case .ratio3x4: (3, 4)
        case .ratio16x9: (16, 9)
        case .ratio9x16: (9, 16)
        case .ratio3x2: (3, 2)
        case .ratio2x3: (2, 3)
        case .custom: nil
        }
    }
}

public enum RotateAnglePreset: String, CaseIterable, Identifiable, Sendable {
    case deg90 = "90°"
    case deg180 = "180°"
    case deg270 = "270°"
    case custom = "自定义"

    public var id: String { rawValue }
}

public enum FlipDirection: String, CaseIterable, Identifiable, Sendable {
    case horizontal = "horizontal"
    case vertical = "vertical"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .horizontal: "水平翻转"
        case .vertical: "垂直翻转"
        }
    }
}

public enum MergeDirection: String, CaseIterable, Identifiable, Sendable {
    case vertical = "vertical"
    case horizontal = "horizontal"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .vertical: "垂直拼接"
        case .horizontal: "水平拼接"
        }
    }
}

/// The 13 image processing operations.
public enum ImageBatchOperationKind: String, CaseIterable, Identifiable, Sendable {
    case compress = "compress"
    case convert = "convert"
    case resize = "resize"
    case watermark = "watermark"
    case roundedCorners = "roundedCorners"
    case padding = "padding"
    case crop = "crop"
    case rotate = "rotate"
    case flip = "flip"
    case mergeImages = "mergeImages"
    case mergePDF = "mergePDF"
    case mergeGIF = "mergeGIF"
    case manualCrop = "manualCrop"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .compress: "图片压缩"
        case .convert: "格式转换"
        case .resize: "修改尺寸"
        case .watermark: "添加水印"
        case .roundedCorners: "添加圆角"
        case .padding: "补边留白"
        case .crop: "比例裁剪"
        case .rotate: "图片旋转"
        case .flip: "图片翻转"
        case .mergeImages: "合并为图片"
        case .mergePDF: "合并为 PDF"
        case .mergeGIF: "合并为动图"
        case .manualCrop: "手动裁剪"
        }
    }

    public var systemImage: String {
        switch self {
        case .compress: "arrow.down.right.and.arrow.up.left"
        case .convert: "arrow.triangle.2.circlepath"
        case .resize: "arrow.up.left.and.arrow.down.right"
        case .watermark: "character.textbox"
        case .roundedCorners: "app"
        case .padding: "square.dashed"
        case .crop: "crop"
        case .rotate: "rotate.right"
        case .flip: "arrow.left.and.right.righttriangle.left.righttriangle.right"
        case .mergeImages: "square.split.2x1"
        case .mergePDF: "doc.richtext"
        case .mergeGIF: "play.rectangle"
        case .manualCrop: "scissors"
        }
    }

    public var isMergeOperation: Bool {
        switch self {
        case .mergeImages, .mergePDF, .mergeGIF:
            return true
        default:
            return false
        }
    }
}

/// Parameters for each of the 13 operations.
public struct ImageBatchParameters: Sendable {
    // Compress
    public var compressQuality: Double = 80 // 1 - 100
    public var compressTargetKB: Int? = nil // Target file size in KB

    // Convert
    public var convertFormat: ImageBatchOutputFormat = .png
    public var mergeFormat: ImageBatchOutputFormat = .png
    public var manualCropFormat: ImageBatchOutputFormat = .png

    // Resize
    public var resizeMode: ResizeMode = .fixedPixels
    public var resizeWidth: Int = 1920
    public var resizeHeight: Int = 1080
    public var resizePercentage: Double = 50
    public var resizePreserveAspect: Bool = true

    // Watermark
    public var watermarkKind: WatermarkTypeKind = .text
    public var watermarkText: String = "MacTools"
    public var watermarkTextSize: Double = 32
    public var watermarkTextColorHex: String = "#FFFFFF"
    public var watermarkImagePath: String = ""
    public var watermarkPosition: WatermarkPosition = .bottomRight
    public var watermarkRotation: Double = 0
    public var watermarkOpacity: Double = 0.6
    public var watermarkIsTiled: Bool = false

    // Rounded Corners
    public var roundedCornerRadiusPercentage: Double = 10 // 1 - 50%

    // Padding and border
    public var paddingUniform: Bool = true
    public var paddingValue: Int = 40
    public var paddingTop: Int = 40
    public var paddingLeading: Int = 40
    public var paddingBottom: Int = 40
    public var paddingTrailing: Int = 40
    public var paddingColorHex: String = "#FFFFFF"
    public var paddingOpacity: Double = 1.0
    public var paddingBorderWidth: Int = 0
    public var paddingBorderColorHex: String = "#CCCCCC"

    // Crop
    public var cropRatio: CropRatio = .ratio1x1
    public var cropCustomWidth: Double = 16
    public var cropCustomHeight: Double = 9

    // Rotate
    public var rotatePreset: RotateAnglePreset = .deg90
    public var rotateCustomDegrees: Double = 45

    // Flip
    public var flipDirection: FlipDirection = .horizontal

    // Merge Images
    public var mergeDirection: MergeDirection = .vertical
    public var mergeSpacing: Int = 0
    public var mergeBackgroundColorHex: String = "#FFFFFF"

    // Merge GIF
    public var gifFrameDelay: Double = 0.2 // seconds per frame
    public var gifLoopCount: Int = 0 // 0 = loop indefinitely

    public init() {}
}
