import AppKit
import MacToolsPluginKit
import SwiftUI

private enum UUIDWorkspaceMode: Hashable {
    case generate
    case inspect
}

enum UUIDNamespaceChoice: String, CaseIterable, Identifiable {
    case dns
    case url
    case oid
    case x500
    case custom

    var id: String { rawValue }

    var predefined: String? {
        switch self {
        case .dns: UUIDGenerator.dnsNamespace
        case .url: UUIDGenerator.urlNamespace
        case .oid: UUIDGenerator.oidNamespace
        case .x500: UUIDGenerator.x500Namespace
        case .custom: nil
        }
    }

    var symbol: String {
        switch self {
        case .dns: "DNS"
        case .url: "URL"
        case .oid: "OID"
        case .x500: "X.500"
        case .custom: ""
        }
    }
}

@MainActor
final class UUIDGeneratorDraft: ObservableObject {
    @Published var version: UUIDGenerationVersion = .v4
    @Published var countText = "10"
    @Published var format: UUIDTextStyle = .lowercase
    @Published var namespaceKind: UUIDNamespaceChoice = .dns
    @Published var customNamespace = ""
    @Published var name = ""
    @Published private(set) var results: [UUIDValue] = []
    @Published var inspectedText = ""
    @Published var selectedIndex: Int?
    @Published private(set) var generation = 0
    @Published private(set) var namespaceIsInvalid = false
    private(set) var appliedCount = 10

    var countNeedsHint: Bool {
        guard let value = Int(countText), (1...UUIDGenerator.maximumCount).contains(value) else {
            return true
        }
        return false
    }

    func prepare() {
        guard results.isEmpty else { return }
        regenerate()
    }

    func discard() {
        version = .v4
        countText = "10"
        appliedCount = 10
        format = .lowercase
        namespaceKind = .dns
        customNamespace = ""
        name = ""
        results = []
        inspectedText = ""
        selectedIndex = nil
        namespaceIsInvalid = false
        generation &+= 1
    }

    func setCount(_ value: Int) {
        let clamped = min(UUIDGenerator.maximumCount, max(1, value))
        countText = String(clamped)
        guard clamped != appliedCount else { return }
        regenerate()
    }

    /// Keeps a half-typed count stable, then snaps an empty or too-large value back into range.
    func normalizeCount(restoreEmpty: Bool) {
        guard let raw = Int(countText.filter(\.isNumber)), raw > 0 else {
            if restoreEmpty {
                countText = String(appliedCount)
            }
            return
        }
        let clamped = min(raw, UUIDGenerator.maximumCount)
        let rendered = String(clamped)
        if countText != rendered {
            countText = rendered
        }
        guard clamped != appliedCount else { return }
        regenerate()
    }

    func regenerate(now: Date = .now) {
        let count: Int
        if version.allowsCount {
            guard let parsed = Int(countText), (1...UUIDGenerator.maximumCount).contains(parsed) else { return }
            count = parsed
        } else {
            count = 1
        }
        selectedIndex = nil
        if version.usesName {
            guard let namespace = resolvedNamespace() else {
                results = []
                namespaceIsInvalid = true
                appliedCount = count
                generation &+= 1
                return
            }
            namespaceIsInvalid = false
            results = UUIDGenerator.generate(
                version: version,
                count: count,
                namespace: namespace,
                name: name,
                now: now
            )
        } else {
            namespaceIsInvalid = false
            results = UUIDGenerator.generate(version: version, count: count, now: now)
        }
        appliedCount = count
        generation &+= 1
    }

    func selectResult(at index: Int) {
        guard results.indices.contains(index) else { return }
        selectedIndex = index
        inspectedText = results[index].formatted(format)
    }

    private func resolvedNamespace() -> [UInt8]? {
        let text = namespaceKind.predefined ?? customNamespace
        return UUIDGenerator.parse(text)?.bytes
    }
}

