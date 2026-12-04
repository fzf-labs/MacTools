import Charts
import MacToolsPluginKit
import SwiftUI

struct ContainerIndicatorContainerDetails: View {
    let container: ContainerInstance
    let history: [ContainerPerformance]
    let retainedDataWarning: String?
    let localization: PluginLocalization

    @Environment(\.locale) private var locale

    var body: some View {
        if container.isRunning {
            liveSection(container)
        }
        overviewSection(container)
        resourcesSection(container)
        runtimeSection(container)
        networkSection(container)
        processSection(container)
    }

    private func overviewSection(_ container: ContainerInstance) -> some View {
        Section {
            field(
                localization.string("detail.field.containerID", defaultValue: "容器 ID"),
                container.id
            )
            field(
                localization.string("detail.field.imageDigest", defaultValue: "镜像摘要"),
                container.configuration.imageDigest.isEmpty
                    ? none
                    : container.configuration.imageDigest
            )
            field(
                localization.string("detail.field.createdAt", defaultValue: "创建时间"),
                formattedDate(container.configuration.createdAt)
            )
        } header: {
            PluginWorkspaceSectionHeader(localization.string("detail.section.overview", defaultValue: "概览"))
        }
    }

    private func resourcesSection(_ container: ContainerInstance) -> some View {
        Section {
            field(
                localization.string("detail.field.cpu", defaultValue: "CPU"),
                container.cpus > 0
                    ? localization.format("detail.value.coresFormat", defaultValue: "%d 核", container.cpus)
                    : none
            )
            field(
                localization.string("detail.field.memory", defaultValue: "内存"),
                container.memoryBytes > 0
                    ? ContainerIndicatorFormatting.bytes(container.memoryBytes)
                    : none
            )
            field(
                localization.string("detail.field.storageQuota", defaultValue: "存储配额"),
                container.configuration.storageQuotaBytes.map(ContainerIndicatorFormatting.bytes)
                    ?? localization.string("detail.value.notSet", defaultValue: "未设置")
            )
            field(
                localization.string("detail.field.imageSize", defaultValue: "镜像大小"),
                container.imageStorageBytes.map(ContainerIndicatorFormatting.bytes) ?? none
            )
        } header: {
            PluginWorkspaceSectionHeader(localization.string("detail.section.resources", defaultValue: "资源"))
        }
    }

    private func runtimeSection(_ container: ContainerInstance) -> some View {
        let configuration = container.configuration
        return Section {
            field(
                localization.string("detail.field.platform", defaultValue: "平台"),
                configuration.platform.isEmpty ? none : configuration.platform
            )
            field(
                localization.string("detail.field.runtime", defaultValue: "运行时"),
                configuration.runtimeHandler.isEmpty ? none : configuration.runtimeHandler
            )
            field(
                localization.string("detail.field.readOnly", defaultValue: "只读"),
                boolean(configuration.readOnly)
            )
            field(
                localization.string("detail.field.rosetta", defaultValue: "Rosetta"),
                boolean(configuration.rosetta)
            )
            field(
                localization.string("detail.field.ssh", defaultValue: "SSH"),
                boolean(configuration.ssh)
            )
        } header: {
            PluginWorkspaceSectionHeader(localization.string("detail.section.runtime", defaultValue: "运行时"))
        }
    }

    private func networkSection(_ container: ContainerInstance) -> some View {
        let configuration = container.configuration
        return Section {
            field(
                localization.string("detail.field.network", defaultValue: "网络"),
                configuration.networks.isEmpty ? none : configuration.networks.joined(separator: ", ")
            )
            field(
                localization.string("detail.field.hostname", defaultValue: "主机名"),
                configuration.hostname.isEmpty ? none : configuration.hostname
            )
            field(
                localization.string("detail.field.ports", defaultValue: "端口"),
                configuration.ports.isEmpty ? none : configuration.ports.joined(separator: "\n")
            )
            field(
                localization.string("detail.field.dnsDomain", defaultValue: "DNS 域"),
                configuration.dnsDomain.isEmpty ? none : configuration.dnsDomain
            )
            field(
                localization.string("detail.field.dnsServers", defaultValue: "DNS 服务器"),
                configuration.dnsServers.isEmpty ? none : configuration.dnsServers.joined(separator: ", ")
            )
        } header: {
            PluginWorkspaceSectionHeader(localization.string("detail.section.network", defaultValue: "网络"))
        }
    }

