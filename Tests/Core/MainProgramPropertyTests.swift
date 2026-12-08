import Foundation
import MacToolsPluginKit
import XCTest
@testable import MacTools

/// Deterministic seeded property tests covering historical bug classes and core host invariants.
@MainActor
final class MainProgramPropertyTests: XCTestCase {
    private var temporaryDirectories: [URL] = []
    private var defaultsSuites: [String] = []

    override func tearDown() {
        for url in temporaryDirectories {
            try? FileManager.default.removeItem(at: url)
        }
        for suite in defaultsSuites {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        temporaryDirectories.removeAll()
        defaultsSuites.removeAll()
        super.tearDown()
    }

    // MARK: - 1. PluginMarketplaceSortMode Strict Weak Ordering (d57d0227)

    func testMarketplaceSortModeSatisfiesStrictWeakOrderingAcrossGeneratedItems() {
        var rng = SplitMix64(seed: 0xD57D_0227)
        let states: [PluginManagementItem.State] = [
            .available,
            .localDevelopment,
            .installed,
            .updateAvailable(installedVersion: "1.0.0", catalogVersion: "1.1.0"),
            .restartRequired,
            .failed("err"),
            .incompatible("2.0"),
            .revoked(nil)
        ]
        let titles = [
            "Alpha", "alpha", "Beta", "Gamma", "Delta",
            "电池管理", "窗口布局", "剪贴板", "截屏", "Zebra"
        ]
        for locale in [Locale(identifier: "en_US_POSIX"), Locale(identifier: "en_US"), Locale(identifier: "zh-Hans")] {
            for mode in PluginMarketplaceSortMode.allCases {
                var items: [PluginManagementItem] = []
                for index in 0..<28 {
                    let state = states[rng.nextInt(upperBound: states.count)]
                    let title = titles[rng.nextInt(upperBound: titles.count)]
                    let id = "plugin-\(rng.nextInt(upperBound: 12))-\(index)"
                    items.append(
                        PluginManagementItem(
                            id: id,
                            title: title,
                            summary: nil,
                            version: "1.0.\(index)",
                            state: state,
                            packageURL: nil,
                            requiresRestartToFullyUnload: false,
                            releaseNotesURL: nil,
                            category: "utility",
                            isEnabled: rng.nextBool()
                        )
                    )
                }

                // Irreflexivity, antisymmetry, and transitivity over every triple.
                for i in items.indices {
                    XCTAssertEqual(
                        PluginMarketplaceSortMode.compare(items[i], items[i], mode: mode, locale: locale),
                        .orderedSame
                    )
                    for j in items.indices {
                        let ab = PluginMarketplaceSortMode.compare(items[i], items[j], mode: mode, locale: locale)
                        let ba = PluginMarketplaceSortMode.compare(items[j], items[i], mode: mode, locale: locale)
                        XCTAssertEqual(ab, inverted(ba), "Antisymmetry violated for \(mode)")
                    }
                }

                let sampleCount = items.count
                for _ in 0..<400 {
                    let a = items[rng.nextInt(upperBound: sampleCount)]
                    let b = items[rng.nextInt(upperBound: sampleCount)]
                    let c = items[rng.nextInt(upperBound: sampleCount)]
                    let ab = PluginMarketplaceSortMode.compare(a, b, mode: mode, locale: locale)
                    let bc = PluginMarketplaceSortMode.compare(b, c, mode: mode, locale: locale)
                    let ac = PluginMarketplaceSortMode.compare(a, c, mode: mode, locale: locale)
                    if ab == .orderedAscending && bc == .orderedAscending {
                        XCTAssertEqual(ac, .orderedAscending, "Transitivity (<) violated for \(mode) in \(locale.identifier)")
                    } else if ab == .orderedSame && bc == .orderedSame {
                        XCTAssertEqual(ac, .orderedSame, "Transitivity (==) violated for \(mode) in \(locale.identifier)")
                    } else if ab == .orderedDescending && bc == .orderedDescending {
                        XCTAssertEqual(ac, .orderedDescending, "Transitivity (>) violated for \(mode) in \(locale.identifier)")
                    }
                }

                // Sorting shuffled copies yields the identical ID order.
                let baseline = PluginMarketplaceSortMode.sorted(items, by: mode, locale: locale).map(\.id)
                for _ in 0..<8 {
                    let shuffled = rng.shuffled(items)
                    XCTAssertEqual(
                        PluginMarketplaceSortMode.sorted(shuffled, by: mode, locale: locale).map(\.id),
                        baseline
                    )
                }
            }
        }
    }

    // MARK: - 2. AppDeepLinkParser Traversal, Encoding, & Oversized URL Safety (a512765c)

    func testAppDeepLinkParserRejectsTraversalEncodedSeparatorsControlsAndOversizedURLs() throws {
        let schemes: Set<String> = ["mactools", "mactools-dev", "mactools-nightly"]
        let packs = StarterPack.allCases

        // Round-trip all starter packs across accepted schemes.
        for scheme in schemes {
            for pack in packs {
                let url = try XCTUnwrap(URL(string: "\(scheme)://app/settings/starter-packs/\(pack.rawValue)"))
                XCTAssertEqual(
                    AppDeepLinkParser.parseRoute(url, acceptedSchemes: schemes),
                    .success(.navigation(.settings(.starterPacks(pack))))
                )
            }
            let presetID = UUID(uuidString: "7B420000-0000-0000-0000-000000000099")!
            let runURL = try XCTUnwrap(URL(string: "\(scheme)://app/presets/\(presetID.uuidString)"))
            XCTAssertEqual(
                AppDeepLinkParser.parseRoute(runURL, acceptedSchemes: schemes),
                .success(.run(.preset(presetID)))
            )
        }

        // Unsafe / malformed tokens never parse into routes or plugin/action identifiers.
        let dangerousSegments = [
            "..", ".", "%2e%2e", "%2E%2E", "foo%2Fbar", "foo%2fbar",
            "foo%5Cbar", "foo%5cbar", "id%00tail", "a?extra=1", "a#frag", "a/../b"
        ]
        for segment in dangerousSegments {
            let candidatePaths = [
                "settings/starter-packs/\(segment)",
                "settings/plugins/\(segment)",
                "actions/\(segment)/toggle",
                "actions/stage-manager/\(segment)",
                "presets/\(segment)"
            ]
            for path in candidatePaths {
                guard let url = URL(string: "mactools://app/\(path)") else { continue }
                if case let .success(route) = AppDeepLinkParser.parseRoute(url, acceptedSchemes: schemes) {
                    XCTFail("Dangerous URL path accepted as \(route): mactools://app/\(path)")
                }
            }
        }

        // Oversized URL property check.
        let padding = String(repeating: "a", count: AppDeepLinkParser.maximumURLByteCount)
        let oversized = try XCTUnwrap(URL(string: "mactools://app/settings/plugins/\(padding)"))
        XCTAssertEqual(
            AppDeepLinkParser.parseRoute(oversized, acceptedSchemes: schemes),
            .failure(.oversizedInput)
        )
    }

    // MARK: - 3. PanelLayoutDestination Bidirectional Move & Session Token Safety (dee90530, a42a3b3e)

    func testPanelLayoutMoveAndUndoInvertAcrossLengthsAndClampedOffsets() throws {
        var rng = SplitMix64(seed: 0xDEE9_0530)

        for length in 1...7 {
            let base = (0..<length).map { "item-\($0)" }
            for _ in 0..<min(20, max(1, length * 3)) {
                let ids = rng.shuffled(base)
                for id in ids {
                    for offset in [-3, -1, 0, length / 2, length - 1, length, length + 4] where offset >= -3 {
                        let moved = PanelLayoutDestination.moving(id, toOffset: offset, in: ids)
                        XCTAssertEqual(moved.count, ids.count)
                        XCTAssertEqual(Set(moved), Set(ids))
                        XCTAssertEqual(moved.sorted(), ids.sorted())

                        let session = PanelLayoutEditingSession()
                        session.didSave(.init(id: id, offset: offset), beforeIDs: ids, afterIDs: moved)
                        if moved == ids {
                            XCTAssertFalse(session.canUndo(ids: moved))
                            XCTAssertNil(session.takeUndo(ids: moved))
                        } else {
                            XCTAssertTrue(session.canUndo(ids: moved))
                            let undo = try XCTUnwrap(session.takeUndo(ids: moved))
                            XCTAssertEqual(
                                PanelLayoutDestination.moving(undo.id, toOffset: undo.offset, in: moved),
                                ids,
                                "Bidirectional undo failed for ids=\(ids), id=\(id), offset=\(offset)"
                            )
                            XCTAssertNil(session.takeUndo(ids: moved), "Undo must be single-use")
                        }
                    }
                }
            }
        }

        // Stale drag token must never cancel a newer drag session.
        let session = PanelLayoutEditingSession()
        let ids = ["a", "b", "c", "d"]
        let firstToken = try XCTUnwrap(session.begin(id: "a", ids: ids))
        let secondToken = try XCTUnwrap(session.begin(id: "c", ids: ids))
        XCTAssertNotEqual(firstToken, secondToken)
        session.preview(offset: 0, ids: ids)
        session.sourceEnded(token: firstToken)
        XCTAssertEqual(session.sourceID, "c", "Stale drag token must not cancel active drag")
        XCTAssertEqual(session.finish(ids: ids), .init(id: "c", offset: 0))
    }

    // MARK: - 4. CommandPaletteRecentStore State Machine & Fail-Closed Corruption (126cc877)

    func testCommandPaletteRecentStoreStateMachineInvariants() throws {
        var rng = SplitMix64(seed: 0x126C_C877)
        let persistence = InMemoryRecentPersistence()
        var modelEnabled = true
        var modelCorrupt = false
        var modelHistory: [ActionReference] = []

        for step in 0..<240 {
            let store = CommandPaletteRecentStore(defaults: persistence)
            XCTAssertEqual(store.isEnabled, modelEnabled)

            switch rng.nextInt(upperBound: 10) {
            case 0...5:
                let actionID = "action-\(rng.nextInt(upperBound: 42))"
                let hasParams = rng.nextInt(upperBound: 5) == 0
                let ref: ActionReference
                if hasParams {
                    ref = ActionReference(
                        key: ActionKey(providerID: "prop", actionID: actionID),
                        parameters: try ActionParameterSet(["k": .string("secret-\(step)")])
                    )
                } else {
                    ref = ActionReference(key: ActionKey(providerID: "prop", actionID: actionID))
                }
                let recorded = store.recordSuccessful(ref)
                if modelEnabled && !hasParams && !modelCorrupt {
                    XCTAssertTrue(recorded)
                    modelHistory.removeAll { $0 == ref }
                    modelHistory.insert(ref, at: 0)
                    if modelHistory.count > CommandPaletteRecentStore.maximumReferenceCount {
                        modelHistory.removeLast(modelHistory.count - CommandPaletteRecentStore.maximumReferenceCount)
                    }
                } else {
                    XCTAssertFalse(recorded)
                }
            case 6:
                let enable = rng.nextBool()
                XCTAssertTrue(store.setEnabled(enable))
                modelEnabled = enable
                if !enable {
                    modelHistory.removeAll()
                    modelCorrupt = false
                }
            case 7:
                _ = store.clear()
                modelHistory.removeAll()
                modelCorrupt = false
            case 8:
                // Verify corrupt payloads fail closed instead of crashing or leaking stale entries.
                let corruptData = Data("corrupt-payload-\(step)".utf8)
                persistence.rawSet(corruptData, forKey: "command-palette.recent-actions.v1")
                modelHistory.removeAll()
                let probe = CommandPaletteRecentStore(defaults: persistence)
                XCTAssertTrue(probe.references.isEmpty)
                XCTAssertEqual(store.resolvedReferences(using: { $0 }), [])
                if modelEnabled {
                    modelCorrupt = true
                    XCTAssertNotNil(probe.loadError)
                    XCTAssertEqual(persistence.data(forKey: "command-palette.recent-actions.v1"), corruptData)
                } else {
                    modelCorrupt = false
                    XCTAssertNil(persistence.data(forKey: "command-palette.recent-actions.v1"))
                }
            default:
                break
            }

            let fresh = CommandPaletteRecentStore(defaults: persistence)
            XCTAssertLessThanOrEqual(fresh.references.count, CommandPaletteRecentStore.maximumReferenceCount)
            XCTAssertEqual(Set(fresh.references).count, fresh.references.count)
            XCTAssertEqual(fresh.isEnabled, modelEnabled)
            XCTAssertEqual(fresh.references, (modelEnabled && !modelCorrupt) ? modelHistory : [])
            if !modelEnabled || modelCorrupt {
                XCTAssertTrue(fresh.references.isEmpty)
            }
        }
    }

    // MARK: - 5. CLIManagedStore Recovery & Protected Version Invariants (51c6955e, 38d5c64e)

    func testCLIManagedStoreRecoveryAndProtectedVersionDeletionInvariants() throws {
        var rng = SplitMix64(seed: 0x51C6_955E)

        for trial in 0..<10 {
            let home = makeCanonicalTempDir()
            let versions = (0..<4).map { "12\(trial).\($0)" }
            var manifestsByDir: [String: CLIReleaseManifest] = [:]
            var activeStore: CLIManagedStore!

            for build in versions {
                let manifest = CLIReleaseManifest(
                    schema: 1,
                    channel: "nightly",
                    appVersion: "1.3.0",
                    appBuild: build,
                    cliVersion: "1.3.0",
                    cliBuild: build,
                    sourceCommit: String(repeating: "a", count: 40),
                    sourceRelease: URL(string: "https://example.invalid/releases/\(build)")!,
                    assetURL: URL(string: "https://example.invalid/releases/\(build)/mactools-cli-1.3.0-\(build)-macos-arm64.zip")!,
                    sha256: String(repeating: "a", count: 64),
                    size: 100,
                    architecture: "arm64",
                    signingIdentifier: "test.mactools.nightly.cli",
                    teamIdentifier: "TESTTEAM00",
                    protocolMinimum: 1,
                    protocolMaximum: 3
                )
                let store = CLIManagedStore(manifest: manifest, home: home)
                activeStore = store
                let lock = try store.lock(create: true)
                defer { close(lock) }
                let directory = store.root.appendingPathComponent(manifest.directoryName)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
                let data = Data(("fixture-" + build).utf8)
                let executable = directory.appendingPathComponent("mactools")
                try data.write(to: executable)
                try Data("license".utf8).write(to: directory.appendingPathComponent("LICENSE"))
                let receipt = CLIManagedReceipt(
                    owner: store.owner,
                    manifest: manifest,
                    executableHash: cliSHA256(data),
                    managedPath: executable.path,
                    linkPath: store.command.path
                )
                try JSONEncoder().encode(receipt).write(to: directory.appendingPathComponent("receipt.json"))
                manifestsByDir[manifest.directoryName] = manifest
            }

            let dirNames = Array(manifestsByDir.keys.sorted())
            _ = try activeStore.activate(dirNames[0], automaticUpdates: true) { _, _ in }
            _ = try activeStore.activate(dirNames[1], automaticUpdates: true) { _, _ in }

            // Simulate pending update / crash with recoveryPrevious set.
            let crashedActive = dirNames[2]
            let crashedPrev = dirNames[1]
            let recoveryPrev = dirNames[0]
            let crashedState = CLIManagedState(
                owner: activeStore.owner,
                active: crashedActive,
                previous: crashedPrev,
                automaticUpdates: rng.nextBool(),
                pending: true,
                recoveryPrevious: recoveryPrev,
                rollbackForRelease: nil
            )
            try activeStore.writeState(crashedState)
            let currentLink = activeStore.root.appendingPathComponent("current")
            if rng.nextBool() {
                _ = unlink(currentLink.path)
                XCTAssertEqual(symlink(crashedActive, currentLink.path), 0)
            }

            // Before recovery finishes, referenced versions including recoveryPrevious cannot be deleted.
            for protectedDir in [crashedActive, crashedPrev, recoveryPrev] {
                XCTAssertThrowsError(try activeStore.deleteVersion(protectedDir))
            }

            let recovered = try XCTUnwrap(try activeStore.recover())
            XCTAssertFalse(recovered.pending)
            XCTAssertEqual(recovered.active, crashedPrev)
            XCTAssertEqual(recovered.previous, recoveryPrev)
            XCTAssertNil(recovered.recoveryPrevious)

            // Active and previous remain protected after recovery; retired directories are deleted.
            XCTAssertThrowsError(try activeStore.deleteVersion(crashedPrev))
            XCTAssertThrowsError(try activeStore.deleteVersion(recoveryPrev))
            try activeStore.deleteVersion(dirNames[3])
            XCTAssertNil(try CLIManagedStore.entry(activeStore.root.appendingPathComponent(dirNames[3])))
        }
    }

    // MARK: - 6. WorkflowExecutionAnalysis & Automation TimeRange Wrap-Around (f98a28b3)

    func testWorkflowExecutionAnalysisRejectsCyclesDepthAndPropagatesFlags() throws {
        var rng = SplitMix64(seed: 0xF98A_28B3)
        let providerID = "prop-workflow-provider"
        let normalKey = ActionKey(providerID: providerID, actionID: "normal")
        let confirmKey = ActionKey(providerID: providerID, actionID: "confirm")
        let normalRef = ActionReference(key: normalKey)
        let confirmRef = ActionReference(key: confirmKey)

        let definitions: [ActionKey: ActionDefinition] = [
            normalKey: ActionDefinition(
                key: normalKey,
                title: "Normal",
                description: "",
                systemImage: "bolt",
                risk: .safe,
                externalInvocationPolicy: .allowed,
                capabilities: [.background, .automatic]
            ),
            confirmKey: ActionDefinition(
                key: confirmKey,
                title: "Confirm",
                description: "",
                systemImage: "shield",
                risk: .confirmationRequired,
                externalInvocationPolicy: .allowed,
                capabilities: [.background, .automatic]
            )
        ]

        // 1. Cycle detection over random workflow call edges.
        do {
            let defaults = makeDefaults()
            let store = WorkflowStore(userDefaults: defaults)
            let w0 = try store.create(name: "w0").get()
            let w1 = try store.create(name: "w1").get()
            let w2 = try store.create(name: "w2").get()
            var u0 = w0
            var u1 = w1
            var u2 = w2
            u0.steps = [WorkflowStep(reference: workflowReference(w1.id))]
            u1.steps = [WorkflowStep(reference: workflowReference(w2.id))]
            u2.steps = [WorkflowStep(reference: workflowReference(w0.id))]
            _ = try store.upsert(u0).get()
            _ = try store.upsert(u1).get()
            _ = try store.upsert(u2).get()
            let analysis = WorkflowExecutionAnalysis.analyze(
                workflowID: w0.id,
                store: store,
                definition: { definitions[$0] }
            )
            XCTAssertFalse(analysis.availability.isAvailable)
            XCTAssertEqual(WorkflowExecutionAnalysis.structuralStartError(workflowID: w0.id, store: store), .recursiveInvocation)
        }

        // 2. Depth boundary & flag propagation across chains of lengths 1...(maximumDepth + 2).
        for chainLength in 1...(WorkflowExecutionLimits.maximumDepth + 2) {
            let defaults = makeDefaults()
            let store = WorkflowStore(userDefaults: defaults)
            var workflows: [WorkflowDefinition] = []
            for i in 0..<chainLength {
                workflows.append(try store.create(name: "chain-\(i)").get())
            }
            var expectedConfirmation = false
            for i in (0..<chainLength).reversed() {
                var current = workflows[i]
                if i == chainLength - 1 {
                    let needsConfirm = rng.nextBool()
                    expectedConfirmation = needsConfirm
                    current.steps = [WorkflowStep(reference: needsConfirm ? confirmRef : normalRef)]
                } else {
                    current.steps = [WorkflowStep(reference: workflowReference(workflows[i + 1].id))]
                }
                workflows[i] = try store.upsert(current).get()
            }
            let result = WorkflowExecutionAnalysis.analyze(
                workflowID: workflows[0].id,
                store: store,
                definition: { definitions[$0] }
            )
            if chainLength > WorkflowExecutionLimits.maximumDepth {
                XCTAssertFalse(result.availability.isAvailable, "Depth \(chainLength) must exceed limit")
                XCTAssertEqual(
                    WorkflowExecutionAnalysis.structuralStartError(workflowID: workflows[0].id, store: store),
                    .maximumDepthExceeded
                )
            } else {
                XCTAssertTrue(result.availability.isAvailable, "Depth \(chainLength) should succeed")
                XCTAssertEqual(result.requiresConfirmation, expectedConfirmation)
                XCTAssertEqual(result.supportsUnattendedExecution, !expectedConfirmation)
            }
        }
    }

    func testTimeRangeConditionCoversWrapAroundMinutesPartitionExhaustively() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let evaluator = AutomationRuleEvaluator(calendar: calendar)
        let mondayStart = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 8, day: 3, hour: 0, minute: 0)))

        let intervals: [(start: Int, end: Int)] = [
            (0, 60),
            (540, 1020),
            (1320, 360), // 22:00 -> 06:00 wrap-around
            (1439, 1)
        ]
        for (start, end) in intervals {
            let condition = AutomationCondition.timeRange(
                TimeRangeAutomationCondition(startMinute: start, endMinute: end, weekdays: Array(1...7))
            )
            for minute in stride(from: 0, to: 1440, by: 17) {
                let date = mondayStart.addingTimeInterval(TimeInterval(minute * 60))
                let snapshot = AutomationEnvironmentSnapshot(
                    date: date,
                    frontmostApplicationBundleIdentifier: nil,
                    batteryLevel: nil,
                    powerSource: .unknown,
                    connectedDisplays: [],
                    networkStatus: .unavailable,
                    networkInterface: .any
                )
                let expected: Bool = if start <= end {
                    minute >= start && minute <= end
                } else {
                    minute >= start || minute <= end
                }
                XCTAssertEqual(
                    evaluator.evaluate(condition, snapshot: snapshot).isSatisfied,
                    expected,
                    "Mismatch for [\(start), \(end)] at minute \(minute)"
                )
            }
        }
    }

    // MARK: - 7. AutomaticPreferencesBackupStore Revision Monotonicity (12945e2d)

    func testAutomaticBackupWriteIfCurrentEnforcesMonotonicRevisionWatermark() throws {
        var rng = SplitMix64(seed: 0x1294_5E2D)

        for trial in 0..<8 {
            let directory = makeTempDir()
            let store = AutomaticPreferencesBackupStore(directoryURL: directory)
            var highWaterMark: UInt64 = 0
            let order = rng.shuffled((1...10).map(UInt64.init))

            for (step, revision) in order.enumerated() {
                let date = Date(timeIntervalSince1970: 1_700_000_000 + Double(trial * 100 + step))
                let backup = PreferencesBackup(
                    application: PreferencesBackup.ApplicationPreferences(
                        appearancePreference: AppAppearancePreference.system.rawValue,
                        languagePreference: AppLanguagePreference.system.rawValue,
                        menuBarClickBehavior: "standard"
                    ),
                    pluginDisplay: PluginDisplayPreferencesBackup(
                        orderedPluginIDs: ["rev-\(revision)-step-\(step)"],
                        hiddenPluginIDs: []
                    ),
                    shortcutCustomizations: [:],
                    pluginPreferences: [:],
                    exportedAt: date
                )
                let outcome = try store.writeIfCurrent(backup, relevantRevision: revision, now: date)
                if revision < highWaterMark {
                    guard case .superseded = outcome else {
                        return XCTFail("Expected superseded for revision \(revision) < watermark \(highWaterMark)")
                    }
                } else {
                    guard case .accepted = outcome else {
                        return XCTFail("Expected accepted for revision \(revision) >= watermark \(highWaterMark)")
                    }
                    highWaterMark = revision
                }
            }
        }
    }

    // MARK: - Helpers

    private func workflowReference(_ workflowID: UUID) -> ActionReference {
        ActionReference(
            key: ActionKey(
                providerID: AutomationController.providerID,
                actionID: "workflow.\(workflowID.uuidString)"
            )
        )
    }

    private func makeDefaults() -> UserDefaults {
        let suite = "MainProgramPropertyTests.\(UUID().uuidString)"
        defaultsSuites.append(suite)
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private func makeTempDir() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("MainProgramPropertyTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        temporaryDirectories.append(url)
        return url
    }

    private func makeCanonicalTempDir() -> URL {
        let url = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
            .appendingPathComponent("MainProgramPropertyTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        temporaryDirectories.append(url)
        return url
    }

    private func inverted(_ order: ComparisonResult) -> ComparisonResult {
        switch order {
        case .orderedAscending: .orderedDescending
        case .orderedDescending: .orderedAscending
        case .orderedSame: .orderedSame
        }
    }
}

private struct SplitMix64 {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func nextBool() -> Bool {
        (next() & 1) == 0
    }

    mutating func nextInt(upperBound: Int) -> Int {
        precondition(upperBound > 0)
        return Int(next() % UInt64(upperBound))
    }

    mutating func shuffled<T>(_ input: [T]) -> [T] {
        var result = input
        guard result.count > 1 else { return result }
        for index in stride(from: result.count - 1, through: 1, by: -1) {
            let swapIndex = nextInt(upperBound: index + 1)
            result.swapAt(index, swapIndex)
        }
        return result
    }
}

@MainActor
private final class InMemoryRecentPersistence: CommandPaletteRecentPersisting {
    private var storage: [String: Any] = [:]

    func object(forKey defaultName: String) -> Any? { storage[defaultName] }
    func data(forKey defaultName: String) -> Data? { storage[defaultName] as? Data }
    func set(_ value: Any?, forKey defaultName: String) { storage[defaultName] = value }
    func removeObject(forKey defaultName: String) { storage.removeValue(forKey: defaultName) }
    func rawSet(_ value: Any?, forKey defaultName: String) { storage[defaultName] = value }
}
