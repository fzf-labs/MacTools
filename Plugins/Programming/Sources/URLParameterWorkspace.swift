import MacToolsPluginKit
import SwiftUI

@MainActor
final class URLParameterDraft: ObservableObject {
    @Published var form = true
    @Published var document = URLParameterDocument()
    @Published var parsedInput: String?
    @Published var parsedForm = true
    @Published var failure: ProgrammingFailure?

    func discard() {
        form = true
        document = .init()
        parsedInput = nil
        parsedForm = true
        failure = nil
    }
}

@MainActor
struct URLParameterWorkspace: View {
    @ObservedObject var draft: URLCodecDraft
    let localization: PluginLocalization
    @ObservedObject var parameters: URLParameterDraft
    @StateObject private var computation = ProgrammingComputation()
    private struct ParseRequest: Hashable { let input: String; let form: Bool }
    private struct RenderRequest: Hashable { let document: URLParameterDocument; let form: Bool }

    var body: some View {
        let parseRequest = ParseRequest(input: draft.input, form: parameters.form)
        let renderRequest = RenderRequest(document: parameters.document, form: parameters.form)
        VStack(spacing: 0) {
            HStack {
                TextField(localization.string("params.input", defaultValue: "URL 或查询参数"), text: $draft.input)
                    .textFieldStyle(.roundedBorder).font(PluginTypography.code.font)
                    .frame(minWidth: 300, maxWidth: .infinity)
                Toggle(localization.string("params.plus", defaultValue: "+ 作为空格"), isOn: $parameters.form)
                    .toggleStyle(.checkbox)
            }
            .controlSize(.small).padding(PluginSettingsTheme.Spacing.rowHorizontal)
            if parameters.parsedInput != parseRequest.input || parameters.parsedForm != parseRequest.form {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let failure = parameters.failure {
                Text(failure.message(localization)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                parameterList
                Divider()
                ProgrammingResultPane(computation: computation, requestID: renderRequest, localization: localization)
                    .frame(minHeight: 140, maxHeight: 220)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .task(id: parseRequest) {
            guard parameters.parsedInput != parseRequest.input || parameters.parsedForm != parseRequest.form else { return }
            parameters.failure = nil
            do {
                try await Task.sleep(for: .milliseconds(180))
                let parsed = try await ProgrammingWorker.run {
                    try URLParameterDocument.parse(parseRequest.input, form: parseRequest.form)
                }
                guard !Task.isCancelled else { return }
                parameters.document = parsed
                parameters.parsedInput = parseRequest.input
                parameters.parsedForm = parseRequest.form
            } catch {
                guard !Task.isCancelled else { return }
                parameters.failure = (error as? ProgrammingFailure) ?? .invalidURL
                parameters.parsedInput = parseRequest.input
                parameters.parsedForm = parseRequest.form
            }
        }
        .task(id: renderRequest) {
            await computation.update(id: renderRequest) { try renderRequest.document.rendered(form: renderRequest.form) }
        }
    }

    private var parameterList: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            HStack {
                Text(localization.string("params.title", defaultValue: "查询参数"))
                    .font(PluginTypography.sectionTitle.font)
                Spacer()
                Button(localization.string("params.add", defaultValue: "添加参数")) {
                    parameters.document.parameters.append(.init(name: "", value: "", hasEquals: true))
                }
                .buttonStyle(.bordered).controlSize(.small)
                .disabled(parameters.document.parameters.count >= 1000)
            }
            Text(localization.string("params.help", defaultValue: "保留参数顺序和重复名称。取消等号可表示 flag；有值时自动添加等号。修改编码方式会重新读取原始输入。"))
                .font(PluginTypography.caption.font).foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(spacing: PluginSettingsTheme.Spacing.rowVertical) {
                    ForEach($parameters.document.parameters) { $parameter in
                        HStack {
                            TextField(localization.string("params.name", defaultValue: "名称"), text: $parameter.name)
                                .frame(minWidth: 100, idealWidth: 180, maxWidth: .infinity)
                            Toggle("=", isOn: $parameter.hasEquals)
                                .toggleStyle(.checkbox).frame(width: 42)
                                .accessibilityLabel(localization.string("params.equals", defaultValue: "包含等号"))
                            TextField(localization.string("params.value", defaultValue: "值"), text: $parameter.value)
                                .frame(minWidth: 160, idealWidth: 300, maxWidth: .infinity)
                            Button {
                                parameters.document.parameters.removeAll { $0.id == parameter.id }
                            } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                                .help(localization.string("params.remove", defaultValue: "删除参数"))
                                .accessibilityLabel(localization.string("params.remove", defaultValue: "删除参数"))
                        }
                        .textFieldStyle(.roundedBorder).controlSize(.small)
                    }
                }
            }
        }
        .padding(PluginSettingsTheme.Spacing.rowHorizontal)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
