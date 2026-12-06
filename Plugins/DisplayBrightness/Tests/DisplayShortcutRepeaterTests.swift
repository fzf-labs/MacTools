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
}
