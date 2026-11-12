import AppKit
import MacToolsPluginKit
import SwiftUI

struct ImageBatchCropSheet: View {
    let item: ImageBatchItem
    @ObservedObject var session: ImageBatchSession
    @State private var preview: CGImage?
    @State private var didLoad = false
    @State private var selection = Self.initialSelection
    @State private var dragStart: CGRect?
    @Namespace private var canvasSpace

    private static let initialSelection = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
    private static let minimumSelection = 0.05

    private enum Handle: CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight

        var isLeft: Bool { self == .topLeft || self == .bottomLeft }
        var isTop: Bool { self == .topLeft || self == .topRight }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Label(item.filename, systemImage: "crop")
                        .font(PluginTypography.sectionTitle.font)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(item.filename)
                    Text("拖动选区移动，拖动角点调整大小。")
                        .font(PluginTypography.detail.font)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("重置选区") { selection = Self.initialSelection }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(preview == nil || session.isProcessing)
            }
            canvas
                .frame(height: 320)
                .pluginSettingsCardBackground(.recessed)
            VStack(spacing: 8) {
                HStack(spacing: 16) {
                    Slider(value: width, in: Self.minimumSelection...1) { Text("宽度") }
                    Slider(value: height, in: Self.minimumSelection...1) { Text("高度") }
                }
                HStack(spacing: 16) {
                    Slider(value: offsetX, in: 0...1) { Text("水平位置") }
                        .disabled(selection.width == 1)
                    Slider(value: offsetY, in: 0...1) { Text("垂直位置") }
                        .disabled(selection.height == 1)
                }
            }
            .disabled(preview == nil || session.isProcessing)
            .controlSize(.small)

            if let message = session.statusMessage, session.statusIsError {
                Label(message, systemImage: "exclamationmark.circle")
                    .font(PluginTypography.detail.font)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Button("结束裁剪") { session.cancelManualCrop() }
                    .keyboardShortcut(.cancelAction)
                if let rect = pixelSelection, preview != nil {
                    Text("\(Int(rect.width)) × \(Int(rect.height)) px")
                        .font(PluginTypography.value.font)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if session.isProcessing {
                    ProgressView().controlSize(.small)
                }
                Button("跳过") { session.skipManualCrop() }
                    .disabled(session.isProcessing)
                Button("保存并继续") {
                    if let rect = pixelSelection { session.confirmManualCrop(rect: rect) }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(preview == nil || pixelSelection == nil || session.isProcessing)
            }
        }
        .padding(20)
        .frame(width: 620)
        .task(id: item.id) {
            if !item.isMultiFrame {
                preview = await ImageBatchPreview.load(item.sourceURL, maxPixelSize: 1400)
            }
            didLoad = true
        }
    }

    private var canvas: some View {
        GeometryReader { geometry in
            if let preview {
                let scale = min(geometry.size.width / CGFloat(preview.width), geometry.size.height / CGFloat(preview.height))
                let size = CGSize(width: CGFloat(preview.width) * scale, height: CGFloat(preview.height) * scale)
                let frame = CGRect(
                    x: selection.minX * size.width, y: selection.minY * size.height,
                    width: selection.width * size.width, height: selection.height * size.height
                )
                ZStack(alignment: .topLeading) {
                    Image(decorative: preview, scale: 1)
                        .resizable()
                        .frame(width: size.width, height: size.height)
                    Path { path in
                        path.addRect(CGRect(origin: .zero, size: size))
                        path.addRect(frame)
                    }
                    .fill(.black.opacity(0.55), style: FillStyle(eoFill: true))
                    .allowsHitTesting(false)
                    selectionOutline
                        .frame(width: frame.width, height: frame.height)
                        .contentShape(Rectangle())
                        .gesture(selectionDrag(in: size))
                        .offset(x: frame.minX, y: frame.minY)
                        .allowsHitTesting(!session.isProcessing)

                    ForEach(Handle.allCases, id: \.self) { handle in
                        Circle()
                            .fill(.white)
                            .frame(width: 9, height: 9)
                            .shadow(color: .black.opacity(0.45), radius: 1)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                            .gesture(selectionDrag(in: size, handle: handle))
                            .position(x: handle.isLeft ? frame.minX : frame.maxX,
                                      y: handle.isTop ? frame.minY : frame.maxY)
                            .allowsHitTesting(!session.isProcessing)
                    }
                }
                .frame(width: size.width, height: size.height)
                .coordinateSpace(name: canvasSpace)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityHidden(true)
            } else if didLoad {
                Text(item.isMultiFrame ? "多帧图片无法裁剪。" : "无法载入图片，请跳过此项。")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView("正在载入图片…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var selectionOutline: some View {
        Rectangle()
            .strokeBorder(.white, lineWidth: 1.5)
            .overlay {
                GeometryReader { geometry in
                    Path { path in
                        let size = geometry.size
                        for fraction in [1.0 / 3, 2.0 / 3] {
                            path.move(to: CGPoint(x: size.width * fraction, y: 0))
                            path.addLine(to: CGPoint(x: size.width * fraction, y: size.height))
                            path.move(to: CGPoint(x: 0, y: size.height * fraction))
                            path.addLine(to: CGPoint(x: size.width, y: size.height * fraction))
                        }
                    }
                    .stroke(.white.opacity(0.4), lineWidth: 1)
                }
                .allowsHitTesting(false)
            }
    }

    private func selectionDrag(in size: CGSize, handle: Handle? = nil) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(canvasSpace))
            .onChanged { value in
                let start = dragStart ?? selection
                dragStart = start
                let dx = value.translation.width / size.width
                let dy = value.translation.height / size.height
                if let handle {
                    let minSize = Self.minimumSelection
                    let left = handle.isLeft ? min(start.maxX - minSize, max(0, start.minX + dx)) : start.minX
                    let right = handle.isLeft ? start.maxX : max(start.minX + minSize, min(1, start.maxX + dx))
                    let top = handle.isTop ? min(start.maxY - minSize, max(0, start.minY + dy)) : start.minY
                    let bottom = handle.isTop ? start.maxY : max(start.minY + minSize, min(1, start.maxY + dy))
                    selection = CGRect(x: left, y: top, width: right - left, height: bottom - top)
                } else {
                    selection.origin = CGPoint(x: min(1 - start.width, max(0, start.minX + dx)),
                                               y: min(1 - start.height, max(0, start.minY + dy)))
                }
            }
            .onEnded { _ in dragStart = nil }
    }

    private var width: Binding<Double> {
        Binding(get: { selection.width }, set: { value in
            selection.origin.x = min(1 - value, max(0, selection.midX - value / 2))
            selection.size.width = value
        })
    }

    private var height: Binding<Double> {
        Binding(get: { selection.height }, set: { value in
            selection.origin.y = min(1 - value, max(0, selection.midY - value / 2))
            selection.size.height = value
        })
    }

    private var offsetX: Binding<Double> {
        Binding(get: { selection.width < 1 ? selection.minX / (1 - selection.width) : 0 },
                set: { selection.origin.x = $0 * (1 - selection.width) })
    }

    private var offsetY: Binding<Double> {
        Binding(get: { selection.height < 1 ? selection.minY / (1 - selection.height) : 0 },
                set: { selection.origin.y = $0 * (1 - selection.height) })
    }

    private var pixelSelection: CGRect? {
        guard let size = item.pixelSize else { return nil }
        let width = max(1, (selection.width * size.width).rounded())
        let height = max(1, (selection.height * size.height).rounded())
        return CGRect(
            x: min(size.width - width, (selection.minX * size.width).rounded()),
            y: min(size.height - height, (selection.minY * size.height).rounded()),
            width: width,
            height: height
        )
    }
}
