import Darwin
import XCTest
import MacToolsPluginKit
@testable import KillProcessPlugin

@MainActor
final class KillProcessPluginTests: XCTestCase {
    func testSearchPrefersExactNameAndKeepsOtherUsersOutOfTheCurrentScope() {
        let finder = candidate(pid: 10, name: "Finder", cpu: 1)
        let helper = candidate(pid: 11, name: "Finder Helper", cpu: 90, path: "/tmp/Finder Helper")
        let root = candidate(pid: 12, name: "Finder", uid: 0, cpu: 80)
        let arranged = KillProcessCatalog.arrange(
            [helper, root, finder],
            query: "Finder",
            scope: .currentUser,
            sort: .cpu,
            currentUserID: 501
        )
        XCTAssertEqual(arranged.map(\.record.pid), [10, 11])
    }

    func testCPUSortPlacesMissingValuesLast() {
        let idle = candidate(pid: 2, name: "Idle", cpu: 0)
        let unknown = candidate(pid: 3, name: "Unknown", cpu: nil)
        let busy = candidate(pid: 4, name: "Busy", cpu: 12)
        let arranged = KillProcessCatalog.arrange(
            [unknown, idle, busy],
            query: "",
            scope: .all,
            sort: .cpu,
            currentUserID: 501
        )
        XCTAssertEqual(arranged.map(\.record.pid), [4, 2, 3])
        let ascending = KillProcessCatalog.arrange(
            [unknown, idle, busy],
            query: "",
            scope: .all,
            sort: .cpu,
            direction: .ascending,
            currentUserID: 501
        )
        XCTAssertEqual(ascending.map(\.record.pid), [2, 4, 3])
    }

    func testNameSortReversesAndKeepsTheExactSearchMatchFirst() {
        let alpha = candidate(pid: 1, name: "Alpha", cpu: 0)
        let zulu = candidate(pid: 2, name: "Zulu", cpu: 0)
        let helper = candidate(pid: 4, name: "Alpha Helper", cpu: 0)
        let descending = KillProcessCatalog.arrange(
            [alpha, zulu],
            query: "",
            scope: .all,
            sort: .name,
            direction: .descending,
            currentUserID: 501
        )
        XCTAssertEqual(descending.map(\.record.pid), [2, 1])
        let searched = KillProcessCatalog.arrange(
            [helper, alpha],
            query: "Alpha",
            scope: .all,
            sort: .name,
            direction: .descending,
            currentUserID: 501
        )
        XCTAssertEqual(searched.map(\.record.pid), [1, 4])
    }

    func testCPUPercentUsesCoreTimeBetweenMatchingSamples() {
        let previous = KillProcessCPU.Sample(startMicroseconds: 5, cpuNanoseconds: 0, wallNanoseconds: 0)
        let halfCore = KillProcessCPU.Sample(
            startMicroseconds: 5,
            cpuNanoseconds: 500_000_000,
            wallNanoseconds: 1_000_000_000
        )
        let twoCores = KillProcessCPU.Sample(
            startMicroseconds: 5,
            cpuNanoseconds: 2_000_000_000,
            wallNanoseconds: 1_000_000_000
        )
        let replaced = KillProcessCPU.Sample(
            startMicroseconds: 6,
            cpuNanoseconds: 2_000_000_000,
            wallNanoseconds: 1_000_000_000
        )
        XCTAssertEqual(KillProcessCPU.percent(previous: previous, current: halfCore) ?? -1, 50, accuracy: 0.001)
        XCTAssertEqual(KillProcessCPU.percent(previous: previous, current: twoCores) ?? -1, 200, accuracy: 0.001)
        XCTAssertNil(KillProcessCPU.percent(previous: nil, current: halfCore))
        XCTAssertNil(KillProcessCPU.percent(previous: previous, current: replaced))
        XCTAssertEqual(
            KillProcessCPU.nanoseconds(fromMachAbsolute: 24, numer: 125, denom: 3),
            1_000
        )
    }

    func testMemoryFormattingUsesBinaryUnits() {
        XCTAssertEqual(KillProcessFormatting.memory(1536), "1.5 KB")
        XCTAssertEqual(KillProcessFormatting.memory(1_610_612_736), "1.5 GB")
    }

    func testProtectedProcessesCannotBeSignaled() {
        let session = makeSession()
        session.apply([
            record(pid: 1, name: "launchd"),
            record(pid: 99, name: "MacTools"),
            record(pid: 40, name: "WindowServer"),
        ])
        session.selection = [1, 99, 40]
        session.quitSelected(force: true)
        XCTAssertTrue(signals.isEmpty)
        XCTAssertEqual(session.status, "系统进程和 MacTools 自身会继续运行。")
    }

