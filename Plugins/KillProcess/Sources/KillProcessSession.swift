import AppKit
import Combine
import Foundation
import MacToolsPluginKit
import OSLog

struct KillProcessEntry: Identifiable {
    let record: KillProcessRecord
    let displayName: String
    let bundleIdentifier: String?
    let icon: NSImage?
    let isProtected: Bool

    var id: Int32 { record.pid }

    var candidate: KillProcessCandidate {
        KillProcessCandidate(
            record: record,
            displayName: displayName,
            bundleIdentifier: bundleIdentifier
        )
    }
}

struct KillProcessCopy {
    let searchPlaceholder: String
    let scopeAccessibility: String
    let scopeMine: String
    let scopeAll: String
    let columnProcess: String
    let columnPID: String
    let columnCPU: String
    let columnMemory: String
    let quit: String
    let forceQuit: String
    let forceQuitHelp: String
    let copyPID: String
    let copyPath: String
    let refresh: String
    let empty: String
    let loading: String
    let unavailable: String
    let protected: String
    let footer: String
    let protectedStatus: String
    let copiedPID: String
    let copiedPath: String
    let missingPath: String
    let forceConfirmMessage: String
    let cancel: String
    private let quitStatusFormat: String
    private let forceStatusFormat: String
    private let failedStatusFormat: String
    private let forceConfirmTitleFormat: String

    init(_ localization: PluginLocalization) {
        searchPlaceholder = localization.string("window.search.placeholder", defaultValue: "搜索名称、PID 或路径")
        scopeAccessibility = localization.string("window.scope.accessibility", defaultValue: "进程范围")
        scopeMine = localization.string("window.scope.mine", defaultValue: "我的进程")
        scopeAll = localization.string("window.scope.all", defaultValue: "全部进程")
        columnProcess = localization.string("window.column.process", defaultValue: "进程")
        columnPID = localization.string("window.column.pid", defaultValue: "PID")
        columnCPU = localization.string("window.column.cpu", defaultValue: "CPU")
        columnMemory = localization.string("window.column.memory", defaultValue: "内存")
        quit = localization.string("window.action.quit", defaultValue: "退出")
        forceQuit = localization.string("window.action.forceQuit", defaultValue: "强制退出")
        forceQuitHelp = localization.string("window.action.forceQuit.help", defaultValue: "立即结束，不提示保存")
        copyPID = localization.string("window.action.copyPID", defaultValue: "复制 PID")
        copyPath = localization.string("window.action.copyPath", defaultValue: "复制路径")
        refresh = localization.string("window.action.refresh", defaultValue: "刷新")
        empty = localization.string("window.empty", defaultValue: "没有匹配的进程")
        loading = localization.string("window.loading", defaultValue: "正在读取进程…")
        unavailable = localization.string("window.unavailable", defaultValue: "—")
        protected = localization.string("window.protected", defaultValue: "受保护")
        footer = localization.string("window.footer", defaultValue: "Return 退出，Command-Return 强制退出")
        protectedStatus = localization.string(
            "window.status.protected",
            defaultValue: "系统进程和 MacTools 自身会继续运行。"
        )
        copiedPID = localization.string("window.status.copiedPID", defaultValue: "已复制 PID")
        copiedPath = localization.string("window.status.copiedPath", defaultValue: "已复制路径")
        missingPath = localization.string("window.status.missingPath", defaultValue: "这个进程没有可复制的路径")
        forceConfirmMessage = localization.string(
            "window.confirm.force.message",
            defaultValue: "这些进程会立即结束，未保存的工作可能会丢失。"
        )
        cancel = localization.string("window.confirm.cancel", defaultValue: "取消")
        quitStatusFormat = localization.string("window.status.quit", defaultValue: "已退出 %d 个进程")
        forceStatusFormat = localization.string("window.status.forceQuit", defaultValue: "已强制退出 %d 个进程")
        failedStatusFormat = localization.string("window.status.failed", defaultValue: "有 %d 个进程未能结束")
        forceConfirmTitleFormat = localization.string(
            "window.confirm.force.title",
            defaultValue: "要强制退出 %d 个进程吗？"
        )
    }

    func quitStatus(_ count: Int) -> String { format(quitStatusFormat, count) }
    func forceStatus(_ count: Int) -> String { format(forceStatusFormat, count) }
    func failedStatus(_ count: Int) -> String { format(failedStatusFormat, count) }
    func forceConfirmTitle(_ count: Int) -> String { format(forceConfirmTitleFormat, count) }

    private func format(_ template: String, _ count: Int) -> String {
        String(format: template, locale: PluginRuntimeLocalization.locale, count)
    }
}

