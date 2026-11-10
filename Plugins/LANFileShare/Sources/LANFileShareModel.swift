import AppKit
import Foundation
import MacToolsPluginKit
import Network
import OSLog
import UniformTypeIdentifiers

enum LANFileShareNotice: Equatable {
    case portInvalid
    case portUnavailable(Int)
    case unreadable
    case filesOnly
    case tooManyFiles(Int)
    case shareFailed

    func text(_ localization: PluginLocalization) -> String {
        switch self {
        case .portInvalid:
            localization.string("error.portInvalid", defaultValue: "请输入 1024 到 65535 之间的端口。")
        case let .portUnavailable(port):
            localization.format("error.portUnavailable", defaultValue: "无法监听端口 %d。请换一个端口，或检查防火墙是否拦截了传入连接。", port)
        case .unreadable:
            localization.string("error.unreadable", defaultValue: "无法读取所选项目。")
        case .filesOnly:
            localization.string("error.filesOnly", defaultValue: "只能添加文件。")
        case let .tooManyFiles(limit):
            localization.format("error.tooMany", defaultValue: "一次最多分享 %d 个文件。", limit)
        case .shareFailed:
            localization.string("error.shareFailed", defaultValue: "分享已停止。")
        }
    }
}

@MainActor
final class LANFileShareModel: ObservableObject {
    static let defaultPort = 8940
    static let portRange = 1024...65535

    @Published private(set) var selections: [LANShareSelection] = []
    @Published private(set) var isSharing = false
    @Published private(set) var isStarting = false
    @Published private(set) var isImporting = false
    @Published private(set) var port = LANFileShareModel.defaultPort
    @Published var portText = String(LANFileShareModel.defaultPort)
    @Published private(set) var addresses: [LANInterfaceAddress] = []
    @Published private(set) var activePort: Int?
    @Published private(set) var notice: LANFileShareNotice?
    @Published private(set) var copiedLink: String?

    var onHostStateChange: (() -> Void)?
    var onPreferencesPersisted: (() -> Void)?
    var addressProvider: () -> [LANInterfaceAddress] = { LANInterfaceAddresses.current() }
    /// Tests use `0` to ask the system for an unused port. Production always commits the saved port.
    var listenPortOverride: UInt16?

