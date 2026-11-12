import AppKit
import Foundation
import MacToolsPluginKit
import UniformTypeIdentifiers

@MainActor
final class InvoiceAssistantSession: ObservableObject {
    private enum StorageKey {
        static let template = "filename-template"
        static let layout = "print-layout"
        static let cutGuides = "print-cut-guides"
        static let group = "folder-group"
    }

    private let storage: any PluginStorage
    private let gate = ImportGate()
    private var importTask: Task<Void, Never>?
    private var workTask: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?
    private var scratchDirectory: URL?
    private var deleteScratchOnFinish = false

    @Published var tool: InvoiceTool = .merge {
        didSet { if tool == .merge { schedulePreview() } }
    }
    @Published private(set) var documents: [InvoiceDocument] = []
    @Published var layout: InvoicePrintLayout = .automatic {
        didSet {
            storage.set(layout.rawValue, forKey: StorageKey.layout)
            schedulePreview()
        }
    }
    @Published var showsCutGuides = true {
        didSet {
            storage.set(showsCutGuides, forKey: StorageKey.cutGuides)
            schedulePreview()
        }
    }
    @Published var filenameTemplate = InvoiceFileName.defaultTemplate
    @Published var renameInPlace = false
    @Published var folderGroup: InvoiceFolderGroup = .month {
        didSet { storage.set(folderGroup.rawValue, forKey: StorageKey.group) }
    }
    @Published var organizeMovesFiles = false
    @Published private(set) var isImporting = false
    @Published private(set) var isWorking = false
    @Published private(set) var statusMessage: String?
    @Published private(set) var statusIsError = false
    @Published private(set) var previewData: Data?
    @Published var pendingConfirmation: PendingConfirmation?

    var onChange: (() -> Void)?
    var isBusy: Bool { isImporting || isWorking }
    var printableDocuments: [InvoiceDocument] { documents.filter(\.canPrint) }
    var printablePageCount: Int { printableDocuments.reduce(0) { $0 + max($1.file.pageCount, 1) } }
    var recognizedCount: Int { documents.filter { $0.record.recognition == .recognized }.count }
    var totalAmount: Decimal {
        documents.compactMap(\.record.totalAmount).reduce(0, +)
    }
    var duplicateNumbers: Set<String> {
        var counts: [String: Int] = [:]
        for document in documents {
            if let number = document.record.invoiceNumber {
                counts[number, default: 0] += 1
            }
        }
        return Set(counts.filter { $0.value > 1 }.keys)
    }
    var activeTemplate: String {
        let trimmed = filenameTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? InvoiceFileName.defaultTemplate : trimmed
    }

    init(storage: any PluginStorage) {
        self.storage = storage
        if let stored = storage.string(forKey: StorageKey.template), !stored.isEmpty {
            filenameTemplate = stored
        }
        if let raw = storage.string(forKey: StorageKey.layout), let value = InvoicePrintLayout(rawValue: raw) {
            layout = value
        }
        if storage.object(forKey: StorageKey.cutGuides) != nil {
            showsCutGuides = storage.bool(forKey: StorageKey.cutGuides)
        }
        if let raw = storage.string(forKey: StorageKey.group), let value = InvoiceFolderGroup(rawValue: raw) {
            folderGroup = value
        }
    }

    func setFilenameTemplate(_ value: String) {
        filenameTemplate = String(value.prefix(180))
        storage.set(filenameTemplate, forKey: StorageKey.template)
        onChange?()
    }

    func insertToken(_ token: String) {
        let separator = filenameTemplate.isEmpty || filenameTemplate.hasSuffix("_") || filenameTemplate.hasSuffix("{") ? "" : "_"
        setFilenameTemplate(filenameTemplate + separator + "{\(token)}")
    }