@MainActor
struct UUIDGeneratorWorkspace: View {
    @ObservedObject var draft: UUIDGeneratorDraft
    @State private var copiedID: String?
    @State private var hoveredIndex: Int?
    @State private var countEditToken = 0
    @State private var timeZoneRevision = 0
    @State private var mode: UUIDWorkspaceMode = .generate
    @FocusState private var countFocused: Bool
    let localization: PluginLocalization

    var body: some View {
        let inspection = UUIDGenerator.inspect(draft.inspectedText, timeZone: .current)
        let _ = timeZoneRevision
        VStack(spacing: 0) {
            modeBar
            Divider()
            switch mode {
            case .generate:
                generatePane
            case .inspect:
                inspectorPane(inspection)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { draft.prepare() }
        .onChange(of: draft.version) { _, newValue in
            if newValue.usesName, draft.name.isEmpty {
                draft.name = "example.com"
            }
            draft.regenerate()
        }
        .onChange(of: draft.name) { _, _ in
            guard draft.version.usesName else { return }
            draft.regenerate()
        }
        .onChange(of: draft.namespaceKind) { _, _ in
            guard draft.version.usesName else { return }
            draft.regenerate()
        }
        .onChange(of: draft.customNamespace) { _, _ in
            guard draft.version.usesName, draft.namespaceKind == .custom else { return }
            draft.regenerate()
        }
        .onChange(of: draft.countText) { _, newValue in
            let digits = String(newValue.filter(\.isNumber))
            if digits != newValue {
                draft.countText = digits
                return
            }
            countEditToken &+= 1
        }
        .onChange(of: countFocused) { _, focused in
            if !focused {
                draft.normalizeCount(restoreEmpty: true)
            }
        }
        .onChange(of: draft.format) { _, _ in
            guard let index = draft.selectedIndex else { return }
            draft.selectResult(at: index)
        }
        .onChange(of: draft.inspectedText) { _, newValue in
            let flattened = newValue
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\t", with: " ")
            if flattened != newValue {
                draft.inspectedText = flattened
                return
            }
            if let index = draft.selectedIndex, draft.results.indices.contains(index),
               UUIDGenerator.parse(newValue)?.bytes != draft.results[index].bytes {
                draft.selectedIndex = nil
            }
        }
        .onChange(of: draft.generation) { _, _ in
            copiedID = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            timeZoneRevision &+= 1
        }
        .task(id: countEditToken) {
            guard countEditToken > 0 else { return }
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            draft.normalizeCount(restoreEmpty: false)
        }
        .task(id: copiedID) {
            guard copiedID != nil else { return }
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            copiedID = nil
        }
    }

    private var modeBar: some View {
        HStack {
            Picker(localization.string("mode.title", defaultValue: "模式"), selection: $mode) {
                Text(localization.string("uuid.mode.generate", defaultValue: "生成")).tag(UUIDWorkspaceMode.generate)
                Text(localization.string("uuid.mode.inspect", defaultValue: "检查")).tag(UUIDWorkspaceMode.inspect)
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

    private var generatePane: some View {
        VStack(spacing: 0) {
            controls
            Divider()
            resultsColumn
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.controlCluster) {
            HStack(alignment: .center, spacing: PluginSettingsTheme.Spacing.rowContentControl) {
                versionPicker
                    .frame(maxWidth: 560)
                Spacer(minLength: PluginSettingsTheme.Spacing.rowContentControl)
                if draft.version.allowsCount {
                    countRow
                }
            }
            Text(versionDetail(draft.version))
                .font(PluginTypography.detail.font)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if draft.version.allowsCount, draft.countNeedsHint, !draft.countText.isEmpty {
                Text(localization.string("uuid.count.invalid", defaultValue: "请输入 1 到 100。"))
                    .font(PluginTypography.detail.font)
                    .foregroundStyle(.red)
            }
            if draft.version.usesName {
                nameFields
            }
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
        .animation(.snappy(duration: 0.18), value: draft.version)
    }

    private var versionPicker: some View {
        Picker(selection: $draft.version) {
            ForEach(UUIDGenerationVersion.allCases) { version in
                Text(version.chip)
                    .tag(version)
            }
        } label: {
            Text(localization.string("uuid.version", defaultValue: "UUID 版本"))
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .accessibilityLabel(localization.string("uuid.version", defaultValue: "UUID 版本"))
        .help(versionDetail(draft.version))
    }

    private var countRow: some View {
        HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            Text(localization.string("uuid.count", defaultValue: "数量"))
                .font(PluginTypography.body.font)
                .foregroundStyle(.secondary)
            TextField("", text: $draft.countText)
                .textFieldStyle(.roundedBorder)
                .font(PluginTypography.code.font)
                .multilineTextAlignment(.trailing)
                .frame(width: 56)
                .focused($countFocused)
                .autocorrectionDisabled()
                .accessibilityLabel(localization.string("uuid.count", defaultValue: "数量"))
            Stepper("", value: Binding(
                get: { draft.appliedCount },
                set: { draft.setCount($0) }
            ), in: 1...UUIDGenerator.maximumCount)
            .labelsHidden()
            .controlSize(.small)
            .accessibilityLabel(localization.string("uuid.count", defaultValue: "数量"))
        }
        .help(draft.countNeedsHint
            ? localization.string("uuid.count.invalid", defaultValue: "请输入 1 到 100。")
            : localization.string("uuid.count", defaultValue: "数量"))
    }

    private var nameFields: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.controlCluster) {
            HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                Text(localization.string("uuid.namespace", defaultValue: "命名空间"))
                    .font(PluginTypography.body.font)
                    .foregroundStyle(.secondary)
                Picker(selection: $draft.namespaceKind) {
                    ForEach(UUIDNamespaceChoice.allCases) { choice in
                        Text(namespaceTitle(choice)).tag(choice)
                    }
                } label: {
                    Text(localization.string("uuid.namespace", defaultValue: "命名空间"))
                }
                .pickerStyle(.menu)
                .controlSize(.small)
                .fixedSize()
                Text(localization.string("uuid.name", defaultValue: "名称"))
                    .font(PluginTypography.body.font)
                    .foregroundStyle(.secondary)
                styledField(text: $draft.name, prompt: "example.com", monospaced: true)
            }
            if draft.namespaceKind == .custom {
                HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                    styledField(
                        text: $draft.customNamespace,
                        prompt: localization.string("uuid.namespace.placeholder", defaultValue: "命名空间 UUID"),
                        monospaced: true
                    )
                }
                if draft.namespaceIsInvalid, !draft.customNamespace.isEmpty {
                    Text(localization.string("uuid.namespace.invalid", defaultValue: "命名空间需要是一个 UUID。"))
                        .font(PluginTypography.detail.font)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func inspectorPane(_ inspection: UUIDInspectOutcome) -> some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                styledField(
                    text: $draft.inspectedText,
                    prompt: localization.string("uuid.inspector.placeholder", defaultValue: "在此粘贴 UUID"),
                    monospaced: true
                )
                iconButton(
                    symbol: "doc.on.clipboard",
                    help: localization.string("uuid.paste", defaultValue: "粘贴"),
                    action: pasteIntoInspector
                )
                if !draft.inspectedText.isEmpty {
                    iconButton(
                        symbol: "xmark.circle.fill",
                        help: localization.string("uuid.clear", defaultValue: "清除"),
                        action: {
                            draft.inspectedText = ""
                            draft.selectedIndex = nil
                        }
                    )
                }
            }
            inspectorBody(inspection)
        }
        .padding(PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func inspectorBody(_ inspection: UUIDInspectOutcome) -> some View {
        switch inspection {
        case .empty:
            inspectorMessage(
                localization.string("uuid.inspector.empty", defaultValue: "粘贴一个 UUID 来查看详细信息。"),
                hint: localization.string(
                    "uuid.inspector.empty.hint",
                    defaultValue: "支持带连字符、无连字符、花括号和 urn:uuid:。"
                ),
                isError: false
            )
        case .invalid:
            inspectorMessage(
                localization.string("uuid.inspector.invalid", defaultValue: "无法识别这个 UUID。"),
                hint: localization.string(
                    "uuid.inspector.invalid.hint",
                    defaultValue: "支持带连字符、无连字符、花括号和 urn:uuid:。"
                ),
                isError: true
            )
        case .value(let value):
            let rows = inspectorRows(value)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        inspectorRow(row)
                        if index < rows.count - 1 {
                            Divider()
                        }
                    }
                }
            }
        }
    }

    private func inspectorMessage(_ title: String, hint: String, isError: Bool) -> some View {
        VStack(spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
            Text(title)
                .font(PluginTypography.body.font)
                .foregroundStyle(isError ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text(hint)
                .font(PluginTypography.detail.font)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
    }

    private var resultsColumn: some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
            resultsHeader
            if draft.namespaceIsInvalid {
                inspectorMessage(
                    localization.string(
                        "uuid.results.need-namespace",
                        defaultValue: "输入命名空间 UUID 后，才会生成版本 3 或 5。"
                    ),
                    hint: localization.string("uuid.namespace.invalid", defaultValue: "命名空间需要是一个 UUID。"),
                    isError: false
                )
            } else {
                resultsList
            }
        }
        .padding(PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
    }

    private var resultsHeader: some View {
        HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            Text(localization.string("uuid.results", defaultValue: "结果"))
                .font(PluginTypography.sectionTitle.font)
            Text(localization.format("uuid.results.count", defaultValue: "%d 个", draft.results.count))
                .font(PluginTypography.detail.font)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Spacer(minLength: 8)
            Picker(selection: $draft.format) {
                ForEach(UUIDTextStyle.allCases) { style in
                    Text(formatTitle(style)).tag(style)
                }
            } label: {
                Text(localization.string("uuid.format", defaultValue: "格式"))
            }
            .pickerStyle(.menu)
            .controlSize(.small)
            .fixedSize()
            .accessibilityLabel(localization.string("uuid.format", defaultValue: "格式"))
            Button(action: copyAll) {
                Label(
                    localization.string("uuid.copy.all", defaultValue: "复制全部"),
                    systemImage: copiedID == "all" ? "checkmark" : "doc.on.doc"
                )
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(draft.results.isEmpty)
            .fixedSize(horizontal: true, vertical: false)
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .help(copiedID == "all"
                ? localization.string("copied", defaultValue: "已复制")
                : localization.string("uuid.copy.all", defaultValue: "复制全部"))
            Button(action: { draft.regenerate() }) {
                Label(
                    localization.string("uuid.regenerate", defaultValue: "重新生成"),
                    systemImage: "arrow.clockwise"
                )
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize(horizontal: true, vertical: false)
            .keyboardShortcut("r", modifiers: .command)
            .help(localization.string("uuid.regenerate", defaultValue: "重新生成"))
        }
    }

    private var resultsList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(Array(draft.results.enumerated()), id: \.offset) { index, value in
                        resultRow(index: index, value: value)
                            .id(index)
                    }
                }
                .padding(.vertical, 2)
            }
            .onChange(of: draft.generation) { _, _ in
                guard !draft.results.isEmpty else { return }
                proxy.scrollTo(0, anchor: .top)
            }
        }
    }

