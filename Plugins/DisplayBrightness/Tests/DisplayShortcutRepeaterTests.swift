import MacToolsPluginKit
import XCTest
@testable import DisplayBrightnessPlugin

@MainActor
final class DisplayShortcutRepeaterTests: XCTestCase {
    func testRapidPressesAreIndependentAndBounded() {
        for spacing in [Duration.milliseconds(75), .milliseconds(480)] {
            var acceleration = DisplayShortcutAcceleration()
            let origin = ContinuousClock().now
            for index in 0..<14 {
                let time = origin.advanced(by: spacing * index)
                XCTAssertEqual(acceleration.stepForPress(actionID: "increase", at: time), min(index + 1, 10))
                if index.isMultiple(of: 3) {
                    XCTAssertEqual(acceleration.stepForPress(actionID: "decrease", at: time),
                                   spacing == .milliseconds(480) ? 1 : index / 3 + 1)
                }
            }
            XCTAssertEqual(acceleration.stepForPress(actionID: "increase", at: origin.advanced(by: .seconds(60))), 1)
            XCTAssertEqual(acceleration.stepForPress(actionID: "increase", at: origin), 1)
        }
    }

    func testHoldStepNeverDropsBelowTheInitialPressStep() {
        for baseline in 1...10 {
            let steps = (0...40).map {
                DisplayShortcutAcceleration.stepForHold(elapsed: .milliseconds($0 * 100), baseline: baseline)
            }
            XCTAssertEqual(steps.first, baseline)
            XCTAssertEqual(steps.last, 10)
            XCTAssertTrue(zip(steps, steps.dropFirst()).allSatisfy { $0.0 <= $0.1 })
        }
    }

    func testReleaseDuringTheFirstAdjustmentCommitsExactlyOnce() {
        let repeater = DisplayShortcutRepeater()
        for action in ["increase", "decrease"] {
            var phases: [PluginPanelAction.SliderPhase] = []
            repeater.start(action) { _, phase in
                phases.append(phase)
                if phase == .changed { repeater.finish(action) }
            }
            repeater.finish(action)
            XCTAssertEqual(phases, [.changed, .ended])
            XCTAssertFalse(repeater.isActive(action))
        }
    }

    func testTargetSelectionKeepsAnUnreadyMouseDisplayFromRedirectingTheShortcut() {
        let main = makeTestDisplay(id: 1, name: "Main", isMain: true)
        let secondary = makeTestDisplay(id: 2, name: "Secondary")
        for mainReady in [false, true] {
            for secondaryReady in [false, true] {
                let displays = [DisplayBrightnessDisplay(display: secondary, brightness: 0.5, isPendingWrite: false, isReady: secondaryReady),
                                DisplayBrightnessDisplay(display: main, brightness: 0.5, isPendingWrite: false, isReady: mainReady)]
                let mouseTargets = DisplayShortcutTargets.select(from: displays, mode: .followsMouse) { secondary.id }
                XCTAssertEqual(mouseTargets.map(\.id), secondaryReady ? [secondary.id] : [])
                let fallback = DisplayShortcutTargets.select(from: displays, mode: .followsMouse) { nil }
                XCTAssertEqual(fallback.map(\.id), mainReady ? [main.id] : [])
                let all = DisplayShortcutTargets.select(from: displays, mode: .allDisplays) { XCTFail("No mouse lookup is needed"); return nil }
                XCTAssertEqual(all.map(\.id), mainReady && secondaryReady ? [secondary.id, main.id] : [])
            }
        }
    }
}
