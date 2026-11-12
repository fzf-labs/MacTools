import Darwin
import Foundation
import MacToolsFileSystem
import MacToolsPluginKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
public final class ImageBatchSession: ObservableObject {
    private enum StorageKey {
        static let outputBookmark = "output-directory-bookmark"
        static let filenameSuffix = "filename-suffix"
    }

    private let storage: any PluginStorage
    private let engine = ImageBatchEngine()
    private var processingTask: Task<Void, Never>?
    private var importTask: Task<Void, Never>?
    private var manualCropIndex = 0

    @Published public private(set) var items: [ImageBatchItem] = []
    @Published public var selectedOperation: ImageBatchOperationKind = .compress
    @Published public var parameters = ImageBatchParameters()
    @Published public private(set) var filenameSuffix = ""
    @Published public private(set) var customOutputFolderURL: URL?
    private(set) var outputFolderError: String?

    @Published private(set) var isImporting = false
    @Published private(set) var isProcessing = false
    @Published private(set) var isCancelling = false
    @Published private(set) var progressCurrent = 0
    @Published private(set) var currentProcessingName: String?
    @Published private(set) var statusMessage: String?
    @Published private(set) var statusIsError = false
    @Published private(set) var mergedOutputURL: URL?
    @Published private(set) var currentManualCropItem: ImageBatchItem?

