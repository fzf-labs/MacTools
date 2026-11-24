import AppKit
import MacToolsPluginKit
import XCTest
@testable import ScreenRecordingPlugin

@MainActor
final class RecordingRequestTests: XCTestCase {
    func testRecordingToolbarStartsDirectlyAndZoomPreferenceSurvivesCancellation() {
        let storage = ScreenshotTestStorage()
        let environment = RecordingEnvironment(context: PluginRuntimeContext(pluginID: "screenshot", storage: storage))
        environment.recordingAutoZoom = false
        let controls = RecordingControlsView(environment: environment)
        var starts = 0
        var cancellations = 0
        controls.onStart = { starts += 1 }
        controls.onCancel = { cancellations += 1 }
        controls.selectTarget(.region, canStart: true)
        controls.startButton.performClick(nil)
        XCTAssertEqual(starts, 1)
        controls.onCancel?()
        XCTAssertEqual(cancellations, 1)
        let reopened = RecordingEnvironment(context: PluginRuntimeContext(pluginID: "screenshot", storage: storage))
        XCTAssertFalse(reopened.recordingAutoZoom)
        controls.selectTarget(.region, canStart: false)
        controls.startButton.performClick(nil)
        XCTAssertEqual(starts, 1)
    }

    func testInlineApplicationSelectionStartsItsExactTargetAndRejectsAClosedApp() async throws {
        let environment = RecordingEnvironment(context: PluginRuntimeContext(pluginID: "screenshot", storage: ScreenshotTestStorage()))
        let display = try makeRegion().display
        let first = RecordingTarget.application(processID: 41, bundleID: "example.first", display: display)
        let second = RecordingTarget.application(processID: 42, bundleID: "example.second", display: display)
        let catalog = RecordingCatalogFixture(.init(displays: [.init(display: display, name: "Test Display")],
            applications: [.init(target: first, name: "Same Name"), .init(target: second, name: "Same Name")]))
        let controls = RecordingControlsView(environment: environment, discoverApplications: { catalog.value })
        let picker = controls.applications
        let loaded = expectation(description: "Inline applications loaded")
        let change = picker.onChange
        var didLoad = false
        picker.onChange = {
            change?()
            if !picker.isLoading, !didLoad { didLoad = true; loaded.fulfill() }
        }
        controls.showApplications(displayID: display.id)
        defer { controls.deactivate() }
        await fulfillment(of: [loaded], timeout: 2)
        XCTAssertTrue(picker.isDescendant(of: controls))
        XCTAssertFalse(picker.isHidden)
        XCTAssertEqual(picker.collectionView.numberOfItems(inSection: 0), 2)
        XCTAssertNil(picker.selectedTarget)
        XCTAssertFalse(controls.startButton.isEnabled)
        picker.selectApplication(second)
        var started: RecordingTarget?
        controls.onStart = { started = picker.selectedTarget }
        controls.startButton.performClick(nil)
        XCTAssertEqual(started, second)

        catalog.value = .init(displays: catalog.value.displays, applications: [.init(target: first, name: "Same Name")])
        let refreshed = expectation(description: "Closed app removed")
        picker.onChange = { change?(); if !picker.isLoading { refreshed.fulfill() } }
        picker.refresh()
        await fulfillment(of: [refreshed], timeout: 2)
        XCTAssertNil(picker.selectedTarget)
        XCTAssertFalse(controls.startButton.isEnabled)
        controls.selectTarget(.region, canStart: true)
        XCTAssertTrue(picker.isHidden)
        XCTAssertTrue(controls.startButton.isEnabled)
    }

    func testLeavingApplicationModeRejectsLateDiscovery() async throws {
        let environment = RecordingEnvironment(context: PluginRuntimeContext(pluginID: "screenshot", storage: ScreenshotTestStorage()))
        let display = try makeRegion().display
        let entered = expectation(description: "Application discovery pending")
        let returned = expectation(description: "Application discovery returned")
        var continuation: CheckedContinuation<RecordingApplicationCatalog, Never>?
        let picker = RecordingApplicationPicker(environment: environment, discover: {
            let result = await withCheckedContinuation { continuation = $0; entered.fulfill() }
            returned.fulfill()
            return result
        })
        var changes = 0
        picker.onChange = { changes += 1 }
        picker.activate(displayID: display.id)
        await fulfillment(of: [entered], timeout: 2)
        picker.stop()
        let previousChanges = changes
        continuation?.resume(returning: .init(displays: [.init(display: display, name: "Test Display")], applications: []))
        await fulfillment(of: [returned], timeout: 2)
        XCTAssertNil(picker.selectedTarget)
        XCTAssertEqual(changes, previousChanges)
    }

