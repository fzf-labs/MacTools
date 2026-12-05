import AppKit
import Combine
import MacToolsPluginKit

struct AppVolumeMixerApplication: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let url: URL
    var alternateNames: [String] = []

    func matches(_ query: String) -> Bool {
        query.isEmpty || name.localizedStandardContains(query)
            || alternateNames.contains { $0.localizedStandardContains(query) }
    }
}

@MainActor
final class AppVolumeMixerCatalog: ObservableObject {
    struct Entry: Identifiable, Equatable {
        let application: AppVolumeMixerApplication
        let isRunning: Bool

        var id: String { application.id }
    }

    @Published private(set) var entries: [Entry] = []
    @Published private(set) var isLoading = false
    private var observation: NSKeyValueObservation?
    private var scanTask: Task<Void, Never>?
    private var catalogSnapshot: [ApplicationCatalogItem]?
    private var installed: [AppVolumeMixerApplication] = []
    private var running: [AppVolumeMixerApplication] = []
    private let icons = NSCache<NSURL, NSImage>()

    func start() {
        guard observation == nil else { return }
        icons.countLimit = 256
        refreshRunningApplications()
        observation = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, observation != nil else { return }
                refreshRunningApplications()
            }
        }
    }

    func stop() {
        observation = nil
        if let scanTask {
            scanTask.cancel()
            self.scanTask = nil
            catalogSnapshot = nil
        }
        isLoading = false
    }

    func updateInstalledApplications(_ applications: [ApplicationCatalogItem]) {
        guard observation != nil, catalogSnapshot != applications else { return }
        catalogSnapshot = applications
        scanTask?.cancel()
        isLoading = true
        scanTask = Task { [weak self] in
            let installed = await Task.detached(priority: .utility) {
                applications.compactMap { application -> AppVolumeMixerApplication? in
                    guard AppVolumeApplicationLocation.contains(application.url),
                          let id = Bundle(url: application.url)?.bundleIdentifier, !id.isEmpty else { return nil }
                    return AppVolumeMixerApplication(
                        id: id, name: application.name, url: application.url, alternateNames: application.alternateNames
                    )
                }
            }.value
            guard let self, !Task.isCancelled else { return }
            self.installed = installed
            scanTask = nil
            isLoading = false
            rebuildEntries()
        }
    }

    func icon(for application: AppVolumeMixerApplication) -> NSImage {
        let key = application.url as NSURL
        if let icon = icons.object(forKey: key) { return icon }
        let icon = NSWorkspace.shared.icon(forFile: application.url.path)
        icons.setObject(icon, forKey: key)
        return icon
    }

    private func refreshRunningApplications() {
        running = NSWorkspace.shared.runningApplications.compactMap { application in
            guard !application.isTerminated, let id = application.bundleIdentifier, !id.isEmpty,
                  let url = application.bundleURL, AppVolumeApplicationLocation.contains(url)
            else { return nil }
            let name = application.localizedName ?? url.deletingPathExtension().lastPathComponent
            return AppVolumeMixerApplication(id: id, name: name, url: url)
        }
        rebuildEntries()
    }

    private func rebuildEntries() {
        let updated = Self.merge(installed: installed, running: running)
        if entries != updated { entries = updated }
    }

    static func merge(installed: [AppVolumeMixerApplication], running: [AppVolumeMixerApplication]) -> [Entry] {
        let runningIDs = Set(running.map(\.id))
        let hostBundleID = Bundle.main.bundleIdentifier
        // Audio preferences use the same bundle identifier for copies of an app.
        let applications = Dictionary(
            (installed + running).filter { $0.id != hostBundleID }.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        return applications.values.map {
            Entry(application: $0, isRunning: runningIDs.contains($0.id))
        }.sorted {
            let order = $0.application.name.localizedStandardCompare($1.application.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    static func matchingEntries(
        _ entries: [Entry],
        query: String,
        isRunning: Bool
    ) -> [Entry] {
        entries.filter { $0.isRunning == isRunning && $0.application.matches(query) }
    }
}
