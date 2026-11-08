import XCTest
@testable import MacTools

@MainActor
final class AboutUpdateViewModelTests: XCTestCase {
    func testProbeTransitionsToUpToDateState() async {
        let updater = StubUpdater()
        updater.probeResult = .upToDate

        let viewModel = AboutUpdateViewModel(updater: updater)
        await viewModel.performPrimaryAction()

        XCTAssertEqual(viewModel.state, .upToDate)
        XCTAssertEqual(
            viewModel.primaryButtonTitle,
            AppL10n.settings("about.update.check", defaultValue: "检查更新")
        )
        XCTAssertEqual(updater.openReleasePageCallCount, 0)
    }

    func testProbeTransitionsToUpdateAvailableState() async {
        let updater = StubUpdater()
        let pageURL = URL(string: "https://github.com/fzf-labs/MacTools/releases/tag/v0.3.0")!
        updater.probeResult = .updateAvailable(version: "0.3.0", pageURL: pageURL)

        let viewModel = AboutUpdateViewModel(updater: updater)
        await viewModel.performPrimaryAction()

        XCTAssertEqual(viewModel.state, .updateAvailable(version: "0.3.0"))
        XCTAssertEqual(
            viewModel.primaryButtonTitle,
            AppL10n.settings("about.update.openRelease", defaultValue: "前往下载")
        )
        XCTAssertEqual(updater.openReleasePageCallCount, 0)
    }

    func testDownloadActionOpensTheReleasePageWithoutCheckingAgain() async {
        let updater = StubUpdater()
        let pageURL = URL(string: "https://github.com/fzf-labs/MacTools/releases/tag/v0.3.0")!
        updater.probeResult = .updateAvailable(version: "0.3.0", pageURL: pageURL)

        let viewModel = AboutUpdateViewModel(updater: updater)
        await viewModel.performPrimaryAction()
        await viewModel.performPrimaryAction()

        XCTAssertEqual(updater.checkForUpdateInformationCallCount, 1)
        XCTAssertEqual(updater.openReleasePageCallCount, 1)
    }

    func testKnownAvailableUpdateShowsDownloadWithoutOpeningOrProbing() async {
        let updater = StubUpdater()
        updater.availableUpdateURL = URL(string: "https://github.com/fzf-labs/MacTools/releases/tag/v0.3.0")
        let viewModel = AboutUpdateViewModel(updater: updater)

        await viewModel.performRequestedUpdateAction(version: "0.3.0")

        XCTAssertEqual(viewModel.state, .updateAvailable(version: "0.3.0"))
        XCTAssertEqual(updater.checkForUpdateInformationCallCount, 0)
        XCTAssertEqual(updater.openReleasePageCallCount, 0)
        XCTAssertEqual(
            viewModel.primaryButtonTitle,
            AppL10n.settings("about.update.openRelease", defaultValue: "前往下载")
        )
    }

    func testRequestedCheckWithoutKnownVersionProbesInsteadOfReusingAnOldDownload() async {
        let updater = StubUpdater()
        updater.availableUpdateURL = URL(string: "https://github.com/fzf-labs/MacTools/releases/tag/v0.3.0")
        let viewModel = AboutUpdateViewModel(updater: updater)
        await viewModel.performRequestedUpdateAction(version: "0.3.0")
        updater.probeResult = .upToDate

        await viewModel.performRequestedUpdateAction(version: nil)

        XCTAssertEqual(viewModel.state, .upToDate)
        XCTAssertEqual(updater.checkForUpdateInformationCallCount, 1)
        XCTAssertEqual(updater.openReleasePageCallCount, 0)
    }

    func testManualCheckAlwaysProbesEvenWhenAReleaseIsAlreadyKnown() async {
        let updater = StubUpdater()
        updater.availableUpdateVersion = "0.3.0"
        updater.availableUpdateURL = URL(string: "https://github.com/fzf-labs/MacTools/releases/tag/v0.3.0")
        updater.probeResult = .upToDate
        let viewModel = AboutUpdateViewModel(updater: updater)

        await viewModel.performPrimaryAction()

        XCTAssertEqual(viewModel.state, .upToDate)
        XCTAssertEqual(updater.checkForUpdateInformationCallCount, 1)
        XCTAssertEqual(updater.openReleasePageCallCount, 0)
    }

    func testCreatingAboutViewModelDoesNotAutomaticallyCheckOrOpenARelease() {
        let updater = StubUpdater()

        let viewModel = AboutUpdateViewModel(updater: updater)

        XCTAssertEqual(viewModel.state, .idle)
        XCTAssertEqual(updater.checkForUpdateInformationCallCount, 0)
        XCTAssertEqual(updater.openReleasePageCallCount, 0)
    }
}

@MainActor
private final class StubUpdater: AppUpdating {
    var availableUpdateVersion: String?
    var availableUpdateURL: URL?
    var probeResult: AppUpdateProbeResult = .upToDate
    private(set) var checkForUpdateInformationCallCount = 0
    private(set) var openReleasePageCallCount = 0

    func checkForUpdateInformation() async -> AppUpdateProbeResult {
        checkForUpdateInformationCallCount += 1
        return probeResult
    }

    func openReleasePage() {
        openReleasePageCallCount += 1
    }
}
