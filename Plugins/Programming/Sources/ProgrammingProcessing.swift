import Foundation
import MacToolsPluginKit
import SwiftUI

enum ProgrammingFailure: Error, Equatable, Sendable {
    case tooLarge, invalidEscape, invalidEntity, invalidPath, duplicateKey, tooManyResults
    case invalidURL, unclosedSQL, unbalancedSQL
    case invalidJSON(line: Int, column: Int)

    func message(_ localization: PluginLocalization) -> String {
        switch self {
        case .tooLarge: localization.string("processing.limit", defaultValue: "输入或结果超过大小限制")
        case .invalidEscape: localization.string("processing.escape", defaultValue: "转义序列无效，请检查反斜杠或 Unicode 编码")
        case .invalidEntity: localization.string("processing.entity", defaultValue: "HTML 数字实体无效")
        case .invalidPath: localization.string("processing.path", defaultValue: "路径无效。支持字段、下标、通配符和递归字段，不支持筛选表达式。")
        case .duplicateKey: localization.string("processing.duplicate", defaultValue: "JSON 含有重复字段，无法确定字段路径")
        case .tooManyResults: localization.string("processing.results", defaultValue: "结果过多，请缩小查询或对比范围")
        case .invalidURL: localization.string("processing.url", defaultValue: "URL 或参数编码无效，请检查百分号编码和 UTF-8")
        case .unclosedSQL: localization.string("processing.sql.quote", defaultValue: "SQL 字符串、标识符或注释未闭合")
        case .unbalancedSQL: localization.string("processing.sql.bracket", defaultValue: "SQL 括号不匹配")
        case let .invalidJSON(line, column):
            localization.format("processing.json", defaultValue: "JSON 无效：第 %lld 行，第 %lld 列", Int64(line), Int64(column))
        }
    }

    static func checkSize(_ text: String, maximum: Int = 1_048_576) throws {
        guard text.utf8.count <= maximum else { throw Self.tooLarge }
        try Task.checkCancellation()
    }
}

/// A detached calculation shares cancellation with its owning view task.
enum ProgrammingWorker {
    static func run<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
        let task = Task.detached(priority: .userInitiated, operation: work)
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: { task.cancel() }
    }
}

@MainActor
final class ProgrammingComputation: ObservableObject {
    @Published private(set) var output = ""
    @Published private(set) var failure: ProgrammingFailure?
    @Published private(set) var completedID: AnyHashable?

    func update<ID: Hashable>(id: ID, work: @escaping @Sendable () throws -> String) async {
        guard !Task.isCancelled else { return }
        completedID = nil
        output = ""
        failure = nil
        do {
            try await Task.sleep(for: .milliseconds(180))
            let value = try await ProgrammingWorker.run(work)
            guard !Task.isCancelled else { return }
            output = value
            completedID = AnyHashable(id)
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            if let error = error as? JSONParseError {
                failure = error.reason == .inputTooLarge ? .tooLarge : .invalidJSON(line: error.line, column: error.column)
            } else {
                failure = (error as? ProgrammingFailure) ?? .tooLarge
            }
            completedID = AnyHashable(id)
        }
    }
}

struct ProgrammingEditorPane: View {
    let title: String
    @Binding var text: String
    var isEditable = true

    var body: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            Text(title).font(PluginTypography.sectionTitle.font)
            ProgrammingPlainEditor(text: $text, isEditable: isEditable, accessibilityLabel: title)
                .pluginSettingsCardBackground(.recessed)
        }
        .padding(PluginSettingsTheme.Spacing.rowHorizontal)
        .frame(minWidth: 240, minHeight: 140, maxHeight: .infinity)
    }
}

struct ProgrammingResultPane<ID: Hashable>: View {
    @ObservedObject var computation: ProgrammingComputation
    let requestID: ID
    let localization: PluginLocalization
    @State private var copied = false

    private var ready: Bool { computation.completedID == AnyHashable(requestID) }

    var body: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            HStack {
                Text(localization.string("output.title", defaultValue: "处理结果"))
                    .font(PluginTypography.sectionTitle.font)
                Spacer()
                Button(localization.string(copied ? "copied" : "output.copy", defaultValue: copied ? "已复制" : "复制结果")) {
                    JWTClipboard.copy(computation.output)
                    copied = true
                }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.bordered).controlSize(.small)
                .disabled(!ready || computation.failure != nil || computation.output.isEmpty)
            }
            if !ready {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let failure = computation.failure {
                Text(failure.message(localization))
                    .font(PluginTypography.body.font).foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgrammingPlainEditor(text: .constant(computation.output), isEditable: false,
                                       accessibilityLabel: localization.string("output.title", defaultValue: "处理结果"))
                    .pluginSettingsCardBackground(.recessed)
            }
        }
        .padding(PluginSettingsTheme.Spacing.rowHorizontal)
        .frame(minHeight: 140, maxHeight: .infinity)
        .onChange(of: requestID) { _, _ in copied = false }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            copied = false
        }
    }
}
