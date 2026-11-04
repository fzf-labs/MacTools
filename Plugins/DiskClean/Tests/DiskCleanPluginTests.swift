import XCTest
import MacToolsPluginKit
@testable import MacTools
@testable import DiskCleanPlugin

@MainActor
final class DiskCleanPluginTests: XCTestCase {
    func testDeclaresSharedFullDiskAccessRequirement() throws {
        let plugin = DiskCleanPlugin(controller: FakeDiskCleanPluginController())

        let requirement = try XCTUnwrap(plugin.permissionRequirements.first)
        XCTAssertEqual(requirement.id, "full-disk-access")
        XCTAssertEqual(plugin.permissionRequirements.count, 1)
    }

    func testInvokingScanForwardsToController() {
        let controller = FakeDiskCleanPluginController()
        let plugin = DiskCleanPlugin(controller: controller)

        plugin.handleAction(.invokeAction(controlID: DiskCleanPlugin.ControlID.scan))

        XCTAssertEqual(controller.scanCallCount, 1)
    }

    func testCanonicalActionOpensReviewAndStartsScanWithoutCleaning() async throws {
        let controller = FakeDiskCleanPluginController()
        let presenter = SpyDiskCleanWorkspacePresenter()
        let plugin = DiskCleanPlugin(controller: controller, workspacePresenter: presenter)
        var presentationRequests = 0
        plugin.requestSettingsPresentation = { presentationRequests += 1 }
        let definition = try XCTUnwrap(plugin.actionDefinitions.first)

        XCTAssertEqual(definition.key.actionID, "scan-and-review")
        XCTAssertEqual(definition.externalInvocationPolicy, .unavailable)
        XCTAssertEqual(definition.risk, .safe)

        let handle = try plugin.beginAction(
            ActionInvocation(
                reference: ActionReference(key: definition.key),
                source: .actionGrid,
                mode: .foreground
            )
        )

        let result = await handle.result()
        XCTAssertEqual(result, .succeeded())
        XCTAssertEqual(presenter.presentCount, 1)
        XCTAssertEqual(presentationRequests, 0)
        XCTAssertEqual(controller.scanCallCount, 1)
        XCTAssertEqual(controller.cleanCallCount, 0)
    }

    func testOpenDetailsAndSettingsActionPresentWorkspaceWindow() {
        let presenter = SpyDiskCleanWorkspacePresenter()
        let plugin = DiskCleanPlugin(
            controller: FakeDiskCleanPluginController(),
            workspacePresenter: presenter
        )
        var presentationRequests = 0
        plugin.requestSettingsPresentation = { presentationRequests += 1 }

        plugin.handleAction(.invokeAction(controlID: DiskCleanPlugin.ControlID.openDetails))
        plugin.handleSettingsAction(.invoke(controlID: DiskCleanPlugin.ControlID.openWindow))

        XCTAssertEqual(presenter.presentCount, 2)
        XCTAssertEqual(presentationRequests, 0)
        guard case .form = plugin.settingsPage?.body else {
            return XCTFail("Expected the settings page to stay a form")
        }
    }

    func testDeactivateClosesWorkspaceWindow() {
        let presenter = SpyDiskCleanWorkspacePresenter()
        let plugin = DiskCleanPlugin(
            controller: FakeDiskCleanPluginController(),
            workspacePresenter: presenter
        )

        plugin.deactivate(reason: .disabled)

        XCTAssertEqual(presenter.closeCount, 1)
    }

    /// The panel no longer decides "what to clean": it only forwards commands to the Controller; selection is Controller-owned state.
    func testInvokingCleanForwardsToControllerWithoutComposingItsOwnSelection() {
        let controller = FakeDiskCleanPluginController()
        let plugin = DiskCleanPlugin(controller: controller)
        controller.snapshot = makeScannedSnapshot(
            candidates: [
                makePluginTestCandidate(
                    id: "allowed",
                    path: "/Users/tester/Library/Caches/App",
                    sizeResult: .testComplete(bytes: 10)
                )
            ],
            selection: makeSelection(selected: ["allowed"], bytes: 10)
        )

        plugin.handleAction(.invokeAction(controlID: DiskCleanPlugin.ControlID.clean))

        XCTAssertEqual(controller.cleanCallCount, 1)
    }

