import AppKit
import Foundation
import MacToolsPluginKit
import SwiftUI

public final class ProgrammingPluginFactory: NSObject, MacToolsPluginBundleFactory {
    public static func makeProvider(context: PluginRuntimeContext) throws -> any PluginProvider {
        ProgrammingPluginProvider(context: context)
    }
}

@MainActor
private struct ProgrammingPluginProvider: PluginProvider {
    let context: PluginRuntimeContext

    func makePlugins() -> [any MacToolsPlugin] {
        [ProgrammingPlugin(context: context)]
    }
}

@MainActor
private final class ProgrammingPlugin: MacToolsPlugin, PluginActionProviding, PluginLauncherActionProviding,
    PluginLauncherContentMatching, PluginRuntimeLocalizationRefreshing, PluginSettingsPresenting, DropZoneAnchorProviding {
    private let localization: PluginLocalization
    private let session: JSONEditorSession
    private let jwtDraft: JWTCodecDraft
    private let timeDraft: TimeConverterDraft
    private let cronDraft: CronExpressionDraft
    private let hashDraft: TextHashDraft
    private let uuidDraft: UUIDGeneratorDraft
    private let urlDraft: URLCodecDraft
    private let qrDraft: QRCodeDraft
    private let base64Draft: Base64CodecDraft
    private let radixDraft: NumberBaseDraft
    private let caseDraft: IdentifierCaseDraft
    private let diffDraft: TextDiffDraft
    private let regexDraft: RegexTesterDraft
    private let randomDraft: RandomTokenDraft
    private let batchDraft: TextBatchDraft
    private let stringDraft: StringCodecDraft
    private let sqlDraft: SQLFormatterDraft
    private let zshConfig: ZshConfigFeature
    private let xcodeClean: XcodeCleanFeature
    private let containerIndicator: ContainerIndicatorFeature
    private let tools: [ProgrammingToolWindow]
    private var launcherContent: (toolID: String, text: String)?

    var onStateChange: (() -> Void)?
    var requestPermissionGuidance: ((String) -> Void)?
    var shortcutBindingResolver: ((String) -> ShortcutBinding?)?
    var requestSettingsPresentation: (() -> Void)?
    var anchorRectProvider: (() -> NSRect?)? {
        get { xcodeClean.anchorRectProvider }
        set { xcodeClean.anchorRectProvider = newValue }
    }

    init(context: PluginRuntimeContext) {
        let localization = PluginLocalization(bundle: context.resourceBundle)
        self.localization = localization
        zshConfig = ZshConfigFeature(localization: localization)
        xcodeClean = XcodeCleanFeature(
            controller: XcodeCleanController(
                scanner: XcodeCleanScanner(localization: localization),
                executor: XcodeCleanExecutor(),
                localization: localization
            ),
            runningMonitor: XcodeCleanRunningMonitor(),
            localization: localization
        )
        containerIndicator = ContainerIndicatorFeature(
            controller: ContainerIndicatorController(localization: localization),
            localization: localization,
            storage: context.storage,
            legacyStorage: UserDefaultsPluginStorage(pluginID: ContainerIndicatorFeature.id)
        )
        let session = JSONEditorSession()
        let jwtDraft = JWTCodecDraft()
        let timeDraft = TimeConverterDraft()
        let cronDraft = CronExpressionDraft()
        let hashDraft = TextHashDraft()
        let uuidDraft = UUIDGeneratorDraft()
        let urlDraft = URLCodecDraft()
        let qrDraft = QRCodeDraft()
        let base64Draft = Base64CodecDraft()
        let radixDraft = NumberBaseDraft()
        let caseDraft = IdentifierCaseDraft()
        let diffDraft = TextDiffDraft()
        let regexDraft = RegexTesterDraft()
        let randomDraft = RandomTokenDraft()
        let batchDraft = TextBatchDraft()
        let stringDraft = StringCodecDraft()
        let sqlDraft = SQLFormatterDraft()
        self.batchDraft = batchDraft
        self.stringDraft = stringDraft
        self.sqlDraft = sqlDraft
        self.session = session
        self.jwtDraft = jwtDraft
        self.timeDraft = timeDraft
        self.cronDraft = cronDraft
        self.hashDraft = hashDraft
        self.uuidDraft = uuidDraft
        self.urlDraft = urlDraft
        self.qrDraft = qrDraft
        self.base64Draft = base64Draft
        self.radixDraft = radixDraft
        self.caseDraft = caseDraft
        self.diffDraft = diffDraft
        self.regexDraft = regexDraft
        self.randomDraft = randomDraft
        tools = [
            ProgrammingToolWindow(
                id: "json",
                localization: localization,
                titleKey: "tool.json.title",
                titleDefault: "JSON 编辑器",
                summaryKey: "tool.json.summary",
                summaryDefault: "在本地校验、格式化、浏览 JSON，或提取字段。",
                systemImage: "curlybraces",
                keywords: ["json", "format", "minify", "validate", "yaml", "xml", "JSON 编辑器", "jsonpath", "字段提取"],
                contentSize: CGSize(width: 960, height: 680),
                minimumSize: CGSize(width: 760, height: 520),
                onPresent: { session.focusEditor?() },
                onClose: { session.closeWindow() },
                content: { AnyView(JSONEditorWorkspace(session: session, localization: localization)) }
            ),
            ProgrammingToolWindow(
                id: "jwt",
                localization: localization,
                titleKey: "tool.jwt.title",
                titleDefault: "JWT 编解码",
                summaryKey: "tool.jwt.summary",
                summaryDefault: "在本地解码 JWT，或用 HMAC 签名生成令牌。",
                systemImage: "key.horizontal",
                keywords: ["jwt", "jws", "decode", "encode", "hmac", "JWT 编解码"],
                contentSize: CGSize(width: 980, height: 740),
                minimumSize: CGSize(width: 720, height: 560),
                onClose: { jwtDraft.discard() },
                content: { AnyView(JWTCodecWorkspace(draft: jwtDraft, localization: localization)) }
            ),
            ProgrammingToolWindow(
                id: "url",
                localization: localization,
                titleKey: "tool.url.title",
                titleDefault: "URL 编解码",
                summaryKey: "tool.url.summary",
                summaryDefault: "在本地编解码 URL 文本，或编辑查询参数。",
                systemImage: "percent",
                keywords: [
                    "url", "uri", "percent", "encode", "decode", "query", "urlencode", "form",
                    "URL", "URL 编解码", "百分号", "编码", "解码", "参数编辑",
                ],
                contentSize: CGSize(width: 880, height: 700),
                minimumSize: CGSize(width: 760, height: 560),
                onClose: { urlDraft.discard() },
                content: { AnyView(URLCodecWorkspace(draft: urlDraft, localization: localization)) }
            ),
            ProgrammingToolWindow(
                id: "time",
                localization: localization,
                titleKey: "tool.time.title",
                titleDefault: "时间转换",
                summaryKey: "tool.time.summary",
                summaryDefault: "把时间戳或日期换成本地时间、UTC 和 Unix 时间。",
                systemImage: "clock",
                keywords: ["time", "timestamp", "unix", "iso8601", "utc", "date", "时间", "时间戳", "时间转换"],
                contentSize: CGSize(width: 720, height: 520),
                minimumSize: CGSize(width: 640, height: 420),
                onPrepare: { timeDraft.showCurrentTimeIfEmpty() },
                onClose: { timeDraft.discard() },
                content: { AnyView(TimeConverterWorkspace(draft: timeDraft, localization: localization)) }
            ),
            ProgrammingToolWindow(
                id: "cron",
                localization: localization,
                titleKey: "tool.cron.title",
                titleDefault: "Cron 解析",
                summaryKey: "tool.cron.summary",
                summaryDefault: "把 Cron 表达式译成可读说明，并列出接下来的执行时间。",
                systemImage: "calendar.badge.clock",
                keywords: [
                    "cron", "crontab", "schedule", "expression", "quartz",
                    "定时", "表达式", "Cron 解析", "cron 表达式",
                ],
                contentSize: CGSize(width: 760, height: 640),
                minimumSize: CGSize(width: 640, height: 480),
                onClose: { cronDraft.discard() },
                content: { AnyView(CronExpressionWorkspace(draft: cronDraft, localization: localization)) }
            ),
            ProgrammingToolWindow(
                id: "hash",
                localization: localization,
                titleKey: "tool.hash.title",
                titleDefault: "文本哈希",
                summaryKey: "tool.hash.summary",
                summaryDefault: "在本地计算文本或文件的 MD5、SHA 和 RIPEMD-160，并复制或校验结果。",
                systemImage: "number",
                keywords: [
                    "hash", "md5", "sha1", "sha256", "sha512", "sha3", "ripemd", "checksum", "digest",
                    "哈希", "文本哈希", "校验",
                ],
                contentSize: CGSize(width: 820, height: 720),
                minimumSize: CGSize(width: 680, height: 520),
                onClose: { hashDraft.discard() },
                content: { AnyView(TextHashWorkspace(draft: hashDraft, localization: localization)) }
            ),
            ProgrammingToolWindow(
                id: "uuid",
                localization: localization,
                titleKey: "tool.uuid.title",
                titleDefault: "UUID 生成与验证",
                summaryKey: "tool.uuid.summary",
                summaryDefault: "在本地生成 UUID，或检查粘贴的值。",
                systemImage: "number.square",
                keywords: [
                    "uuid", "guid", "identifier", "rfc4122", "rfc9562", "v4", "v7",
                    "UUID 生成", "UUID 生成与验证",
                ],
                contentSize: CGSize(width: 960, height: 640),
                minimumSize: CGSize(width: 860, height: 520),
                onPrepare: { uuidDraft.prepare() },
                onClose: { uuidDraft.discard() },
                content: { AnyView(UUIDGeneratorWorkspace(draft: uuidDraft, localization: localization)) }
            ),
            ProgrammingToolWindow(
                id: "qr",
                localization: localization,
                titleKey: "tool.qr.title",
                titleDefault: "二维码",
                summaryKey: "tool.qr.summary",
                summaryDefault: "把文字或 Wi-Fi 做成二维码，或从图片里识别。",
                systemImage: "qrcode",
                keywords: [
                    "qr", "qrcode", "barcode", "wifi",
                    "二维码", "扫码", "Wi-Fi",
                ],
                contentSize: CGSize(width: 920, height: 640),
                minimumSize: CGSize(width: 820, height: 560),
                onClose: { qrDraft.discard() },
                content: { AnyView(QRCodeWorkspace(draft: qrDraft, localization: localization)) }
            ),
            ProgrammingToolWindow(
                id: "base64",
                localization: localization,
                titleKey: "tool.base64.title",
                titleDefault: "Base64 编解码",
                summaryKey: "tool.base64.summary",
                summaryDefault: "在本地按标准或 URL 安全的 Base64 编码和解码文本。",
                systemImage: "textformat",
                keywords: [
                    "base64", "encode", "decode", "urlsafe",
                    "Base64", "Base64 编解码", "编码", "解码",
                ],
                contentSize: CGSize(width: 880, height: 700),
                minimumSize: CGSize(width: 760, height: 560),
                onClose: { base64Draft.discard() },
                content: { AnyView(Base64CodecWorkspace(draft: base64Draft, localization: localization)) }
            ),
            ProgrammingToolWindow(
                id: "radix",
                localization: localization,
                titleKey: "tool.radix.title",
                titleDefault: "进制转换",
                summaryKey: "tool.radix.summary",
                summaryDefault: "在二进制、八进制、十进制和十六进制之间转换 64 位无符号整数。",
                systemImage: "number.circle",
                keywords: [
                    "radix", "hex", "binary", "octal", "decimal", "0x",
                    "进制", "进制转换", "十六进制", "二进制",
                ],
                contentSize: CGSize(width: 720, height: 520),
                minimumSize: CGSize(width: 640, height: 420),
                onClose: { radixDraft.discard() },
                content: { AnyView(NumberBaseWorkspace(draft: radixDraft, localization: localization)) }
            ),
            ProgrammingToolWindow(
                id: "case",
                localization: localization,
                titleKey: "tool.case.title",
                titleDefault: "命名风格",
                summaryKey: "tool.case.summary",
                summaryDefault: "把标识符转成驼峰、下划线、连字符或常量写法。",
                systemImage: "textformat.abc",
                keywords: [
                    "case", "camel", "snake", "kebab", "pascal", "identifier",
                    "命名", "命名风格", "驼峰", "下划线",
                ],
                contentSize: CGSize(width: 860, height: 640),
                minimumSize: CGSize(width: 720, height: 520),
                onClose: { caseDraft.discard() },
                content: { AnyView(IdentifierCaseWorkspace(draft: caseDraft, localization: localization)) }
            ),
            ProgrammingToolWindow(
                id: "diff",
                localization: localization,
                titleKey: "tool.diff.title",
                titleDefault: "文本对比",
                summaryKey: "tool.diff.summary",
                summaryDefault: "对比文本行或 JSON 结构，标出新增、删除和修改。",
                systemImage: "plus.forwardslash.minus",
                keywords: [
                    "diff", "compare", "patch",
                    "对比", "文本对比", "差异", "json diff", "JSON 对比",
                ],
                contentSize: CGSize(width: 960, height: 720),
                minimumSize: CGSize(width: 760, height: 560),
                onClose: { diffDraft.discard() },
                content: { AnyView(TextDiffWorkspace(draft: diffDraft, localization: localization)) }
            ),
            ProgrammingToolWindow(
                id: "regex",
                localization: localization,
                titleKey: "tool.regex.title",
                titleDefault: "正则测试",
                summaryKey: "tool.regex.summary",
                summaryDefault: "用正则标出匹配和捕获组，并预览替换结果。",
                systemImage: "text.magnifyingglass",
                keywords: [
                    "regex", "regexp", "regular", "expression", "match", "replace",
                    "正则", "正则测试", "正则表达式",
                ],
                contentSize: CGSize(width: 900, height: 720),
                minimumSize: CGSize(width: 720, height: 560),
                onClose: { regexDraft.discard() },
                content: { AnyView(RegexTesterWorkspace(draft: regexDraft, localization: localization)) }
            ),
            ProgrammingToolWindow(
                id: "random",
                localization: localization,
                titleKey: "tool.random.title",
                titleDefault: "随机串",
                summaryKey: "tool.random.summary",
                summaryDefault: "在本地生成十六进制、Base64 或字母数字随机串。",
                systemImage: "dice",
                keywords: [
                    "random", "token", "secret", "password", "hex",
                    "随机", "随机串", "令牌",
                ],
                contentSize: CGSize(width: 760, height: 560),
                minimumSize: CGSize(width: 640, height: 460),
                onPrepare: { randomDraft.prepare() },
                onClose: { randomDraft.discard() },
                content: { AnyView(RandomTokenWorkspace(draft: randomDraft, localization: localization)) }
            ),
            ProgrammingToolWindow(
                id: "mock-data",
                localization: localization,
                titleKey: "tool.mock-data.title",
                titleDefault: "模拟数据",
                summaryKey: "tool.mock-data.summary",
                summaryDefault: "组合字段，在本地批量生成 JSON 或 CSV 测试数据。",
                systemImage: "tablecells.badge.ellipsis",
                keywords: ["mock data", "fake data", "faker", "test data", "模拟数据", "随机数据", "虚假数据", "测试数据"],
                contentSize: CGSize(width: 880, height: 580),
                minimumSize: CGSize(width: 720, height: 460),
                content: { AnyView(MockDataWorkspace(localization: localization)) }
            ),
            ProgrammingToolWindow(
                id: "text",
                localization: localization,
                titleKey: "tool.text.title",
                titleDefault: "文本处理",
                summaryKey: "tool.text.summary",
                summaryDefault: "批量去重、排序、整理文本列表，或生成 SQL IN 内容。",
                systemImage: "text.alignleft",
                keywords: ["text", "list", "unique", "sort", "sql in", "文本处理", "去重", "排序"],
                contentSize: CGSize(width: 960, height: 680),
                minimumSize: CGSize(width: 800, height: 520),
                onClose: { batchDraft.discard() },
                content: { AnyView(TextBatchWorkspace(draft: batchDraft, localization: localization)) }
            ),
            ProgrammingToolWindow(
                id: "string",
                localization: localization,
                titleKey: "tool.string.title",
                titleDefault: "字符串编解码",
                summaryKey: "tool.string.summary",
                summaryDefault: "转义字符串，或转换 Unicode 和 HTML 实体。",
                systemImage: "character.cursor.ibeam",
                keywords: ["string", "escape", "unescape", "unicode", "html", "字符串", "转义"],
                contentSize: CGSize(width: 960, height: 680),
                minimumSize: CGSize(width: 800, height: 520),
                onClose: { stringDraft.discard() },
                content: { AnyView(StringCodecWorkspace(draft: stringDraft, localization: localization)) }
            ),
            ProgrammingToolWindow(
                id: "sql",
                localization: localization,
                titleKey: "tool.sql.title",
                titleDefault: "SQL 格式化",
                summaryKey: "tool.sql.summary",
                summaryDefault: "在本地整理 MySQL 和 PostgreSQL 语句。",
                systemImage: "tablecells",
                keywords: ["sql", "mysql", "postgresql", "format", "SQL 格式化"],
                contentSize: CGSize(width: 960, height: 680),
                minimumSize: CGSize(width: 800, height: 520),
                onClose: { sqlDraft.discard() },
                content: { AnyView(SQLFormatterWorkspace(draft: sqlDraft, localization: localization)) }
            ),
        ]
        zshConfig.onStateChange = { [weak self] in self?.onStateChange?() }
        zshConfig.requestPermissionGuidance = { [weak self] in self?.requestPermissionGuidance?($0) }
        xcodeClean.onStateChange = { [weak self] in self?.onStateChange?() }
        containerIndicator.onStateChange = { [weak self] in self?.onStateChange?() }
        containerIndicator.requestSettingsPresentation = { [weak self] in self?.requestSettingsPresentation?() }
    }

    var metadata: PluginMetadata {
        PluginMetadata(
            id: "com.mactools.plugin.programming",
            title: localization.string("metadata.title", defaultValue: "编程工具"),
            iconName: "chevron.left.forwardslash.chevron.right",
            iconTint: .blue,
            order: 56,
            defaultDescription: localization.string(
                "metadata.description", defaultValue: "在本地处理 JSON、SQL 和文本列表，编解码字符串与 URL，转换时间、进制和命名，解析 Cron、计算哈希、生成 UUID 和随机串、测试正则，或制作和识别二维码。还可编辑 zsh 配置、清理 Xcode 数据和管理 Apple Container。"
            )
        )
    }

    var panelItems: [PluginPanelItem] {
        zshConfig.panelItems + xcodeClean.panelItems + containerIndicator.panelItems
    }

    var permissionRequirements: [PluginPermissionRequirement] { zshConfig.permissionRequirements }

    func permissionState(for permissionID: String) -> PluginPermissionState {
        zshConfig.permissionState(for: permissionID)
    }

    func handlePermissionAction(id: String) {
        zshConfig.handlePermissionAction(id: id)
    }

    var settingsPage: PluginSettingsPage? { containerIndicator.settingsPage }

    func handleSettingsAction(_ action: PluginSettingsAction) {
        containerIndicator.handleSettingsAction(action)
    }

    var actionDefinitions: [ActionDefinition] {
        let providerID = metadata.id
        return tools.map { $0.actionDefinition(providerID: providerID) } + [
            openAction(for: zshConfig.metadata, keywords: ["zsh", "shell", ".zshrc", ".zprofile"]),
            openAction(for: xcodeClean.metadata, keywords: ["Xcode", "cleanup", "DerivedData", "Simulator"]),
            openAction(for: containerIndicator.metadata, keywords: ["Apple Container", "container", "VM", "容器"]),
            xcodeClean.scanActionDefinition(providerID: providerID),
        ]
    }

    func launcherRole(for reference: ActionReference) -> LauncherActionRole? {
        switch reference.key.actionID {
        case ZshConfigFeature.id, XcodeCleanFeature.id, ContainerIndicatorFeature.id, XcodeCleanFeature.scanActionID:
            return .pluginFeature
        default:
            break
        }
        return tools.contains { $0.id == reference.key.actionID } ? .pluginFeature : nil
    }

    private func openAction(for feature: PluginMetadata, keywords: [String]) -> ActionDefinition {
        ActionDefinition(
            key: ActionKey(providerID: metadata.id, actionID: feature.id),
            title: feature.title,
            description: feature.defaultDescription,
            keywords: keywords,
            systemImage: feature.iconName,
            externalInvocationPolicy: .unavailable,
            capabilities: [.foregroundInteractive]
        )
    }

    func launcherContentMatch(for query: String) -> ActionReference? {
        guard let toolID = ProgrammingLauncherMatch.toolID(for: query) else { return nil }
        return ActionReference(key: ActionKey(providerID: metadata.id, actionID: toolID))
    }

    func acceptLauncherContent(_ text: String, for reference: ActionReference) {
        guard !text.isEmpty else {
            launcherContent = nil
            return
        }
        launcherContent = (reference.key.actionID, text)
    }

    func actionAvailability(for reference: ActionReference) -> ActionAvailability {
        reference.key.actionID == XcodeCleanFeature.scanActionID ? xcodeClean.scanAvailability : .available
    }

    func beginAction(_ invocation: ActionInvocation) throws -> ActionExecutionHandle {
        let actionID = invocation.reference.key.actionID
        let seeded = launcherContent?.toolID == actionID ? launcherContent?.text : nil
        launcherContent = nil
        switch actionID {
        case ZshConfigFeature.id:
            return presentFeature(zshConfig.presentPluginWorkspaceWindow)
        case XcodeCleanFeature.id:
            return presentFeature(xcodeClean.presentPluginWorkspaceWindow)
        case ContainerIndicatorFeature.id:
            return presentFeature(containerIndicator.presentPluginWorkspaceWindow)
        case XcodeCleanFeature.scanActionID:
            return xcodeClean.beginScan(openReview: xcodeClean.presentPluginWorkspaceWindow)
        default:
            break
        }
        guard let tool = tools.first(where: { $0.id == actionID }) else {
            return ActionExecutionHandle { .failed(message: PluginKitLocalization.actionUnavailable) }
        }
        return ActionExecutionHandle {
            if let seeded {
                ProgrammingLauncherSeed.apply(
                    seeded, toolID: tool.id, session: self.session, jwt: self.jwtDraft,
                    url: self.urlDraft, time: self.timeDraft, cron: self.cronDraft, base64: self.base64Draft
                )
            }
            tool.present()
            return .succeeded()
        }
    }

    private func presentFeature(_ present: @escaping () -> Void) -> ActionExecutionHandle {
        ActionExecutionHandle {
            present()
            return .succeeded()
        }
    }

    func activate(context: PluginRuntimeContext) {
        zshConfig.refresh()
        xcodeClean.activate()
    }

    func refresh() {
        zshConfig.refresh()
        xcodeClean.refresh()
        containerIndicator.refresh()
    }

    func deactivate(reason: PluginDeactivationReason) {
        launcherContent = nil
        zshConfig.closePluginWorkspaceWindow()
        xcodeClean.deactivate()
        containerIndicator.closePluginWorkspaceWindow()
        tools.forEach { $0.close() }
        session.reset()
        jwtDraft.discard()
        timeDraft.discard()
        cronDraft.discard()
        hashDraft.discard()
        uuidDraft.discard()
        urlDraft.discard()
        qrDraft.discard()
        base64Draft.discard()
        radixDraft.discard()
        caseDraft.discard()
        diffDraft.discard()
        regexDraft.discard()
        randomDraft.discard()
        batchDraft.discard()
        stringDraft.discard()
        sqlDraft.discard()
    }

    func refreshLocalization() {
        session.refreshLocale()
        onStateChange?()
    }
}