    private func processSection(_ container: ContainerInstance) -> some View {
        let configuration = container.configuration
        return Section {
            field(
                localization.string("detail.field.command", defaultValue: "命令"),
                configuration.command.isEmpty ? none : configuration.command
            )
            field(
                localization.string("detail.field.workdir", defaultValue: "工作目录"),
                configuration.workingDirectory.isEmpty ? none : configuration.workingDirectory
            )
            field(
                localization.string("detail.field.user", defaultValue: "用户"),
                configuration.user.isEmpty ? none : configuration.user
            )
            field(
                localization.string("detail.field.environment", defaultValue: "环境变量"),
                configuration.environmentKeys.isEmpty
                    ? none
                    : localization.format(
                        "detail.value.environmentCountFormat",
                        defaultValue: "%d 项（值已隐藏）",
                        configuration.environmentKeys.count
                    )
            )
            if !configuration.environmentKeys.isEmpty {
                field(
                    localization.string("detail.field.environmentKeys", defaultValue: "变量名"),
                    configuration.environmentKeys.joined(separator: "\n")
                )
            }
        } header: {
            PluginWorkspaceSectionHeader(localization.string("detail.section.process", defaultValue: "进程"))
        }
    }

    private func liveSection(_ container: ContainerInstance) -> some View {
        Section {
            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.sectionHeaderContent) {
                if let failure = retainedDataWarning {
                    staleBanner(
                        failure: failure,
                        sampledAt: container.performance?.sampledAt
                    )
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 8)], spacing: 8) {
                    ContainerIndicatorLiveMetricCard(
                        title: localization.string("detail.field.cpu", defaultValue: "CPU"),
                        value: container.performance?.cpuPercent
                            .map(ContainerIndicatorFormatting.percent) ?? placeholder,
                        points: ContainerIndicatorMetricSeries.cpu(history),
                        color: Color(nsColor: .systemBlue),
                        locale: locale,
                        collectingText: localization.string(
                            "detail.live.collecting",
                            defaultValue: "采集中…"
                        ),
                        format: ContainerIndicatorFormatting.percent
                    )
                    ContainerIndicatorLiveMetricCard(
                        title: localization.string("detail.field.memory", defaultValue: "内存"),
                        value: memoryUsage(container.performance),
                        points: ContainerIndicatorMetricSeries.memoryMegabytes(history),
                        color: Color(nsColor: .systemPurple),
                        locale: locale,
                        collectingText: localization.string(
                            "detail.live.collecting",
                            defaultValue: "采集中…"
                        ),
                        format: { ContainerIndicatorFormatting.bytes(Int($0 * 1_048_576)) }
                    )
                    ContainerIndicatorLiveMetricCard(
                        title: localization.string("detail.field.disk", defaultValue: "磁盘"),
                        value: diskUsage(container.performance),
                        points: ContainerIndicatorMetricSeries.diskKilobytesPerSecond(history),
                        color: Color(nsColor: .systemOrange),
                        locale: locale,
                        collectingText: localization.string(
                            "detail.live.collecting",
                            defaultValue: "采集中…"
                        ),
                        format: { ContainerIndicatorFormatting.rate($0 * 1024) }
                    )
                }
            }
            .padding(.vertical, 2)
        } header: {
            PluginWorkspaceSectionHeader(localization.string("detail.section.live", defaultValue: "实时"))
        }
    }

    /// A failed stats read keeps the last numbers and chart visible, so the
    /// window has to say that they are retained rather than live.
    private func staleBanner(failure: String, sampledAt: Date?) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color(nsColor: .systemOrange))
            VStack(alignment: .leading, spacing: 2) {
                Text(localization.string("detail.live.stale", defaultValue: "数据已过期"))
                    .font(PluginTypography.caption.font.weight(.semibold))
                Text(failure)
                    .font(PluginTypography.caption.font)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let sampledAt {
                    Text(
                        localization.format(
                            "detail.live.lastSampleFormat",
                            defaultValue: "最后采样 %@",
                            formattedTime(sampledAt)
                        )
                    )
                    .font(PluginTypography.caption.font)
                    .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(nsColor: .systemOrange).opacity(0.12))
        )
    }

    // MARK: Rows

    private func field(_ label: String, _ value: String) -> some View {
        LabeledContent(label) {
            Text(value)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }

    // MARK: Values

    private var none: String {
        localization.string("detail.value.none", defaultValue: "无")
    }

    private var placeholder: String {
        "—"
    }

    private func boolean(_ value: Bool) -> String {
        value
            ? localization.string("detail.value.yes", defaultValue: "是")
            : localization.string("detail.value.no", defaultValue: "否")
    }

    private func formattedDate(_ date: Date?) -> String {
        guard let date else { return none }
        return date.formatted(
            Date.FormatStyle(date: .abbreviated, time: .shortened)
                .locale(locale)
        )
    }

    private func formattedTime(_ date: Date) -> String {
        date.formatted(
            Date.FormatStyle(date: .omitted, time: .standard)
                .locale(locale)
        )
    }

    private func memoryUsage(_ performance: ContainerPerformance?) -> String {
        guard let performance, let usage = performance.memoryBytes else {
            return placeholder
        }
        let used = ContainerIndicatorFormatting.bytes(usage)
        guard let limit = performance.memoryLimitBytes, limit > 0 else {
            return used
        }
        return localization.format(
            "detail.value.memoryUsageFormat",
            defaultValue: "%1$@ / %2$@",
            used,
            ContainerIndicatorFormatting.bytes(limit)
        )
    }

    private func diskUsage(_ performance: ContainerPerformance?) -> String {
        guard let performance,
              let read = performance.diskReadBytesPerSecond,
              let write = performance.diskWriteBytesPerSecond else {
            return placeholder
        }
        return localization.format(
            "detail.value.diskUsageFormat",
            defaultValue: "读 %1$@ · 写 %2$@",
            ContainerIndicatorFormatting.rate(read),
            ContainerIndicatorFormatting.rate(write)
        )
    }
}

