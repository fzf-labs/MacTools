import MacToolsPluginKit
import SwiftUI

@MainActor
final class SQLFormatterDraft: ObservableObject {
    @Published var input = ""
    @Published var dialect: SQLFormatter.Dialect = .mysql
    func discard() { input = ""; dialect = .mysql }
}

@MainActor
struct SQLFormatterWorkspace: View {
    @ObservedObject var draft: SQLFormatterDraft
    let localization: PluginLocalization
    @StateObject private var computation = ProgrammingComputation()
    private struct Request: Hashable { let input: String; let dialect: SQLFormatter.Dialect }

    var body: some View {
        let request = Request(input: draft.input, dialect: draft.dialect)
        VStack(spacing: 0) {
            HStack {
                Picker(localization.string("sql.dialect", defaultValue: "SQL 方言"), selection: $draft.dialect) {
                    Text("MySQL").tag(SQLFormatter.Dialect.mysql)
                    Text("PostgreSQL").tag(SQLFormatter.Dialect.postgresql)
                }.frame(width: 240)
                Spacer()
                Button(localization.string("clear", defaultValue: "清除")) { draft.input = "" }
                    .buttonStyle(.bordered)
            }
            .controlSize(.small).padding(PluginSettingsTheme.Spacing.rowHorizontal)
            Text(localization.string("sql.help", defaultValue: "整理 SQL 缩进和分行，保留原始大小写、字符串与注释。不执行语句；输入最多 1 MB。"))
                .font(PluginTypography.caption.font).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal).padding(.bottom, 8)
            Divider()
            HSplitView {
                ProgrammingEditorPane(title: "SQL", text: $draft.input)
                ProgrammingResultPane(computation: computation, requestID: request, localization: localization)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .task(id: request) {
            await computation.update(id: request) { try SQLFormatter.format(request.input, dialect: request.dialect) }
        }
    }
}
