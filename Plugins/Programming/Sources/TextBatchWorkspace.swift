import MacToolsPluginKit
import SwiftUI

@MainActor
final class TextBatchDraft: ObservableObject {
    @Published var input = ""
    @Published var options = TextBatchProcessor.Options()
    func discard() { input = ""; options = .init() }
}

@MainActor
struct TextBatchWorkspace: View {
    @ObservedObject var draft: TextBatchDraft
    let localization: PluginLocalization
    @StateObject private var computation = ProgrammingComputation()
    private struct Request: Hashable { let input: String; let options: TextBatchProcessor.Options }

    var body: some View {
        let request = Request(input: draft.input, options: draft.options)
        VStack(spacing: 0) {
            controls
            Divider()
            HSplitView {
                ProgrammingEditorPane(title: localization.string("batch.input", defaultValue: "待处理文本"), text: $draft.input)
                ProgrammingResultPane(computation: computation, requestID: request, localization: localization)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .task(id: request) {
            await computation.update(id: request) { try TextBatchProcessor.process(request.input, options: request.options) }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            HStack {
                Picker(localization.string("batch.split", defaultValue: "分隔方式"), selection: $draft.options.separator) {
                    Text(localization.string("batch.lines", defaultValue: "换行")).tag(TextBatchProcessor.Separator.lines)
                    Text(localization.string("batch.comma", defaultValue: "逗号")).tag(TextBatchProcessor.Separator.comma)
                    Text("Tab").tag(TextBatchProcessor.Separator.tab)
                }.frame(width: 160)
                Picker(localization.string("batch.sort", defaultValue: "排序"), selection: $draft.options.sort) {
                    Text(localization.string("batch.original", defaultValue: "原顺序")).tag(TextBatchProcessor.Sort.none)
                    Text(localization.string("batch.ascending", defaultValue: "升序")).tag(TextBatchProcessor.Sort.ascending)
                    Text(localization.string("batch.descending", defaultValue: "降序")).tag(TextBatchProcessor.Sort.descending)
                }.frame(width: 160)
                Picker(localization.string("batch.output", defaultValue: "输出"), selection: $draft.options.output) {
                    Text(localization.string("batch.lines", defaultValue: "换行")).tag(TextBatchProcessor.Output.lines)
                    Text(localization.string("batch.comma", defaultValue: "逗号")).tag(TextBatchProcessor.Output.comma)
                    Text("SQL IN").tag(TextBatchProcessor.Output.sql)
                }.frame(width: 170)
                Spacer()
                Button(localization.string("clear", defaultValue: "清除")) { draft.input = "" }
                    .buttonStyle(.bordered)
            }
            HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
                Toggle(localization.string("batch.trim", defaultValue: "去首尾空格"), isOn: $draft.options.trim)
                Toggle(localization.string("batch.empty", defaultValue: "去空行"), isOn: $draft.options.removeEmpty)
                Toggle(localization.string("batch.unique", defaultValue: "去重"), isOn: $draft.options.unique)
                Spacer()
                TextField(localization.string("batch.prefix", defaultValue: "前缀"), text: $draft.options.prefix)
                    .frame(minWidth: 80, idealWidth: 100, maxWidth: 140)
                TextField(localization.string("batch.suffix", defaultValue: "后缀"), text: $draft.options.suffix)
                    .frame(minWidth: 80, idealWidth: 100, maxWidth: 140)
            }
            .toggleStyle(.checkbox)
            Text(localization.string("batch.help", defaultValue: "按文本顺序排序；SQL IN 输出使用单引号并转义引号。输入最多 1 MB。"))
                .font(PluginTypography.caption.font).foregroundStyle(.secondary)
        }
        .controlSize(.small).textFieldStyle(.roundedBorder)
        .padding(PluginSettingsTheme.Spacing.rowHorizontal)
    }
}
