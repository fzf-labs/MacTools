import Foundation
import XCTest
@testable import TranslatorPlugin

@MainActor
final class SelectedTextCapturePipelineTests: XCTestCase {
    func testFirstSuccessfulStrategyWins() async {
        let pipeline = SelectedTextCapturePipeline(strategies: [
            StubSelectedTextCapture(
                strategyID: .accessibility,
                result: SelectedTextCaptureResult(
                    text: nil,
                    strategyID: .accessibility,
                    isEditable: false,
                    sourceApplicationBundleID: "com.example.first",
                    failureReason: "失败"
                )
            ),
            StubSelectedTextCapture(
                strategyID: .browserAppleScript,
                result: SelectedTextCaptureResult(
                    text: "selected text",
                    strategyID: .browserAppleScript,
                    isEditable: true,
                    sourceApplicationBundleID: "com.example.second",
                    failureReason: "忽略"
                )
            ),
            StubSelectedTextCapture(
                strategyID: .simulatedCopy,
                result: SelectedTextCaptureResult(
                    text: "later text",
                    strategyID: .simulatedCopy,
                    isEditable: false,
                    sourceApplicationBundleID: "com.example.third",
                    failureReason: nil
                )
            ),
        ], allowsSimulatedCopy: { true })

        let result = await pipeline.capture(context: SelectedTextCaptureContext())

        XCTAssertEqual(result.text, "selected text")
        XCTAssertEqual(result.strategyID, .browserAppleScript)
        XCTAssertTrue(result.isEditable)
        XCTAssertEqual(result.sourceApplicationBundleID, "com.example.second")
        XCTAssertNil(result.failureReason)
    }

    func testBlankTextFallsThroughAfterTrimming() async {
        let pipeline = SelectedTextCapturePipeline(strategies: [
            StubSelectedTextCapture(
                strategyID: .accessibility,
                result: SelectedTextCaptureResult(
                    text: " \n\t ",
                    strategyID: .accessibility,
                    isEditable: true,
                    sourceApplicationBundleID: "com.example.blank",
                    failureReason: nil
                )
            ),
            StubSelectedTextCapture(
                strategyID: .browserAppleScript,
                result: SelectedTextCaptureResult(
                    text: "browser text",
                    strategyID: .browserAppleScript,
                    isEditable: false,
                    sourceApplicationBundleID: "com.apple.Safari",
                    failureReason: nil
                )
            ),
        ])

        let result = await pipeline.capture(context: SelectedTextCaptureContext())

        XCTAssertEqual(result.text, "browser text")
        XCTAssertEqual(result.strategyID, .browserAppleScript)
        XCTAssertEqual(result.sourceApplicationBundleID, "com.apple.Safari")
    }

    func testBrowserContextPrefersAppleScriptOverAccessibilityText() async {
        let pipeline = SelectedTextCapturePipeline(strategies: [
            StubSelectedTextCapture(
                strategyID: .accessibility,
                result: SelectedTextCaptureResult(
                    text: "accessibility text",
                    strategyID: .accessibility,
                    isEditable: true,
                    sourceApplicationBundleID: "com.apple.Safari",
                    failureReason: nil
                )
            ),
            StubSelectedTextCapture(
                strategyID: .browserAppleScript,
                result: SelectedTextCaptureResult(
                    text: "browser selection",
                    strategyID: .browserAppleScript,
                    isEditable: false,
                    sourceApplicationBundleID: "com.apple.Safari",
                    failureReason: nil
                )
            ),
        ])

        let result = await pipeline.capture(context: SelectedTextCaptureContext(frontmostApplicationBundleID: "com.apple.Safari"))

        XCTAssertEqual(result.text, "browser selection")
        XCTAssertEqual(result.strategyID, .browserAppleScript)
    }

    func testBrowserCaptureOnlyExecutesForSupportedApplications() async {
        let capture = BrowserAppleScriptSelectedTextCapture(executor: StubBrowserAppleScriptExecutor())
        for bundleID in ["com.apple.Safari", "com.google.Chrome"] {
            let result = await capture.capture(context: .init(frontmostApplicationBundleID: bundleID))
            XCTAssertEqual(result.text, "browser selection")
            XCTAssertEqual(result.sourceApplicationBundleID, bundleID)
        }
        for bundleID in ["com.apple.Safari.preview", "com.example.editor", nil] {
            let result = await capture.capture(context: .init(frontmostApplicationBundleID: bundleID))
            XCTAssertNil(result.text)
        }
    }

    func testBrowserContextFallsBackToAccessibilityWhenAppleScriptFails() async {
        let pipeline = SelectedTextCapturePipeline(strategies: [
            StubSelectedTextCapture(
                strategyID: .accessibility,
                result: SelectedTextCaptureResult(
                    text: "accessibility fallback",
                    strategyID: .accessibility,
                    isEditable: true,
                    sourceApplicationBundleID: "com.apple.Safari",
                    failureReason: nil
                )
            ),
            StubSelectedTextCapture(
                strategyID: .browserAppleScript,
                result: SelectedTextCaptureResult(
                    text: nil,
                    strategyID: .browserAppleScript,
                    isEditable: false,
                    sourceApplicationBundleID: "com.apple.Safari",
                    failureReason: "自动化取词失败"
                )
            ),
        ])

        let result = await pipeline.capture(context: SelectedTextCaptureContext(frontmostApplicationBundleID: "com.apple.Safari"))

        XCTAssertEqual(result.text, "accessibility fallback")
        XCTAssertEqual(result.strategyID, .accessibility)
    }

