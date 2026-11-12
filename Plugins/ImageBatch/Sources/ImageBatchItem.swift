import Foundation

public enum ImageBatchItemStatus: Equatable, Sendable {
    case pending
    case processing
    case completed(outputURL: URL)
    case failed(String)

    public var isCompleted: Bool {
        if case .completed = self { return true }
        return false
    }

    public var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }
}

public struct ImageBatchItem: Identifiable, Sendable {
    public let id: UUID
    public let sourceURL: URL
    public let filename: String
    public let fileSize: Int64
    public let pixelSize: CGSize?
    public let isMultiFrame: Bool
    public var status: ImageBatchItemStatus

    public init(
        id: UUID = UUID(),
        sourceURL: URL,
        fileSize: Int64 = 0,
        pixelSize: CGSize? = nil,
        isMultiFrame: Bool = false,
        status: ImageBatchItemStatus = .pending
    ) {
        self.id = id
        self.sourceURL = sourceURL
        self.filename = sourceURL.lastPathComponent
        self.fileSize = fileSize
        self.pixelSize = pixelSize
        self.isMultiFrame = isMultiFrame
        self.status = status
    }

    public var formattedFileSize: String {
        ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }

    public var formattedDimensions: String {
        guard let size = pixelSize else { return "未知尺寸" }
        return "\(Int(size.width)) × \(Int(size.height))"
    }
}
