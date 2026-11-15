import MacToolsPluginKit
import SwiftUI

@MainActor
struct MockDataWorkspace: View {
    let localization: PluginLocalization

    @State private var fields = MockDataKind.allCases.map { MockData.Field(name: $0.rawValue, kind: $0) }
    @State private var count = "10"
    @State private var format: Format = .json
    @State private var request: Request?
    @State private var isGenerating = false
    @State private var output: MockData.Output?
    @State private var failure: MockData.Failure?
    @State private var copied = false

    private enum Format: String, CaseIterable {
        case json = "JSON"
        case csv = "CSV"
    }

    private struct Request: Equatable, Sendable {
        let id = UUID()
        let fields: [MockData.Field]
        let count: Int
    }

    var body: some View {
        HSplitView {
            configuration
                .frame(minWidth: 300, idealWidth: 330, maxWidth: 440)
            results
                .frame(minWidth: 360, maxWidth: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .task(id: request) {
            guard let request else { return }
            await generate(request)
        }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            copied = false
        }
        .onChange(of: format) { _, _ in copied = false }
    }

    private var configuration: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            PluginWorkspaceSectionHeader(localization.string("mock.fields", defaultValue: "字段"))
            ScrollView {
                VStack(spacing: PluginSettingsTheme.Spacing.rowVertical) {
                    ForEach($fields) { $field in
                        fieldRow($field)
                    }
                    Button(action: addField) {
                        Label(localization.string("mock.add", defaultValue: "添加字段"), systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                    .disabled(fields.count >= MockData.maximumFields)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(2)
            }

            if let failure {
                Text(message(for: failure))
                    .font(PluginTypography.caption.font)
                    .foregroundStyle(.red)
            }

            HStack {
                Text(localization.string("mock.count", defaultValue: "记录数"))
                TextField("1–\(MockData.maximumCount)", text: $count)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 76)
                    .accessibilityLabel(localization.string("mock.count", defaultValue: "记录数"))
                    .onSubmit(submit)
                Spacer(minLength: 8)
                Button(action: submit) {
                    Label(localization.string("mock.generate", defaultValue: "生成"), systemImage: "dice")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("r", modifiers: .command)
            }
        }
        .controlSize(.small)
        .padding(PluginSettingsTheme.Spacing.rowHorizontal)
    }

    private func fieldRow(_ field: Binding<MockData.Field>) -> some View {
        let fieldName = localization.string("mock.fieldName", defaultValue: "字段名")
        let fieldType = localization.string("mock.fieldType", defaultValue: "字段类型")
        let remove = localization.string("mock.remove", defaultValue: "移除字段")
        return HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            TextField(fieldName, text: field.name)
                .textFieldStyle(.roundedBorder)
                .font(PluginTypography.code.font)
                .autocorrectionDisabled()
                .accessibilityLabel(fieldName)
                .onSubmit(submit)
            Picker(fieldType, selection: field.kind) {
                ForEach(MockDataKind.allCases) { kind in
                    Text(title(for: kind)).tag(kind)
                }
            }
            .labelsHidden()
            .accessibilityLabel(fieldType)
            .frame(minWidth: 124, idealWidth: 152, maxWidth: 152)
            Button {
                let id = field.wrappedValue.id
                fields.removeAll { $0.id == id }
            } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .help(remove)
            .accessibilityLabel(remove)
            .disabled(fields.count == 1)
        }
    }

    private var results: some View {
        let title = localization.string("output.title", defaultValue: "处理结果")
        let formatTitle = localization.string("mock.format", defaultValue: "输出格式")
        return VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            HStack {
                PluginWorkspaceSectionHeader(title)
                Spacer()
                Picker(formatTitle, selection: $format) {
                    ForEach(Format.allCases, id: \.self) { format in
                        Text(verbatim: format.rawValue).tag(format)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel(formatTitle)
                .frame(width: 110)
                Button {
                    guard let output else { return }
                    JWTClipboard.copy(format == .json ? output.json : output.csv)
                    copied = true
                } label: {
                    Text(copied
                        ? localization.string("copied", defaultValue: "已复制")
                        : localization.string("output.copy", defaultValue: "复制结果"))
                }
                .buttonStyle(.bordered)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(output == nil || isGenerating)
            }
            .controlSize(.small)
            if isGenerating {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let output {
                ProgrammingPlainEditor(
                    text: .constant(format == .json ? output.json : output.csv),
                    isEditable: false,
                    accessibilityLabel: title
                )
                .modifier(PluginWorkspaceEditorSurface())
            } else {
                Text(localization.string("mock.empty", defaultValue: "配置字段后，点按「生成」。"))
                    .font(PluginTypography.body.font)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(PluginSettingsTheme.Spacing.rowHorizontal)
    }

    private func addField() {
        let names = Set(fields.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) })
        guard let name = (1...MockData.maximumFields).lazy.map({ "field\($0)" }).first(where: {
            !names.contains($0)
        }) else { return }
        fields.append(.init(name: name, kind: .text))
    }

    private func submit() {
        copied = false
        failure = nil
        isGenerating = true
        request = Request(fields: fields, count: Int(count.trimmingCharacters(in: .whitespaces)) ?? 0)
    }

    private func generate(_ request: Request) async {
        do {
            let result = try await ProgrammingWorker.run {
                try MockData.generate(fields: request.fields, count: request.count)
            }
            guard !Task.isCancelled, self.request == request else { return }
            output = result
        } catch {
            guard !Task.isCancelled, self.request == request else { return }
            failure = (error as? MockData.Failure) ?? .encoding
        }
        isGenerating = false
    }

    private func title(for kind: MockDataKind) -> String {
        switch kind {
        case .name: localization.string("mock.type.name", defaultValue: "姓名")
        case .email: localization.string("mock.type.email", defaultValue: "电子邮件")
        case .phone: localization.string("mock.type.phone", defaultValue: "中国大陆手机号")
        case .address: localization.string("mock.type.address", defaultValue: "地址")
        case .school: localization.string("mock.type.school", defaultValue: "学校")
        case .identityNumber: localization.string("mock.type.identityNumber", defaultValue: "身份证号")
        case .uuid: "UUID"
        case .text: localization.string("mock.type.text", defaultValue: "文本")
        case .integer: localization.string("mock.type.integer", defaultValue: "整数")
        case .boolean: localization.string("mock.type.boolean", defaultValue: "布尔值")
        }
    }

    private func message(for failure: MockData.Failure) -> String {
        switch failure {
        case .invalidCount:
            localization.format("mock.error.count", defaultValue: "请输入 1 至 %lld 之间的记录数。", Int64(MockData.maximumCount))
        case .invalidFields:
            localization.format("mock.error.fields", defaultValue: "请添加 1 至 %lld 个字段。", Int64(MockData.maximumFields))
        case .invalidName:
            localization.format("mock.error.name", defaultValue: "字段名须为 1 至 %lld 个字符。", Int64(MockData.maximumNameLength))
        case .duplicateName:
            localization.string("mock.error.duplicate", defaultValue: "字段名不能重复。")
        case .encoding:
            localization.string("mock.error.encoding", defaultValue: "无法生成数据。")
        }
    }
}
