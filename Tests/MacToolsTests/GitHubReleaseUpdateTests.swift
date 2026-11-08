import XCTest
@testable import MacTools

@MainActor
final class GitHubReleaseUpdateTests: XCTestCase {
    func testVersionParseAcceptsReleaseTagsAndIgnoresBuildMetadata() {
        XCTAssertEqual(AppReleaseVersion.parse("v2.3.0")?.displayString, "2.3.0")
        XCTAssertEqual(AppReleaseVersion.parse("V2.2"), AppReleaseVersion.parse("2.2.0"))
        XCTAssertNil(AppReleaseVersion.parse("nightly-512"))
        XCTAssertNil(AppReleaseVersion.parse(""))
    }

    func testNumericComparisonTreatsMissingComponentsAsZero() {
        let older = AppReleaseVersion.parse("2.9.0")
        let newer = AppReleaseVersion.parse("v2.10.0")
        let same = AppReleaseVersion.parse("2.2")
        XCTAssertLessThan(older!, newer!)
        XCTAssertEqual(same, AppReleaseVersion.parse("2.2.0"))
        XCTAssertFalse(newer! < older!)
    }

    func testDecisionOffersOnlyANewerTrustedReleasePage() {
        let release = GitHubLatestRelease(tagName: "v2.3.0")
        let result = GitHubReleaseUpdateDecision.make(currentVersion: "2.2.1", release: release)
        XCTAssertEqual(
            result,
            .updateAvailable(
                version: "2.3.0",
                pageURL: URL(string: "https://github.com/fzf-labs/MacTools/releases/tag/v2.3.0")!
            )
        )
        XCTAssertEqual(
            GitHubReleaseUpdateDecision.make(currentVersion: "2.3.0", release: release),
            .upToDate
        )
        XCTAssertEqual(
            GitHubReleaseUpdateDecision.make(currentVersion: "2.4.0", release: release),
            .upToDate
        )
    }

    func testDecisionRejectsAnUnreadableCurrentVersionOrTag() {
        let release = GitHubLatestRelease(tagName: "v2.3.0")
        guard case .error = GitHubReleaseUpdateDecision.make(currentVersion: nil, release: release) else {
            return XCTFail("Expected an error when the current version is missing")
        }
        guard case .error = GitHubReleaseUpdateDecision.make(
            currentVersion: "2.2.1",
            release: GitHubLatestRelease(tagName: "not-a-version")
        ) else {
            return XCTFail("Expected an error when the release tag is not a version")
        }
    }

    func testReleasePayloadDecodesTheTagName() {
        let data = Data(#"{"tag_name":"v2.3.0","html_url":"https://example.invalid"}"#.utf8)
        XCTAssertEqual(GitHubLatestRelease.decode(data), GitHubLatestRelease(tagName: "v2.3.0"))
        XCTAssertNil(GitHubLatestRelease.decode(Data("{}".utf8)))
    }

    func testUpdaterPublishesANewerReleaseAndOpensItsPage() async {
        let feed = StubGitHubReleaseFeed(result: .success(GitHubLatestRelease(tagName: "v2.3.0")))
        var opened: [URL] = []
        let updater = AppUpdater(currentVersion: "2.2.1", feed: feed) { opened.append($0) }

        let result = await updater.checkForUpdateInformation()

        let pageURL = URL(string: "https://github.com/fzf-labs/MacTools/releases/tag/v2.3.0")!
        XCTAssertEqual(result, .updateAvailable(version: "2.3.0", pageURL: pageURL))
        XCTAssertEqual(updater.availableUpdateVersion, "2.3.0")
        updater.openReleasePage()
        XCTAssertEqual(opened, [pageURL])
    }

    func testUpdaterClearsAvailabilityWhenTheInstalledVersionIsCurrent() async {
        let feed = StubGitHubReleaseFeed(result: .success(GitHubLatestRelease(tagName: "v2.3.0")))
        let updater = AppUpdater(currentVersion: "2.2.1", feed: feed) { _ in }
        _ = await updater.checkForUpdateInformation()
        feed.result = .success(GitHubLatestRelease(tagName: "v2.2.1"))

        let result = await updater.checkForUpdateInformation()

        XCTAssertEqual(result, .upToDate)
        XCTAssertNil(updater.availableUpdateVersion)
        XCTAssertNil(updater.availableUpdateURL)
    }

    func testFailedCheckKeepsThePreviouslyPublishedRelease() async {
        let feed = StubGitHubReleaseFeed(result: .success(GitHubLatestRelease(tagName: "v2.3.0")))
        let updater = AppUpdater(currentVersion: "2.2.1", feed: feed) { _ in }
        _ = await updater.checkForUpdateInformation()
        feed.result = .failure(GitHubReleaseFetchError.failed)

        let result = await updater.checkForUpdateInformation()

        guard case .error = result else {
            return XCTFail("Expected the failed check to surface an error")
        }
        XCTAssertEqual(updater.availableUpdateVersion, "2.3.0")
    }

    func testMissingReleaseSurfacesTheNoReleaseError() async {
        let feed = StubGitHubReleaseFeed(result: .failure(GitHubReleaseFetchError.noRelease))
        let updater = AppUpdater(currentVersion: "2.2.1", feed: feed) { _ in }

        let result = await updater.checkForUpdateInformation()

        XCTAssertEqual(result, .error(message: GitHubReleaseUpdateDecision.noReleaseMessage))
        XCTAssertNil(updater.availableUpdateVersion)
    }

    func testReleasePageStaysOnTheForkRepository() {
        let pageURL = GitHubReleaseUpdateSource.releasePageURL(version: AppReleaseVersion.parse("2.3.0")!)
        XCTAssertEqual(pageURL, URL(string: "https://github.com/fzf-labs/MacTools/releases/tag/v2.3.0"))
        XCTAssertTrue(GitHubReleaseUpdateSource.isTrustedReleasePage(pageURL!))
        XCTAssertFalse(GitHubReleaseUpdateSource.isTrustedReleasePage(URL(string: "https://github.com/mactools-app/MacTools/releases/tag/v2.3.0")!))
        XCTAssertFalse(GitHubReleaseUpdateSource.isTrustedReleasePage(URL(string: "https://mactools.ggbond.app/appcast.xml")!))
    }
}

private final class StubGitHubReleaseFeed: GitHubReleaseFetching, @unchecked Sendable {
    var result: Result<GitHubLatestRelease, Error>

    init(result: Result<GitHubLatestRelease, Error>) {
        self.result = result
    }

    func latestRelease() async throws -> GitHubLatestRelease {
        try result.get()
    }
}
