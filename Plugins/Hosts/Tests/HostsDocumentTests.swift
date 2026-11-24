import MacToolsPluginKit
import XCTest
@testable import HostsPlugin

@MainActor
final class HostsDocumentTests: XCTestCase {
    private var roots: [URL] = []

    override func tearDown() {
        for root in roots {
            try? FileManager.default.removeItem(at: root)
        }
        roots = []
        super.tearDown()
    }

    func testRecordsCommentsAndDisabledLinesRoundTrip() {
        let source = "# note\n\n127.0.0.1 localhost me # home\n# ::1 ip6-localhost"
        XCTAssertEqual(HostsDocument.render(HostsDocument.lines(from: source)), source)
        XCTAssertEqual(HostsDocument.issueLines(in: "10.0.0.1 ok.local\n999.1.1.1 bad"), [2])
        XCTAssertTrue(HostsDocument.isIPAddress("::1"))
        XCTAssertFalse(HostsDocument.namesAreValid("-bad"))
    }

    func testComposePreservesOutsideLinesAndSkipsDisabledGroups() throws {
        let region = try HostsDocument.split("127.0.0.1 localhost\n# keep\n")
        let enabled = scheme("10.0.0.8 dev.local", enabled: true)
        let disabled = scheme("10.0.0.9 hidden.local", enabled: false)
        let once = try HostsDocument.compose(region: region, schemes: [enabled, disabled])
        XCTAssertTrue(once.hasPrefix("127.0.0.1 localhost\n# keep\n"))
        XCTAssertTrue(once.contains(HostsDocument.beginMarker))
        XCTAssertTrue(once.contains("10.0.0.8 dev.local"))
        XCTAssertFalse(once.contains("hidden.local"))
        XCTAssertTrue(once.contains(HostsDocument.endMarker))
        let again = try HostsDocument.compose(region: try HostsDocument.split(once), schemes: [enabled, disabled])
        XCTAssertEqual(once, again)
    }

    func testBrokenMarkersAndInjectedMarkersAreRejected() throws {
        XCTAssertThrowsError(try HostsDocument.split("# === MacTools Hosts Begin ===\n127.0.0.1 localhost\n")) {
            XCTAssertEqual($0 as? HostsFileError, .brokenMarkers)
        }
        let scheme = scheme("127.0.0.1 ok.local\n\(HostsDocument.beginMarker)", enabled: true)
        XCTAssertThrowsError(try HostsDocument.compose(region: HostsRegion(prefix: "", suffix: ""), schemes: [scheme])) {
            XCTAssertEqual($0 as? HostsFileError, .markerInScheme)
        }
    }

