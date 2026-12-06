import Foundation
import OSLog
import XCTest
@testable import MiddleClickPlugin

@MainActor
final class TrackpadListenerRecoveryTests: XCTestCase {
    func testObsoleteNotificationsCannotRestartOrDisplaceCurrentRecovery() throws {
        typealias Event = TrackpadListenerRecovery.Event

        for oldEvent in Event.allCases {
            for currentEvent in Event.allCases {
                let system = TestSystem()
                let recovery = system.makeRecovery()

                recovery.start()
                recovery.start()
                XCTAssertEqual(system.handlers.count, 1)
                let oldHandler = try XCTUnwrap(system.handlers.first)
                oldHandler(oldEvent)
                recovery.stop()
                oldHandler(oldEvent)
                system.drain()
                XCTAssertEqual(system.restartCount, 0)

                recovery.start()
                let currentHandler = try XCTUnwrap(system.handlers.last)
                currentHandler(currentEvent)
                oldHandler(oldEvent)
                XCTAssertEqual(system.pending.count, 1)
                system.drain()
                XCTAssertEqual(system.restartCount, 1)
                recovery.stop()
            }
        }
    }

    func testEachRecoveryBurstRunsOnceUsingTheLastEventsDelay() throws {
        typealias Event = TrackpadListenerRecovery.Event

        let delays: [(Event, TimeInterval)] = [
            (.systemWake, 10), (.displayReconfigured, 2),
            (.multitouchDeviceArrived, 0.5), (.multitouchDeviceRemoved, 0.5),
        ]
        for (lastEvent, expectedDelay) in delays {
            let system = TestSystem()
            let recovery = system.makeRecovery()
            recovery.start()
            let handler = try XCTUnwrap(system.handlers.first)

            Event.allCases.forEach(handler)
            handler(lastEvent)

            XCTAssertEqual(system.pending.last?.delay, expectedDelay)
            system.drain()
            XCTAssertEqual(system.restartCount, 1)
            recovery.stop()
        }
    }
}

@MainActor
private final class TestSystem {
    // Keep old handlers available to simulate notifications already queued at teardown.
    var handlers: [TrackpadListenerRecovery.Handler] = []
    var pending: [(delay: TimeInterval, work: DispatchWorkItem)] = []
    var restartCount = 0

    func makeRecovery() -> TrackpadListenerRecovery {
        TrackpadListenerRecovery(
            deviceChangeDelay: 0.5,
            logger: Logger(subsystem: "MacToolsTests", category: "TrackpadListenerRecovery"),
            observe: { handler in
                self.handlers.append(handler)
                return {}
            },
            schedule: { delay, work in self.pending.append((delay, work)) },
            onRestart: { self.restartCount += 1 }
        )
    }

    func drain() {
        let work = pending
        pending.removeAll()
        work.forEach { $0.work.perform() }
    }
}
