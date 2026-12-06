import XCTest
import MacToolsPluginKit
@testable import DisplayBrightnessPlugin

@MainActor
final class DisplayWriteLifecycleTests: XCTestCase {
    func testCancellationIsStickyAcrossBackendRetirement() throws {
        for cancelFirst in [false, true] {
            let writes = DisplayWriteLifecycle<String>()
            let request = writes.nextID()
            if cancelFirst { writes.deferInterruptionForDispatchedWrite(request, invalidating: true) }
            writes.retire(request, backend: "disconnected backend")
            if !cancelFirst { XCTAssertTrue(writes.deferInterruptionIfRetired(request, invalidating: true)) }

            let retired = try XCTUnwrap(writes.takeRetired(request))
            XCTAssertEqual(retired.resolution, .invalidated)
            XCTAssertEqual(retired.backend, "disconnected backend")
            XCTAssertNil(writes.takeRetired(request))
        }
    }

    func testPreCancelledWaitDoesNotStartOrRegisterAWrite() async {
        let writes = DisplayWriteLifecycle<String>()
        var started = false
        let request = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            return await writes.wait(for: 42, timeout: .seconds(5), start: { _ in started = true }) { _, _ in }
        }

        let result = await request.value
        XCTAssertEqual(result, .failed(message: PluginKitLocalization.actionUnavailable))
        XCTAssertFalse(started)
        XCTAssertEqual(writes.timeoutCount, 0)
    }

    func testMonotonicSlotsDoNotOverlapOrDelayAnotherDisplay() {
        for interval in [Duration.milliseconds(60), .milliseconds(80), .milliseconds(100)] {
            var deadlines = DisplayWriteDeadlines()
            let now = ContinuousClock.now
            for index in 0..<5 {
                XCTAssertEqual(deadlines.reserve(for: 1, now: now, interval: interval), interval * index)
                XCTAssertEqual(deadlines.reserve(for: 2, now: now.advanced(by: interval * index), interval: interval), .zero)
            }
            XCTAssertEqual(deadlines.reserve(for: 1, now: now.advanced(by: interval * 6), interval: interval), .zero)
        }
    }
}