    /// Button copy must state how many items and roughly how much, and say what the removal mode will do (design §8.2, §8.4).

    /// "Open Details" must actually switch the settings window; before M4 it was a no-op.

    /// The "(limited)" suffix always derives from limitations, not from happening to scan a protected candidate (design §4.5, §8.2).

    func testPanelDisablesCleanWhenResultExpired() {
        let controller = FakeDiskCleanPluginController()
        let plugin = DiskCleanPlugin(controller: controller)
        controller.snapshot = makeScannedSnapshot(
            candidates: [
                makePluginTestCandidate(
                    id: "allowed",
                    path: "/Users/tester/Library/Caches/App",
                    sizeResult: .testComplete(bytes: 10)
                )
            ],
            isResultExpired: true
        )

        plugin.handleAction(.setDisclosureExpanded(true))
        let controls = plugin.rowState.detail?.primaryControls ?? []

        XCTAssertEqual(controls.first { $0.id == DiskCleanPlugin.ControlID.clean }?.isEnabled, false)
    }

    /// Permanent-delete confirmation: panel swaps to Confirm/Cancel, and Clean must disappear —
    /// the same button must not swing between two meanings.

    func testConfirmAndCancelActionsForwardToController() {
        let controller = FakeDiskCleanPluginController()
        let plugin = DiskCleanPlugin(controller: controller)
        controller.snapshot = makeConfirmingSnapshot(itemCount: 1, totalEstimatedBytes: 1_024)

        plugin.handleAction(.invokeAction(controlID: DiskCleanPlugin.ControlID.confirmClean))
        plugin.handleAction(.invokeAction(controlID: DiskCleanPlugin.ControlID.cancelClean))

        XCTAssertEqual(controller.confirmCallCount, 1)
        XCTAssertEqual(controller.cancelPendingCallCount, 1)
    }

    /// Trash completion copy must not say "freed": objects still sit in Trash, space is not reclaimed yet (design §7.7).

    /// Startup reconciliation must run on activate, or orphan staged objects have no second discovery path.
    func testActivateTriggersStagingReconciliation() async {
        let reconciler = SpyDiskCleanStagingReconciler()
        let storage = URL(fileURLWithPath: "/tmp/diskclean-plugin-activate-test")
        let plugin = DiskCleanPlugin(
            controller: FakeDiskCleanPluginController(),
            storageDirectory: storage,
            reconciler: reconciler
        )

        plugin.activate(context: PluginRuntimeContext(pluginID: "disk-clean"))

        await waitUntil("reconciliation was triggered") { !reconciler.reconciledDirectories.isEmpty }
        XCTAssertEqual(reconciler.reconciledDirectories, [storage])
    }

    private func makeConfirmingSnapshot(
        itemCount: Int,
        totalEstimatedBytes: Int64
    ) -> DiskCleanControllerSnapshot {
        DiskCleanControllerSnapshot(
            phase: .confirming,
            scope: .rules(choices: Set(DiskCleanChoice.allCases)),
            scanResult: nil,
            executionResult: nil,
            isResultStale: false,
            errorMessage: nil,
            removalMode: .permanent,
            pendingPlan: DiskCleanPendingPlanSummary(
                itemCount: itemCount,
                totalEstimatedBytes: totalEstimatedBytes,
                mode: .permanent
            )
        )
    }

    /// Default-select all cleanable candidates so Clean-button availability is decided by the condition under test, not masked by an empty selection.
    private func makeScannedSnapshot(
        candidates: [DiskCleanCandidate],
        limitations: [DiskCleanScanLimitation] = [],
        isResultExpired: Bool = false,
        removalMode: DiskCleanRemovalMode = .trash,
        selection: DiskCleanSelectionProjection? = nil
    ) -> DiskCleanControllerSnapshot {
        let cleanable = candidates.filter(\.isCleanable)
        let resolvedSelection = selection ?? makeSelection(
            selected: Set(cleanable.map(\.id)),
            bytes: cleanable.reduce(0) { $0 + $1.estimatedBytes }
        )
        return DiskCleanControllerSnapshot(
            phase: .scanned,
            scope: .rules(choices: Set(DiskCleanChoice.allCases)),
            scanResult: DiskCleanScanResult(
                scope: .rules(choices: Set(DiskCleanChoice.allCases)),
                candidates: candidates,
                scannedAt: Date(timeIntervalSince1970: 0),
                limitations: limitations
            ),
            executionResult: nil,
            isResultStale: false,
            isResultExpired: isResultExpired,
            errorMessage: nil,
            removalMode: removalMode,
            selection: resolvedSelection
        )
    }