    var isBusy: Bool { isImporting || isProcessing || currentManualCropItem != nil }
    var canStart: Bool {
        guard !isBusy, !items.isEmpty else { return false }
        if selectedOperation == .watermark {
            let input = parameters.watermarkKind == .text ? parameters.watermarkText : parameters.watermarkImagePath
            return !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return true
    }

    public var onChange: (() -> Void)?

    public init(storage: any PluginStorage) {
        self.storage = storage
        if let storedSuffix = storage.string(forKey: StorageKey.filenameSuffix),
           storedSuffix != ImageBatchEngine.defaultFilenameSuffix {
            filenameSuffix = storedSuffix
        }
        if let data = storage.data(forKey: StorageKey.outputBookmark), !data.isEmpty {
            var isStale = false
            if let url = try? URL(
                resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
                relativeTo: nil, bookmarkDataIsStale: &isStale
            ) {
                customOutputFolderURL = url
                if isStale {
                    try? saveOutputBookmark(url)
                }
            } else {
                outputFolderError = "无法访问上次选择的输出文件夹，请重新选择。"
            }
        }
    }

    public func setFilenameSuffix(_ suffix: String) {
        guard filenameSuffix != suffix else { return }
        filenameSuffix = suffix
        storage.set(suffix, forKey: StorageKey.filenameSuffix)
        onChange?()
    }

    public func setCustomOutputFolder(_ url: URL?) {
        defer { onChange?() }
        guard !isBusy else {
            outputFolderError = "请在当前任务结束后更改输出位置。"
            return
        }
        do {
            if let url {
                try saveOutputBookmark(url)
            } else {
                storage.removeObject(forKey: StorageKey.outputBookmark)
            }
            customOutputFolderURL = url
            outputFolderError = nil
        } catch {
            outputFolderError = "无法保存输出文件夹。\(error.localizedDescription)"
        }
    }

    private func saveOutputBookmark(_ url: URL) throws {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let data = try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        storage.set(data, forKey: StorageKey.outputBookmark)
    }

    // MARK: - Import and queue

    public func addFiles(_ urls: [URL]) {
        guard !urls.isEmpty, !isBusy else { return }
        let existing = Set(items.map(\.sourceURL))
        isImporting = true
        setStatus("正在导入图片…")
        importTask = Task.detached(priority: .userInitiated) { [weak self, engine] in
            var seen = existing
            var added: [ImageBatchItem] = []
            var skipped = 0
            var duplicates = 0
            var firstError: String?
            for url in urls where !Task.isCancelled {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                var imported: [ImageBatchItem] = []
                do {
                    try Self.scanImport(at: url, onSkipped: { skipped += $0 }) { candidate in
                        try Task.checkCancellation()
                        let file = candidate.standardizedFileURL
                        guard !seen.contains(file) else {
                            duplicates += 1
                            return
                        }
                        do {
                            let item = try autoreleasepool {
                                let info = try engine.inspectImage(at: file)
                                let fileSize = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                                return ImageBatchItem(
                                    sourceURL: file, fileSize: Int64(fileSize), pixelSize: info.size,
                                    isMultiFrame: info.isMultiFrame
                                )
                            }
                            seen.insert(file)
                            imported.append(item)
                        } catch {
                            skipped += 1
                            firstError = firstError ?? error.localizedDescription
                        }
                    }
                } catch is CancellationError {
                    break
                } catch {
                    skipped += 1
                    firstError = firstError ?? error.localizedDescription
                }
                added.append(contentsOf: imported.sorted {
                    $0.sourceURL.path.localizedStandardCompare($1.sourceURL.path) == .orderedAscending
                })
            }
            let cancelled = Task.isCancelled
            await self?.finishImport(added, skipped: skipped, duplicates: duplicates, error: firstError, cancelled: cancelled)
        }
    }

    private func finishImport(_ added: [ImageBatchItem], skipped: Int, duplicates: Int, error: String?, cancelled: Bool) {
        let wasCancelled = cancelled || importTask?.isCancelled == true
        importTask = nil
        isImporting = false
        if wasCancelled {
            if statusMessage != nil { setStatus("导入已取消。") }
            return
        }
        items.append(contentsOf: added)
        var message = added.isEmpty ? "未添加图片。" : "已添加 \(added.count) 张图片。"
        if duplicates > 0 { message += "已忽略 \(duplicates) 张重复图片。" }
        if skipped > 0 { message += "已跳过 \(skipped) 个文件。\(error ?? "")" }
        setStatus(message, isError: skipped > 0)
    }

    nonisolated private static func scanImport(
        at url: URL, onSkipped: (Int) -> Void, onFile: (URL) throws -> Void
    ) throws {
        guard url.isFileURL else { throw ImageBatchEngineError.unsupportedFormat(url) }
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey])
        guard values.isSymbolicLink != true, values.isPackage != true else {
            throw ImageBatchEngineError.isSymbolicLinkOrPackage(url)
        }
        guard values.isDirectory == true else {
            try onFile(url)
            return
        }
        // The metadata reader opens physical paths without following any symlink.
        guard let physicalPath = realpath(url.path, nil) else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let physicalRoot = URL(fileURLWithPath: String(cString: physicalPath), isDirectory: true)
        free(physicalPath)
        var pending = [(logical: url, physical: physicalRoot)]
        while let directory = pending.popLast() {
            do {
                try FileSystemDirectoryReader.readBatches(path: directory.physical.path, cancelled: { Task.isCancelled }) { batch in
                    onSkipped(batch.skippedCount)
                    for entry in batch.entries {
                        guard let name = entry.displayName, !name.hasPrefix("."),
                              name.utf8.elementsEqual((entry.nameBytes ?? []).prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }),
                              entry.flags.map({ $0 & UInt32(UF_HIDDEN) == 0 }) ?? true else { continue }
                        let file = directory.logical.appendingPathComponent(name)
                        switch entry.fileType {
                        case .directory:
                            guard name != "已处理",
                                  (try? file.resourceValues(forKeys: [.isPackageKey]).isPackage) == false else { continue }
                            pending.append((file, directory.physical.appendingPathComponent(name)))
                        case .regularFile:
                            if ImageBatchOutputFormat(filenameExtension: file.pathExtension) != nil
                                || (try? file.resourceValues(forKeys: [.contentTypeKey]).contentType?.conforms(to: .image)) == true {
                                try onFile(file)
                            }
                        default:
                            break
                        }
                    }
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if directory.logical == url { throw error }
                onSkipped(1)
            }
        }
    }

    public func removeItem(id: UUID) {
        guard !isBusy else { return }
        items.removeAll { $0.id == id }
    }

    public func moveItems(from offsets: IndexSet, to destination: Int) {
        guard !isBusy else { return }
        items.move(fromOffsets: offsets, toOffset: destination)
    }

    func moveItem(id: UUID, by offset: Int) {
        guard !isBusy, let index = items.firstIndex(where: { $0.id == id }),
              items.indices.contains(index + offset) else { return }
        items.swapAt(index, index + offset)
    }

    public func clearQueue() {
        guard !isBusy else { return }
        resetQueue()
    }

    private func resetQueue() {
        items.removeAll()
        progressCurrent = 0
        mergedOutputURL = nil
        setStatus(nil)
    }

    func close(clearQueue: Bool = false) {
        importTask?.cancel()
        cancelProcessing()
        currentManualCropItem = nil
        if clearQueue { resetQueue() }
    }

    // MARK: - Batch export

    public func startProcessing() {
        guard canStart else { return }
        let operation = selectedOperation
        let options = exportOptions
        items = items.map { item in
            var item = item
            item.status = .pending
            return item
        }
        mergedOutputURL = nil
        progressCurrent = 0
        setStatus(nil)

        if operation == .manualCrop {
            manualCropIndex = 0
            currentManualCropItem = items.first
            return
        }

        let queue = items
        isProcessing = true
        processingTask = Task.detached(priority: .userInitiated) { [weak self, engine] in
            if operation.isMergeOperation {
                do {
                    let url = try options.merge(queue, using: engine)
                    await self?.finishProcessing(message: "已合并 \(queue.count) 张图片。", output: url)
                } catch {
                    await self?.finishProcessing(message: error.localizedDescription, isError: true)
                }
                return
            }

            var completed = 0
            var failed = 0
            for (index, item) in queue.enumerated() {
                if Task.isCancelled { break }
                await self?.beginItem(index: index)
                do {
                    let output = try autoreleasepool {
                        try options.transform(item, using: engine)
                    }
                    completed += 1
                    await self?.finishItem(index: index, status: .completed(outputURL: output))
                } catch is CancellationError {
                    await self?.finishItem(index: index, status: .pending)
                    break
                } catch {
                    failed += 1
                    await self?.finishItem(index: index, status: .failed(error.localizedDescription))
                }
            }
            await self?.finishProcessing(
                message: failed == 0 ? "已导出 \(completed) 张图片。" : "已导出 \(completed) 张，失败 \(failed) 张。",
                isError: failed > 0
            )
        }
    }

    private var exportOptions: ImageBatchExport {
        ImageBatchExport(
            operation: selectedOperation, parameters: parameters,
            customDirectory: customOutputFolderURL, suffix: filenameSuffix
        )
    }

    private func beginItem(index: Int) {
        guard items.indices.contains(index) else { return }
        currentProcessingName = items[index].filename
        items[index].status = .processing
    }

    private func finishItem(index: Int, status: ImageBatchItemStatus) {
        guard items.indices.contains(index) else { return }
        items[index].status = status
        if currentManualCropItem == nil, status != .pending { progressCurrent += 1 }
    }

    private func finishProcessing(message: String?, isError: Bool = false, output: URL? = nil) {
        let cancelled = isCancelling
        processingTask = nil
        isProcessing = false
        isCancelling = false
        currentProcessingName = nil
        if let output, !items.isEmpty { mergedOutputURL = output }
        if !items.isEmpty {
            setStatus(cancelled ? "处理已取消。" : message, isError: !cancelled && isError)
        }
    }

    public func cancelProcessing() {
        guard let processingTask else { return }
        isCancelling = true
        processingTask.cancel()
    }

    // MARK: - Manual crop

    func confirmManualCrop(rect: CGRect) {
        guard let item = currentManualCropItem, !isProcessing else { return }
        let index = manualCropIndex
        let options = exportOptions
        isProcessing = true
        beginItem(index: index)
        setStatus(nil)
        processingTask = Task.detached(priority: .userInitiated) { [weak self, engine] in
            do {
                let url = try options.transform(item, cropRect: rect, using: engine)
                await self?.finishManualCrop(index: index, output: url, error: nil)
            } catch {
                await self?.finishManualCrop(index: index, output: nil, error: error.localizedDescription)
            }
        }
    }

    private func finishManualCrop(index: Int, output: URL?, error: String?) {
        let cancelled = isCancelling
        if let output {
            finishItem(index: index, status: .completed(outputURL: output))
        } else if cancelled {
            finishItem(index: index, status: .pending)
        } else if let error {
            finishItem(index: index, status: .failed(error))
        }
        finishProcessing(message: error, isError: error != nil)
        if output != nil, !cancelled, currentManualCropItem != nil {
            advanceManualCrop()
        }
    }

    func skipManualCrop() {
        guard !isProcessing else { return }
        advanceManualCrop()
    }

    private func advanceManualCrop() {
        manualCropIndex += 1
        if items.indices.contains(manualCropIndex) {
            currentManualCropItem = items[manualCropIndex]
            setStatus(nil)
        } else {
            currentManualCropItem = nil
            summarizeManualCrop()
        }
    }

    func cancelManualCrop() {
        guard currentManualCropItem != nil else { return }
        currentManualCropItem = nil
        if isProcessing {
            cancelProcessing()
        } else {
            summarizeManualCrop()
        }
    }

    private func summarizeManualCrop() {
        let completed = items.count(where: { $0.status.isCompleted })
        let failed = items.count(where: { $0.status.isFailed })
        let skipped = items.count - completed - failed
        let summary = "已裁剪 \(completed) 张，跳过 \(skipped) 张。"
        setStatus(failed > 0 ? summary + "失败 \(failed) 张。" : summary, isError: failed > 0)
    }

    private func setStatus(_ message: String?, isError: Bool = false) {
        statusMessage = message
        statusIsError = isError
    }
}
