import AppKit
import CoreTransferable
import ImageIO
import MacToolsPluginKit
import SwiftUI
import UniformTypeIdentifiers

enum QRCodeMode: String, Hashable {
    case generate
    case read
}

enum QRCodeNotice: Equatable {
    case saved
    case saveFailed
}

enum QRRecognitionState: Equatable {
    case empty
    case reading
    case noImage
    case unreadable
    case notFound(previewJPEG: Data?)
    case found(previewJPEG: Data?, values: [String])
}

enum QRCodeImportItem: Sendable {
    case text(String)
    case image(Data)
    case unreadable
}

@MainActor
final class QRCodeDraft: ObservableObject {
    @Published var mode: QRCodeMode = .generate
    @Published var kind: QRCodeKind = .text { didSet { updatePreview() } }
    @Published var text = "" { didSet { textDidChange() } }
    @Published var ssid = "" { didSet { ssidDidChange() } }
    @Published var password = "" { didSet { passwordDidChange() } }
    @Published var security: QRWiFiSecurity = .wpa { didSet { updatePreview() } }
    @Published var hiddenNetwork = false { didSet { updatePreview() } }
    @Published var correction: QRCorrectionLevel = .medium { didSet { updatePreview() } }
    @Published private(set) var preview: QRPreview = .empty
    @Published private(set) var recognition: QRRecognitionState = .empty
    @Published var notice: QRCodeNotice?
    private var suppress = false
    private var renderedKey: String?
    private var recognitionToken = 0

    var request: QRCodeRequest {
        QRCodeRequest(
            kind: kind,
            text: text,
            ssid: ssid,
            password: password,
            security: security,
            hidden: hiddenNetwork
        )
    }

    var ssidIsTooLong: Bool {
        kind == .wifi && Data(ssid.utf8).count > 32
    }

    var passwordLooksShort: Bool {
        kind == .wifi && security == .wpa && !password.isEmpty && password.count < 8
    }

    var contentIsLong: Bool {
        guard case .ready = preview, let payload = request.payload else { return false }
        let used = Double(Data(payload.utf8).count)
        return used / Double(correction.maximumBytes) >= 0.85
    }

    func discard() {
        suppress = true
        mode = .generate
        kind = .text
        text = ""
        ssid = ""
        password = ""
        security = .wpa
        hiddenNetwork = false
        correction = .medium
        recognitionToken += 1
        recognition = .empty
        notice = nil
        suppress = false
        renderedKey = nil
        updatePreview()
    }

    func accept(_ item: QRCodeImportItem) {
        switch item {
        case .text(let value):
            mode = .generate
            kind = .text
            text = value
        case .image(let data):
            mode = .read
            recognize(data)
        case .unreadable:
            mode = .read
            recognitionToken += 1
            recognition = .unreadable
        }
    }

    func pasteImage() {
        guard let data = QRCodeClipboard.imageData() else {
            mode = .read
            recognitionToken += 1
            recognition = .noImage
            return
        }
        mode = .read
        recognize(data)
    }

    func recognize(_ data: Data) {
        recognitionToken += 1
        let token = recognitionToken
        recognition = .reading
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                QRCodeCodec.scan(data)
            }.value
            guard token == recognitionToken else { return }
            switch result {
            case .failure:
                recognition = .unreadable
            case .success(let scan) where scan.values.isEmpty:
                recognition = .notFound(previewJPEG: scan.previewJPEG)
            case .success(let scan):
                recognition = .found(previewJPEG: scan.previewJPEG, values: scan.values)
            }
        }
    }

    func suggestedFilename(fallback: String) -> String {
        QRCodeFilename.make(for: request, fallback: fallback)
    }

    private func textDidChange() {
        guard !suppress else { return }
        guard text.count <= 20_000 else {
            text = String(text.prefix(20_000))
            return
        }
        updatePreview()
    }

    private func ssidDidChange() {
        guard !suppress else { return }
        guard ssid.count <= 128 else {
            ssid = String(ssid.prefix(128))
            return
        }
        updatePreview()
    }

    private func passwordDidChange() {
        guard !suppress else { return }
        guard password.count <= 128 else {
            password = String(password.prefix(128))
            return
        }
        updatePreview()
    }

    private func updatePreview() {
        guard !suppress else { return }
        let payload = request.payload
        let key = "\(correction.rawValue)\u{0}\(payload ?? "")"
        guard key != renderedKey else { return }
        renderedKey = key
        notice = nil
        guard let payload else {
            preview = .empty
            return
        }
        switch QRCodeCodec.generate(payload, correction: correction) {
        case .success(let image):
            preview = .ready(image)
        case .failure(.tooLong):
            preview = .tooLong
        case .failure:
            preview = .failed
        }
    }
}