    func testAllFailuresReturnsMissingSelection() async {
        let pipeline = SelectedTextCapturePipeline(strategies: [
            StubSelectedTextCapture(
                strategyID: .accessibility,
                result: SelectedTextCaptureResult(
                    text: nil,
                    strategyID: .accessibility,
                    isEditable: false,
                    sourceApplicationBundleID: nil,
                    failureReason: "失败"
                )
            ),
            StubSelectedTextCapture(
                strategyID: .simulatedCopy,
                result: SelectedTextCaptureResult(
                    text: nil,
                    strategyID: .simulatedCopy,
                    isEditable: false,
                    sourceApplicationBundleID: nil,
                    failureReason: "复制失败"
                )
            ),
        ])

        let result = await pipeline.capture(context: SelectedTextCaptureContext())

        XCTAssertEqual(result, .missing)
        XCTAssertEqual(result.failureReason, "未找到选中文本")
    }

    func testPermissionRequiredFailureIsPreservedWhenNoStrategySucceeds() async {
        let pipeline = SelectedTextCapturePipeline(strategies: [
            StubSelectedTextCapture(
                strategyID: .accessibility,
                result: SelectedTextCaptureResult(
                    text: nil,
                    strategyID: .accessibility,
                    isEditable: false,
                    sourceApplicationBundleID: "com.example.secure",
                    failureReason: "Please grant Accessibility access.",
                    requiresAccessibilityPermission: true
                )
            ),
            StubSelectedTextCapture(
                strategyID: .simulatedCopy,
                result: SelectedTextCaptureResult(
                    text: nil,
                    strategyID: .simulatedCopy,
                    isEditable: false,
                    sourceApplicationBundleID: nil,
                    failureReason: "复制失败"
                )
            ),
        ])

        let result = await pipeline.capture(context: SelectedTextCaptureContext())

        XCTAssertNil(result.text)
        XCTAssertEqual(result.strategyID, .accessibility)
        XCTAssertFalse(result.isEditable)
        XCTAssertEqual(result.sourceApplicationBundleID, "com.example.secure")
        XCTAssertTrue(result.requiresAccessibilityPermission)
        XCTAssertEqual(result.failureReason, "Please grant Accessibility access.")
    }

    func testReturnedTextIsTrimmed() async {
        let pipeline = SelectedTextCapturePipeline(strategies: [
            StubSelectedTextCapture(
                strategyID: .simulatedCopy,
                result: SelectedTextCaptureResult(
                    text: "\n  trimmed text \t",
                    strategyID: .simulatedCopy,
                    isEditable: false,
                    sourceApplicationBundleID: "com.example.app",
                    failureReason: nil
                )
            ),
        ], allowsSimulatedCopy: { true })

        let result = await pipeline.capture(context: SelectedTextCaptureContext())

        XCTAssertEqual(result.text, "trimmed text")
        XCTAssertEqual(result.strategyID, .simulatedCopy)
        XCTAssertEqual(result.sourceApplicationBundleID, "com.example.app")
        XCTAssertNil(result.failureReason)
    }

    func testCancellingBrowserCaptureCancelsItsWorker() async {
        let (started, startSignal) = AsyncStream<Void>.makeStream()
        let (finished, finishSignal) = AsyncStream<Bool>.makeStream()
        let capture = BrowserAppleScriptSelectedTextCapture(
            executor: SuspendedBrowserAppleScriptExecutor(started: startSignal, finished: finishSignal),
            timeout: 5
        )
        let task = Task { await capture.capture(context: .init(frontmostApplicationBundleID: "com.apple.Safari")) }
        var starts = started.makeAsyncIterator()
        _ = await starts.next()

        task.cancel()

        let result = await task.value
        var completions = finished.makeAsyncIterator()
        let workerWasCancelled = await completions.next()
        XCTAssertNil(result.text)
        XCTAssertNil(result.strategyID)
        XCTAssertEqual(workerWasCancelled, true)
    }
}

private struct StubBrowserAppleScriptExecutor: BrowserAppleScriptExecuting {
    func execute(_ script: String) async throws -> String? {
        "browser selection"
    }
}

private struct SuspendedBrowserAppleScriptExecutor: BrowserAppleScriptExecuting {
    let started: AsyncStream<Void>.Continuation
    let finished: AsyncStream<Bool>.Continuation

    func execute(_ script: String) async throws -> String? {
        started.yield()
        started.finish()
        defer {
            finished.yield(Task.isCancelled)
            finished.finish()
        }
        try await Task.sleep(for: .seconds(5))
        return "late selection"
    }
}

private struct StubSelectedTextCapture: SelectedTextCapturing {
    let strategyID: SelectedTextCaptureStrategyID
    let result: SelectedTextCaptureResult

    func capture(context: SelectedTextCaptureContext) async -> SelectedTextCaptureResult {
        result
    }
}