    private func resultRow(index: Int, value: UUIDValue) -> some View {
        let text = value.formatted(draft.format)
        let copied = copiedID == "result-\(index)"
        let selected = draft.selectedIndex == index
        let shortcut = shortcutCharacter(index)
        return Button {
            copyResult(text, id: "result-\(index)", index: index)
        } label: {
            HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                Text(text)
                    .font(PluginTypography.code.font)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let shortcut, hoveredIndex == index || selected {
                    shortcutBadge(shortcut)
                }
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(copied ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                    .frame(width: 16, height: 16)
                    .contentTransition(.symbolEffect(.replace))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                selected
                    ? PluginSettingsTheme.Palette.sidebarSelectionBackground
                    : (hoveredIndex == index
                        ? PluginSettingsTheme.Palette.sidebarHoverBackground
                        : PluginSettingsTheme.Palette.recessedControlBackground),
                in: RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control)
            )
            .overlay {
                RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control)
                    .strokeBorder(
                        selected ? Color.accentColor.opacity(0.45) : PluginSettingsTheme.Palette.cardBorder,
                        lineWidth: PluginSettingsTheme.Stroke.hairline
                    )
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredIndex = hovering ? index : (hoveredIndex == index ? nil : hoveredIndex)
        }
        .modifier(UUIDCommandShortcut(key: shortcut.map { KeyEquivalent($0) }))
        .help(copied
            ? localization.string("copied", defaultValue: "已复制")
            : localization.format("uuid.copy.row", defaultValue: "复制第 %d 个", index + 1))
        .accessibilityLabel(localization.format("uuid.copy.row", defaultValue: "复制第 %d 个", index + 1))
    }

    private func inspectorRow(_ row: UUIDInspectorRow) -> some View {
        let copied = copiedID == row.id
        return HStack(alignment: .firstTextBaseline, spacing: PluginSettingsTheme.Spacing.controlCluster) {
            Text(row.title)
                .font(PluginTypography.detail.font)
                .foregroundStyle(.secondary)
                .frame(width: 112, alignment: .leading)
                .lineLimit(2)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.value)
                    .font(row.monospaced ? PluginTypography.code.font : PluginTypography.body.font)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail = row.detail {
                    Text(detail)
                        .font(PluginTypography.caption.font)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if row.copies {
                Button {
                    JWTClipboard.copy(row.value)
                    copiedID = row.id
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .frame(width: 16, height: 16)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .foregroundStyle(copied ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                .help(copied
                    ? localization.string("copied", defaultValue: "已复制")
                    : localization.string("uuid.copy", defaultValue: "复制"))
                .accessibilityLabel(copied
                    ? localization.string("copied", defaultValue: "已复制")
                    : localization.string("uuid.copy", defaultValue: "复制"))
            }
        }
        .padding(.vertical, 6)
    }

    private func styledField(text: Binding<String>, prompt: String, monospaced: Bool) -> some View {
        TextField(
            "",
            text: text,
            prompt: Text(prompt)
                .font(monospaced ? PluginTypography.code.font : PluginTypography.body.font)
                .foregroundStyle(.tertiary)
        )
        .textFieldStyle(.plain)
        .font(monospaced ? PluginTypography.code.font : PluginTypography.body.font)
        .autocorrectionDisabled()
        .accessibilityLabel(prompt)
        .modifier(UUIDFieldChrome())
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func iconButton(symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 16, height: 16)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    private func shortcutBadge(_ shortcut: Character) -> some View {
        Text(verbatim: "⌘\(shortcut)")
            .font(PluginTypography.caption.font)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                PluginSettingsTheme.Palette.keycapBackground,
                in: RoundedRectangle(cornerRadius: 4)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(PluginSettingsTheme.Palette.cardBorder, lineWidth: PluginSettingsTheme.Stroke.hairline)
            }
            .accessibilityHidden(true)
    }

    private func inspectorRows(_ inspection: UUIDInspection) -> [UUIDInspectorRow] {
        var rows = [
            UUIDInspectorRow(
                id: "version",
                title: localization.string("uuid.field.version", defaultValue: "版本"),
                value: identityTitle(inspection.identity),
                detail: nil,
                monospaced: false,
                copies: false
            ),
        ]
        if let variant = inspection.variant {
            rows.append(UUIDInspectorRow(
                id: "variant",
                title: localization.string("uuid.field.variant", defaultValue: "变体"),
                value: variantTitle(variant),
                detail: nil,
                monospaced: false,
                copies: false
            ))
        }
        if let localTime = inspection.localTime {
            rows.append(UUIDInspectorRow(
                id: "local",
                title: localization.string("uuid.field.local", defaultValue: "本地时间"),
                value: localTime,
                detail: nil,
                monospaced: true,
                copies: true
            ))
        }
        if let utcTime = inspection.utcTime {
            rows.append(UUIDInspectorRow(
                id: "utc",
                title: localization.string("uuid.field.utc", defaultValue: "标准时间（UTC）"),
                value: utcTime,
                detail: nil,
                monospaced: true,
                copies: true
            ))
        }
        if let unixMilliseconds = inspection.unixMilliseconds {
            rows.append(UUIDInspectorRow(
                id: "unix",
                title: localization.string("uuid.field.unix", defaultValue: "Unix 毫秒"),
                value: unixMilliseconds,
                detail: nil,
                monospaced: true,
                copies: true
            ))
        }
        if let clockSequence = inspection.clockSequence {
            rows.append(UUIDInspectorRow(
                id: "clock",
                title: localization.string("uuid.field.clock", defaultValue: "时钟序列"),
                value: clockSequence,
                detail: nil,
                monospaced: true,
                copies: true
            ))
        }
        if let node = inspection.node {
            let detail: String?
            if let nodeIsRandom = inspection.nodeIsRandom {
                detail = nodeIsRandom
                    ? localization.string("uuid.node.random", defaultValue: "随机节点")
                    : localization.string("uuid.node.unicast", defaultValue: "单播地址")
            } else {
                detail = nil
            }
            rows.append(UUIDInspectorRow(
                id: "node",
                title: localization.string("uuid.field.node", defaultValue: "节点"),
                value: node,
                detail: detail,
                monospaced: true,
                copies: true
            ))
        }
        rows.append(UUIDInspectorRow(
            id: "canonical",
            title: localization.string("uuid.field.canonical", defaultValue: "标准形式"),
            value: inspection.value.formatted(.lowercase),
            detail: nil,
            monospaced: true,
            copies: true
        ))
        rows.append(UUIDInspectorRow(
            id: "urn",
            title: "URN",
            value: inspection.value.formatted(.urn),
            detail: nil,
            monospaced: true,
            copies: true
        ))
        return rows
    }

    private func versionDetail(_ version: UUIDGenerationVersion) -> String {
        switch version {
        case .nilUUID:
            return localization.string("uuid.version.nil.detail", defaultValue: "全零 UUID，用来表示没有值。")
        case .maxUUID:
            return localization.string("uuid.version.max.detail", defaultValue: "全 F UUID，排序时排在最后。")
        case .v1:
            return localization.string("uuid.version.v1.detail", defaultValue: "包含时间和随机节点，同一批结果依次递增。")
        case .v3:
            return localization.string("uuid.version.v3.detail", defaultValue: "由命名空间和名称用 MD5 算出，相同输入结果相同。")
        case .v4:
            return localization.string("uuid.version.v4.detail", defaultValue: "随机 UUID，适合大多数标识符。")
        case .v5:
            return localization.string("uuid.version.v5.detail", defaultValue: "由命名空间和名称用 SHA-1 算出，相同输入结果相同。")
        case .v6:
            return localization.string("uuid.version.v6.detail", defaultValue: "和版本 1 相同的时间，并按时间排序。")
        case .v7:
            return localization.string("uuid.version.v7.detail", defaultValue: "以毫秒 Unix 时间开头，数据库里按时间排序。")
        }
    }

    private func identityTitle(_ identity: UUIDIdentity) -> String {
        switch identity {
        case .nilUUID:
            return localization.string("uuid.kind.nil", defaultValue: "NIL（全零）")
        case .maxUUID:
            return localization.string("uuid.kind.max", defaultValue: "MAX（全 F）")
        case .version(1):
            return localization.string("uuid.kind.1", defaultValue: "UUID v1（时间）")
        case .version(2):
            return localization.string("uuid.kind.2", defaultValue: "UUID v2（DCE）")
        case .version(3):
            return localization.string("uuid.kind.3", defaultValue: "UUID v3（MD5 名称）")
        case .version(4):
            return localization.string("uuid.kind.4", defaultValue: "UUID v4（随机）")
        case .version(5):
            return localization.string("uuid.kind.5", defaultValue: "UUID v5（SHA-1 名称）")
        case .version(6):
            return localization.string("uuid.kind.6", defaultValue: "UUID v6（可排序时间）")
        case .version(7):
            return localization.string("uuid.kind.7", defaultValue: "UUID v7（Unix 时间）")
        case .version(8):
            return localization.string("uuid.kind.8", defaultValue: "UUID v8（自定义）")
        case .version(let version):
            return localization.format("uuid.kind.unknown", defaultValue: "版本 %d", version)
        }
    }

    private func variantTitle(_ variant: UUIDVariant) -> String {
        switch variant {
        case .rfc4122:
            return "RFC 4122"
        case .ncs:
            return "NCS"
        case .microsoft:
            return "Microsoft"
        case .reserved:
            return localization.string("uuid.variant.reserved", defaultValue: "保留")
        }
    }

    private func formatTitle(_ style: UUIDTextStyle) -> String {
        switch style {
        case .lowercase:
            return localization.string("uuid.format.lower", defaultValue: "小写")
        case .uppercase:
            return localization.string("uuid.format.upper", defaultValue: "大写")
        case .compact:
            return localization.string("uuid.format.compact", defaultValue: "无连字符")
        case .braces:
            return localization.string("uuid.format.braces", defaultValue: "花括号")
        case .urn:
            return "URN"
        }
    }

    private func namespaceTitle(_ choice: UUIDNamespaceChoice) -> String {
        if choice == .custom {
            return localization.string("uuid.namespace.custom", defaultValue: "自定义")
        }
        return choice.symbol
    }

    private func shortcutCharacter(_ index: Int) -> Character? {
        switch index {
        case 0...8: return Character("\(index + 1)")
        case 9: return "0"
        default: return nil
        }
    }

    private func copyResult(_ text: String, id: String, index: Int) {
        JWTClipboard.copy(text)
        copiedID = id
        draft.selectResult(at: index)
    }

    private func copyAll() {
        let text = draft.results.map { $0.formatted(draft.format) }.joined(separator: "\n")
        guard !text.isEmpty else { return }
        JWTClipboard.copy(text)
        copiedID = "all"
    }

    private func pasteIntoInspector() {
        let text = NSPasteboard.general.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else { return }
        draft.inspectedText = String(text.prefix(8_192))
        draft.selectedIndex = nil
    }
}

private struct UUIDInspectorRow: Identifiable {
    let id: String
    let title: String
    let value: String
    let detail: String?
    let monospaced: Bool
    let copies: Bool
}

private struct UUIDFieldChrome: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, PluginSettingsTheme.Spacing.rowVertical)
            .padding(.vertical, 6)
            .background(
                PluginSettingsTheme.Palette.fieldBackground,
                in: RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control)
            )
            .overlay {
                RoundedRectangle(cornerRadius: PluginSettingsTheme.Radius.control)
                    .strokeBorder(
                        PluginSettingsTheme.Palette.cardBorder,
                        lineWidth: PluginSettingsTheme.Stroke.hairline
                    )
            }
    }
}

private struct UUIDCommandShortcut: ViewModifier {
    let key: KeyEquivalent?

    func body(content: Content) -> some View {
        if let key {
            content.keyboardShortcut(key, modifiers: .command)
        } else {
            content
        }
    }
}