    func addFiles(_ urls: [URL]) {
        guard !isBusy, !urls.isEmpty else { return }
        let existing = Set(documents.map { $0.sourceURL.standardizedFileURL.path })
        gate.reset()
        isImporting = true
        statusMessage = "正在读取发票…"
        statusIsError = false
        let gate = gate
        importTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                InvoiceFileReader.load(urls: urls, excluding: existing, isCancelled: { gate.isCancelled })
            }.value
            guard let self, !Task.isCancelled else { return }
            self.finishImport(result.files, skippedLarge: result.skippedLarge)
        }
    }

    func importPasteboard(_ pasteboard: NSPasteboard = .general) -> Bool {
        guard !isBusy else { return false }
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] {
            let files = urls.filter(\.isFileURL)
            if !files.isEmpty {
                addFiles(files)
                return true
            }
        }
        if let data = pasteboard.data(forType: .pdf), let url = try? writeScratch(data, pathExtension: "pdf") {
            addFiles([url])
            return true
        }
        if let image = NSImage(pasteboard: pasteboard),
           let tiff = image.tiffRepresentation,
           let url = try? writeScratch(tiff, pathExtension: "tiff") {
            addFiles([url])
            return true
        }
        statusMessage = "剪贴板里没有文件"
        statusIsError = true
        return false
    }

    func remove(_ ids: Set<UUID>) {
        guard !isBusy, !ids.isEmpty else { return }
        documents.removeAll { ids.contains($0.id) }
        schedulePreview()
    }

    func clear() {
        guard !isBusy else { return }
        documents.removeAll()
        previewData = nil
        statusMessage = nil
        statusIsError = false
    }

    func move(from offsets: IndexSet, to destination: Int) {
        guard !isBusy else { return }
        documents.move(fromOffsets: offsets, toOffset: destination)
        schedulePreview()
    }

    func sortByDate() {
        guard !isBusy else { return }
        documents.sort { lhs, rhs in
            switch (lhs.record.issueDate, rhs.record.issueDate) {
            case let (left?, right?) where left != right:
                return left < right
            case (.some, nil):
                return true
            case (nil, .some):
                return false
            default:
                return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
            }
        }
        schedulePreview()
    }

    func renamePreview(for document: InvoiceDocument) -> String {
        let stem = InvoiceFileName.render(
            template: activeTemplate,
            record: document.record,
            originalStem: document.sourceURL.deletingPathExtension().lastPathComponent
        )
        let ext = document.sourceURL.pathExtension
        return ext.isEmpty ? stem : "\(stem).\(ext)"
    }

    func organizePreview() -> [(folder: String, count: Int)] {
        let items = InvoiceOrganizer.plan(
            documents: documents,
            group: folderGroup,
            template: activeTemplate,
            destination: URL(fileURLWithPath: "/"),
            checksExistingFiles: false
        )
        var counts: [String: Int] = [:]
        var order: [String] = []
        for item in items where counts[item.folderName] == nil {
            order.append(item.folderName)
            counts[item.folderName] = 0
        }
        for item in items { counts[item.folderName, default: 0] += 1 }
        return order.map { ($0, counts[$0] ?? 0) }
    }

    func exportMergedPDF(to url: URL) {
        let inputs = printableDocuments.map {
            InvoicePDFComposer.Input(url: $0.sourceURL, kind: $0.file.kind, pageCount: $0.file.pageCount)
        }
        guard !inputs.isEmpty else {
            fail("没有可排版的 PDF 或图片。OFD 和 XML 可以提取、重命名和整理。")
            return
        }
        let layout = layout
        let guides = showsCutGuides
        startWork("正在排版…") {
            do {
                let data = try InvoicePDFComposer.compose(inputs: inputs, layout: layout, showsCutGuides: guides)
                try data.write(to: url, options: .atomic)
                return .success("已导出 \(inputs.count) 个文件", [url])
            } catch InvoiceComposerError.tooManyPages {
                return .failure("一次最多排版 \(InvoicePDFComposer.maximumPages) 页")
            } catch {
                return .failure("无法写入 PDF")
            }
        }
    }

    func exportCSV(to url: URL) {
        let documents = documents
        startWork("正在导出…") {
            do {
                try InvoiceCSV.data(documents: documents).write(to: url, options: .atomic)
                return .success("已导出 \(documents.count) 条记录", [url])
            } catch {
                return .failure("无法写入 CSV")
            }
        }
    }

    func csvText() -> String {
        InvoiceCSV.make(documents: documents)
    }

    func requestRename(in directory: URL?) {
        guard !documents.isEmpty, !isBusy else { return }
        if renameInPlace {
            pendingConfirmation = PendingConfirmation(
                title: "在原位置重命名？",
                message: "将直接修改这 \(documents.count) 个文件的名称。",
                confirmTitle: "重命名",
                action: .rename(directory: nil)
            )
        } else if let directory {
            performRename(in: directory, move: false)
        }
    }

    func requestOrganize(in directory: URL) {
        guard !documents.isEmpty, !isBusy else { return }
        if organizeMovesFiles {
            pendingConfirmation = PendingConfirmation(
                title: "移动这些发票？",
                message: "文件会从原位置移到所选文件夹，原位置不再保留。",
                confirmTitle: "移动",
                action: .organize(directory)
            )
        } else {
            performOrganize(in: directory, move: false)
        }
    }

    func confirmPending() {
        guard let pending = pendingConfirmation else { return }
        pendingConfirmation = nil
        switch pending.action {
        case .rename:
            performRename(in: nil, move: true)
        case let .organize(directory):
            performOrganize(in: directory, move: true)
        }
    }

    func close() {
        gate.cancel()
        importTask?.cancel()
        previewTask?.cancel()
        isImporting = false
        documents = []
        previewData = nil
        pendingConfirmation = nil
        if workTask == nil {
            removeScratch()
        } else {
            deleteScratchOnFinish = true
        }
    }

    private func finishImport(_ files: [InvoiceLoadedFile], skippedLarge: Int) {
        isImporting = false
        documents.append(contentsOf: files.map { InvoiceDocument(file: $0) })
        if files.isEmpty {
            statusMessage = skippedLarge > 0 ? "文件超过 40MB，已跳过" : "没有可处理的发票文件"
            statusIsError = true
        } else {
            let recognized = files.filter { $0.record.recognition == .recognized }.count
            var message = "已加入 \(files.count) 个文件，识别 \(recognized) 张"
            if skippedLarge > 0 { message += "，已跳过过大的文件" }
            statusMessage = message
            statusIsError = false
        }
        schedulePreview()
    }

    private func performRename(in directory: URL?, move: Bool) {
        var reserved = Set<String>()
        let operations = documents.map { document -> InvoiceFileOperation in
            let folder = directory ?? document.sourceURL.deletingLastPathComponent()
            let stem = InvoiceFileName.render(
                template: activeTemplate,
                record: document.record,
                originalStem: document.sourceURL.deletingPathExtension().lastPathComponent
            )
            let destination = InvoiceFileName.uniqueURL(
                directory: folder,
                stem: stem,
                pathExtension: document.sourceURL.pathExtension,
                ignoring: move ? document.sourceURL : nil,
                reserved: &reserved
            )
            return InvoiceFileOperation(id: document.id, source: document.sourceURL, destination: destination, move: move)
        }
        let verb = move ? "重命名" : "复制"
        startWork("正在\(verb)…") {
            let result = InvoiceFileOperations.perform(operations)
            return .applied(verb, result)
        }
    }

    private func performOrganize(in directory: URL, move: Bool) {
        let items = InvoiceOrganizer.plan(
            documents: documents,
            group: folderGroup,
            template: activeTemplate,
            destination: directory
        )
        let operations = items.map {
            InvoiceFileOperation(id: $0.id, source: $0.source, destination: $0.destination, move: move)
        }
        let verb = move ? "移动" : "整理"
        startWork("正在\(verb)…") {
            let result = InvoiceFileOperations.perform(operations)
            return .applied(verb, result)
        }
    }

    private func startWork(_ message: String, _ operation: @escaping @Sendable () -> WorkProduct) {
        guard !isBusy else { return }
        isWorking = true
        statusMessage = message
        statusIsError = false
        workTask = Task { [weak self] in
            let product = await Task.detached(priority: .userInitiated, operation: operation).value
            guard let self else { return }
            self.finishWork(product)
        }
    }

    private func finishWork(_ product: WorkProduct) {
        let reveal = !deleteScratchOnFinish
        isWorking = false
        workTask = nil
        switch product {
        case let .success(message, urls):
            statusMessage = message
            statusIsError = false
            if reveal, !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
        case let .failure(message):
            fail(message)
        case let .applied(verb, result):
            for (id, url) in result.outputs {
                guard let index = documents.firstIndex(where: { $0.id == id }) else { continue }
                documents[index].file.sourceURL = url
                documents[index].file.displayName = url.lastPathComponent
            }
            if result.failedNames.isEmpty {
                statusMessage = "已\(verb) \(result.succeeded) 个文件"
                statusIsError = false
            } else {
                statusMessage = "已\(verb) \(result.succeeded) 个，\(result.failedNames.count) 个失败"
                statusIsError = true
            }
            if reveal, let url = result.outputs.values.first {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        }
        if deleteScratchOnFinish {
            removeScratch()
            deleteScratchOnFinish = false
        }
        schedulePreview()
    }

    private func fail(_ message: String) {
        statusMessage = message
        statusIsError = true
    }

    private func schedulePreview() {
        previewTask?.cancel()
        guard tool == .merge else { return }
        let inputs = printableDocuments.map {
            InvoicePDFComposer.Input(url: $0.sourceURL, kind: $0.file.kind, pageCount: $0.file.pageCount)
        }
        guard !inputs.isEmpty else {
            previewData = nil
            return
        }
        let layout = layout
        let guides = showsCutGuides
        previewTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }
            let data = await Task.detached(priority: .utility) {
                try? InvoicePDFComposer.compose(inputs: inputs, layout: layout, showsCutGuides: guides, maximumSheets: 1)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.previewData = data
        }
    }

    private func writeScratch(_ data: Data, pathExtension: String) throws -> URL {
        if scratchDirectory == nil {
            scratchDirectory = FileManager.default.temporaryDirectory
                .appendingPathComponent("InvoiceAssistant-\(UUID().uuidString)", isDirectory: true)
        }
        let directory = scratchDirectory!
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(pathExtension)
        try data.write(to: url, options: .atomic)
        return url
    }

    private func removeScratch() {
        if let scratchDirectory {
            try? FileManager.default.removeItem(at: scratchDirectory)
        }
        scratchDirectory = nil
    }
}

struct PendingConfirmation: Identifiable {
    enum Action {
        case rename(directory: URL?)
        case organize(URL)
    }

    let id = UUID()
    var title: String
    var message: String
    var confirmTitle: String
    var action: Action
}

private enum WorkProduct: Sendable {
    case success(String, [URL])
    case failure(String)
    case applied(String, InvoiceBatchResult)
}

private final class ImportGate: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    func reset() {
        lock.lock()
        cancelled = false
        lock.unlock()
    }
}
