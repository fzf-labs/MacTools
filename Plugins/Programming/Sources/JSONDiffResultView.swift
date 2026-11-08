import MacToolsPluginKit
import SwiftUI

@MainActor
struct JSONDiffResultView: View {
    let left: String
    let right: String
    let localization: PluginLocalization
    @State private var changes: [JSONStructuralDiff.Change] = []
    @State private var failure: ProgrammingFailure?
    @State private var completed: Request?
    private struct Request: Hashable { let left: String; let right: String }

    var body: some View {
        let request = Request(left: left, right: right)
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            Text(localization.string("diff.json.help", defaultValue: "忽略对象字段顺序和数字写法；数组按下标对比。每侧最多 5 MB，最多显示 1000 项改动。"))
                .font(PluginTypography.caption.font).foregroundStyle(.secondary)
            if left.isEmpty || right.isEmpty {
                Text(localization.string("diff.empty", defaultValue: "粘贴两段文本"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if completed != request {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let failure {
                Text(failure.message(localization)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if changes.isEmpty {
                Label(localization.string("diff.json.same", defaultValue: "JSON 内容相同"), systemImage: "checkmark.circle")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
                        ForEach(Array(changes.enumerated()), id: \.offset) { _, change in
                            changeRow(change)
                        }
                    }
                }
            }
        }
        .padding(PluginSettingsTheme.Spacing.rowHorizontal)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: request) {
            failure = nil
            guard !request.left.isEmpty, !request.right.isEmpty else { changes = []; return }
            do {
                try await Task.sleep(for: .milliseconds(180))
                let value = try await ProgrammingWorker.run { try JSONStructuralDiff.compare(request.left, request.right) }
                guard !Task.isCancelled else { return }
                changes = value; completed = request
            } catch {
                guard !Task.isCancelled else { return }
                if let error = error as? JSONParseError {
                    failure = error.reason == .inputTooLarge ? .tooLarge : .invalidJSON(line: error.line, column: error.column)
                } else { failure = (error as? ProgrammingFailure) ?? .tooLarge }
                completed = request
            }
        }
    }

    private func changeRow(_ change: JSONStructuralDiff.Change) -> some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            HStack {
                let title = change.before == nil
                    ? localization.string("diff.json.add", defaultValue: "新增")
                    : change.after == nil ? localization.string("diff.json.remove", defaultValue: "删除")
                    : localization.string("diff.json.replace", defaultValue: "修改")
                Text(title).font(PluginTypography.caption.font)
                    .foregroundStyle(change.before == nil ? .green : change.after == nil ? .red : .secondary)
                Text(change.path).font(PluginTypography.code.font).textSelection(.enabled)
                Spacer()
                Button {
                    JWTClipboard.copy(change.path)
                } label: { Image(systemName: "doc.on.doc") }
                .buttonStyle(.borderless)
                .help(localization.string("editor.copyPath", defaultValue: "复制路径"))
                .accessibilityLabel(localization.string("editor.copyPath", defaultValue: "复制路径"))
            }
            if let before = change.before { valueLine(before, marker: "−", color: .red) }
            if let after = change.after { valueLine(after, marker: "+", color: .green) }
        }
        .padding(PluginSettingsTheme.Spacing.rowVertical)
        .pluginSettingsCardBackground(.standard)
    }

    private func valueLine(_ value: String, marker: String, color: Color) -> some View {
        HStack(alignment: .top) {
            Text(marker).foregroundStyle(color).accessibilityHidden(true)
            Text(String(value.prefix(4096)))
                .font(PluginTypography.code.font).textSelection(.enabled).lineLimit(8)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { JWTClipboard.copy(value) } label: { Image(systemName: "doc.on.doc") }
                .buttonStyle(.borderless)
                .help(localization.string("output.copy", defaultValue: "复制结果"))
                .accessibilityLabel(localization.string("output.copy", defaultValue: "复制结果"))
        }
    }
}