    func testApplicationRefreshKeepsChangesThatArriveDuringDiscovery() async throws {
        let environment = RecordingEnvironment(context: PluginRuntimeContext(pluginID: "screenshot", storage: ScreenshotTestStorage()))
        let display = try makeRegion().display
        let entered = expectation(description: "First discovery pending")
        let updated = expectation(description: "Queued discovery completed")
        var continuation: CheckedContinuation<RecordingApplicationCatalog, Never>?
        var calls = 0
        let picker = RecordingApplicationPicker(environment: environment, discover: {
            calls += 1
            if calls == 1 { return await withCheckedContinuation { continuation = $0; entered.fulfill() } }
            return .init(displays: [.init(display: display, name: "Test Display")], applications: [])
        })
        picker.onChange = { if calls == 2, !picker.isLoading { updated.fulfill() } }
        picker.activate(displayID: display.id)
        defer { picker.stop() }
        await fulfillment(of: [entered], timeout: 2)
        picker.refresh()
        continuation?.resume(returning: .init(displays: [.init(display: display, name: "Test Display")],
            applications: [.init(target: .application(processID: 41, bundleID: "example.app", display: display), name: "Example")]))
        await fulfillment(of: [updated], timeout: 2)
        XCTAssertEqual(picker.collectionView.numberOfItems(inSection: 0), 0)
        XCTAssertNil(picker.selectedTarget)
    }

    func testCaptureOptionsScalePixelsAndRememberChoices() {
        XCTAssertEqual(RecordingCaptureOptions.pixelSize(nativeWidth: 3024, nativeHeight: 1964, clarity: .standard).width, 1512)
        XCTAssertEqual(RecordingCaptureOptions.pixelSize(nativeWidth: 3024, nativeHeight: 1964, clarity: .standard).height, 982)
        XCTAssertEqual(RecordingCaptureOptions.pixelSize(nativeWidth: 3024, nativeHeight: 1964, clarity: .high).width, 2560)
        XCTAssertEqual(RecordingCaptureOptions.pixelSize(nativeWidth: 1920, nativeHeight: 1080, clarity: .high).width, 1920)
        XCTAssertEqual(RecordingCaptureOptions.pixelSize(nativeWidth: 3024, nativeHeight: 1964, clarity: .native).width, 3024)

        let storage = ScreenshotTestStorage()
        let environment = RecordingEnvironment(context: PluginRuntimeContext(pluginID: "screen-recording", storage: storage))
        XCTAssertEqual(environment.recordingClarity, .high)
        XCTAssertEqual(environment.recordingFrameRate, 60)
        XCTAssertTrue(environment.recordingShowsCursor)
        XCTAssertEqual(environment.recordingBackground, .white)
        environment.recordingClarity = .standard
        environment.recordingFrameRate = 30
        environment.recordingShowsCursor = false
        environment.recordingBackground = .black
        let reopened = RecordingEnvironment(context: PluginRuntimeContext(pluginID: "screen-recording", storage: storage))
        XCTAssertEqual(reopened.recordingClarity, .standard)
        XCTAssertEqual(reopened.recordingFrameRate, 30)
        XCTAssertFalse(reopened.recordingShowsCursor)
        XCTAssertEqual(reopened.recordingBackground, .black)
        reopened.recordingFrameRate = 120
        XCTAssertEqual(reopened.recordingFrameRate, 60)
    }

    private func makeRegion() throws -> CaptureRegion {
        let display = CaptureDisplay(id: 7, frame: CGRect(x: 0, y: 0, width: 1000, height: 800),
                                     captureRect: CGRect(x: 0, y: 0, width: 1000, height: 800), scale: 1)
        return try CaptureRegion(selection: CGRect(x: 100, y: 100, width: 500, height: 400), display: display)
    }

}

@MainActor
private final class RecordingCatalogFixture {
    var value: RecordingApplicationCatalog
    init(_ value: RecordingApplicationCatalog) { self.value = value }
}
