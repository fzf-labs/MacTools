import AppKit
import MacToolsPluginKit
import SwiftUI
import UniformTypeIdentifiers

struct JSONEditorWorkspace: View {
    @ObservedObject var session: JSONEditorSession
    let localization: PluginLocalization
    @State private var showsQuery = false

    var body: some View {
        VStack(spacing: 0) {
            JSONSourceEditor(
                session: session,
                accessibilityLabel: localization.string("editor.title", defaultValue: "JSON 源码"),
                copyNodeTitle: localization.string("editor.copyNode", defaultValue: "复制节点 JSON"),
                copyPathTitle: localization.string("editor.copyPath", defaultValue: "复制路径")
            )
            if showsStatus {
                Divider()
                status.padding(.horizontal, 10).padding(.vertical, 4)
            }
            Divider()
            bottomBar.zIndex(1)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard urls.count == 1, let url = urls.first, url.isFileURL,
                  url.pathExtension.lowercased() == "json" else { return false }
            session.loadFile(url)
            return true
        }
        .alert(item: $session.notice, content: alert)
        .sheet(item: $session.output, content: outputSheet)
        .sheet(isPresented: $showsQuery) {
            VStack(spacing: 0) {
                JSONPathWorkspace(session: session, localization: localization)
                HStack {
                    Spacer()
                    Button(localization.string("output.close", defaultValue: "关闭")) { showsQuery = false }
                        .keyboardShortcut(.cancelAction)
                }.padding()
            }
            .frame(width: 740, height: 480)
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 5) {
            Spacer(minLength: 0)

            tool(localization.string("toolbar.format", defaultValue: "格式化"), "curlybraces") {
                session.format(pretty: true)
            }
            tool(localization.string("fold.collapse", defaultValue: "全部折叠"), "arrow.down.right.and.arrow.up.left",
                 enabled: canFoldJSON) {
                session.setAllFolds?(true)
            }
            tool(localization.string("fold.expand", defaultValue: "全部展开"), "arrow.up.left.and.arrow.down.right",
                 enabled: canFoldJSON) {
                session.setAllFolds?(false)
            }
            tool(localization.string("toolbar.compact", defaultValue: "压缩"), "arrow.down.to.line.compact") {
                session.format(pretty: false)
            }
            tool(localization.string("convert.escape", defaultValue: "转义 JSON"), "quote.closing") {
                session.convert(to: .escaped)
            }
            tool(localization.string("convert.unescape", defaultValue: "反转义 JSON"), "quote.opening",
                 enabled: canProcessJSON && session.document?.root.kind == .string) {
                session.convert(to: .unescaped)
            }
            tool(localization.string("convert.xml", defaultValue: "转换为 XML"), "chevron.left.forwardslash.chevron.right") {
                session.convert(to: .xml)
            }
            tool(localization.string("convert.yaml", defaultValue: "转换为 YAML"), "list.bullet.indent") {
                session.convert(to: .yaml)
            }
            tool(localization.string("convert.ts", defaultValue: "转换为 TypeScript"), "doc.plaintext") {
                session.convert(to: .typeScript)
            }

            tool(localization.string("path.title", defaultValue: "提取字段"), "line.3.horizontal.decrease.circle") {
                showsQuery = true
            }

            let moreTitle = localization.string("toolbar.more", defaultValue: "更多操作")
            Menu {
                Button(localization.string("toolbar.open", defaultValue: "打开文件")) {
                    session.openFile()
                }
                .keyboardShortcut("o")
                Button(localization.string("toolbar.copy", defaultValue: "复制全文")) {
                    session.copy(session.text)
                }
                .disabled(!session.hasText)
            } label: {
                Label(moreTitle, systemImage: "ellipsis.circle")
                    .labelStyle(.iconOnly)
            }
            .menuIndicator(.hidden)
            .menuStyle(.borderlessButton)
            .fixedSize()
            .modifier(JSONToolbarHint(title: moreTitle))
        }
        .controlSize(.small)
        .padding(.horizontal, 8)
        .frame(height: 36)
        .background(.bar)
    }

    private var canProcessJSON: Bool {
        session.document != nil && !session.isFormatting
    }

    private var canFoldJSON: Bool {
        canProcessJSON && !session.structure.folds.isEmpty
    }

