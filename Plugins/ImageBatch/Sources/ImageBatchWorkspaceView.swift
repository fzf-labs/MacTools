import AppKit
import MacToolsPluginKit
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

public struct ImageBatchWorkspaceView: View {
    @ObservedObject private var session: ImageBatchSession
    private let openSettings: (() -> Void)?
    @State private var selection: UUID?
    @State private var quickLookURL: URL?
    @State private var isDropTargeted = false

    public init(session: ImageBatchSession, openSettings: (() -> Void)? = nil) {
        self.session = session
        self.openSettings = openSettings
    }

    public var body: some View {
        GeometryReader { geometry in
            let inspectorWidth = min(282, max(240, geometry.size.width * 0.27))
            HStack(spacing: 0) {
                operationSidebar
                    .frame(width: 152)
                Divider()
                VStack(spacing: 0) {
                    toolbar
                    Divider()
                    HStack(spacing: 0) {
                        workspace
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        Divider()
                        inspector
                            .frame(width: inspectorWidth)
                    }
                    .frame(maxHeight: .infinity)
                    if selectedItem != nil || (session.statusMessage != nil && !session.isImporting) {
                        Divider()
                        footer
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.background)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !session.isBusy else { return false }
            let files = urls.filter(\.isFileURL)
            guard !files.isEmpty else { return false }
            session.addFiles(files)
            return true
        } isTargeted: { isDropTargeted = $0 }
        .onChange(of: session.items.count, initial: true) {
            if selection != selectedItem?.id {
                selection = selectedItem?.id
            }
        }
        .quickLookPreview($quickLookURL)
        .sheet(isPresented: Binding(
            get: { session.currentManualCropItem != nil },
            set: { if !$0 { session.cancelManualCrop() } }
        )) {
            if let item = session.currentManualCropItem {
                ImageBatchCropSheet(item: item, session: session).id(item.id)
            }
        }
    }

    private var selectedItem: ImageBatchItem? {
        session.items.first(where: { $0.id == selection }) ?? session.items.first
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Spacer(minLength: 0)

            HStack(spacing: 8) {
                Button(action: chooseImages) {
                    Label("添加图片", systemImage: "plus")
                }
                .keyboardShortcut("o", modifiers: .command)

                Button(action: chooseFolder) {
                    Label("添加文件夹", systemImage: "folder.badge.plus")
                }

                Button(role: .destructive) {
                    session.clearQueue()
                } label: {
                    Label("清空队列", systemImage: "trash")
                }
                .disabled(session.items.isEmpty)
            }
            .buttonStyle(.bordered)
            .disabled(session.isBusy)

            if let openSettings {
                Button(action: openSettings) {
                    Label("设置", systemImage: "gearshape")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.bordered)
                .help("设置")
                .disabled(session.isBusy)
            }
        }
        .controlSize(.regular)
        .padding(.horizontal, 18)
        .frame(height: 42)
    }

    private var operationSidebar: some View {
        List(selection: Binding<ImageBatchOperationKind?>(
            get: { session.selectedOperation },
            set: { operation in
                guard let operation, !session.isBusy else { return }
                session.selectedOperation = operation
            }
        )) {
            Section("调整图片") {
                operationRows([
                    .compress, .convert, .resize, .crop, .manualCrop,
                    .rotate, .flip, .watermark, .roundedCorners, .padding
                ])
            }
            Section("合并导出") {
                operationRows([.mergeImages, .mergePDF, .mergeGIF])
            }
        }
        .listStyle(.sidebar)
        .environment(\.defaultMinListRowHeight, 23)
        .accessibilityLabel("处理工具")
        .disabled(session.isBusy)
    }

    private func operationRows(_ operations: [ImageBatchOperationKind]) -> some View {
        ForEach(operations) { operation in
            PluginWorkspaceNavigationLabel(sidebarTitle(for: operation), systemImage: operation.systemImage)
                .help(operation.displayName)
                .accessibilityLabel(operation.displayName)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .listRowInsets(EdgeInsets(top: 2, leading: 10, bottom: 2, trailing: 8))
                .tag(operation)
        }
    }

    private func sidebarTitle(for operation: ImageBatchOperationKind) -> String {
        switch operation {
        case .mergeImages: "图片拼接"
        case .mergePDF: "合并 PDF"
        case .mergeGIF: "生成 GIF"
        default: operation.displayName
        }
    }

    @ViewBuilder
    private var workspace: some View {
        if let item = selectedItem {
            VStack(spacing: 0) {
                ImageBatchCanvas(item: item, openPreview: { quickLookURL = $0 })
                    .id(item.id)
                    .frame(maxHeight: .infinity)
                Divider()
                ImageBatchFilmstrip(session: session, selection: $selection) {
                    quickLookURL = $0
                }
            }
            .overlay {
                if isDropTargeted && !session.isBusy {
                    Rectangle()
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        } else {
            emptyWorkspace
        }
    }

    private var inspector: some View {
        VStack(alignment: .leading, spacing: 0) {
            PluginWorkspaceSectionHeader(session.selectedOperation.displayName, systemImage: session.selectedOperation.systemImage)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(session.selectedOperation.displayName)
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18)
                .padding(.vertical, 15)
            Divider()
            ScrollView {
                ImageBatchInspector(session: session, chooseWatermarkImage: chooseWatermarkImage)
                    .id(session.selectedOperation)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
            }
            .controlSize(.small)
            .disabled(session.isBusy)
        }
        .background(.background)
    }

    private var emptyWorkspace: some View {
        VStack(spacing: 12) {
            if session.isImporting {
                ProgressView()
                    .controlSize(.regular)
                Text("正在导入图片…")
                    .font(PluginTypography.sectionTitle.font)
            } else {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 38, weight: .light))
                    .foregroundStyle(.secondary)
                    .frame(width: 76, height: 72)
                    .pluginSettingsCardBackground(.standard)
                    .accessibilityHidden(true)
                Text(isDropTargeted ? "松开以导入" : "拖入图片或文件夹")
                    .font(PluginTypography.pageTitle.font)
                    .accessibilityAddTraits(.isHeader)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PluginSettingsTheme.Palette.recessedControlBackground, in: .rect(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(
                    isDropTargeted ? Color.accentColor : Color(nsColor: .separatorColor),
                    style: StrokeStyle(lineWidth: isDropTargeted ? 2 : 1, dash: isDropTargeted ? [] : [5, 5])
                )
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .padding(20)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if session.isProcessing {
                Spacer(minLength: 0)
                if session.selectedOperation.isMergeOperation {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("正在合并")
                } else {
                    ProgressView(value: Double(session.progressCurrent), total: Double(max(1, session.items.count)))
                        .frame(width: 80)
                        .accessibilityLabel("处理进度")
                }
                Text(session.isCancelling ? "正在取消…" : session.currentProcessingName ?? "正在合并…")
                    .font(PluginTypography.detail.font)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Button("取消") { session.cancelProcessing() }
                    .disabled(session.isCancelling)
            } else {
                if let message = session.statusMessage {
                    if session.isImporting { ProgressView().controlSize(.small) }
                    Label {
                        Text(message).lineLimit(2)
                    } icon: {
                        if session.statusIsError {
                            Image(systemName: "exclamationmark.circle")
                                .foregroundStyle(.orange)
                        }
                    }
                    .font(PluginTypography.detail.font)
                    .foregroundStyle(.secondary)
                    .help(message)
                }
                Spacer(minLength: 0)
                if let url = session.mergedOutputURL {
                    Button("预览合并结果") { quickLookURL = url }
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    } label: {
                        Label("在访达中显示结果", systemImage: "folder")
                            .labelStyle(.iconOnly)
                    }
                    .help("在访达中显示结果")
                }
                if selectedItem != nil {
                    Button(primaryActionTitle) { session.startProcessing() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!session.canStart)
                }
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .frame(minHeight: 52)
    }

    private var primaryActionTitle: String {
        if session.selectedOperation == .manualCrop { return "开始裁剪" }
        if session.selectedOperation.isMergeOperation { return "合并导出" }
        return "处理并导出"
    }

    private func chooseImages() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image]
        present(panel) { session.addFiles($0) }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        present(panel) { session.addFiles($0) }
    }

    private func chooseWatermarkImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        present(panel) { urls in
            if let url = urls.first { session.parameters.watermarkImagePath = url.path }
        }
    }

    private func present(_ panel: NSOpenPanel, onSelection: @escaping @MainActor ([URL]) -> Void) {
        if let window = NSApp.keyWindow, window.attachedSheet == nil {
            panel.beginSheetModal(for: window) { response in
                if response == .OK { onSelection(panel.urls) }
            }
        } else {
            panel.begin { response in
                if response == .OK { onSelection(panel.urls) }
            }
        }
    }
}
