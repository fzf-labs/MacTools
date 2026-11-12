import CoreGraphics
import Foundation

enum ImageBatchPreview {
    struct Snapshot: Sendable {
        var image: CGImage?
        var details: String?
    }

    static func load(_ url: URL, maxPixelSize: Int) async -> CGImage? {
        await read(url, maxPixelSize: maxPixelSize).image
    }

    static func read(_ url: URL, maxPixelSize: Int, includesDetails: Bool = false) async -> Snapshot {
        let worker = Task.detached(priority: .utility) {
            guard !Task.isCancelled else { return Snapshot() }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }

            let engine = ImageBatchEngine()
            let image = try? engine.previewImage(from: url, maxPixelSize: maxPixelSize)
            var snapshot = Snapshot(image: image)
            if includesDetails, !Task.isCancelled,
               let info = try? engine.inspectImage(at: url),
               let bytes = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                let size = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
                snapshot.details = "\(Int(info.size.width)) × \(Int(info.size.height)) px · \(size)"
            }
            return snapshot
        }
        return await withTaskCancellationHandler {
            let snapshot = await worker.value
            return Task.isCancelled ? Snapshot() : snapshot
        } onCancel: {
            worker.cancel()
        }
    }
}