    func testApplyReplacesManagedBlockAndKeepsBackup() async throws {
        let root = try makeRoot()
        let hosts = root.appendingPathComponent("hosts")
        let original = """
        127.0.0.1 localhost
        \(HostsDocument.beginMarker)
        1.2.3.4 old.local
        \(HostsDocument.endMarker)
        # trailer

        """
        try original.write(to: hosts, atomically: true, encoding: .utf8)
        let backups = root.appendingPathComponent("backups")
        let coordinator = HostsApplyCoordinator(
            hostsPath: hosts.path,
            backupDirectory: backups,
            fileIO: DirectHostsFileIO()
        )
        let group = scheme("10.9.8.7 dev.local", enabled: true)
        let written = try await coordinator.apply(schemes: [group])
        XCTAssertTrue(written.contains("127.0.0.1 localhost"))
        XCTAssertTrue(written.contains("# trailer"))
        XCTAssertTrue(written.contains("10.9.8.7 dev.local"))
        XCTAssertFalse(written.contains("old.local"))
        let backupFiles = try FileManager.default.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil)
        XCTAssertEqual(backupFiles.count, 1)
        XCTAssertEqual(try String(contentsOf: backupFiles[0], encoding: .utf8), original)
        _ = try await coordinator.apply(schemes: [group])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil).count, 1)
    }

    func testInvalidContentAndEmptyResultDoNotWrite() async throws {
        let root = try makeRoot()
        let hosts = root.appendingPathComponent("hosts")
        let original = "\(HostsDocument.beginMarker)\n10.0.0.1 dev.local\n\(HostsDocument.endMarker)\n"
        try original.write(to: hosts, atomically: true, encoding: .utf8)
        let recorder = RecordingHostsIO(text: original)
        let coordinator = HostsApplyCoordinator(
            hostsPath: hosts.path,
            backupDirectory: root.appendingPathComponent("backups"),
            fileIO: recorder
        )
        await assertThrows(.invalidLines(schemeID: recorder.ignoredID, lineNumbers: [1]), coordinator: coordinator, schemes: [
            HostScheme(id: recorder.ignoredID, name: "Bad", content: "not a hosts line", isEnabled: true),
        ])
        XCTAssertEqual(recorder.writes, 0)
        XCTAssertEqual(recorder.text, original)

        let cleared = try await coordinator.apply(schemes: [scheme("", enabled: false)])
        XCTAssertEqual(recorder.writes, 1)
        XCTAssertEqual(cleared, HostsDocument.normalize(HostsDocument.baseline))
        XCTAssertFalse(cleared.contains(HostsDocument.beginMarker))
        XCTAssertTrue(cleared.contains("127.0.0.1\tlocalhost"))
    }

    func testSymlinkAndCancellationLeaveTheFileUntouched() async throws {
        let root = try makeRoot()
        let real = root.appendingPathComponent("real")
        try "127.0.0.1 localhost\n".write(to: real, atomically: true, encoding: .utf8)
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let coordinator = HostsApplyCoordinator(
            hostsPath: link.path,
            backupDirectory: root.appendingPathComponent("backups"),
            fileIO: DirectHostsFileIO()
        )
        await assertThrows(.notRegularFile, coordinator: coordinator, schemes: [scheme("10.0.0.1 dev.local", enabled: true)])
        XCTAssertEqual(try String(contentsOf: real, encoding: .utf8), "127.0.0.1 localhost\n")

        let hosts = root.appendingPathComponent("hosts")
        try "127.0.0.1 localhost\n".write(to: hosts, atomically: true, encoding: .utf8)
        let cancelling = HostsApplyCoordinator(
            hostsPath: hosts.path,
            backupDirectory: root.appendingPathComponent("cancel-backups"),
            fileIO: CancelHostsIO(text: "127.0.0.1 localhost\n")
        )
        await assertThrows(.cancelled, coordinator: cancelling, schemes: [scheme("10.0.0.1 dev.local", enabled: true)])
        XCTAssertEqual(try String(contentsOf: hosts, encoding: .utf8), "127.0.0.1 localhost\n")
    }

    func testUnreadableLibraryIsQuarantined() throws {
        let root = try makeRoot()
        let url = root.appendingPathComponent(HostsLibrary.fileName)
        try #"{"version":2,"schemes":[{"secret":"keep"}]}"#.write(to: url, atomically: true, encoding: .utf8)
        let snapshot = try HostsLibraryStore.load(from: root)
        XCTAssertEqual(snapshot.status, .recovered)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        let quarantined = try String(contentsOf: root.appendingPathComponent("library.json.unreadable"), encoding: .utf8)
        XCTAssertTrue(quarantined.contains("keep"))
    }

    func testSessionWritesEnabledGroupWithoutConfirmingInvalidText() async throws {
        let root = try makeRoot()
        let hosts = root.appendingPathComponent("hosts")
        let original = "127.0.0.1 localhost\n"
        try original.write(to: hosts, atomically: true, encoding: .utf8)
        let session = HostsSession(
            directory: root.appendingPathComponent("data"),
            hostsPath: hosts.path,
            fileIO: DirectHostsFileIO(),
            localization: PluginLocalization(bundle: Bundle(for: HostsDocumentTests.self))
        )
        await session.reloadSystem()
        let id = try XCTUnwrap(session.schemes.first?.id)
        session.select(.scheme(id))
        session.updateSource("not a hosts line")
        session.setEnabled(id, true)
        await session.finishPendingWrite()
        XCTAssertNil(session.dialog)
        XCTAssertEqual(session.failure, .invalidLines(count: 1, example: 1))
        XCTAssertEqual(session.selectedScheme?.isEnabled, false)
        XCTAssertEqual(try String(contentsOf: hosts, encoding: .utf8), original)

        session.updateSource("10.4.5.6\tapp.local")
        session.setEnabled(id, true)
        await session.finishPendingWrite()
        XCTAssertEqual(session.selectedScheme?.content, "10.4.5.6 app.local")
        XCTAssertNil(session.dialog)
        XCTAssertNil(session.failure)
        XCTAssertEqual(session.selectedScheme?.isEnabled, true)
        let written = try String(contentsOf: hosts, encoding: .utf8)
        XCTAssertTrue(written.contains("127.0.0.1 localhost"))
        XCTAssertTrue(written.contains("10.4.5.6 app.local"))
    }

    func testFormattingCollapsesWhitespaceWithoutReordering() {
        let raw = "127.0.0.1\tlocalhost   me   #  home\n#  note\n\n#   10.0.0.1    app.local\n"
        let once = HostsDocument.formatted(raw)
        XCTAssertEqual(once, "127.0.0.1 localhost me # home\n#  note\n\n# 10.0.0.1 app.local")
        XCTAssertEqual(HostsDocument.formatted(once), once)
        XCTAssertEqual(
            HostsDocument.tidyLines("127.0.0.1 host\n"),
            HostsDocument.logicalLines("127.0.0.1 host\n")
        )
    }

    func testNameIssuesPreferTheEarliestAddress() {
        let region = HostsRegion(prefix: "127.0.0.1 localhost\n", suffix: "10.0.0.5 extra.local\n")
        let first = HostScheme(id: UUID(), name: "Work", content: "127.0.0.1 LocalHost\n10.0.0.8 dev.local\n", isEnabled: true)
        let second = HostScheme(id: UUID(), name: "Home", content: "10.1.1.1 dev.local\n# 10.9.9.9 hidden.local\n", isEnabled: true)
        let disabled = HostScheme(id: UUID(), name: "Off", content: "10.9.9.9 dev.local\n", isEnabled: false)
        let issues = HostsDocument.nameIssues(region: region, schemes: [first, second, disabled])

        let localhost = issues.first { $0.key == "localhost" }
        XCTAssertEqual(localhost?.addressesDiffer, false)
        XCTAssertEqual(localhost?.effective.place, .beforeMarkers)
        XCTAssertEqual(localhost?.name, "localhost")
        XCTAssertEqual(localhost?.later.count, 1)

        let dev = issues.first { $0.key == "dev.local" }
        XCTAssertEqual(dev?.addressesDiffer, true)
        XCTAssertEqual(dev?.effective.address, "10.0.0.8")
        XCTAssertEqual(dev?.later.map(\.address), ["10.1.1.1"])
        XCTAssertNil(issues.first { $0.key == "extra.local" || $0.key == "hidden.local" })

        let configured = HostsDocument.nameIssues(region: region, schemes: [first, second, disabled], includeDisabledSchemes: true)
        let configuredDev = configured.first { $0.key == "dev.local" }
        XCTAssertEqual(configuredDev?.effective.address, "10.0.0.8")
        XCTAssertEqual(configuredDev?.effective.isActive, true)
        XCTAssertEqual(configuredDev?.later.map(\.address), ["10.1.1.1", "10.9.9.9"])
        XCTAssertEqual(configuredDev?.later.last?.isActive, false)
    }

    func testAddressWithOnlyACommentRemainsAnEntry() {
        let lines = HostsDocument.lines(from: "12.0.0.1 # 123\n")
        guard case .record(let record) = lines.first?.kind else {
            return XCTFail("expected an entry")
        }
        XCTAssertEqual(record.address, "12.0.0.1")
        XCTAssertEqual(record.names, "")
        XCTAssertEqual(record.comment, "123")
        XCTAssertTrue(record.isEnabled)
        XCTAssertEqual(HostsDocument.render(lines), "12.0.0.1 # 123")
        XCTAssertEqual(HostsDocument.issueLines(in: "12.0.0.1 # 123\n"), [1])
    }

    func testEquivalentIPv6AddressesAreNotConflicts() {
        let region = HostsRegion(prefix: "::1 localhost\n", suffix: "")
        let scheme = HostScheme(id: UUID(), name: "Work", content: "0:0:0:0:0:0:0:1 localhost\n", isEnabled: true)
        let issues = HostsDocument.nameIssues(region: region, schemes: [scheme])
        XCTAssertEqual(issues.first?.addressesDiffer, false)
    }

    func testLineEditsShowAddedAndRemovedLines() {
        let diff = HostsDocument.lineEdits(from: "a\nb\nc\n", to: "a\nc\nd\n")
        XCTAssertEqual(diff.omitted, 0)
        XCTAssertEqual(diff.edits, [
            HostsLineEdit(kind: .removed, text: "b"),
            HostsLineEdit(kind: .added, text: "d"),
        ])
    }

    func testRestoreReplacesTheFileAndRejectsUnsafeBackups() async throws {
        let root = try makeRoot()
        let hosts = root.appendingPathComponent("hosts")
        let current = "127.0.0.1 localhost\n"
        try current.write(to: hosts, atomically: true, encoding: .utf8)
        let backups = root.appendingPathComponent("backups", isDirectory: true)
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        let backupName = "hosts-20260101-000000-abcd.hosts"
        let previous = "10.0.0.1 old.local\n"
        try previous.write(to: backups.appendingPathComponent(backupName), atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(
            at: backups.appendingPathComponent("hosts-20260103-000000-ffff.hosts"),
            withDestinationURL: hosts
        )
        XCTAssertEqual(HostsBackupCatalog.entries(in: backups).map(\.name), [backupName])

        let coordinator = HostsApplyCoordinator(
            hostsPath: hosts.path,
            backupDirectory: backups,
            fileIO: DirectHostsFileIO()
        )
        let restored = try await coordinator.restore(fileName: backupName)
        XCTAssertEqual(restored, previous)
        XCTAssertEqual(try String(contentsOf: hosts, encoding: .utf8), previous)
        let names = try FileManager.default.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil)
            .map(\.lastPathComponent)
            .filter { $0.hasSuffix(".hosts") }
        XCTAssertTrue(names.contains(backupName))
        XCTAssertEqual(names.filter { !$0.contains("ffff") }.count, 2)
        let copy = try XCTUnwrap(names.first { $0 != backupName && !$0.contains("ffff") })
        XCTAssertEqual(try String(contentsOf: backups.appendingPathComponent(copy), encoding: .utf8), current)

        do {
            _ = try await coordinator.restore(fileName: "../hosts")
            XCTFail("expected an unsafe backup name to be refused")
        } catch HostsFileError.unsupportedDestination {
        } catch {
            XCTFail("unexpected \(error)")
        }
        XCTAssertEqual(try String(contentsOf: hosts, encoding: .utf8), previous)

        let emptyName = "hosts-20260102-000000-eeee.hosts"
        try Data().write(to: backups.appendingPathComponent(emptyName))
        do {
            _ = try await coordinator.restore(fileName: emptyName)
            XCTFail("expected an empty backup to be refused")
        } catch HostsFileError.emptyResult {
        } catch {
            XCTFail("unexpected \(error)")
        }
        XCTAssertEqual(try String(contentsOf: hosts, encoding: .utf8), previous)
    }

    func testSwitchingSchemesKeepsTheSelectedEntriesAndConflicts() async throws {
        let root = try makeRoot()
        let hosts = root.appendingPathComponent("hosts")
        try "127.0.0.1 localhost\n".write(to: hosts, atomically: true, encoding: .utf8)
        let session = HostsSession(
            directory: root.appendingPathComponent("data"),
            hostsPath: hosts.path,
            fileIO: DirectHostsFileIO(),
            localization: PluginLocalization(bundle: Bundle(for: HostsDocumentTests.self))
        )
        await session.reloadSystem()
        let first = try XCTUnwrap(session.schemes.first?.id)
        session.select(.scheme(first))
        session.updateSource("10.0.0.1 one.local\n10.0.0.2 shared.local")
        XCTAssertEqual(session.entryCount(for: first), 2)

        session.addScheme()
        let second = try XCTUnwrap(session.selectedScheme?.id)
        session.updateSource("10.9.9.9 shared.local")
        XCTAssertEqual(session.configuredConflicts.map(\.name), ["shared.local"])

        session.setEditorMode(.source)
        session.select(.scheme(first))
        session.setEditorMode(.entries)
        XCTAssertEqual(HostsDocument.render(session.draft), "10.0.0.1 one.local\n10.0.0.2 shared.local")
        XCTAssertFalse(session.isLoadingDraft)

        let conflicts = session.configuredConflicts
        session.select(.scheme(second))
        XCTAssertEqual(session.configuredConflicts, conflicts)
        XCTAssertEqual(HostsDocument.render(session.draft), "10.9.9.9 shared.local")
        XCTAssertEqual(session.entryCount(for: second), 1)

        session.updateSource("10.0.0.2 shared.local")
        XCTAssertTrue(session.configuredConflicts.isEmpty)
    }

    func testPrivilegeCommandQuotesPathsAndRefusesOtherDestinations() async {
        let script = PrivilegedHostsWriter.grantScript(user: #"a b"c"#, path: "/etc/hosts")
        XCTAssertTrue(script.contains(#""user:a b\"c allow read,write,append""#))
        XCTAssertTrue(script.contains("quoted form of"))
        XCTAssertTrue(script.contains("/bin/chmod +a"))
        XCTAssertTrue(script.hasSuffix("with administrator privileges"))
        do {
            try await PrivilegedHostsWriter.write(content: "127.0.0.1 localhost\n", to: "/tmp/not-hosts")
            XCTFail("expected the privileged writer to refuse")
        } catch HostsFileError.unsupportedDestination {
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    private func scheme(_ content: String, enabled: Bool) -> HostScheme {
        HostScheme(id: UUID(), name: "Work", content: content, isEnabled: enabled)
    }

    private func assertThrows(
        _ expected: HostsFileError,
        coordinator: HostsApplyCoordinator,
        schemes: [HostScheme]
    ) async {
        do {
            _ = try await coordinator.apply(schemes: schemes)
            XCTFail("expected \(expected)")
        } catch let error as HostsFileError {
            if case .invalidLines(let schemeID, let lines) = expected,
               case .invalidLines(let actualID, let actualLines) = error {
                XCTAssertEqual(actualID, schemeID)
                XCTAssertEqual(actualLines, lines)
            } else {
                XCTAssertEqual(error, expected)
            }
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("hosts-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        roots.append(root)
        return root
    }
}

private final class RecordingHostsIO: HostsFileIO, @unchecked Sendable {
    let ignoredID = UUID()
    var text: String
    var writes = 0

    init(text: String) { self.text = text }

    func read(path: String) throws -> String { text }

    func write(content: String, to path: String) async throws {
        writes += 1
        text = content
    }
}

private struct CancelHostsIO: HostsFileIO {
    var text: String

    func read(path: String) throws -> String { text }

    func write(content: String, to path: String) async throws {
        throw HostsFileError.cancelled
    }
}
