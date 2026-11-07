import MacToolsPluginKit
import SwiftUI

@MainActor
final class JWTCodecDraft: ObservableObject {
    enum Mode {
        case decode, encode
    }

    static let defaultHeader = """
    {
      "alg": "HS256",
      "typ": "JWT"
    }
    """

    @Published var mode: Mode = .decode
    @Published var presentation: JWTJSONPresentation = .fields
    @Published var header = JWTCodecDraft.defaultHeader
    @Published var payload = "{}"
    @Published var secret = ""
    @Published var signedToken = ""
    @Published var encodingFailure: JWTCodec.Failure?
    let session = JWTCodecSession()
    var formattingTask: Task<Void, Never>?

    func discard() {
        formattingTask?.cancel()
        formattingTask = nil
        session.reset()
        mode = .decode
        presentation = .fields
        header = Self.defaultHeader
        payload = "{}"
        secret = ""
        signedToken = ""
        encodingFailure = nil
    }
}

@MainActor
struct JWTCodecWorkspace: View {
    @ObservedObject var draft: JWTCodecDraft
    @ObservedObject private var session: JWTCodecSession
    let localization: PluginLocalization

    init(draft: JWTCodecDraft, localization: PluginLocalization) {
        self.draft = draft
        self.session = draft.session
        self.localization = localization
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.section) {
                if draft.mode == .decode {
                    decodeWorkspace
                } else {
                    encodeWorkspace
                }
            }
            .padding(PluginSettingsTheme.Spacing.rowHorizontal)
        }
        .onChange(of: draft.mode) { _, _ in
            draft.secret = ""
            invalidateSignature()
            draft.formattingTask?.cancel()
        }
        .onChange(of: draft.header) { _, _ in invalidateSignature() }
        .onChange(of: draft.payload) { _, _ in invalidateSignature() }
        .onChange(of: draft.secret) { _, _ in invalidateSignature() }
    }

    private var toolbar: some View {
        HStack {
            Picker(localization.string("mode.title", defaultValue: "模式"), selection: $draft.mode) {
                Text(localization.string("decode", defaultValue: "解码")).tag(JWTCodecDraft.Mode.decode)
                Text(localization.string("encode", defaultValue: "编码")).tag(JWTCodecDraft.Mode.encode)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
            Spacer()
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
    }

    private var decodeWorkspace: some View {
        Group {
            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
                Label(localization.string("token", defaultValue: "JWT 令牌"), systemImage: "key.horizontal")
                    .font(PluginTypography.sectionTitle.font)

                ZStack(alignment: .topLeading) {
                    if session.token.isEmpty {
                        Text(localization.string("token.placeholder", defaultValue: "粘贴 JWT 或 Bearer 令牌，自动解码"))
                            .font(PluginTypography.code.font)
                            .foregroundStyle(.tertiary)
                            .padding(10)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    JWTCodeEditor(
                        text: $session.token, syntax: .token,
                        accessibilityLabel: localization.string("token", defaultValue: "JWT 令牌"),
                        focusesOnOpen: true
                    )
                }
                .frame(height: 100)
                .pluginSettingsCardBackground(.recessed)
            }

            switch session.state {
            case .empty:
                emptyResult(
                    title: localization.string("empty.title", defaultValue: "粘贴即可查看令牌内容"),
                    description: localization.string("empty.description", defaultValue: "头部、载荷和时间声明会自动整理显示。"),
                    symbol: "text.magnifyingglass"
                )
            case .decoding:
                ProgressView(localization.string("decoding", defaultValue: "正在解析…"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let failure):
                emptyResult(
                    title: localization.string("error.decode", defaultValue: "无法解析令牌"),
                    description: errorMessage(failure), symbol: "exclamationmark.triangle"
                )
            case .decoded(let inspection):
                inspectionSummary(inspection)
                HSplitView {
                    JWTJSONSection(
                        title: headerTitle, systemImage: "curlybraces", document: inspection.header,
                        presentation: draft.presentation, isPayload: false, localization: localization
                    )
                    .frame(minWidth: 220, idealWidth: 280, maxWidth: 360)
                    JWTJSONSection(
                        title: payloadTitle, systemImage: "list.bullet.rectangle", document: inspection.payload,
                        presentation: draft.presentation, isPayload: true, localization: localization
                    )
                    .frame(minWidth: 300)
                }
            }

            Label(localization.string("decode.notice", defaultValue: "仅查看内容，未验证签名或声明。"), systemImage: "info.circle")
                .font(PluginTypography.detail.font)
                .foregroundStyle(.secondary)
        }
    }

    private func inspectionSummary(_ inspection: JWTInspection) -> some View {
        HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            Label(inspection.algorithm, systemImage: "signature")
                .font(PluginTypography.code.font)
                .lineLimit(1)
            TimelineView(.periodic(from: .now, by: 30)) { context in
                if let expiration = inspection.payload.field("exp")?.date, expiration <= context.date {
                    Label(localization.string("claim.expired", defaultValue: "已过期（按 exp）"), systemImage: "clock.badge.exclamationmark")
                        .foregroundStyle(.orange)
                } else if let notBefore = inspection.payload.field("nbf")?.date, notBefore > context.date {
                    Label(localization.string("claim.future", defaultValue: "尚未生效（按 nbf）"), systemImage: "clock")
                        .foregroundStyle(.orange)
                }
            }
            .font(PluginTypography.detail.font)
            Spacer(minLength: 0)
            Picker(localization.string("json.display", defaultValue: "展示方式"), selection: $draft.presentation) {
                Text(localization.string("json.structured", defaultValue: "字段")).tag(JWTJSONPresentation.fields)
                Text("JSON").tag(JWTJSONPresentation.json)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
            Button {
                draft.header = inspection.header.formatted
                draft.payload = inspection.payload.formatted
                draft.mode = .encode
            } label: {
                Label(localization.string("edit.encode", defaultValue: "转到编码"), systemImage: "square.and.pencil")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private var encodeWorkspace: some View {
        Group {
            HSplitView {
                encodingEditor(headerTitle, text: $draft.header, isHeader: true)
                    .frame(minWidth: 220, idealWidth: 280, maxWidth: 360)
                encodingEditor(payloadTitle, text: $draft.payload, isHeader: false)
                    .frame(minWidth: 300)
            }
            HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
                SecureField(localization.string("secret", defaultValue: "签名密钥（UTF-8）"), text: $draft.secret)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 180, idealWidth: 280, maxWidth: 360)
                    .help(localization.string("secret.help", defaultValue: "输入原始文字密钥。HS256 至少 32 字节，HS384 至少 48 字节，HS512 至少 64 字节。"))
                Spacer(minLength: 0)
                Button(localization.string("sign", defaultValue: "签名并生成"), action: sign)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.secret.isEmpty)
            }
            .controlSize(.small)

            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
                HStack {
                    Label(localization.string("token", defaultValue: "JWT 令牌"), systemImage: "key.horizontal")
                        .font(PluginTypography.sectionTitle.font)
                    Spacer()
                    JWTCopyButton(
                        text: draft.signedToken, title: localization.string("copy", defaultValue: "复制令牌"),
                        localization: localization
                    )
                    .disabled(draft.signedToken.isEmpty)
                }
                ZStack(alignment: .topLeading) {
                    if draft.signedToken.isEmpty {
                        Text(localization.string("encode.placeholder", defaultValue: "签名后，生成的令牌会显示在这里"))
                            .font(PluginTypography.code.font)
                            .foregroundStyle(.tertiary)
                            .padding(10)
                            .accessibilityHidden(true)
                    }
                    JWTCodeEditor(
                        text: .constant(draft.signedToken), syntax: .token,
                        accessibilityLabel: localization.string("token", defaultValue: "JWT 令牌"), isEditable: false
                    )
                }
                .frame(height: 110)
                .pluginSettingsCardBackground(.recessed)
            }
            if let encodingFailure = draft.encodingFailure {
                Label(errorMessage(encodingFailure), systemImage: "exclamationmark.circle")
                    .font(PluginTypography.detail.font)
                    .foregroundStyle(.red)
            }
        }
    }

    private var headerTitle: String { localization.string("header", defaultValue: "头部 JSON") }
    private var payloadTitle: String { localization.string("payload", defaultValue: "载荷 JSON") }

    private func encodingEditor(_ title: String, text: Binding<String>, isHeader: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).font(PluginTypography.sectionTitle.font)
                Spacer()
                Button(localization.string("json.format", defaultValue: "格式化")) { format(isHeader: isHeader) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            .padding(PluginSettingsTheme.Spacing.rowHorizontal)
            Divider()
            JWTCodeEditor(text: text, syntax: .json, accessibilityLabel: title)
        }
        .pluginSettingsCardBackground(.standard)
    }

    private func emptyResult(title: String, description: String, symbol: String) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(description)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func sign() {
        do {
            draft.signedToken = try JWTCodec.sign(header: draft.header, payload: draft.payload, secret: draft.secret)
            draft.encodingFailure = nil
        } catch {
            draft.signedToken = ""
            draft.encodingFailure = error
        }
    }

    private func format(isHeader: Bool) {
        draft.formattingTask?.cancel()
        let source = isHeader ? draft.header : draft.payload
        draft.formattingTask = Task {
            let worker = Task.detached(priority: .userInitiated) { () -> Result<String, JWTCodec.Failure> in
                guard source.utf8.count <= JWTCodec.maximumBytes else { return .failure(.inputTooLarge) }
                guard JWTCodec.jsonObject(source) != nil,
                      let formatted = try? JWTJSONDocument(validatedSource: source).formatted
                else { return .failure(isHeader ? .invalidHeader : .invalidPayload) }
                return .success(formatted)
            }
            let result = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled, source == (isHeader ? draft.header : draft.payload) else { return }
            switch result {
            case .success(let formatted):
                if isHeader { draft.header = formatted } else { draft.payload = formatted }
            case .failure(let failure):
                draft.encodingFailure = failure
            }
        }
    }

    private func invalidateSignature() {
        draft.signedToken = ""
        draft.encodingFailure = nil
    }

    private func errorMessage(_ failure: JWTCodec.Failure) -> String {
        switch failure {
        case .inputTooLarge:
            localization.string("jwt.error.size", defaultValue: "输入或令牌超过 256 KB。")
        case .invalidToken:
            localization.string("error.token", defaultValue: "令牌格式无效。")
        case .encryptedToken:
            localization.string("error.encrypted", defaultValue: "暂不支持加密令牌（JWE）。")
        case .invalidHeader:
            localization.string("error.header", defaultValue: "头部必须是有效的 JSON 对象。")
        case .invalidPayload:
            localization.string("error.payload", defaultValue: "载荷必须是有效的 JSON 对象。")
        case .unsupportedHeader:
            localization.string("error.algorithm", defaultValue: "alg 须为 HS256、HS384 或 HS512，且不能包含 crit 或 b64。")
        case .shortSecret(let bytes):
            localization.format("error.secret", defaultValue: "签名密钥至少需要 %d 字节。", bytes)
        }
    }
}
