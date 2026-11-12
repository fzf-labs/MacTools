import AppKit
import MacToolsPluginKit
import SwiftUI

struct ImageBatchFilmstrip: View {
    @ObservedObject var session: ImageBatchSession
    @Binding var selection: UUID?
    let openPreview: (URL) -> Void
    @Namespace private var stripSpace
    @GestureState private var insertionIndex: Int?
    private let tileSpacing: CGFloat = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("图片队列")
                    .font(PluginTypography.sectionTitle.font)
                    .accessibilityAddTraits(.isHeader)
                if let selectedIndex {
                    Text("\(selectedIndex + 1) / \(session.items.count)")
                        .font(PluginTypography.value.font)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("第 \(selectedIndex + 1) 张，共 \(session.items.count) 张")
                }
                Spacer()
                navigationButton(offset: -1, title: "上一张", symbol: "chevron.left")
                navigationButton(offset: 1, title: "下一张", symbol: "chevron.right")
            }
            .padding(.horizontal, 16)
            .padding(.top, 9)
            .controlSize(.small)

            ScrollViewReader { scroll in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: tileSpacing) {
                        ForEach(Array(session.items.enumerated()), id: \.element.id) { index, item in
                            tile(item, at: index).id(item.id)
                        }
                    }
                    .coordinateSpace(name: stripSpace)
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 8)
                }
                .frame(height: 103)
                .onChange(of: selection, initial: true) {
                    if let selection { scroll.scrollTo(selection) }
                }
                .onMoveCommand { direction in
                    switch direction {
                    case .left: navigate(by: -1)
                    case .right: navigate(by: 1)
                    default: break
                    }
                }
                .onDeleteCommand {
                    if let selection { remove(selection) }
                }
            }
        }
        .background(.background)
    }

    private var selectedIndex: Int? { session.items.firstIndex(where: { $0.id == selection }) }

    private func tile(_ item: ImageBatchItem, at index: Int) -> some View {
        ImageBatchFilmstripTile(item: item, isSelected: selection == item.id) {
            selection = item.id
        }
        .overlay(alignment: .leading) {
            if insertionIndex == index { insertionMarker.offset(x: -tileSpacing / 2) }
        }
        .overlay(alignment: .trailing) {
            if index == session.items.count - 1, insertionIndex == session.items.count {
                insertionMarker.offset(x: tileSpacing / 2)
            }
        }
        .contextMenu { itemActions(item) }
        .accessibilityAction(named: Text("快速查看原图")) { openPreview(item.sourceURL) }
        .simultaneousGesture(
            DragGesture(minimumDistance: 8, coordinateSpace: .named(stripSpace))
                .updating($insertionIndex) { value, state, _ in
                    if !session.isBusy { state = insertionOffset(at: value.location.x) }
                }
                .onEnded { value in
                    guard !session.isBusy, let source = session.items.firstIndex(where: { $0.id == item.id }) else { return }
                    session.moveItems(from: IndexSet(integer: source), to: insertionOffset(at: value.location.x))
                    selection = item.id
                }
        )
    }

    private var insertionMarker: some View {
        Capsule()
            .fill(Color.accentColor)
            .frame(width: 2)
            .padding(.vertical, 4)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func insertionOffset(at x: CGFloat) -> Int {
        let step = ImageBatchFilmstripTile.width + tileSpacing
        let nearestGap = Int(((x + tileSpacing / 2) / step).rounded())
        return min(session.items.count, max(0, nearestGap))
    }

    private func navigationButton(offset: Int, title: String, symbol: String) -> some View {
        Button {
            navigate(by: offset)
        } label: {
            Label(title, systemImage: symbol).labelStyle(.iconOnly)
        }
        .buttonStyle(.borderless)
        .disabled(!session.items.indices.contains((selectedIndex ?? 0) + offset))
        .help(title)
    }

    private func navigate(by offset: Int) {
        guard let selectedIndex, session.items.indices.contains(selectedIndex + offset) else { return }
        selection = session.items[selectedIndex + offset].id
    }

    @ViewBuilder
    private func itemActions(_ item: ImageBatchItem) -> some View {
        Button("快速查看原图") { openPreview(item.sourceURL) }
        if case let .completed(url) = item.status {
            Button("快速查看结果") { openPreview(url) }
            Button("在访达中显示结果") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
        Divider()
        if let index = session.items.firstIndex(where: { $0.id == item.id }) {
            Button("上移") { session.moveItem(id: item.id, by: -1) }
                .disabled(session.isBusy || index == 0)
            Button("下移") { session.moveItem(id: item.id, by: 1) }
                .disabled(session.isBusy || index == session.items.count - 1)
        }
        Button("移出队列", role: .destructive) { remove(item.id) }
            .disabled(session.isBusy)
    }

    private func remove(_ id: UUID) {
        guard !session.isBusy, let index = session.items.firstIndex(where: { $0.id == id }) else { return }
        if selection == id {
            selection = session.items.dropFirst(index + 1).first?.id ?? session.items.prefix(index).last?.id
        }
        session.removeItem(id: id)
    }
}

private struct ImageBatchFilmstripTile: View {
    static let width: CGFloat = 106
    let item: ImageBatchItem
    let isSelected: Bool
    let select: () -> Void
    @State private var image: CGImage?
    @State private var isHovered = false

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 5) {
                ZStack(alignment: .topTrailing) {
                    Group {
                        if let image {
                            Image(decorative: image, scale: 1)
                                .resizable()
                                .scaledToFit()
                        } else {
                            Image(systemName: "photo").foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 94, height: 54)
                    .pluginSettingsCardBackground(.recessed)
                    statusMark.padding(3)
                }
                Text(item.filename)
                    .font(PluginTypography.caption.font)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(6)
            .frame(width: Self.width, alignment: .leading)
            .background {
                if isSelected || isHovered {
                    RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control)
                        .fill(isSelected ? PluginSettingsTheme.Palette.sidebarSelectionBackground : PluginSettingsTheme.Palette.sidebarHoverBackground)
                }
            }
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control)
                        .strokeBorder(Color.accentColor, lineWidth: 1.5)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(item.filename)
        .accessibilityLabel(statusLabel.isEmpty ? item.filename : "\(item.filename)，\(statusLabel)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover { isHovered = $0 }
        .task(id: item.sourceURL) {
            image = await ImageBatchPreview.load(item.sourceURL, maxPixelSize: 220)
        }
    }

    @ViewBuilder
    private var statusMark: some View {
        switch item.status {
        case .pending:
            EmptyView()
        case .processing:
            ProgressView().controlSize(.mini)
                .padding(3).background(.regularMaterial, in: .circle)
        case .completed:
            Image(systemName: "checkmark")
                .foregroundStyle(.green)
                .font(PluginTypography.caption.font.weight(.semibold))
                .padding(4).background(.regularMaterial, in: .circle)
        case .failed:
            Image(systemName: "exclamationmark")
                .foregroundStyle(.orange)
                .font(PluginTypography.caption.font.weight(.semibold))
                .padding(4).background(.regularMaterial, in: .circle)
        }
    }

    private var statusLabel: String {
        switch item.status {
        case .pending: ""
        case .processing: "正在处理"
        case .completed: "已导出"
        case .failed: "处理失败"
        }
    }
}
