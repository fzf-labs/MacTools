import AppKit
import MacToolsPluginKit
import SwiftUI

struct ImageBatchCanvas: View {
    let item: ImageBatchItem
    let openPreview: (URL) -> Void
    @State private var showsResult = false
    @State private var originalPreview: LoadedPreview?
    @State private var resultPreview: LoadedPreview?

    private struct LoadedPreview {
        let url: URL
        let image: CGImage?
        let details: String?
    }

    private var outputURL: URL? {
        if case let .completed(url) = item.status { return url }
        return nil
    }

    private var displayedURL: URL {
        (showsResult ? outputURL : nil) ?? item.sourceURL
    }

    var body: some View {
        VStack(spacing: 0) {
            canvas
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 22)
                .padding(.vertical, 14)

            if case let .failed(message) = item.status {
                Label(message, systemImage: "exclamationmark.circle")
                    .font(PluginTypography.detail.font)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .help(message)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }

            imageInfo
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(.bar)
        }
        .background(PluginSettingsTheme.Palette.recessedControlBackground)
        .task(id: displayedURL) {
            guard loadedPreview == nil else { return }
            let url = displayedURL
            let isResult = url != item.sourceURL
            let preview = await ImageBatchPreview.read(url, maxPixelSize: 1800, includesDetails: isResult)
            guard !Task.isCancelled else { return }
            let loaded = LoadedPreview(url: url, image: preview.image, details: preview.details)
            if isResult {
                resultPreview = loaded
            } else {
                originalPreview = loaded
            }
        }
    }

    private var loadedPreview: LoadedPreview? {
        if displayedURL == item.sourceURL { return originalPreview }
        return resultPreview?.url == displayedURL ? resultPreview : nil
    }

    @ViewBuilder
    private var canvas: some View {
        if let loadedPreview, loadedPreview.url == displayedURL {
            if let image = loadedPreview.image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .shadow(color: .black.opacity(0.16), radius: 7, y: 3)
                    .onTapGesture(count: 2) { openPreview(displayedURL) }
                    .accessibilityHidden(true)
            } else {
                ContentUnavailableView("无法加载预览", systemImage: "photo")
            }
        } else {
            ProgressView().accessibilityLabel("正在载入预览")
        }
    }

    private var imageInfo: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(displayedURL.lastPathComponent)
                    .font(PluginTypography.sectionTitle.font)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(displayedURL.path)
                if displayedURL == item.sourceURL {
                    Text("\(item.formattedDimensions) px · \(item.formattedFileSize)" + (item.isMultiFrame ? " · 多帧图片" : ""))
                        .font(PluginTypography.caption.font)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if let loadedPreview, loadedPreview.url == displayedURL, let details = loadedPreview.details {
                    Text(details)
                        .font(PluginTypography.caption.font)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let outputURL {
                Picker("预览版本", selection: $showsResult) {
                    Text("原图").tag(false)
                    Text("结果").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 115)

                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([outputURL])
                } label: {
                    Label("在访达中显示结果", systemImage: "folder")
                        .labelStyle(.iconOnly)
                }
                .help("在访达中显示结果")
            }
            Button {
                openPreview(displayedURL)
            } label: {
                Label("快速查看", systemImage: "eye")
            }
            .help("快速查看")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }
}
