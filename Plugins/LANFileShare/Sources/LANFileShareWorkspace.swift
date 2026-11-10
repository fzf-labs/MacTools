import AppKit
import CoreImage
import MacToolsPluginKit
import SwiftUI
import UniformTypeIdentifiers

struct LANFileShareWorkspace: View {
    @ObservedObject var model: LANFileShareModel
    @ObservedObject private var runtimeLocale = PluginRuntimeLocalization.source
    let openSettings: () -> Void
    @State private var qrImage: NSImage?
    @State private var dropTargeted = false

    var body: some View {
        let _ = runtimeLocale.revision
        VStack(spacing: 0) {
            shareHeader
            Divider()
            filePane
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay { dropHighlight }
        .background(LANWindowTitleSetter(title: text("metadata.title", "局域网传文件")))
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { model.addProviders($0) }
        .onAppear { updateQRCode() }
        .onChange(of: model.primaryURL) { _, _ in updateQRCode() }
    }

    private var shareHeader: some View {
        HStack(alignment: .top, spacing: PluginSettingsTheme.Spacing.section) {
            if model.isSharing {
                qrPlate
            }
            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowVertical) {
                statusRow
                if let detail = statusDetail {
                    Text(detail)
                        .font(PluginSettingsTheme.Typography.rowDescription)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if model.isSharing {
                    addressBlock
                } else {
                    portRow
                }
                Label(text(
                    "workspace.warning",
                    "分享期间，同一局域网内的设备都可以下载这些文件。停止分享或退出 MacTools 后链接失效。"
                ), systemImage: "info.circle")
                .font(PluginSettingsTheme.Typography.rowDescription)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                if let notice = model.notice {
                    Label(notice.text(model.localization), systemImage: "exclamationmark.triangle")
                        .font(PluginSettingsTheme.Typography.rowDescription)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(PluginSettingsTheme.Spacing.pagePadding)
    }

    private var statusRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            Circle()
                .fill(model.isSharing ? Color.green : Color.secondary.opacity(0.45))
                .frame(width: 8, height: 8)
                .alignmentGuide(.firstTextBaseline) { dimensions in dimensions.height * 0.72 }
                .accessibilityHidden(true)
            Text(statusTitle)
                .font(PluginSettingsTheme.Typography.sectionTitle)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if model.isStarting {
                ProgressView()
                    .controlSize(.small)
            }
            Spacer(minLength: PluginSettingsTheme.Spacing.rowContentControl)
            if model.isSharing {
                Button(text("workspace.stop", "停止分享"), action: model.stopSharing)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            } else {
                Button(text("workspace.start", "开始分享"), action: model.startSharing)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(model.isStarting)
            }
            settingsButton
        }
    }

    private var settingsButton: some View {
        Button(action: openSettings) {
            Label(text("workspace.settings", "设置"), systemImage: "gearshape")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .controlSize(.small)
        .help(text("workspace.settings", "设置"))
    }

    private var portRow: some View {
        HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            Text(text("workspace.port", "端口"))
                .font(PluginSettingsTheme.Typography.rowTitle)
            TextField(text("workspace.port", "端口"), text: $model.portText)
                .textFieldStyle(.roundedBorder)
                .font(PluginSettingsTheme.Typography.monospacedValue)
                .frame(width: 88)
                .disabled(model.isSharing || model.isStarting)
                .onSubmit { model.commitPortText() }
            Spacer(minLength: 0)
        }
    }

    private var addressBlock: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.controlCluster) {
            if let primary = model.primaryURL {
                addressField(primary)
                HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                    Button(copyTitle(for: primary)) { model.copyLink(primary) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Button(text("workspace.openBrowser", "在浏览器中打开")) {
                        model.openLink(primary)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Spacer(minLength: 0)
                }
            }
            if model.addresses.isEmpty {
                Text(text(
                    "workspace.noAddress",
                    "未发现可用的局域网 IPv4 地址。请确认已连接 Wi-Fi 或网线。当前地址只能在这台 Mac 上打开。"
                ))
                .font(PluginSettingsTheme.Typography.rowDescription)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            if !secondaryLinks.isEmpty {
                Text(text("workspace.otherLinks", "其他地址"))
                    .font(PluginSettingsTheme.Typography.rowDescription)
                    .foregroundStyle(.secondary)
                ForEach(secondaryLinks, id: \.url) { link in
                    secondaryLinkRow(link)
                }
            }
        }
    }

    private var qrPlate: some View {
        VStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            Group {
                if let qrImage {
                    Image(nsImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 112, height: 112)
                } else {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 112, height: 112)
                }
            }
            .padding(8)
            .background(
                PluginSettingsTheme.Palette.fieldBackground,
                in: RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control, style: .continuous)
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text("workspace.qr", "分享地址二维码"))
            Text(text("workspace.qr.caption", "用相机扫描"))
                .font(PluginSettingsTheme.Typography.rowDescription)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(width: 128)
        }
    }

    private var filePane: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: PluginSettingsTheme.Spacing.rowContentControl) {
                VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
                    Text(text("workspace.section.files", "文件"))
                        .font(PluginSettingsTheme.Typography.sectionTitle)
                        .foregroundStyle(.secondary)
                    if !model.selections.isEmpty {
                        Text(selectionSummary)
                            .font(PluginSettingsTheme.Typography.rowDescription)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: PluginSettingsTheme.Spacing.rowContentControl)
                Button(action: model.chooseFiles) {
                    Label(text("workspace.add", "添加文件"), systemImage: "plus")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.isImporting)
            }
            .padding(.horizontal, PluginSettingsTheme.Spacing.pagePadding)
            .padding(.top, PluginSettingsTheme.Spacing.cardContent)
            .padding(.bottom, PluginSettingsTheme.Spacing.sectionHeaderContent)

            Group {
                if model.isImporting {
                    ProgressView()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if model.selections.isEmpty {
                    emptyState
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(model.selections) { selection in
                                fileRow(selection)
                                if selection.id != model.selections.last?.id {
                                    Divider().padding(.leading, PluginSettingsTheme.Spacing.pagePadding)
                                }
                            }
                        }
                        .padding(.bottom, PluginSettingsTheme.Spacing.cardContent)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var emptyState: some View {
        VStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            Image(systemName: "arrow.down.doc")
                .font(.system(size: PluginSettingsTheme.Size.emptyStateIcon))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(text("workspace.emptyTitle", "还没有文件"))
                .font(PluginSettingsTheme.Typography.rowTitle)
            Text(text(
                "workspace.emptyDescription",
                "添加要分享的文件，可以多选，也可以直接拖到这里。"
            ))
            .font(PluginSettingsTheme.Typography.rowDescription)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 360)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(PluginSettingsTheme.Spacing.pagePadding)
    }

    private var dropHighlight: some View {
        RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.hostCard, style: .continuous)
            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
            .padding(8)
            .opacity(dropTargeted ? 1 : 0)
            .allowsHitTesting(false)
            .overlay {
                if dropTargeted {
                    Text(text("workspace.drop", "松开以添加"))
                        .font(PluginSettingsTheme.Typography.rowTitle)
                        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
                        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
                        .background(.regularMaterial, in: Capsule())
                }
            }
            .animation(.snappy(duration: 0.12), value: dropTargeted)
    }

    private func addressField(_ link: String) -> some View {
        Text(link)
            .font(PluginSettingsTheme.Typography.monospacedValue)
            .textSelection(.enabled)
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, PluginSettingsTheme.Spacing.rowContentControl)
            .padding(.vertical, PluginSettingsTheme.Spacing.controlCluster)
            .background(
                PluginSettingsTheme.Palette.recessedControlBackground,
                in: RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control, style: .continuous)
            )
            .environment(\.layoutDirection, .leftToRight)
            .help(link)
            .accessibilityLabel(link)
    }

    private func secondaryLinkRow(_ link: SecondaryLink) -> some View {
        HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            Text(link.url)
                .font(PluginSettingsTheme.Typography.monospacedValue)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.layoutDirection, .leftToRight)
            Button(copyTitle(for: link.url)) { model.copyLink(link.url) }
                .buttonStyle(.borderless)
                .controlSize(.small)
        }
    }

    private func fileRow(_ selection: LANShareSelection) -> some View {
        HStack(alignment: .center, spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            Image(systemName: selection.isDirectory ? "folder" : "doc")
                .pluginSettingsRowIconStyle()
            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
                Text(selection.name)
                    .font(PluginSettingsTheme.Typography.rowTitle)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(selection.name)
                if let subtitle = selectionSubtitle(selection) {
                    Text(subtitle)
                        .font(PluginSettingsTheme.Typography.rowDescription)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(byteCount(selection.byteCount))
                .font(PluginSettingsTheme.Typography.monospacedValue)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(minWidth: 72, alignment: .trailing)
            Button {
                model.remove(id: selection.id)
            } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .accessibilityLabel(model.localization.format(
                "workspace.remove.accessibility",
                defaultValue: "移除 %@",
                selection.name
            ))
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.pagePadding)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
    }

    private var statusTitle: String {
        if model.isSharing {
            return text("panel.indicator.sharing", "分享中")
        }
        if model.isStarting {
            return text("workspace.status.starting", "正在开始分享…")
        }
        return text("workspace.section.share", "分享")
    }

    private var statusDetail: String? {
        if model.isSharing {
            return text("workspace.status.sharing", "正在分享。对方用浏览器打开下面的地址即可下载。")
        }
        if model.isStarting { return nil }
        return text("workspace.status.idle", "开始分享后，将显示可供局域网访问的地址。")
    }

    private var selectionSummary: String {
        let size = byteCount(model.selections.reduce(Int64(0)) { $0 + $1.byteCount })
        if model.fileCount == 1 {
            return model.localization.format("workspace.summary.one", defaultValue: "1 个文件 · %@", size)
        }
        return model.localization.format(
            "workspace.summary.other",
            defaultValue: "%d 个文件 · %@",
            model.fileCount,
            size
        )
    }

    private func selectionSubtitle(_ selection: LANShareSelection) -> String? {
        guard selection.isDirectory else { return nil }
        if selection.files.count == 1 {
            return text("workspace.folderCount.one", "文件夹 · 1 个文件")
        }
        return model.localization.format(
            "workspace.folderCount.other",
            defaultValue: "文件夹 · %d 个文件",
            selection.files.count
        )
    }

    private func copyTitle(for link: String) -> String {
        model.copiedLink == link
            ? text("workspace.copied", "已复制")
            : text("workspace.copy", "复制")
    }

    private struct SecondaryLink: Identifiable {
        let url: String
        var id: String { url }
    }

    private var secondaryLinks: [SecondaryLink] {
        model.shareLinks.dropFirst().map { SecondaryLink(url: $0) }
    }

    private func text(_ key: String, _ fallback: String) -> String {
        model.localization.string(key, defaultValue: fallback)
    }

    private func byteCount(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file).locale(PluginRuntimeLocalization.locale))
    }

    private func updateQRCode() {
        guard let url = model.primaryURL else {
            qrImage = nil
            return
        }
        qrImage = LANShareQRCode.image(for: url, side: 112)
    }
}

private struct LANWindowTitleSetter: NSViewRepresentable {
    var title: String

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        view.isHidden = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        let title = title
        DispatchQueue.main.async {
            view.window?.title = title
        }
    }
}

enum LANShareQRCode {
    static func image(for string: String, side: CGFloat = 132) -> NSImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(string.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage, output.extent.width > 0 else { return nil }
        let scale = max(1, floor(side / output.extent.width))
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: scaled.extent.width, height: scaled.extent.height))
    }
}
