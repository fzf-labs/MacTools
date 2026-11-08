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
        [ProgrammingPlugin(localization: PluginLocalization(bundle: context.resourceBundle))]
    }
}

@MainActor
private final class ProgrammingPlugin: MacToolsPlugin, PluginActionProviding, PluginLauncherActionProviding, PluginRuntimeLocalizationRefreshing {
    private let localization: PluginLocalization
    private let session: JSONEditorSession
    private let jwtDraft: JWTCodecDraft
    private let timeDraft: TimeConverterDraft
    private let cronDraft: CronExpressionDraft
    private let hashDraft: TextHashDraft
    private let uuidDraft: UUIDGeneratorDraft
    private let urlDraft: URLCodecDraft
    private let qrDraft: QRCodeDraft
    private let tools: [ProgrammingToolWindow]

    var onStateChange: (() -> Void)?
    var requestPermissionGuidance: ((String) -> Void)?
    var shortcutBindingResolver: ((String) -> ShortcutBinding?)?

    init(localization: PluginLocalization) {
        self.localization = localization
        let session = JSONEditorSession()
        let jwtDraft = JWTCodecDraft()
        let timeDraft = TimeConverterDraft()
        let cronDraft = CronExpressionDraft()
        let hashDraft = TextHashDraft()
        let uuidDraft = UUIDGeneratorDraft()
        let urlDraft = URLCodecDraft()
        let qrDraft = QRCodeDraft()
        self.session = session
        self.jwtDraft = jwtDraft
        self.timeDraft = timeDraft
        self.cronDraft = cronDraft
        self.hashDraft = hashDraft
        self.uuidDraft = uuidDraft
        self.urlDraft = urlDraft
        self.qrDraft = qrDraft
        tools = [
            ProgrammingToolWindow(
                id: "json",
                localization: localization,
                titleKey: "tool.json.title",
                titleDefault: "JSON 编辑器",
                summaryKey: "tool.json.summary",
                summaryDefault: "在本地校验、格式化和浏览 JSON。",
                systemImage: "curlybraces",
                keywords: ["json", "format", "minify", "validate", "yaml", "xml", "JSON 编辑器"],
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
                summaryDefault: "在本地编码或解码 URL 文本。",
                systemImage: "percent",
                keywords: [
                    "url", "uri", "percent", "encode", "decode", "query", "urlencode", "form",
                    "URL", "URL 编解码", "百分号", "编码", "解码",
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
                summaryDefault: "在本地计算文本的 MD5、SHA 和 RIPEMD-160，并复制或校验结果。",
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
        ]
    }

    var metadata: PluginMetadata {
        PluginMetadata(
            id: "com.mactools.plugin.programming",
            title: localization.string("metadata.title", defaultValue: "编程工具"),
            iconName: "chevron.left.forwardslash.chevron.right",
            iconTint: .blue,
            order: 56,
            defaultDescription: localization.string(
                "metadata.description", defaultValue: "在本地处理 JSON、转换时间、解析 Cron、生成 UUID、编解码 URL、计算文本哈希、编解码 JWT，或生成和识别二维码。"
            )
        )
    }

    var actionDefinitions: [ActionDefinition] {
        tools.map { $0.actionDefinition(providerID: metadata.id) }
    }

    func launcherRole(for reference: ActionReference) -> LauncherActionRole? {
        tools.contains { $0.id == reference.key.actionID } ? .pluginFeature : nil
    }

    func beginAction(_ invocation: ActionInvocation) throws -> ActionExecutionHandle {
        guard let tool = tools.first(where: { $0.id == invocation.reference.key.actionID }) else {
            return ActionExecutionHandle { .failed(message: PluginKitLocalization.actionUnavailable) }
        }
        return ActionExecutionHandle {
            tool.present()
            return .succeeded()
        }
    }

    func deactivate(reason: PluginDeactivationReason) {
        tools.forEach { $0.close() }
        session.reset()
        jwtDraft.discard()
        timeDraft.discard()
        cronDraft.discard()
        hashDraft.discard()
        uuidDraft.discard()
        urlDraft.discard()
        qrDraft.discard()
    }

    func refreshLocalization() {
        session.refreshLocale()
        onStateChange?()
    }
}
