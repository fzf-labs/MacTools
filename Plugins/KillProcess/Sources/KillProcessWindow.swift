import AppKit
import MacToolsPluginKit
import SwiftUI

struct KillProcessWindow: View {
    @ObservedObject var session: KillProcessSession
    @FocusState private var searchFocused: Bool
    @State private var sortOrder: [KillProcessColumnComparator]

    init(session: KillProcessSession) {
        self.session = session
        _sortOrder = State(initialValue: [session.tableComparator])
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            processTable
            Divider()
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            searchFocused = true
            session.startMonitoring()
        }
        .onDisappear {
            session.stopMonitoring()
        }
        .onChange(of: session.query) { _, _ in
            session.pruneSelection()
        }
        .onChange(of: session.scope) { _, _ in
            session.pruneSelection()
        }
        .onChange(of: session.sort) { _, _ in
            session.pruneSelection()
        }
        .onChange(of: session.sortDirection) { _, _ in
            session.pruneSelection()
        }
        .onChange(of: sortOrder) { _, order in
            applyColumnSort(order)
        }
        .confirmationDialog(
            session.forceConfirmationTitle,
            isPresented: forceConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button(session.copy.forceQuit, role: .destructive) {
                session.confirmForceQuit()
            }
            Button(session.copy.cancel, role: .cancel) {
                session.cancelForceConfirmation()
            }
        } message: {
            Text(session.copy.forceConfirmMessage)
        }
    }

    private var forceConfirmationPresented: Binding<Bool> {
        Binding(
            get: { session.pendingForceCount > 0 },
            set: { if !$0 { session.cancelForceConfirmation() } }
        )
    }

    private var toolbar: some View {
        HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            TextField(session.copy.searchPlaceholder, text: $session.query)
                .textFieldStyle(.roundedBorder)
                .focused($searchFocused)
                .autocorrectionDisabled()
                .onSubmit { session.quitSelected(force: false) }
            Picker(session.copy.scopeAccessibility, selection: $session.scope) {
                Text(session.copy.scopeMine).tag(KillProcessScope.currentUser)
                Text(session.copy.scopeAll).tag(KillProcessScope.all)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel(session.copy.scopeAccessibility)
            .frame(width: 168)
            Button {
                Task { await session.reload() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help(session.copy.refresh)
            .accessibilityLabel(session.copy.refresh)
        }
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
    }

    private var processTable: some View {
        ZStack {
            Table(session.visibleEntries, selection: $session.selection, sortOrder: $sortOrder) {
                TableColumn(session.copy.columnProcess, sortUsing: KillProcessColumnComparator(order: .forward, column: .name)) { entry in
                    processCell(entry)
                }
                TableColumn(session.copy.columnPID, sortUsing: KillProcessColumnComparator(order: .forward, column: .pid)) { entry in
                    metric(String(entry.record.pid))
                }
                .width(min: 52, ideal: 64, max: 80)
                .alignment(.trailing)
                TableColumn(session.copy.columnCPU, sortUsing: KillProcessColumnComparator(order: .reverse, column: .cpu)) { entry in
                    metric(entry.record.cpuPercent.map(KillProcessFormatting.cpu) ?? session.copy.unavailable)
                }
                .width(min: 56, ideal: 68, max: 84)
                .alignment(.trailing)
                TableColumn(session.copy.columnMemory, sortUsing: KillProcessColumnComparator(order: .reverse, column: .memory)) { entry in
                    metric(entry.record.memoryBytes.map(KillProcessFormatting.memory) ?? session.copy.unavailable)
                }
                .width(min: 64, ideal: 76, max: 96)
                .alignment(.trailing)
            }
            if session.visibleEntries.isEmpty {
                Text(session.hasLoaded ? session.copy.empty : session.copy.loading)
                    .font(PluginTypography.detail.font)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: PluginSettingsTheme.Spacing.rowContentControl) {
            Text(session.status ?? session.copy.footer)
                .font(PluginTypography.caption.font)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(session.copy.copyPath) { session.copySelectedPath() }
                .buttonStyle(.bordered)
                .disabled(session.visibleEntries.isEmpty)
            Button(session.copy.copyPID) { session.copySelectedPID() }
                .buttonStyle(.bordered)
                .disabled(session.visibleEntries.isEmpty)
            Button(session.copy.quit) { session.quitSelected(force: false) }
                .buttonStyle(.bordered)
                .keyboardShortcut(.defaultAction)
                .disabled(!session.canAct)
            Button(session.copy.forceQuit, role: .destructive) { session.quitSelected(force: true) }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .help(session.copy.forceQuitHelp)
                .disabled(!session.canAct)
        }
        .controlSize(.small)
        .padding(.horizontal, PluginSettingsTheme.Spacing.rowHorizontal)
        .padding(.vertical, PluginSettingsTheme.Spacing.rowVertical)
    }

    private func applyColumnSort(_ order: [KillProcessColumnComparator]) {
        guard let comparator = order.first else { return }
        let clickedAnotherColumn = comparator.column != session.sort
        if clickedAnotherColumn, comparator.column.preferredDirection == .descending, comparator.order == .forward {
            sortOrder = [KillProcessColumnComparator(order: .reverse, column: comparator.column)]
            return
        }
        session.selectTableSort(comparator)
    }

    private func processCell(_ entry: KillProcessEntry) -> some View {
        HStack(spacing: 8) {
            icon(entry)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(entry.displayName)
                        .lineLimit(1)
                    if entry.isProtected {
                        Text(session.copy.protected)
                            .font(PluginTypography.caption.font)
                            .foregroundStyle(.secondary)
                    }
                }
                if !entry.record.path.isEmpty {
                    Text(entry.record.path)
                        .font(PluginTypography.caption.font)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
        .help(helpText(entry))
        .contextMenu {
            Button(session.copy.quit) {
                session.selection = [entry.id]
                session.quitSelected(force: false)
            }
            .disabled(entry.isProtected)
            Button(session.copy.forceQuit) {
                session.selection = [entry.id]
                session.quitSelected(force: true)
            }
            .disabled(entry.isProtected)
            Divider()
            Button(session.copy.copyPID) {
                session.selection = [entry.id]
                session.copySelectedPID()
            }
            Button(session.copy.copyPath) {
                session.selection = [entry.id]
                session.copySelectedPath()
            }
            .disabled(entry.record.path.isEmpty)
        }
    }

    private func icon(_ entry: KillProcessEntry) -> some View {
        Group {
            if let icon = entry.icon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
            } else {
                Image(systemName: "gearshape")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 18, height: 18)
    }

    private func metric(_ text: String) -> some View {
        Text(text)
            .font(PluginTypography.value.font)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func helpText(_ entry: KillProcessEntry) -> String {
        var lines = ["\(entry.displayName)", "PID \(entry.record.pid)"]
        if !entry.record.path.isEmpty { lines.append(entry.record.path) }
        return lines.joined(separator: "\n")
    }
}
