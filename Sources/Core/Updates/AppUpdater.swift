import AppKit
import Combine
import Foundation

@MainActor
final class AppUpdater: ObservableObject, AppUpdating {
    @Published private(set) var availableUpdateVersion: String?
    @Published private(set) var availableUpdateURL: URL?

    private let currentVersion: String?
    private let feed: any GitHubReleaseFetching
    private let opener: (URL) -> Void
    private var probeTask: Task<AppUpdateProbeResult, Never>?

    init(
        currentVersion: String? = AppMetadata.shortVersion,
        feed: any GitHubReleaseFetching = GitHubLatestReleaseClient(),
        opener: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }
    ) {
        self.currentVersion = currentVersion
        self.feed = feed
        self.opener = opener
    }

    func refreshInBackground() {
        Task { _ = await checkForUpdateInformation() }
    }

    func checkForUpdateInformation() async -> AppUpdateProbeResult {
        if let probeTask {
            return await probeTask.value
        }

        let task = Task { await self.performProbe() }
        probeTask = task
        let result = await task.value
        probeTask = nil
        return result
    }

    func openReleasePage() {
        guard let availableUpdateURL, GitHubReleaseUpdateSource.isTrustedReleasePage(availableUpdateURL) else {
            return
        }
        opener(availableUpdateURL)
    }

    private func performProbe() async -> AppUpdateProbeResult {
        let result: AppUpdateProbeResult
        do {
            let release = try await feed.latestRelease()
            result = GitHubReleaseUpdateDecision.make(currentVersion: currentVersion, release: release)
        } catch GitHubReleaseFetchError.noRelease {
            result = .error(message: GitHubReleaseUpdateDecision.noReleaseMessage)
        } catch {
            AppLog.appUpdates.error("GitHub release check failed")
            result = .error(message: GitHubReleaseUpdateDecision.unavailableMessage)
        }
        apply(result)
        return result
    }

    private func apply(_ result: AppUpdateProbeResult) {
        switch result {
        case .upToDate:
            availableUpdateVersion = nil
            availableUpdateURL = nil
        case let .updateAvailable(version, pageURL):
            availableUpdateVersion = version
            availableUpdateURL = pageURL
        case .error:
            break
        }
    }
}
