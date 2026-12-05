import MacToolsPluginKit
import SwiftUI

struct ContainerIndicatorWorkspaceView: View {
    let controller: ContainerIndicatorController
    let localization: PluginLocalization
    let openSettings: () -> Void

    @Environment(\.pluginComponentTheme) private var theme
    @State private var selection: ContainerTerminalTarget?
    @State private var confirmsServiceStop = false

    var body: some View {
        PluginObservedContent(controller) { state in
            let snapshot = state.snapshot
            let targets = snapshot.containers.map { ContainerTerminalTarget.container(id: $0.id) }
                + snapshot.machines.map { ContainerTerminalTarget.machine(id: $0.id) }
            VStack(spacing: 0) {
                toolbar(state)
                Divider()
                HSplitView {
                    sidebar(snapshot)
                        .frame(minWidth: 165, idealWidth: 205, maxWidth: 240)
                    VStack(spacing: 0) {
                        warnings(state)
                        detail(state)
                            .id(selection)
                    }
                    .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .task(id: targets) {
                // Wait for the native list to finish reconciling its rows before selecting one.
                await Task.yield()
                guard !Task.isCancelled else { return }
                if let selection, targets.contains(selection) { return }
                selection = targets.first
            }
            .alert(
                text("workspace.service.stopConfirmation", "停止容器服务？"),
                isPresented: $confirmsServiceStop
            ) {
                Button(role: .cancel) {} label: { Text(text("workspace.cancel", "取消")) }
                Button(text("workspace.service.stop", "停止服务"), role: .destructive) {
                    if state.snapshot.status == .running {
                        state.setServiceRunning(false)
                    }
                }
            } message: {
                Text(text("workspace.service.stopMessage", "这可能会中断正在运行的容器和虚拟机。"))
            }
        }
    }

    private func toolbar(_ state: ContainerIndicatorController) -> some View {
        HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            Image(systemName: "circle.fill")
                .font(PluginTypography.caption.font)
                .foregroundStyle(state.snapshot.status == .running ? theme.status.success : theme.text.tertiary)
                .accessibilityHidden(true)
            Text(state.isCommandAvailable ? state.statusText : text("panel.detail.service", "容器服务"))
                .font(PluginTypography.body.font)
                .lineLimit(1)
            Spacer()

            if state.isPerformingAction {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel(text("workspace.working", "正在执行操作"))
            }

            if state.isCommandAvailable {
                switch state.snapshot.status {
                case .running:
                    Button { confirmsServiceStop = true } label: {
                        Label(text("workspace.service.stop", "停止服务"), systemImage: "stop.fill")
                    }
                    .buttonStyle(.bordered)
                    .disabled(state.isPerformingAction)
                case .stopped, .unregistered:
                    Button { state.setServiceRunning(true) } label: {
                        Label(text("workspace.service.start", "启动服务"), systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(state.isPerformingAction)
                case .unknown:
                    EmptyView()
                }
                Divider().frame(height: 18)
            }

            toolbarButton(text("workspace.refresh", "刷新"), systemImage: "arrow.clockwise") {
                state.refreshNow()
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(state.isChecking || state.isPerformingAction)

            toolbarButton(text("workspace.settings", "设置"), systemImage: "gearshape", action: openSettings)
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
        .background(.bar)
    }

    private func toolbarButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .labelStyle(.iconOnly)
        }
        .buttonStyle(.bordered)
        .help(title)
    }

    private func sidebar(_ snapshot: ContainerSnapshot) -> some View {
        List(selection: $selection) {
            Section(text("panel.detail.containers", "容器")) {
                ForEach(snapshot.containers) { container in
                    sidebarRow(container.name, systemImage: "shippingbox", isRunning: container.isRunning,
                               target: .container(id: container.id))
                }
            }
            Section(text("panel.detail.machines", "虚拟机")) {
                ForEach(snapshot.machines) { machine in
                    sidebarRow(machine.name, systemImage: "desktopcomputer", isRunning: machine.isRunning,
                               target: .machine(id: machine.id))
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func sidebarRow(
        _ name: String, systemImage: String, isRunning: Bool, target: ContainerTerminalTarget
    ) -> some View {
        let selectionText = Color(nsColor: .alternateSelectedControlTextColor)
        let isSelected = selection == target
        return HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            PluginWorkspaceNavigationLabel(name, systemImage: systemImage)
                .foregroundStyle(isSelected ? selectionText : .primary)
            Spacer(minLength: 0)
            Image(systemName: isRunning ? "circle.fill" : "circle")
                .font(PluginTypography.caption.font)
                .foregroundStyle(isSelected ? selectionText : (isRunning ? theme.status.success : theme.text.tertiary))
                .accessibilityLabel(statusText(isRunning))
        }
        .accessibilityElement(children: .combine)
        .tag(target)
    }

    @ViewBuilder
    private func detail(_ state: ContainerIndicatorController) -> some View {
        if case let .container(id) = selection,
           let container = state.snapshot.containers.first(where: { $0.id == id }) {
            instanceDetail(container.name, image: container.image, isRunning: container.isRunning) {
                instanceActions(state, target: .container(id: id), isRunning: container.isRunning,
                                listIsCurrent: state.snapshot.containersFailure == nil)
            } content: {
                ContainerIndicatorContainerDetails(
                    container: container,
                    history: state.performanceHistory[id] ?? [],
                    retainedDataWarning: state.retainedDataWarning,
                    localization: localization
                )
            }
        } else if case let .machine(id) = selection,
                  let machine = state.snapshot.machines.first(where: { $0.id == id }) {
            instanceDetail(machine.name, image: machine.image, isRunning: machine.isRunning) {
                instanceActions(state, target: .machine(id: id), isRunning: machine.isRunning,
                                listIsCurrent: state.snapshot.machinesFailure == nil)
            } content: {
                Section {
                    field(text("workspace.machine.id", "虚拟机 ID"), machine.id)
                } header: {
                    PluginWorkspaceSectionHeader(text("detail.section.overview", "概览"))
                }
                Section {
                    let cores = machine.cpus > 0
                        ? localization.format("detail.value.coresFormat", defaultValue: "%d 核", machine.cpus) : "—"
                    field(text("detail.field.cpu", "CPU"), cores)
                    field(text("detail.field.memory", "内存"), resourceSize(machine.memoryBytes))
                    field(text("detail.field.disk", "磁盘"), resourceSize(machine.diskSizeBytes))
                } header: {
                    PluginWorkspaceSectionHeader(text("detail.section.resources", "资源"))
                }
            }
        } else {
            emptyDetail(state)
        }
    }

    private func instanceDetail<Actions: View, Content: View>(
        _ name: String, image: String, isRunning: Bool,
        @ViewBuilder actions: () -> Actions, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(spacing: 0) {
            instanceHeader(name, image: image, isRunning: isRunning, actions: actions)
            Divider()
            Form(content: content)
                .formStyle(.grouped)
        }
    }

    private func instanceHeader<Actions: View>(
        _ name: String, image: String, isRunning: Bool, @ViewBuilder actions: () -> Actions
    ) -> some View {
        VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
            HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
                Text(name)
                    .font(PluginSettingsTheme.Typography.pageTitle)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(name)
                    .accessibilityAddTraits(.isHeader)
                Text(statusText(isRunning))
                    .font(PluginSettingsTheme.Typography.statusBadge)
                    .foregroundStyle(isRunning ? theme.status.success : theme.text.secondary)
                    .fixedSize()
                Spacer(minLength: 0)
                actions()
            }
            if !image.isEmpty {
                Text(image)
                    .font(PluginSettingsTheme.Typography.rowDescription)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.pagePadding)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
    }

    private func instanceActions(
        _ state: ContainerIndicatorController, target: ContainerTerminalTarget, isRunning: Bool, listIsCurrent: Bool
    ) -> some View {
        HStack(spacing: PluginSettingsTheme.Spacing.controlCluster) {
            if isRunning {
                Button { state.openTerminal(target: target) } label: {
                    Label(text("panel.action.terminal", "打开终端"), systemImage: "terminal")
                }
                Button { changeInstance(state, target: target, action: .restart) } label: {
                    Label(text("panel.action.restart", "重启"), systemImage: "arrow.clockwise")
                }
                Button { changeInstance(state, target: target, action: .stop) } label: {
                    Label(text("container.panel.action.stop", "停止"), systemImage: "stop.fill")
                }
            } else {
                Button { changeInstance(state, target: target, action: .start) } label: {
                    Label(text("panel.action.start", "启动"), systemImage: "play.fill")
                }
            }
        }
        .buttonStyle(.bordered)
        .fixedSize()
        .disabled(!state.isCommandAvailable || state.snapshot.status != .running || state.isPerformingAction || !listIsCurrent)
    }

    private enum InstanceAction { case start, stop, restart }

    private func changeInstance(_ state: ContainerIndicatorController, target: ContainerTerminalTarget, action: InstanceAction) {
        switch (target, action) {
        case let (.container(id), .start): state.startContainer(id: id)
        case let (.container(id), .stop): state.stopContainer(id: id)
        case let (.container(id), .restart): state.restartContainer(id: id)
        case let (.machine(id), .start): state.startMachine(id: id)
        case let (.machine(id), .stop): state.stopMachine(id: id)
        case let (.machine(id), .restart): state.restartMachine(id: id)
        }
    }

    @ViewBuilder
    private func warnings(_ state: ContainerIndicatorController) -> some View {
        let messages = [state.lastErrorMessage, state.snapshot.containersFailure, state.snapshot.machinesFailure]
            .compactMap { $0 }
        if !messages.isEmpty {
            VStack(alignment: .leading, spacing: PluginSettingsTheme.Spacing.rowTitleDescription) {
                ForEach(messages.indices, id: \.self) { index in
                    Label(messages[index], systemImage: "exclamationmark.triangle")
                        .font(PluginSettingsTheme.Typography.rowDescription)
                        .foregroundStyle(theme.status.warning)
                        .textSelection(.enabled)
                }
            }
            .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
            .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
            .frame(maxWidth: .infinity, alignment: .leading)
            Divider()
        }
    }

    @ViewBuilder
    private func emptyDetail(_ state: ContainerIndicatorController) -> some View {
        if !state.isCommandAvailable {
            ContentUnavailableView {
                Label(state.statusText, systemImage: "shippingbox")
            } description: {
                Text(text("workspace.install.hint", "安装 Apple 的命令行工具后，在此窗口中刷新。"))
            } actions: {
                Link(
                    text("workspace.install.link", "安装指南"),
                    destination: URL(string: "https://github.com/apple/container#initial-install")!
                )
            }
        } else if state.snapshot.updatedAt == nil && state.lastErrorMessage == nil {
            ProgressView(state.statusText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if state.snapshot.status == .stopped || state.snapshot.status == .unregistered {
            ContentUnavailableView(text("panel.detail.serviceNotStarted", "服务未启动"), systemImage: "stop.circle")
        } else if state.snapshot.status != .running || state.snapshot.containersFailure != nil || state.snapshot.machinesFailure != nil {
            ContentUnavailableView(text("workspace.dataUnavailable", "无法读取容器数据"), systemImage: "exclamationmark.circle")
        } else if state.snapshot.containers.isEmpty && state.snapshot.machines.isEmpty {
            ContentUnavailableView(text("workspace.empty", "没有容器或虚拟机"), systemImage: "shippingbox")
        } else {
            ContentUnavailableView(text("workspace.select", "选择容器或虚拟机"), systemImage: "sidebar.leading")
        }
    }

    private func field(_ label: String, _ value: String) -> some View {
        LabeledContent(label) { Text(value).textSelection(.enabled) }
    }

    private func resourceSize(_ bytes: Int) -> String {
        bytes > 0 ? ContainerIndicatorFormatting.bytes(bytes) : "—"
    }

    private func statusText(_ isRunning: Bool) -> String {
        isRunning ? text("panel.status.running", "运行中") : text("panel.status.stopped", "已停止")
    }

    private func text(_ key: String, _ fallback: String) -> String {
        localization.string(key, defaultValue: fallback)
    }
}