    private func makeSelection(
        selected: Set<DiskCleanCandidate.ID>,
        selectable: Set<DiskCleanCandidate.ID>? = nil,
        bytes: Int64
    ) -> DiskCleanSelectionProjection {
        DiskCleanSelectionProjection(
            selectedIDs: selected,
            selectableIDs: selectable ?? selected,
            selectedEstimatedBytes: bytes,
            categoryStates: [.appCaches: selected.isEmpty ? .noneSelected : .allSelected]
        )
    }

    private func makePluginTestCandidate(
        id: String,
        path: String,
        safety: DiskCleanSafetyStatus = .allowed,
        sizeResult: DiskCleanSizeResult?
    ) -> DiskCleanCandidate {
        DiskCleanCandidate(
            id: id,
            targetID: "cache.rule",
            legacyRuleID: "cache.rule",
            category: .appCaches,
            path: path,
            risk: .low,
            safety: safety,
            sizeResult: sizeResult
        )
    }
}

@MainActor
private final class SpyDiskCleanWorkspacePresenter: DiskCleanWorkspacePresenting {
    private(set) var presentCount = 0
    private(set) var closeCount = 0

    func present() {
        presentCount += 1
    }

    func close() {
        closeCount += 1
    }
}

@MainActor
private final class FakeDiskCleanPluginController: DiskCleanControlling {
    var onStateChange: (() -> Void)?
    var snapshot = DiskCleanControllerSnapshot.initial
    private(set) var scanCallCount = 0
    private(set) var canceledOperationCount = 0
    private(set) var selectedChoiceChanges: [(choice: DiskCleanChoice, isSelected: Bool)] = []
    private(set) var cleanCallCount = 0
    private(set) var confirmCallCount = 0
    private(set) var cancelPendingCallCount = 0
    private(set) var removalModeChanges: [DiskCleanRemovalMode] = []
    private(set) var candidateSelectionChanges: [(id: DiskCleanCandidate.ID, isSelected: Bool)] = []
    private(set) var categorySelectionChanges: [(category: DiskCleanCategoryID, isSelected: Bool)] = []

    private(set) var scopeChanges: [DiskCleanScanScope] = []

    func setScope(_ scope: DiskCleanScanScope) {
        scopeChanges.append(scope)
        snapshot = DiskCleanControllerSnapshot(
            phase: snapshot.phase,
            scope: scope,
            scanResult: snapshot.scanResult,
            executionResult: snapshot.executionResult,
            isResultStale: snapshot.isResultStale,
            isResultExpired: snapshot.isResultExpired,
            errorMessage: snapshot.errorMessage
        )
        onStateChange?()
    }

    func setChoice(_ choice: DiskCleanChoice, isSelected: Bool) {
        selectedChoiceChanges.append((choice: choice, isSelected: isSelected))
        var nextChoices = snapshot.selectedChoices
        if isSelected {
            nextChoices.insert(choice)
        } else {
            nextChoices.remove(choice)
        }
        setScope(.rules(choices: nextChoices))
    }

    func scan() {
        scanCallCount += 1
        onStateChange?()
    }

    func clean() {
        cleanCallCount += 1
        onStateChange?()
    }

    func setCandidateSelected(_ candidateID: DiskCleanCandidate.ID, isSelected: Bool) {
        candidateSelectionChanges.append((id: candidateID, isSelected: isSelected))
        onStateChange?()
    }

    func setCategorySelection(_ category: DiskCleanCategoryID, isSelected: Bool) {
        categorySelectionChanges.append((category: category, isSelected: isSelected))
        onStateChange?()
    }

    func confirmPendingClean() {
        confirmCallCount += 1
        onStateChange?()
    }

    func cancelPendingClean() {
        cancelPendingCallCount += 1
        onStateChange?()
    }

    func setRemovalMode(_ mode: DiskCleanRemovalMode) {
        removalModeChanges.append(mode)
        onStateChange?()
    }

    func cancelCurrentOperation() {
        canceledOperationCount += 1
        onStateChange?()
    }
}