    private func tool(_ title: String, _ symbol: String, enabled: Bool? = nil,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
                .frame(width: 22, height: 22)
        }
        .buttonStyle(.plain)
        .disabled(!(enabled ?? canProcessJSON))
        .modifier(JSONToolbarHint(title: title))
    }

    private func outputSheet(_ output: JSONEditorSession.Output) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(localization.string("output.title", defaultValue: "处理结果"))
                .font(PluginTypography.pageTitle.font)
            JSONOutputText(text: output.text)
                .frame(minWidth: 540, minHeight: 280)
            HStack {
                Button(localization.string("output.close", defaultValue: "关闭")) { session.output = nil }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if output.canReplaceSource {
                    Button(localization.string("output.replace", defaultValue: "替换源码")) {
                        session.output = nil
                        session.replaceEditorText?(output.text)
                    }
                }
                Button(localization.string("output.copy", defaultValue: "复制结果")) {
                    session.copy(output.text)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .environment(\.locale, locale)
        .environment(\.layoutDirection, layoutDirection)
    }

    @Environment(\.locale) private var locale
    @Environment(\.layoutDirection) private var layoutDirection

    private var showsStatus: Bool {
        switch session.validation {
        case .empty, .invalid: true
        case .pending, .valid: false
        }
    }

    private var status: some View {
        HStack {
            switch session.validation {
            case .empty:
                Text(localization.string("editor.empty", defaultValue: "粘贴 JSON 或打开文件"))
                    .foregroundStyle(.secondary)
            case .pending:
                ProgressView().controlSize(.mini)
                Text(localization.string("status.parsing", defaultValue: "正在解析…"))
            case .valid:
                Label(localization.string("status.valid", defaultValue: "JSON 有效"), systemImage: "checkmark.circle")
                    .foregroundStyle(.secondary)
            case let .invalid(error):
                if error.reason == .inputTooLarge {
                    Label(sizeLimit, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.red)
                } else {
                    Button {
                        session.focusEditor?()
                        session.selectInEditor?(NSRange(location: error.offset, length: 0))
                    } label: {
                        Label(errorText(error), systemImage: "exclamationmark.circle")
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(.link)
                }
            }
            Spacer()
        }
        .font(PluginTypography.caption.font)
    }

    private var sizeLimit: String {
        localization.string("error.size", defaultValue: "JSON 超过 5 MiB 上限")
    }

    private func errorText(_ error: JSONParseError) -> String {
        let locale = PluginRuntimeLocalization.locale
        let line = error.line.formatted(.number.locale(locale))
        let column = error.column.formatted(.number.locale(locale))
        let format: String
        switch error.reason {
        case .nestingTooDeep:
            format = localization.string("error.depth", defaultValue: "JSON 嵌套超过 128 层，第 %1$@ 行，第 %2$@ 列")
        case .inputTooLarge:
            return sizeLimit
        default:
            format = localization.string("error.syntax", defaultValue: "JSON 语法错误，第 %1$@ 行，第 %2$@ 列")
        }
        let location = String(format: format, locale: locale, line, column)
        guard let detail = errorDetail(error.reason) else { return location }
        return location + " · " + detail
    }

    private func errorDetail(_ reason: JSONParseError.Reason) -> String? {
        switch reason {
        case .trailingComma:
            localization.string("error.detail.trailingComma", defaultValue: "请删除末尾逗号")
        case .expectedKey:
            localization.string("error.detail.expectedKey", defaultValue: "属性名需要用双引号括起来")
        case .expectedColon:
            localization.string("error.detail.expectedColon", defaultValue: "属性名后应有冒号")
        case .expectedValue:
            localization.string("error.detail.expectedValue", defaultValue: "此处需要有效的 JSON 值")
        case .expectedSeparator:
            localization.string("error.detail.expectedSeparator", defaultValue: "请检查逗号和结束括号")
        case .unclosedContainer:
            localization.string("error.detail.unclosedContainer", defaultValue: "缺少结束括号")
        case .invalidString:
            localization.string("error.detail.invalidString", defaultValue: "请检查字符串的引号和转义")
        case .trailingContent:
            localization.string("error.detail.trailingContent", defaultValue: "顶层 JSON 值后有多余内容")
        case .invalidSyntax, .inputTooLarge, .nestingTooDeep:
            nil
        }
    }

    private func alert(_ notice: JSONEditorSession.Notice) -> Alert {
        switch notice {
        case .openFailed:
            Alert(
                title: Text(localization.string("error.open", defaultValue: "无法打开文件")),
                message: Text(localization.string("error.utf8", defaultValue: "请选择 UTF-8 编码的 JSON 文件。"))
            )
        case .inputTooLarge:
            Alert(title: Text(sizeLimit))
        case .conversionFailed:
            Alert(title: Text(localization.string("convert.error", defaultValue: "无法转换此 JSON")))
        case .ambiguousPath:
            Alert(title: Text(localization.string("error.path", defaultValue: "重复键导致路径不唯一")))
        case let .replaceDraft(contents):
            Alert(
                title: Text(localization.string("import.replaceTitle", defaultValue: "替换当前草稿？")),
                primaryButton: .destructive(
                    Text(localization.string("import.replace", defaultValue: "替换"))
                ) { session.replaceEditorText?(contents) },
                secondaryButton: .cancel()
            )
        }
    }
}


private struct JSONToolbarHint: ViewModifier {
    let title: String
    @State private var isHovered = false

    func body(content: Content) -> some View {
        // The hover region stays enabled when the action itself is disabled.
        ZStack { content }
            .frame(height: 22)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .overlay(alignment: .bottomTrailing) {
                if isHovered {
                    Text(title)
                        .font(PluginTypography.caption.font)
                        .fixedSize()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                        .overlay {
                            RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary)
                        }
                        .offset(y: -28)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .zIndex(isHovered ? 1 : 0)
    }
}

private struct JSONOutputText: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        if let editor = scroll.documentView as? NSTextView {
            editor.isEditable = false
            editor.isRichText = false
            editor.font = PluginTypography.code.nsFont
            editor.string = text
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {}
}