enum QRPreview: Equatable {
    case empty
    case ready(QRCodeImage)
    case tooLong
    case failed
}

private struct QRCodeDragImage: Transferable {
    let png: Data
    let filename: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .png) { item in
            let directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("MacTools-QR-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent(item.filename)
            try item.png.write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
        DataRepresentation(exportedContentType: .png) { $0.png }
    }
}

@MainActor
struct QRCodeWorkspace: View {
    @ObservedObject var draft: QRCodeDraft
    @ObservedObject private var runtimeLocale = PluginRuntimeLocalization.source
    @FocusState private var focusedField: Field?
    @State private var copiedID: String?
    @State private var revealPassword = false
    @State private var dropTargeted = false
    let localization: PluginLocalization

    private enum Field: Hashable {
        case text
        case ssid
        case password
    }

    var body: some View {
        let _ = runtimeLocale.revision
        VStack(spacing: 0) {
            modeBar
            Divider()
            switch draft.mode {
            case .generate:
                generateBody
            case .read:
                readBody
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay { dropHighlight }
        .onAppear {
            if draft.mode == .generate {
                focusedField = draft.kind == .text ? .text : .ssid
            }
        }
        .onChange(of: draft.mode) { _, mode in
            if mode == .generate {
                focusedField = draft.kind == .text ? .text : .ssid
            }
        }
        .onChange(of: draft.kind) { _, kind in
            guard draft.mode == .generate else { return }
            focusedField = kind == .text ? .text : .ssid
            if kind == .text { revealPassword = false }
        }
        .onDrop(of: [.image, .fileURL, .plainText, .utf8PlainText], isTargeted: $dropTargeted) { providers in
            QRCodeImport.load(providers, into: draft)
        }
        .task(id: copiedID) {
            guard copiedID != nil else { return }
            try? await Task.sleep(for: .seconds(1.3))
            guard !Task.isCancelled else { return }
            copiedID = nil
        }
        .task(id: draft.notice) {
            guard draft.notice != nil else { return }
            try? await Task.sleep(for: .seconds(1.4))
            guard !Task.isCancelled else { return }
            draft.notice = nil
        }
    }

    private var dropHighlight: some View {
        RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.hostCard, style: .continuous)
            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
            .padding(8)
            .opacity(dropTargeted ? 1 : 0)
            .allowsHitTesting(false)
            .animation(.snappy(duration: 0.12), value: dropTargeted)
    }

    private var modeBar: some View {
        HStack {
            Picker(localization.string("mode.title", defaultValue: "模式"), selection: $draft.mode) {
                Text(localization.string("qr.mode.generate", defaultValue: "生成")).tag(QRCodeMode.generate)
                Text(localization.string("qr.mode.read", defaultValue: "识别")).tag(QRCodeMode.read)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
            .accessibilityLabel(localization.string("mode.title", defaultValue: "模式"))
            Spacer()
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
    }

    private var generateBody: some View {
        HStack(spacing: 0) {
            inputColumn
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider()
            previewColumn
                .frame(width: 332)
        }
    }

    private var inputColumn: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            Picker(localization.string("qr.kind", defaultValue: "内容"), selection: $draft.kind) {
                Text(localization.string("qr.kind.text", defaultValue: "文本")).tag(QRCodeKind.text)
                Text(localization.string("qr.kind.wifi", defaultValue: "Wi-Fi")).tag(QRCodeKind.wifi)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
            .accessibilityLabel(localization.string("qr.kind", defaultValue: "内容"))
            switch draft.kind {
            case .text:
                textEditor
            case .wifi:
                wifiForm
            }
            if draft.ssidIsTooLong {
                warning(localization.string(
                    "qr.wifi.ssid-long",
                    defaultValue: "网络名称超过 32 字节，部分设备可能无法连接。"
                ))
            } else if draft.passwordLooksShort {
                warning(localization.string(
                    "qr.wifi.password-short",
                    defaultValue: "WPA 密码通常至少 8 位。"
                ))
            }
        }
        .padding(PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
    }

    private var textEditor: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $draft.text)
                .font(PluginTypography.body.font)
                .scrollContentBackground(.hidden)
                .padding(8)
                .focused($focusedField, equals: .text)
                .autocorrectionDisabled()
                .accessibilityLabel(localization.string("qr.text.placeholder", defaultValue: "输入文字或链接"))
            if draft.text.isEmpty {
                Text(localization.string("qr.text.placeholder", defaultValue: "输入文字或链接"))
                    .font(PluginTypography.body.font)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 8)
                    .padding(.leading, 13)
                    .allowsHitTesting(false)
            }
            if !draft.text.isEmpty {
                HStack {
                    Spacer()
                    clearButton { draft.text = "" }
                        .padding(8)
                }
            }
        }
        .background(
            PluginSettingsTheme.Palette.fieldBackground,
            in: RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control, style: .continuous)
                .strokeBorder(PluginSettingsTheme.Palette.cardBorder, lineWidth: PluginSettingsTheme.Stroke.hairline)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var wifiForm: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            field(localization.string("qr.wifi.ssid", defaultValue: "网络名称")) {
                styledField(
                    text: $draft.ssid,
                    prompt: localization.string("qr.wifi.ssid.placeholder", defaultValue: "办公室"),
                    field: .ssid
                )
            }
            if draft.security != .none {
                field(localization.string("qr.wifi.password", defaultValue: "密码")) {
                    HStack(spacing: 4) {
                        Group {
                            if revealPassword {
                                styledInput(text: $draft.password, prompt: passwordPrompt, field: .password, secure: false)
                            } else {
                                styledInput(text: $draft.password, prompt: passwordPrompt, field: .password, secure: true)
                            }
                        }
                        Button {
                            revealPassword.toggle()
                        } label: {
                            Image(systemName: revealPassword ? "eye.slash" : "eye")
                                .foregroundStyle(.secondary)
                                .frame(width: 16, height: 16)
                        }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                        .help(localization.string(
                            revealPassword ? "qr.wifi.hide-password" : "qr.wifi.show-password",
                            defaultValue: revealPassword ? "隐藏密码" : "显示密码"
                        ))
                        .accessibilityLabel(localization.string(
                            revealPassword ? "qr.wifi.hide-password" : "qr.wifi.show-password",
                            defaultValue: revealPassword ? "隐藏密码" : "显示密码"
                        ))
                    }
                    .modifier(QRFieldChrome())
                }
            }
            HStack(alignment: .center, spacing: PluginSettingsTheme.Spacing.rowContentControl) {
                Picker(selection: $draft.security) {
                    Text(localization.string("qr.wifi.security.wpa", defaultValue: "WPA/WPA2")).tag(QRWiFiSecurity.wpa)
                    Text(localization.string("qr.wifi.security.wep", defaultValue: "WEP")).tag(QRWiFiSecurity.wep)
                    Text(localization.string("qr.wifi.security.none", defaultValue: "无密码")).tag(QRWiFiSecurity.none)
                } label: {
                    Text(localization.string("qr.wifi.security", defaultValue: "加密"))
                }
                .pickerStyle(.menu)
                .controlSize(.small)
                .fixedSize()
                Spacer(minLength: 8)
                Toggle(isOn: $draft.hiddenNetwork) {
                    Text(localization.string("qr.wifi.hidden", defaultValue: "隐藏网络"))
                        .font(PluginTypography.body.font)
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .fixedSize()
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var passwordPrompt: String {
        localization.string("qr.wifi.password.placeholder", defaultValue: "至少 8 位")
    }

    private var previewColumn: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            correctionSection
            previewCard
                .frame(maxWidth: .infinity)
            previewCaption
            Spacer(minLength: 0)
            previewActions
        }
        .padding(PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var previewCard: some View {
        let image = readyImage
        ZStack {
            if let image, let nsImage = NSImage(data: image.png) {
                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .padding(10)
                    .draggable(QRCodeDragImage(png: image.png, filename: draft.suggestedFilename(fallback: filenameFallback))) {
                        Image(nsImage: nsImage)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 96, height: 96)
                    }
                    .contextMenu { previewMenu }
            } else {
                Image(systemName: draft.preview == .tooLong || draft.preview == .failed ? "exclamationmark.triangle" : "qrcode")
                    .font(.system(size: 28, weight: .regular))
                    .foregroundStyle(draft.preview == .empty ? AnyShapeStyle(Color.black.opacity(0.38)) : AnyShapeStyle(.red))
            }
        }
        .frame(width: 248, height: 248)
        // Keep the code black on white so a photo of the screen still scans in Dark Mode.
        .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.black.opacity(0.12), lineWidth: PluginSettingsTheme.Stroke.hairline)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(localization.string("qr.preview", defaultValue: "二维码"))
        .accessibilityValue(draft.request.payload ?? "")
    }