// MARK: - Live metric card

/// One live metric: the latest reading next to a sparkline of the retained
/// samples. The axes stay hidden because the value above carries the number
/// and the shape carries the trend. Hovering a chart replaces the reading with
/// the hovered sample's time and value.
private struct ContainerIndicatorLiveMetricCard: View {
    let title: String
    let value: String
    let points: [ContainerIndicatorMetricPoint]
    let color: Color
    let locale: Locale
    let collectingText: String
    let format: (Double) -> String

    @State private var hoveredIndex: Int?

    private var hoveredPoint: ContainerIndicatorMetricPoint? {
        guard let hoveredIndex, points.indices.contains(hoveredIndex) else {
            return nil
        }
        return points[hoveredIndex]
    }

    private var displayValue: String {
        guard let hoveredPoint else { return value }
        let time = hoveredPoint.timestamp.formatted(
            Date.FormatStyle(date: .omitted, time: .standard).locale(locale)
        )
        return "\(time) · \(format(hoveredPoint.value))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(PluginTypography.caption.font)
                .foregroundStyle(.secondary)
            Text(displayValue)
                .font(PluginTypography.value.font)
                .lineLimit(2, reservesSpace: true)
                .monospacedDigit()
            chart
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .pluginSettingsCardBackground(.recessed)
    }

    @ViewBuilder
    private var chart: some View {
        if points.count >= 2 {
            Chart {
                ForEach(points) { point in
                    AreaMark(
                        x: .value("Sample", point.index),
                        y: .value("Value", point.value)
                    )
                    .foregroundStyle(color.opacity(0.15))
                    LineMark(
                        x: .value("Sample", point.index),
                        y: .value("Value", point.value)
                    )
                    .foregroundStyle(color)
                    .interpolationMethod(.monotone)
                }
                if let hoveredPoint {
                    RuleMark(x: .value("Sample", hoveredPoint.index))
                        .foregroundStyle(color.opacity(0.35))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
                    PointMark(
                        x: .value("Sample", hoveredPoint.index),
                        y: .value("Value", hoveredPoint.value)
                    )
                    .foregroundStyle(color)
                    .symbolSize(28)
                }
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            // Zero-anchored areas turn a nearly constant series into a solid
            // block; the padded range keeps the line's shape visible.
            .chartYScale(domain: .automatic(includesZero: false))
            .frame(height: 46)
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            updateHover(phase, proxy: proxy, geometry: geometry)
                        }
                }
            }
        } else {
            RoundedRectangle(cornerRadius: 5)
                .fill(color.opacity(0.08))
                .frame(height: 46)
                .overlay {
                    Text(collectingText)
                        .font(PluginTypography.caption.font)
                        .foregroundStyle(.tertiary)
                }
        }
    }

    private func updateHover(
        _ phase: HoverPhase,
        proxy: ChartProxy,
        geometry: GeometryProxy
    ) {
        switch phase {
        case .active(let location):
            guard let plotFrame = proxy.plotFrame else {
                hoveredIndex = nil
                return
            }
            let frame = geometry[plotFrame]
            guard frame.contains(location) else {
                hoveredIndex = nil
                return
            }
            let sample: Double? = proxy.value(atX: location.x - frame.origin.x)
            guard let sample else { return }
            hoveredIndex = min(max(Int(sample.rounded()), 0), points.count - 1)
        case .ended:
            hoveredIndex = nil
        @unknown default:
            hoveredIndex = nil
        }
    }
}
