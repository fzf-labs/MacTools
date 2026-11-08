import MacToolsPluginKit
import SwiftUI

@MainActor
struct JSONPathWorkspace: View {
    @ObservedObject var session: JSONEditorSession
    let localization: PluginLocalization
    @State private var path = "$.data.items[*].id"
    @State private var lines = false
    @StateObject private var computation = ProgrammingComputation()
    private struct Request: Hashable { let source: String; let path: String; let lines: Bool }

    var body: some View {
        let request = Request(source: session.text, path: path, lines: lines)
        VStack(spacing: 0) {
            HStack {
                TextField("JSONPath", text: $path)
                    .font(PluginTypography.code.font).textFieldStyle(.roundedBorder)
                    .frame(minWidth: 240, maxWidth: .infinity)
                Toggle(localization.string("path.lines", defaultValue: "每行一个值"), isOn: $lines)
                    .toggleStyle(.checkbox)
            }
            .controlSize(.small).padding(PluginSettingsTheme.Spacing.rowHorizontal)
            Text(localization.string("path.help", defaultValue: "支持 $.field、$['field']、[0]、[-1]、[*]、..field。数组结果最多 10000 项；不支持筛选和切片。"))
                .font(PluginTypography.caption.font).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
            ProgrammingResultPane(computation: computation, requestID: request, localization: localization)
        }
        .frame(minWidth: 620, minHeight: 360)
        .background(Color(nsColor: .windowBackgroundColor))
        .task(id: request) {
            await computation.update(id: request) {
                try JSONPathQuery.evaluate(request.source, path: request.path, lines: request.lines)
            }
        }
    }
}