@MainActor
final class KillProcessSession: ObservableObject {
    @Published private(set) var allEntries: [KillProcessEntry] = []
    @Published private(set) var hasLoaded = false
    @Published private(set) var status: String?
    @Published private(set) var pendingForceCount = 0
    @Published var query = ""
    @Published var selection: Set<Int32> = []
    @Published var scope: KillProcessScope {
        didSet { storage.set(scope.rawValue, forKey: StorageKey.scope) }
    }
    @Published var sort: KillProcessSort {
        didSet { storage.set(sort.rawValue, forKey: StorageKey.sort) }
    }
    @Published var sortDirection: KillProcessSortDirection {
        didSet { storage.set(sortDirection.rawValue, forKey: StorageKey.sortDirection) }
    }
    @Published var copy: KillProcessCopy

    private let reader: KillProcessReader
    private let storage: any PluginStorage
    private let client: KillProcessSignalClient
    private let currentPID: Int32
    private let currentUserID: UInt32
    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "cc.ggbond.mactools",
        category: "KillProcess"
    )
    private var iconCache: [String: NSImage] = [:]
    private var monitor: Task<Void, Never>?
    private var pendingForceTargets: [KillProcessEntry] = []
    private var statusToken = 0

    init(
        localization: PluginLocalization,
        storage: any PluginStorage,
        reader: KillProcessReader = KillProcessReader(),
        client: KillProcessSignalClient? = nil,
        currentPID: Int32 = ProcessInfo.processInfo.processIdentifier,
        currentUserID: UInt32 = getuid()
    ) {
        self.reader = reader
        self.storage = storage
        self.client = client ?? .system
        self.currentPID = currentPID
        self.currentUserID = currentUserID
        self.copy = KillProcessCopy(localization)
        scope = KillProcessScope(rawValue: storage.string(forKey: StorageKey.scope) ?? "") ?? .currentUser
        let storedSort = KillProcessSort(rawValue: storage.string(forKey: StorageKey.sort) ?? "") ?? .cpu
        sort = storedSort
        sortDirection = KillProcessSortDirection(rawValue: storage.string(forKey: StorageKey.sortDirection) ?? "")
            ?? storedSort.preferredDirection
    }

    var tableComparator: KillProcessColumnComparator {
        KillProcessColumnComparator(order: sortDirection == .ascending ? .forward : .reverse, column: sort)
    }

    func selectTableSort(_ comparator: KillProcessColumnComparator) {
        let direction: KillProcessSortDirection = comparator.order == .reverse ? .descending : .ascending
        if sort != comparator.column { sort = comparator.column }
        if sortDirection != direction { sortDirection = direction }
    }

    var visibleEntries: [KillProcessEntry] {
        let byID = Dictionary(allEntries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return KillProcessCatalog.arrange(
            allEntries.map(\.candidate),
            query: query,
            scope: scope,
            sort: sort,
            direction: sortDirection,
            currentUserID: currentUserID
        ).compactMap { byID[$0.record.pid] }
    }

    var canAct: Bool { !actionTargets().isEmpty }

    var forceConfirmationTitle: String {
        copy.forceConfirmTitle(pendingForceCount)
    }

    func reloadCopy(_ localization: PluginLocalization) {
        copy = KillProcessCopy(localization)
    }

    func startMonitoring() {
        monitor?.cancel()
        monitor = Task { [weak self] in
            guard let self else { return }
            await self.reload()
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled else { return }
            await self.reload()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled else { return }
                await self.reload()
            }
        }
    }

    func stopMonitoring() {
        monitor?.cancel()
        monitor = nil
    }

    func reload() async {
        let records = await reader.snapshot()
        guard !Task.isCancelled else { return }
        apply(records)
    }

    func pruneSelection() {
        let visible = visibleEntries.map(\.id)
        let pruned = selection.intersection(Set(visible))
        if pruned.isEmpty, let first = visible.first {
            selection = [first]
        } else if pruned != selection {
            selection = pruned
        }
    }

    func quitSelected(force: Bool) {
        guard pendingForceCount == 0 else { return }
        let chosen = chosenEntries(includeProtected: true)
        let actionable = chosen.filter { !$0.isProtected }
        guard !actionable.isEmpty else {
            if !chosen.isEmpty { showStatus(copy.protectedStatus) }
            return
        }
        if force, actionable.count > 1 {
            pendingForceTargets = actionable
            pendingForceCount = actionable.count
            return
        }
        perform(actionable, force: force)
    }

    func confirmForceQuit() {
        let targets = pendingForceTargets
        cancelForceConfirmation()
        perform(targets, force: true)
    }

    func cancelForceConfirmation() {
        pendingForceTargets = []
        pendingForceCount = 0
    }

    func copySelectedPID() {
        let text = chosenEntries(includeProtected: true).map { String($0.record.pid) }.joined(separator: "\n")
        guard !text.isEmpty else { return }
        writePasteboard(text)
        showStatus(copy.copiedPID)
    }

    func copySelectedPath() {
        let paths = chosenEntries(includeProtected: true).compactMap { entry -> String? in
            entry.record.path.isEmpty ? nil : entry.record.path
        }
        guard !paths.isEmpty else {
            showStatus(copy.missingPath)
            return
        }
        writePasteboard(paths.joined(separator: "\n"))
        showStatus(copy.copiedPath)
    }

    func apply(_ records: [KillProcessRecord]) {
        let built = makeEntries(records)
        let newState = built.map(renderState)
        if hasLoaded, newState == allEntries.map(renderState) { return }
        allEntries = built
        hasLoaded = true
        pruneSelection()
    }

    private func actionTargets() -> [KillProcessEntry] {
        chosenEntries(includeProtected: false)
    }

    private func chosenEntries(includeProtected: Bool) -> [KillProcessEntry] {
        let visible = visibleEntries
        let selected = visible.filter { selection.contains($0.id) && (includeProtected || !$0.isProtected) }
        if !selected.isEmpty { return selected }
        guard selection.isEmpty else { return [] }
        if includeProtected, let first = visible.first { return [first] }
        if let first = visible.first(where: { !$0.isProtected }) { return [first] }
        return []
    }

    private func perform(_ targets: [KillProcessEntry], force: Bool) {
        var requested = 0
        var failed = 0
        var protected = 0
        for entry in targets {
            let result = KillProcessTerminator.end(
                entry.record.identity,
                force: force,
                currentPID: currentPID,
                isProtected: entry.isProtected,
                client: client
            )
            switch result {
            case .requested:
                requested += 1
            case .protected:
                protected += 1
            case .exited, .reused, .denied, .failed:
                failed += 1
                logger.error("Unable to end pid \(entry.record.pid, privacy: .public)")
            }
        }
        if requested > 0 {
            showStatus(force ? copy.forceStatus(requested) : copy.quitStatus(requested))
        } else if failed > 0 {
            showStatus(copy.failedStatus(failed))
        } else if protected > 0 {
            showStatus(copy.protectedStatus)
        }
        Task { await reload() }
    }

    private func makeEntries(_ records: [KillProcessRecord]) -> [KillProcessEntry] {
        let applications = Dictionary(
            NSWorkspace.shared.runningApplications.map { ($0.processIdentifier, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        return records.map { record in
            let application = applications[record.pid]
            let localized = application?.localizedName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = localized?.isEmpty == false ? localized! : record.name
            let candidate = KillProcessCandidate(
                record: record,
                displayName: displayName,
                bundleIdentifier: application?.bundleIdentifier
            )
            return KillProcessEntry(
                record: record,
                displayName: displayName,
                bundleIdentifier: application?.bundleIdentifier,
                icon: icon(for: record, application: application),
                isProtected: KillProcessCatalog.isProtected(candidate, currentPID: currentPID)
            )
        }
    }

    private func icon(for record: KillProcessRecord, application: NSRunningApplication?) -> NSImage? {
        if let icon = application?.icon { return icon }
        guard let bundle = KillProcessCatalog.applicationBundlePath(for: record.path) else { return nil }
        if let cached = iconCache[bundle] { return cached }
        let icon = NSWorkspace.shared.icon(forFile: bundle)
        icon.size = NSSize(width: 32, height: 32)
        iconCache[bundle] = icon
        return icon
    }

    private func renderState(_ entry: KillProcessEntry) -> RenderState {
        RenderState(
            pid: entry.id,
            displayName: entry.displayName,
            path: entry.record.path,
            cpu: entry.record.cpuPercent.map(KillProcessFormatting.cpu) ?? "",
            memory: entry.record.memoryBytes.map(KillProcessFormatting.memory) ?? "",
            isProtected: entry.isProtected,
            hasIcon: entry.icon != nil
        )
    }

    private func writePasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func showStatus(_ text: String) {
        statusToken += 1
        let token = statusToken
        status = text
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard let self, self.statusToken == token else { return }
            self.status = nil
        }
    }
}

private enum StorageKey {
    static let scope = "scope"
    static let sort = "sort"
    static let sortDirection = "sortDirection"
}

struct KillProcessColumnComparator: SortComparator {
    typealias Compared = KillProcessEntry

    var order: SortOrder
    var column: KillProcessSort

    func compare(_ lhs: KillProcessEntry, _ rhs: KillProcessEntry) -> ComparisonResult {
        let direction: KillProcessSortDirection = order == .reverse ? .descending : .ascending
        if KillProcessCatalog.isOrdered(lhs.candidate, rhs.candidate, sort: column, direction: direction) {
            return .orderedAscending
        }
        if KillProcessCatalog.isOrdered(rhs.candidate, lhs.candidate, sort: column, direction: direction) {
            return .orderedDescending
        }
        return .orderedSame
    }
}

private struct RenderState: Equatable {
    let pid: Int32
    let displayName: String
    let path: String
    let cpu: String
    let memory: String
    let isProtected: Bool
    let hasIcon: Bool
}