    func testQuitSendsTermAndForceQuitOfSeveralProcessesAsksFirst() {
        let session = makeSession()
        session.apply([record(pid: 42, name: "Notes"), record(pid: 43, name: "node")])
        session.selection = [42]
        session.quitSelected(force: false)
        XCTAssertEqual(signals.count, 1)
        XCTAssertEqual(signals.first?.0, 42)
        XCTAssertEqual(signals.first?.1, SIGTERM)

        signals.removeAll()
        session.selection = [42, 43]
        session.quitSelected(force: true)
        XCTAssertEqual(session.pendingForceCount, 2)
        XCTAssertTrue(signals.isEmpty)
        session.confirmForceQuit()
        XCTAssertEqual(signals.map(\.1), [SIGKILL, SIGKILL])
    }

    func testReusedPIDAndSuccessfulAppQuitDoNotSendASecondSignal() {
        let session = makeSession(identityStart: 99, terminateResult: true)
        session.apply([record(pid: 42, name: "Notes")])
        session.selection = [42]
        session.quitSelected(force: false)
        XCTAssertTrue(signals.isEmpty)
        XCTAssertEqual(terminateCount, 0)

        identityStart = 10
        session.quitSelected(force: false)
        XCTAssertEqual(terminateCount, 1)
        XCTAssertTrue(signals.isEmpty)
    }

    func testFirstVisibleProcessStartsSelected() {
        let session = makeSession()
        session.apply([record(pid: 7, name: "Notes"), record(pid: 8, name: "Mail")])
        XCTAssertEqual(session.selection, Set([session.visibleEntries[0].id]))
    }

    func testReaderListsTheCurrentProcess() async {
        let records = await KillProcessReader().snapshot()
        let current = records.first { $0.pid == ProcessInfo.processInfo.processIdentifier }
        XCTAssertNotNil(current)
        XCTAssertFalse(current?.name.isEmpty ?? true)
        XCTAssertGreaterThan(current?.startMicroseconds ?? 0, 0)
    }

    func testPluginIdentifiesItselfWithoutASecondOpenAction() {
        let plugin = KillProcessPlugin(localization: PluginLocalization(bundle: .main))
        XCTAssertEqual(plugin.metadata.id, "kill-process")
        XCTAssertFalse(plugin is any PluginActionProviding)
        XCTAssertNotNil(plugin.settingsPage)
    }

    private var signals: [(Int32, Int32)] = []
    private var identityStart: UInt64 = 10
    private var terminateCount = 0

    private func makeSession(identityStart: UInt64 = 10, terminateResult: Bool = false) -> KillProcessSession {
        self.identityStart = identityStart
        self.terminateCount = 0
        self.signals = []
        let client = KillProcessSignalClient(
            identity: { [unowned self] pid in
                KillProcessIdentity(pid: pid, startMicroseconds: self.identityStart)
            },
            application: { [unowned self] _ in
                KillProcessApplicationHandle(
                    terminate: {
                        self.terminateCount += 1
                        return terminateResult
                    },
                    forceTerminate: { false }
                )
            },
            signal: { [unowned self] pid, signal in
                self.signals.append((pid, signal))
                return .sent
            }
        )
        return KillProcessSession(
            localization: PluginLocalization(bundle: .main),
            storage: KillProcessMemoryStorage(),
            client: client,
            currentPID: 99,
            currentUserID: 501
        )
    }

    private func record(pid: Int32, name: String, uid: UInt32 = 501) -> KillProcessRecord {
        KillProcessRecord(
            pid: pid,
            parentPID: 1,
            userID: uid,
            name: name,
            path: "/tmp/\(name)",
            cpuPercent: 1,
            memoryBytes: 1024,
            startMicroseconds: 10
        )
    }

    private func candidate(
        pid: Int32,
        name: String,
        uid: UInt32 = 501,
        cpu: Double?,
        path: String = ""
    ) -> KillProcessCandidate {
        KillProcessCandidate(
            record: KillProcessRecord(
                pid: pid,
                parentPID: 1,
                userID: uid,
                name: name,
                path: path,
                cpuPercent: cpu,
                memoryBytes: nil,
                startMicroseconds: 10
            ),
            displayName: name,
            bundleIdentifier: nil
        )
    }
}

@MainActor
private final class KillProcessMemoryStorage: PluginStorage {
    var values: [String: Any] = [:]
    func object(forKey key: String) -> Any? { values[key] }
    func data(forKey key: String) -> Data? { values[key] as? Data }
    func string(forKey key: String) -> String? { values[key] as? String }
    func stringArray(forKey key: String) -> [String]? { values[key] as? [String] }
    func integer(forKey key: String) -> Int { values[key] as? Int ?? 0 }
    func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
    func removeObject(forKey key: String) { values[key] = nil }
    func migrateValueIfNeeded(fromLegacyKey: String, to key: String) {}
}