    let localization: PluginLocalization
    private let localOnly: Bool
    private let catalog = LANShareCatalog()
    private let server: LANFileShareServer
    private var portableStore: PortablePreferencesStore
    private var pathMonitor: NWPathMonitor?
    private let pathQueue = DispatchQueue(label: "cc.ggbond.mactools.lan-file-share.path")
    private var startGeneration = 0
    private var copyReset: Task<Void, Never>?
    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "cc.ggbond.mactools",
        category: "LANFileShare"
    )

    var fileCount: Int { selections.reduce(0) { $0 + $1.files.count } }

    var shareLinks: [String] {
        guard isSharing, let activePort else { return [] }
        let hosts = addresses.map(\.address)
        let displayed = hosts.isEmpty ? ["127.0.0.1"] : hosts
        return displayed.map { "http://\($0):\(activePort)/" }
    }

    var primaryURL: String? { shareLinks.first }

    init(localization: PluginLocalization, storage: any PluginStorage, localOnly: Bool = false) {
        self.localization = localization
        self.localOnly = localOnly
        let server = LANFileShareServer(catalog: catalog)
        self.server = server
        portableStore = PortablePreferencesStore(
            storage: storage,
            fields: ["port": .integer(Self.defaultPort, range: Self.portRange)]
        )
        _ = portableStore.recover()
        if portableStore.currentValues() == nil {
            _ = portableStore.commit(["port": .integer(Self.defaultPort)])
        }
        reloadPort()
        server.onUnexpectedStop = { [weak self] in
            Task { @MainActor in self?.handleServerStopped() }
        }
    }

    func startPathMonitoring() {
        guard pathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor in self?.refreshAddresses() }
        }
        monitor.start(queue: pathQueue)
        pathMonitor = monitor
        refreshAddresses()
    }

    func stopPathMonitoring() {
        pathMonitor?.cancel()
        pathMonitor = nil
    }

    func refreshAddresses() {
        let next = addressProvider()
        guard next != addresses else { return }
        addresses = next
        if isSharing { onHostStateChange?() }
    }

    func chooseFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.resolvesAliases = true
        panel.prompt = localization.string("workspace.picker.prompt", defaultValue: "添加")
        panel.message = localization.string("workspace.picker.message", defaultValue: "选择要分享的文件，可以多选。")
        guard panel.runModal() == .OK else { return }
        add(urls: panel.urls)
    }

    func addProviders(_ providers: [NSItemProvider]) -> Bool {
        let accepted = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !accepted.isEmpty else { return false }
        for provider in accepted {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { [weak self] item, _ in
                let url: URL?
                if let found = item as? URL {
                    url = found
                } else if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else {
                    url = nil
                }
                guard let url else { return }
                Task { @MainActor in self?.add(urls: [url]) }
            }
        }
        return true
    }

    func add(urls: [URL]) {
        let known = Set(selections.map(\.sourcePath))
        let fresh = urls
            .map { $0.resolvingSymlinksInPath().standardizedFileURL }
            .filter { !known.contains($0.path) }
        guard !fresh.isEmpty else { return }
        let existingCount = fileCount
        isImporting = true
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                LANShareImporter.importURLs(fresh, existingFileCount: existingCount)
            }.value
            applyImport(result)
        }
    }

    func remove(id: String) {
        guard selections.contains(where: { $0.id == id }) else { return }
        selections.removeAll { $0.id == id }
        catalog.replace(with: selections.flatMap(\.files))
        onHostStateChange?()
    }

    func clearSelections() {
        guard !selections.isEmpty else { return }
        selections = []
        catalog.replace(with: [])
        onHostStateChange?()
    }

    @discardableResult
    func commitPortText() -> Bool {
        guard !isSharing, !isStarting else { return false }
        let trimmed = portText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Int(trimmed), Self.portRange.contains(value) else {
            notice = .portInvalid
            portText = String(port)
            onHostStateChange?()
            return false
        }
        portText = String(value)
        guard value != port else {
            if notice == .portInvalid { notice = nil }
            return true
        }
        guard portableStore.commit(["port": .integer(value)]) else {
            notice = .portInvalid
            portText = String(port)
            onHostStateChange?()
            return false
        }
        port = value
        if notice == .portInvalid { notice = nil }
        onPreferencesPersisted?()
        onHostStateChange?()
        return true
    }

    func startSharing() {
        let requested: Int
        if let listenPortOverride {
            requested = Int(listenPortOverride)
        } else {
            guard commitPortText() else { return }
            requested = port
        }
        guard !isSharing, !isStarting else { return }
        isStarting = true
        switch notice {
        case .portUnavailable, .shareFailed:
            notice = nil
        default:
            break
        }
        startGeneration += 1
        let generation = startGeneration
        onHostStateChange?()
        Task {
            do {
                let bound = try await server.start(port: UInt16(requested), localOnly: localOnly)
                guard generation == startGeneration else {
                    server.stop()
                    return
                }
                activePort = Int(bound)
                isSharing = true
                isStarting = false
                notice = nil
                refreshAddresses()
                onHostStateChange?()
            } catch {
                guard generation == startGeneration else { return }
                isStarting = false
                isSharing = false
                activePort = nil
                notice = .portUnavailable(requested)
                logger.error("LAN file share did not start: \(error.localizedDescription, privacy: .public)")
                onHostStateChange?()
            }
        }
    }

    func stopSharing() {
        startGeneration += 1
        server.stop()
        let wasSharing = isSharing || isStarting
        isSharing = false
        isStarting = false
        activePort = nil
        if wasSharing { onHostStateChange?() }
    }

    func copyLink(_ link: String) {
        guard shareLinks.contains(link) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link, forType: .string)
        copiedLink = link
        copyReset?.cancel()
        copyReset = Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled, copiedLink == link else { return }
            copiedLink = nil
        }
    }

    func openLink(_ link: String) {
        guard shareLinks.contains(link), let url = URL(string: link), url.scheme == "http" else { return }
        NSWorkspace.shared.open(url)
    }

    func makePortablePreferencesBackup() -> Data? {
        portableStore.backup()
    }

    func restorePortablePreferences(from data: Data) -> Bool {
        let before = portableStore.currentValues()
        guard portableStore.restore(data) else { return false }
        reloadPort()
        if before != portableStore.currentValues() { onPreferencesPersisted?() }
        onHostStateChange?()
        return true
    }

    private func reloadPort() {
        guard let values = portableStore.currentValues(), case let .integer(stored) = values["port"] else { return }
        port = stored
        portText = String(stored)
    }

    private func applyImport(_ result: LANShareImportResult) {
        isImporting = false
        if !result.selections.isEmpty {
            let known = Set(selections.map(\.sourcePath))
            let fresh = result.selections.filter { !known.contains($0.sourcePath) }
            selections.append(contentsOf: fresh)
            catalog.replace(with: selections.flatMap(\.files))
        }
        notice = result.error.map(Self.notice(from:))
        onHostStateChange?()
    }

    private func handleServerStopped() {
        guard isSharing else { return }
        isSharing = false
        isStarting = false
        activePort = nil
        notice = .shareFailed
        onHostStateChange?()
    }

    private static func notice(from error: LANShareImportError) -> LANFileShareNotice {
        switch error {
        case .unreadable: .unreadable
        case .filesOnly: .filesOnly
        case let .tooManyFiles(limit): .tooManyFiles(limit)
        }
    }
}