    private var readyImage: QRCodeImage? {
        if case .ready(let image) = draft.preview { return image }
        return nil
    }

    @ViewBuilder
    private var previewCaption: some View {
        if readyImage != nil {
            Text(localization.string("qr.drag", defaultValue: "拖到桌面或其他 App"))
                .font(PluginTypography.caption.font)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        } else if draft.preview == .tooLong {
            warning(localization.string("qr.too-long", defaultValue: "放不下这段内容"), detail: localization.string(
                "qr.too-long.detail",
                defaultValue: "降低纠错能放下更多内容，也可以缩短文字。"
            ))
        } else if draft.preview == .failed {
            warning(localization.string("qr.failed", defaultValue: "无法生成二维码"))
        } else if draft.kind == .wifi {
            Text(localization.string("qr.wifi.empty", defaultValue: "填写网络名称后生成"))
                .font(PluginTypography.caption.font)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
    }

    private var correctionPicker: some View {
        Picker(selection: $draft.correction) {
            ForEach(QRCorrectionLevel.allCases) { level in
                Text(correctionTitle(level)).tag(level)
            }
        } label: {
            Text(localization.string("qr.correction", defaultValue: "纠错"))
        }
        .pickerStyle(.segmented)
        .controlSize(.small)
        .labelsHidden()
        .accessibilityLabel(localization.string("qr.correction", defaultValue: "纠错"))
        .help(correctionDetail)
    }

    private var correctionSection: some View {
        VStack(alignment: .center, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
            correctionPicker
                .fixedSize(horizontal: true, vertical: false)
            Text(correctionDetail)
                .font(PluginTypography.caption.font)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if draft.contentIsLong {
                warning(localization.string(
                    "qr.long",
                    defaultValue: "内容较长，打印后可能不好扫。可以降低纠错，或缩短内容。"
                ))
                .padding(.top, PluginSettingsTheme.Spacing.rowTitleDescription)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var previewActions: some View {
        VStack(alignment: .center, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
            HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                previewButton(
                    title: copiedID == "image"
                        ? localization.string("copied", defaultValue: "已复制")
                        : localization.string("qr.copy.image", defaultValue: "复制图片"),
                    systemImage: copiedID == "image" ? "checkmark" : "doc.on.doc",
                    help: localization.string("qr.copy.image", defaultValue: "复制图片"),
                    disabled: readyImage == nil,
                    action: copyImage
                )
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("c", modifiers: [.command, .shift])
                previewButton(
                    title: copiedID == "payload"
                        ? localization.string("copied", defaultValue: "已复制")
                        : localization.string("qr.copy.contents", defaultValue: "复制内容"),
                    systemImage: copiedID == "payload" ? "checkmark" : "doc.on.clipboard",
                    help: localization.string("qr.copy.contents", defaultValue: "复制内容"),
                    disabled: draft.request.payload == nil,
                    action: copyPayload
                )
                .buttonStyle(.bordered)
                previewButton(
                    title: draft.notice == .saved
                        ? localization.string("qr.saved", defaultValue: "已存储")
                        : localization.string("qr.save", defaultValue: "存储…"),
                    systemImage: draft.notice == .saved ? "checkmark" : "square.and.arrow.down",
                    help: localization.string("qr.save", defaultValue: "存储…"),
                    disabled: readyImage == nil,
                    action: saveImage
                )
                .buttonStyle(.bordered)
                .keyboardShortcut("s", modifiers: .command)
            }
            .controlSize(.small)
            .labelStyle(.titleAndIcon)
            .fixedSize(horizontal: true, vertical: false)
            .frame(maxWidth: .infinity, alignment: .center)
            if draft.notice == .saveFailed {
                Text(localization.string("qr.save.failed", defaultValue: "无法存储"))
                    .font(PluginTypography.detail.font)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func previewButton(
        title: String,
        systemImage: String,
        help: String,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .lineLimit(1)
        }
        .disabled(disabled)
        .help(help)
    }

    @ViewBuilder
    private var previewMenu: some View {
        Button(localization.string("qr.copy.image", defaultValue: "复制图片"), action: copyImage)
        Button(localization.string("qr.save", defaultValue: "存储…"), action: saveImage)
        if draft.request.payload != nil {
            Button(localization.string("qr.copy.contents", defaultValue: "复制内容"), action: copyPayload)
        }
    }

    private var readBody: some View {
        VStack(spacing: 0) {
            Group {
                switch draft.recognition {
                case .empty:
                    readStatus(
                        symbol: "qrcode.viewfinder",
                        title: localization.string("qr.read.empty.title", defaultValue: "从图片识别二维码"),
                        detail: localization.string(
                            "qr.read.empty.detail",
                            defaultValue: "把图片拖到这里，或粘贴、打开一张图片。识别只在这台 Mac 上完成。"
                        ),
                        isError: false
                    )
                case .reading:
                    readStatus(
                        symbol: nil,
                        title: localization.string("qr.read.reading", defaultValue: "正在识别…"),
                        detail: nil,
                        isError: false,
                        showsProgress: true
                    )
                case .noImage:
                    readStatus(
                        symbol: "doc.on.clipboard",
                        title: localization.string("qr.read.no-image", defaultValue: "剪贴板里没有图片"),
                        detail: localization.string("qr.read.empty.detail", defaultValue: "把图片拖到这里，或粘贴、打开一张图片。识别只在这台 Mac 上完成。"),
                        isError: false
                    )
                case .unreadable:
                    readStatus(
                        symbol: "exclamationmark.triangle",
                        title: localization.string("qr.read.unreadable", defaultValue: "无法读取这张图片"),
                        detail: localization.string("qr.read.unreadable.detail", defaultValue: "换一张 PNG、JPEG 或截图再试。"),
                        isError: true
                    )
                case .notFound(let preview):
                    readResult(preview: preview, values: [])
                case .found(let preview, let values):
                    readResult(preview: preview, values: values)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            readToolbar
        }
    }

    private var readToolbar: some View {
        HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            Button(action: draft.pasteImage) {
                Label(localization.string("qr.read.paste", defaultValue: "粘贴图片"), systemImage: "doc.on.clipboard")
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut("v", modifiers: .command)
            Button(action: openImage) {
                Label(localization.string("qr.read.open", defaultValue: "打开图片…"), systemImage: "folder")
            }
            .buttonStyle(.bordered)
            .keyboardShortcut("o", modifiers: .command)
            Spacer()
        }
        .controlSize(.small)
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
    }

    private func readResult(preview: Data?, values: [String]) -> some View {
        HStack(alignment: .top, spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            if let preview, let nsImage = NSImage(data: preview) {
                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 220, height: 220)
                    .background(PluginSettingsTheme.Palette.recessedControlBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(PluginSettingsTheme.Palette.cardBorder, lineWidth: PluginSettingsTheme.Stroke.hairline)
                    }
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.controlCluster) {
                if values.isEmpty {
                    Text(localization.string("qr.read.not-found", defaultValue: "这张图片里没有二维码"))
                        .font(PluginTypography.body.font)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    if values.count > 1 {
                        Text(localization.string("qr.read.multiple", defaultValue: "识别到多个二维码"))
                            .font(PluginTypography.detail.font)
                            .foregroundStyle(.secondary)
                    }
                    ScrollView {
                        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.controlCluster) {
                            ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                                resultCard(value, index: index)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func resultCard(_ value: String, index: Int) -> some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.controlCluster) {
            switch QRCodeMeaning.interpret(value) {
            case .wifi(let network):
                wifiResult(network, index: index)
            case .link(let url):
                Text(url.absoluteString)
                    .font(PluginTypography.body.font)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                    copyControl(url.absoluteString, id: "result-\(index)", title: localization.string("qr.copy", defaultValue: "复制"))
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        Label(localization.string("qr.read.open-link", defaultValue: "打开链接"), systemImage: "arrow.up.right")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            case .text(let text):
                Text(text)
                    .font(PluginTypography.body.font)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                copyControl(text, id: "result-\(index)", title: localization.string("qr.copy", defaultValue: "复制"))
            }
        }
        .padding(PluginSettingsTheme.Spacing.cardContent)
        .frame(maxWidth: .infinity, alignment: .leading)
        .pluginSettingsCardBackground(.standard)
    }

    private func wifiResult(_ network: QRWiFiNetwork, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            resultLine(
                title: localization.string("qr.wifi.ssid", defaultValue: "网络名称"),
                value: network.ssid,
                id: "ssid-\(index)"
            )
            if !network.password.isEmpty {
                resultLine(
                    title: localization.string("qr.wifi.password", defaultValue: "密码"),
                    value: network.password,
                    id: "password-\(index)",
                    monospaced: true
                )
            }
            HStack(alignment: .firstTextBaseline, spacing: PluginSettingsTheme.Spacing.controlCluster) {
                Text(localization.string("qr.wifi.security", defaultValue: "加密"))
                    .font(PluginTypography.detail.font)
                    .foregroundStyle(.secondary)
                    .frame(width: 72, alignment: .leading)
                Text(securityTitle(network.security))
                    .font(PluginTypography.body.font)
                if network.hidden {
                    Text(localization.string("qr.wifi.hidden", defaultValue: "隐藏网络"))
                        .font(PluginTypography.caption.font)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(PluginSettingsTheme.Palette.recessedControlBackground, in: Capsule())
                }
            }
        }
    }

    private func resultLine(title: String, value: String, id: String, monospaced: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: PluginSettingsTheme.Spacing.controlCluster) {
            Text(title)
                .font(PluginTypography.detail.font)
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .leading)
            Text(value)
                .font(monospaced ? PluginTypography.code.font : PluginTypography.body.font)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            copyControl(value, id: id, title: localization.string("qr.copy", defaultValue: "复制"), iconOnly: true)
        }
    }

    private func readStatus(
        symbol: String?,
        title: String,
        detail: String?,
        isError: Bool,
        showsProgress: Bool = false
    ) -> some View {
        VStack(spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            if showsProgress {
                ProgressView()
                    .controlSize(.regular)
            } else if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 22))
                    .foregroundStyle(isError ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    .frame(width: 56, height: 56)
                    .background(PluginSettingsTheme.Palette.recessedControlBackground, in: Circle())
            }
            Text(title)
                .font(PluginTypography.sectionTitle.font)
                .foregroundStyle(isError ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
                .multilineTextAlignment(.center)
            if let detail {
                Text(detail)
                    .font(PluginTypography.detail.font)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
        }
        .padding(PluginSettingsTheme.Spacing.pagePadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
            Text(title)
                .font(PluginTypography.detail.font)
                .foregroundStyle(.secondary)
            content()
        }
    }

    private func styledField(text: Binding<String>, prompt: String, field: Field) -> some View {
        styledInput(text: text, prompt: prompt, field: field, secure: false)
            .modifier(QRFieldChrome())
    }

    @ViewBuilder
    private func styledInput(text: Binding<String>, prompt: String, field: Field, secure: Bool) -> some View {
        let promptText = Text(prompt).font(PluginTypography.body.font).foregroundStyle(.tertiary)
        Group {
            if secure {
                SecureField("", text: text, prompt: promptText)
            } else {
                TextField("", text: text, prompt: promptText)
            }
        }
        .textFieldStyle(.plain)
        .font(PluginTypography.body.font)
        .focused($focusedField, equals: field)
        .autocorrectionDisabled()
        .accessibilityLabel(prompt)
        .onSubmit {
            if field == .ssid, draft.security != .none {
                focusedField = .password
            }
        }
    }

    private func clearButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.tertiary)
        }
        .buttonStyle(.plain)
        .help(localization.string("qr.clear", defaultValue: "清除"))
        .accessibilityLabel(localization.string("qr.clear", defaultValue: "清除"))
    }

    @ViewBuilder
    private func copyControl(_ text: String, id: String, title: String, iconOnly: Bool = false) -> some View {
        let copied = copiedID == id
        let label = copied ? localization.string("copied", defaultValue: "已复制") : title
        if iconOnly {
            Button {
                JWTClipboard.copy(text)
                copiedID = id
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .frame(width: 16, height: 16)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .foregroundStyle(copied ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
            .help(label)
            .accessibilityLabel(label)
        } else {
            Button {
                JWTClipboard.copy(text)
                copiedID = id
            } label: {
                Label(label, systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(label)
            .accessibilityLabel(label)
        }
    }

    private func warning(_ title: String, detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(PluginTypography.detail.font)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            if let detail {
                Text(detail)
                    .font(PluginTypography.caption.font)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func correctionTitle(_ level: QRCorrectionLevel) -> String {
        switch level {
        case .low:
            return localization.string("qr.correction.low", defaultValue: "低")
        case .medium:
            return localization.string("qr.correction.medium", defaultValue: "中")
        case .quartile:
            return localization.string("qr.correction.high", defaultValue: "高")
        case .high:
            return localization.string("qr.correction.highest", defaultValue: "最高")
        }
    }

    private var correctionDetail: String {
        switch draft.correction {
        case .low:
            return localization.string("qr.correction.low.detail", defaultValue: "图案更疏，适合屏幕上的短链接。")
        case .medium:
            return localization.string("qr.correction.medium.detail", defaultValue: "兼顾容量和清晰度，适合大多数内容。")
        case .quartile:
            return localization.string("qr.correction.high.detail", defaultValue: "轻度污损或反光时更容易扫到。")
        case .high:
            return localization.string("qr.correction.highest.detail", defaultValue: "最耐污损，能放下的内容也最少。")
        }
    }

    private func securityTitle(_ token: String) -> String {
        switch token.lowercased() {
        case "nopass", "none":
            return localization.string("qr.wifi.security.none", defaultValue: "无密码")
        case "wep":
            return localization.string("qr.wifi.security.wep", defaultValue: "WEP")
        case "wpa", "wpa2", "wpa3", "wpa/wpa2":
            return localization.string("qr.wifi.security.wpa", defaultValue: "WPA/WPA2")
        default:
            return token
        }
    }

    private var filenameFallback: String {
        localization.string("qr.filename.fallback", defaultValue: "二维码")
    }

    private func copyImage() {
        guard let image = readyImage, QRCodeClipboard.writePNG(image.png) else { return }
        copiedID = "image"
    }

    private func copyPayload() {
        guard let payload = draft.request.payload else { return }
        JWTClipboard.copy(payload)
        copiedID = "payload"
    }

    private func saveImage() {
        guard let png = readyImage?.png else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = draft.suggestedFilename(fallback: filenameFallback)
        PluginPresentationSafety.prepareForWindowOrdering(panel)
        let finish: @MainActor (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try png.write(to: url, options: .atomic)
                draft.notice = .saved
            } catch {
                draft.notice = .saveFailed
            }
        }
        if let host = NSApp.keyWindow {
            panel.beginSheetModal(for: host) { response in
                Task { @MainActor in finish(response) }
            }
        } else {
            finish(panel.runModal())
        }
    }

    private func openImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        PluginPresentationSafety.prepareForWindowOrdering(panel)
        let finish: @MainActor (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            guard let data = QRCodeCodec.imageData(at: url) else {
                draft.mode = .read
                draft.accept(.unreadable)
                return
            }
            draft.recognize(data)
        }
        if let host = NSApp.keyWindow {
            panel.beginSheetModal(for: host) { response in
                Task { @MainActor in finish(response) }
            }
        } else {
            finish(panel.runModal())
        }
    }
}

private struct QRFieldChrome: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, PluginSettingsTheme.Spacing.rowVertical)
            .padding(.vertical, 6)
            .background(
                PluginSettingsTheme.Palette.fieldBackground,
                in: RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control, style: .continuous)
                    .strokeBorder(PluginSettingsTheme.Palette.cardBorder, lineWidth: PluginSettingsTheme.Stroke.hairline)
            }
    }
}

private enum QRCodeImport {
    @MainActor
    static func load(_ providers: [NSItemProvider], into draft: QRCodeDraft) -> Bool {
        if let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }) {
            provider.loadDataRepresentation(for: .image) { data, _ in
                let item: QRCodeImportItem = if let data, !data.isEmpty { .image(data) } else { .unreadable }
                Task { @MainActor in draft.accept(item) }
            }
            return true
        }
        if let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let url = fileURL(from: item)
                Task.detached {
                    let imported = readFile(at: url)
                    Task { @MainActor in draft.accept(imported) }
                }
            }
            return true
        }
        if let provider = providers.first(where: {
            $0.hasItemConformingToTypeIdentifier(UTType.plainText.identifier)
                || $0.hasItemConformingToTypeIdentifier(UTType.utf8PlainText.identifier)
        }) {
            let type = provider.hasItemConformingToTypeIdentifier(UTType.utf8PlainText.identifier)
                ? UTType.utf8PlainText.identifier
                : UTType.plainText.identifier
            provider.loadItem(forTypeIdentifier: type, options: nil) { item, _ in
                let text = item as? String ?? (item as? Data).flatMap { String(data: $0, encoding: .utf8) }
                let imported: QRCodeImportItem = if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    .text(text)
                } else {
                    .unreadable
                }
                Task { @MainActor in draft.accept(imported) }
            }
            return true
        }
        return false
    }

    private static func fileURL(from item: NSSecureCoding?) -> URL? {
        if let url = item as? URL { return url }
        if let data = item as? Data { return URL(dataRepresentation: data, relativeTo: nil) }
        return nil
    }

    private nonisolated static func readFile(at url: URL?) -> QRCodeImportItem {
        guard let url else { return .unreadable }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentTypeKey]),
              let size = values.fileSize,
              size > 0 else {
            return .unreadable
        }
        let type = values.contentType
        if type?.conforms(to: .image) == true || type == nil {
            guard size <= QRCodeCodec.maximumImageBytes, let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
                return .unreadable
            }
            if type?.conforms(to: .image) == true || CGImageSourceCreateWithData(data as CFData, nil) != nil {
                return .image(data)
            }
        }
        let textTypes: [UTType] = [.plainText, .utf8PlainText, .text, .json, .xml, .sourceCode]
        guard size <= 1_000_000,
              textTypes.contains(where: { type?.conforms(to: $0) == true }),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            return .unreadable
        }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .unreadable
        }
        return .text(text)
    }
}
