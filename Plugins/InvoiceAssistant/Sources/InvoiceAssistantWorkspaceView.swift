import AppKit
import MacToolsPluginKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct InvoiceAssistantWorkspaceView: View {
    @ObservedObject var session: InvoiceAssistantSession
    var openSettings: () -> Void
    @State private var isDropTargeted = false
    @State private var selection = Set<UUID>()

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 196)
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard !files.isEmpty, !session.isBusy else { return false }
            session.addFiles(files)
            return true
        } isTargeted: { isDropTargeted = $0 }
        .background(InvoicePasteMonitor { session.importPasteboard() })
        .confirmationDialog(
            session.pendingConfirmation?.title ?? "",
            isPresented: Binding(
                get: { session.pendingConfirmation != nil },
                set: { if !$0 { session.pendingConfirmation = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(session.pendingConfirmation?.confirmTitle ?? "继续", role: .destructive) {
                session.confirmPending()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(session.pendingConfirmation?.message ?? "")
        }
    }

    private var sidebar: some View {
        List(selection: Binding<InvoiceTool?>(
            get: { session.tool },
            set: { tool in
                guard let tool, !session.isBusy else { return }
                session.tool = tool
            }
        )) {
            ForEach(InvoiceTool.allCases) { tool in
                Label {
                    Text(tool.title)
                        .font(PluginTypography.body.font)
                        .lineLimit(1)
                } icon: {
                    Image(systemName: tool.symbol)
                        .foregroundStyle(tint(for: tool))
                }
                .tag(tool)
                .help(tool.subtitle)
            }
        }
        .listStyle(.sidebar)
        .environment(\.defaultMinListRowHeight, 34)
        .accessibilityLabel("发票工具")
        .disabled(session.isBusy)
    }

    private var content: some View {
        VStack(spacing: 0) {
            if session.documents.isEmpty {
                emptyState
                privacyFooter
            } else {
                workToolbar
                Divider()
                HStack(spacing: 0) {
                    fileList
                        .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
                    Divider()
                    inspector
                        .frame(width: 292)
                }
                Divider()
                actionFooter
            }
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            if session.isImporting {
                ProgressView()
                    .controlSize(.regular)
                Text("正在读取发票…")
                    .font(PluginTypography.sectionTitle.font)
            } else {
                Text(session.tool.title)
                    .font(.title.weight(.semibold))
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(.isHeader)
                Text(session.tool.subtitle)
                    .font(PluginTypography.body.font)
                    .foregroundStyle(.secondary)
                Button(action: chooseFiles) {
                    Label("选择文件", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut("o", modifiers: .command)
                .padding(.top, 4)
                Text(isDropTargeted ? "松开以添加" : "或拖入文件、粘贴文件")
                    .font(PluginTypography.detail.font)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.35), in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(
                    isDropTargeted ? Color.accentColor : Color(nsColor: .separatorColor),
                    style: StrokeStyle(lineWidth: isDropTargeted ? 1.5 : 1, dash: isDropTargeted ? [] : [6, 5])
                )
                .allowsHitTesting(false)
        }
        .padding(.horizontal, 36)
        .padding(.top, 36)
        .padding(.bottom, 18)
    }

    private var privacyFooter: some View {
        HStack(spacing: 28) {
            privacyItem("本地完成处理")
            privacyItem("可断网使用")
            privacyItem("保证数据隐私安全")
        }
        .padding(.bottom, 26)
        .frame(maxWidth: .infinity)
    }

    private func privacyItem(_ title: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Color.accentColor)
            Text(title)
                .foregroundStyle(.secondary)
        }
        .font(PluginTypography.detail.font)
        .accessibilityElement(children: .combine)
    }

    private var workToolbar: some View {
        HStack(spacing: 8) {
            Text("\(session.documents.count) 个文件")
                .font(PluginTypography.detail.font)
                .foregroundStyle(.secondary)
            if session.isImporting {
                ProgressView().controlSize(.small)
            }
            Spacer()
            Button(action: chooseFiles) {
                Label("添加", systemImage: "plus")
            }
            .keyboardShortcut("o", modifiers: .command)
            Button {
                _ = session.importPasteboard()
            } label: {
                Label("粘贴", systemImage: "doc.on.clipboard")
            }
            if session.tool == .merge {
                Button("按日期", action: session.sortByDate)
            }
            Button("移除", action: removeSelection)
                .disabled(selection.isEmpty)
            Button("清空", role: .destructive, action: session.clear)
                .disabled(session.documents.isEmpty)
            Button(action: openSettings) {
                Label("设置", systemImage: "gearshape")
                    .labelStyle(.iconOnly)
            }
            .help("设置")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(session.isBusy)
        .padding(.horizontal, 16)
        .frame(height: 44)
    }

    private var fileList: some View {
        List(selection: $selection) {
            ForEach(session.documents) { document in
                fileRow(document)
                    .tag(document.id)
            }
            .onMove { session.move(from: $0, to: $1) }
        }
        .contextMenu {
            Button("移除", action: removeSelection)
                .disabled(selection.isEmpty)
        }
    }

    private func fileRow(_ document: InvoiceDocument) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: statusSymbol(document))
                    .foregroundStyle(statusColor(document))
                    .accessibilityHidden(true)
                Text(document.displayName)
                    .font(PluginTypography.body.font)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                Text(document.file.kind.title)
                    .font(PluginTypography.caption.font)
                    .foregroundStyle(.secondary)
            }
            Text(rowDetail(document))
                .font(PluginTypography.detail.font)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(document.displayName)，\(document.record.recognition.title)")
    }

    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                switch session.tool {
                case .merge: mergeInspector
                case .extract: extractInspector
                case .rename: renameInspector
                case .organize: organizeInspector
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .controlSize(.small)
    }

    private var mergeInspector: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("排版")
                .font(PluginTypography.sectionTitle.font)
            Picker("每页张数", selection: $session.layout) {
                ForEach(InvoicePrintLayout.allCases) { layout in
                    Text(layout.title).tag(layout)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Toggle("显示裁切线", isOn: $session.showsCutGuides)
                .toggleStyle(.switch)
            Text(mergeSummary)
                .font(PluginTypography.detail.font)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            preview
        }
    }

    private var preview: some View {
        Group {
            if let data = session.previewData {
                InvoicePDFPreview(data: data)
                    .frame(height: 280)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Color(nsColor: .separatorColor))
                    }
                    .accessibilityLabel("排版预览")
            } else if session.printableDocuments.isEmpty {
                Text("OFD 和 XML 可以提取、重命名和整理。合并打印请使用 PDF 或图片。")
                    .font(PluginTypography.detail.font)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ProgressView("正在生成预览")
                    .font(PluginTypography.detail.font)
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
        }
    }

    private var extractInspector: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("识别结果")
                .font(PluginTypography.sectionTitle.font)
            LabeledContent("已识别", value: "\(session.recognizedCount)/\(session.documents.count)")
            LabeledContent("价税合计", value: money(session.totalAmount))
            if !session.duplicateNumbers.isEmpty {
                Label("有 \(session.duplicateNumbers.count) 个重复发票号码", systemImage: "exclamationmark.triangle")
                    .font(PluginTypography.detail.font)
                    .foregroundStyle(.orange)
            }
            if let document = selectedDocument {
                Divider()
                detailFields(document.record)
            }
            Text("文字在本机读取。扫描件会用系统文字识别，请核对金额和税号。")
                .font(PluginTypography.detail.font)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var renameInspector: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("文件名模板")
                .font(PluginTypography.sectionTitle.font)
            TextField("模板", text: Binding(
                get: { session.filenameTemplate },
                set: { session.setFilenameTemplate($0) }
            ))
            .textFieldStyle(.roundedBorder)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(InvoiceFileName.tokens, id: \.self) { token in
                        Button(token) { session.insertToken(token) }
                            .buttonStyle(.bordered)
                    }
                }
            }
            Picker("方式", selection: $session.renameInPlace) {
                Text("复制到文件夹").tag(false)
                Text("在原位置重命名").tag(true)
            }
            .labelsHidden()
            if let document = selectedDocument {
                Text(document.displayName)
                    .font(PluginTypography.detail.font)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Text(session.renamePreview(for: document))
                    .font(PluginTypography.body.font)
                    .textSelection(.enabled)
            }
        }
    }

    private var organizeInspector: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("分组")
                .font(PluginTypography.sectionTitle.font)
            Picker("分组依据", selection: $session.folderGroup) {
                ForEach(InvoiceFolderGroup.allCases) { group in
                    Text(group.title).tag(group)
                }
            }
            .labelsHidden()
            Toggle("移动文件", isOn: $session.organizeMovesFiles)
                .toggleStyle(.switch)
            Text(session.organizeMovesFiles ? "从原位置移走。" : "复制到新文件夹，原文件保留。")
                .font(PluginTypography.detail.font)
                .foregroundStyle(.secondary)
            ForEach(session.organizePreview(), id: \.folder) { item in
                HStack {
                    Image(systemName: "folder")
                        .foregroundStyle(.secondary)
                    Text(item.folder)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Text("\(item.count)")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .font(PluginTypography.detail.font)
            }
        }
    }

    private func detailFields(_ record: InvoiceRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            field("发票号码", record.invoiceNumber)
            field("发票代码", record.invoiceCode)
            field("开票日期", record.issueDate?.displayText)
            field("购买方", record.buyerName)
            field("购买方税号", record.buyerTaxID)
            field("销售方", record.sellerName)
            field("销售方税号", record.sellerTaxID)
            field("金额", record.amount.map(InvoiceMoney.stable).map { "¥\($0)" })
            field("税额", record.taxAmount.map(InvoiceMoney.stable).map { "¥\($0)" })
            field("价税合计", record.totalAmount.map(InvoiceMoney.stable).map { "¥\($0)" })
            if let note = record.note {
                Text(note)
                    .font(PluginTypography.caption.font)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func field(_ title: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(PluginTypography.caption.font)
                .foregroundStyle(.secondary)
            Text(value?.isEmpty == false ? value! : "—")
                .font(PluginTypography.detail.font)
                .textSelection(.enabled)
                .lineLimit(2)
        }
    }

    private var actionFooter: some View {
        HStack(spacing: 12) {
            if let message = session.statusMessage {
                Label {
                    Text(message).lineLimit(2)
                } icon: {
                    Image(systemName: session.statusIsError ? "exclamationmark.circle" : "checkmark.circle")
                        .foregroundStyle(session.statusIsError ? Color.orange : Color.secondary)
                }
                .font(PluginTypography.detail.font)
                .foregroundStyle(.secondary)
                .help(message)
            }
            Spacer(minLength: 0)
            if session.isWorking {
                ProgressView().controlSize(.small)
            }
            Button(primaryTitle, action: primaryAction)
                .buttonStyle(.borderedProminent)
                .disabled(session.isBusy || !canRunPrimary)
        }
        .controlSize(.regular)
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
    }

    private var primaryTitle: String {
        switch session.tool {
        case .merge: "导出 PDF"
        case .extract: "导出 CSV"
        case .rename: session.renameInPlace ? "重命名" : "复制并重命名"
        case .organize: session.organizeMovesFiles ? "移动并整理" : "复制并整理"
        }
    }

    private var canRunPrimary: Bool {
        switch session.tool {
        case .merge: !session.printableDocuments.isEmpty
        case .extract, .rename, .organize: !session.documents.isEmpty
        }
    }

    private var mergeSummary: String {
        let pages = session.printablePageCount
        switch session.layout {
        case .automatic:
            return "\(pages) 页按页面大小排到 A4。整页发票通常一页两张。"
        case .one:
            return "\(pages) 页将各占一张 A4。"
        case .two:
            return "\(pages) 页将排成 \((pages + 1) / 2) 张 A4。"
        case .four:
            return "\(pages) 页将排成 \((pages + 3) / 4) 张 A4。"
        }
    }

    private var selectedDocument: InvoiceDocument? {
        if let id = selection.first, let document = session.documents.first(where: { $0.id == id }) {
            return document
        }
        return session.documents.first
    }

    private func rowDetail(_ document: InvoiceDocument) -> String {
        let record = document.record
        switch session.tool {
        case .rename:
            return session.renamePreview(for: document)
        case .organize:
            let folder = InvoiceOrganizer.folderName(for: record, group: session.folderGroup)
            return folder
        case .merge, .extract:
            var parts: [String] = [record.recognition.title]
            if let number = record.invoiceNumber { parts.append(number) }
            if let date = record.issueDate { parts.append(date.displayText) }
            if let total = record.totalAmount { parts.append("¥\(InvoiceMoney.stable(total))") }
            if let number = record.invoiceNumber, session.duplicateNumbers.contains(number) {
                parts.append("号码重复")
            }
            return parts.joined(separator: " · ")
        }
    }

    private func statusSymbol(_ document: InvoiceDocument) -> String {
        if let number = document.record.invoiceNumber, session.duplicateNumbers.contains(number) {
            return "exclamationmark.triangle.fill"
        }
        switch document.record.recognition {
        case .recognized: return "checkmark.circle.fill"
        case .partial: return "circle.lefthalf.filled"
        case .unrecognized: return "questionmark.circle"
        }
    }

    private func statusColor(_ document: InvoiceDocument) -> Color {
        if let number = document.record.invoiceNumber, session.duplicateNumbers.contains(number) {
            return .orange
        }
        switch document.record.recognition {
        case .recognized: return .green
        case .partial: return .orange
        case .unrecognized: return .secondary
        }
    }

    private func money(_ value: Decimal) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = "CNY"
        formatter.locale = PluginRuntimeLocalization.locale
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSDecimalNumber(decimal: value)) ?? "¥\(InvoiceMoney.stable(value))"
    }

    private func tint(for tool: InvoiceTool) -> Color {
        switch tool {
        case .merge: .blue
        case .extract: .red
        case .rename: .blue
        case .organize: .orange
        }
    }

    private func primaryAction() {
        switch session.tool {
        case .merge:
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.pdf]
            panel.canCreateDirectories = true
            panel.nameFieldStringValue = "发票合并.pdf"
            present(panel) { session.exportMergedPDF(to: $0) }
        case .extract:
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.commaSeparatedText]
            panel.canCreateDirectories = true
            panel.nameFieldStringValue = "发票明细.csv"
            present(panel) { session.exportCSV(to: $0) }
        case .rename:
            if session.renameInPlace {
                session.requestRename(in: nil)
            } else {
                chooseDirectory { session.requestRename(in: $0) }
            }
        case .organize:
            chooseDirectory { session.requestOrganize(in: $0) }
        }
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        var types: [UTType] = [.pdf, .xml, .jpeg, .png, .tiff, .heic]
        if let ofd = UTType(filenameExtension: "ofd") { types.append(ofd) }
        panel.allowedContentTypes = types
        panel.prompt = "添加"
        present(panel) { _ in session.addFiles(panel.urls) }
    }

    private func chooseDirectory(_ completion: @escaping (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "选择文件夹"
        present(panel) { completion($0) }
    }

    private func present(_ panel: NSSavePanel, onSelection: @escaping (URL) -> Void) {
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            if response == .OK, let url = panel.url { onSelection(url) }
        }
        if let window = NSApp.keyWindow, window.attachedSheet == nil {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            panel.begin(completionHandler: finish)
        }
    }

    private func removeSelection() {
        session.remove(selection)
        selection.removeAll()
    }
}

private struct InvoicePDFPreview: NSViewRepresentable {
    let data: Data

    func makeCoordinator() -> Coordinator { Coordinator(data: data) }

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePage
        view.displaysPageBreaks = false
        view.backgroundColor = .clear
        view.document = PDFDocument(data: data)
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        guard context.coordinator.data != data else { return }
        context.coordinator.data = data
        view.document = PDFDocument(data: data)
    }

    final class Coordinator {
        var data: Data
        init(data: Data) { self.data = data }
    }
}

private struct InvoicePasteMonitor: NSViewRepresentable {
    var onPaste: () -> Bool

    func makeNSView(context: Context) -> PasteCatcherView {
        let view = PasteCatcherView()
        view.onPaste = onPaste
        return view
    }

    func updateNSView(_ view: PasteCatcherView, context: Context) {
        view.onPaste = onPaste
    }
}

private final class PasteCatcherView: NSView {
    var onPaste: () -> Bool = { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags == .command, event.charactersIgnoringModifiers?.lowercased() == "v" else { return false }
        if window?.firstResponder is NSTextView { return false }
        return onPaste()
    }
}
