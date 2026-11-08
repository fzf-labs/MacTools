import MacToolsPluginKit
import SwiftUI

@MainActor
final class StringCodecDraft: ObservableObject {
    @Published var input = ""
    @Published var operation: StringCodec.Operation = .unescape
    func discard() { input = ""; operation = .unescape }
}

@MainActor
struct StringCodecWorkspace: View {
    @ObservedObject var draft: StringCodecDraft
    let localization: PluginLocalization
    @StateObject private var computation = ProgrammingComputation()
    private struct Request: Hashable { let input: String; let operation: StringCodec.Operation }

    var body: some View {
        let request = Request(input: draft.input, operation: draft.operation)
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                modeToolbar(wrapped: false)
                modeToolbar(wrapped: true)
            }
            .controlSize(.small).padding(PluginSettingsTheme.Spacing.rowHorizontal)
            Text(localization.string("string.help", defaultValue: "字符串转义无需外层引号；每次只解码一层。HTML 实体以分号结尾。输入最多 1 MB。"))
                .font(PluginTypography.caption.font).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal).padding(.bottom, 8)
            Divider()
            VSplitView {
                ProgrammingEditorPane(title: localization.string("string.input", defaultValue: "原始文本"), text: $draft.input)
                ProgrammingResultPane(computation: computation, requestID: request, localization: localization)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .task(id: request) {
            await computation.update(id: request) { try StringCodec.convert(request.input, operation: request.operation) }
        }
    }

    private func modeToolbar(wrapped: Bool) -> some View {
        HStack(alignment: .top, spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.controlCluster) {
                if wrapped {
                    modeRow(Array(StringCodec.Operation.allCases.prefix(3)))
                    modeRow(Array(StringCodec.Operation.allCases.suffix(3)))
                } else {
                    modeRow(StringCodec.Operation.allCases)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(localization.string("mode.title", defaultValue: "模式"))
            Spacer(minLength: 0)
            Button(localization.string("clear", defaultValue: "清除")) { draft.input = "" }
                .buttonStyle(.bordered)
                .fixedSize()
        }
    }

    private func modeRow(_ operations: [StringCodec.Operation]) -> some View {
        HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            ForEach(operations, id: \.self) { operation in
                modeButton(operation)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    private func modeButton(_ operation: StringCodec.Operation) -> some View {
        let selected = draft.operation == operation
        let button = Button(modeTitle(operation)) { draft.operation = operation }
            .fixedSize()
            .accessibilityAddTraits(selected ? .isSelected : [])
        if selected {
            button.buttonStyle(.borderedProminent)
        } else {
            button.buttonStyle(.bordered)
        }
    }

    private func modeTitle(_ operation: StringCodec.Operation) -> String {
        switch operation {
        case .escape: localization.string("string.escape", defaultValue: "字符串转义")
        case .unescape: localization.string("string.unescape", defaultValue: "字符串反转义")
        case .unicodeEncode: localization.string("string.unicode.encode", defaultValue: "Unicode 编码")
        case .unicodeDecode: localization.string("string.unicode.decode", defaultValue: "Unicode 解码")
        case .htmlEncode: localization.string("string.html.encode", defaultValue: "HTML 编码")
        case .htmlDecode: localization.string("string.html.decode", defaultValue: "HTML 解码")
        }
    }
}
