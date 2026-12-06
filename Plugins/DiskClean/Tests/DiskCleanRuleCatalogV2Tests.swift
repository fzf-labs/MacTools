import XCTest
@testable import MacTools
@testable import DiskCleanPlugin

/// Covers stable rule identities and the active catalog's safety constraints.
final class DiskCleanRuleCatalogV2Tests: XCTestCase {
    private let catalog = DiskCleanRuleCatalogV2.current

    func testActiveTargetsRetainEveryLegacyRuleIdentity() {
        let legacyIDs: Set<String> = [
            "cache.user-essentials",
            "cache.macos-app-state",
            "cache.apple-sandboxed-apps",
            "cache.cloud-storage",
            "cache.office-apps",
            "cache.virtualization",
            "cache.communication",
            "cache.ai-assistants",
            "cache.creative-tools",
            "cache.productivity-media",
            "cache.utilities",
            "cache.games-notes-remote",
            "cache.launchers-system-utils",
            "developer.xcode-derived-data",
            "developer.xcode-user-caches",
            "developer.simulator-unavailable",
            "developer.simulator-caches",
            "developer.package-manager-dynamic-caches",
            "developer.javascript-caches",
            "developer.python-caches",
            "developer.rust-go-docker",
            "developer.mobile-caches",
            "developer.jvm-caches",
            "developer.jetbrains-toolbox-old-versions",
            "developer.ai-agent-old-versions",
            "developer.editor-caches",
            "developer.cloud-devops-caches",
            "developer.language-caches",
            "developer.database-api-caches",
            "developer.misc-caches",
            "developer.shell-network-caches",
            "developer.homebrew",
            "browser.safari",
            "browser.chrome",
            "browser.edge",
            "browser.arc-dia",
            "browser.brave",
            "browser.helium-yandex",
            "browser.firefox",
            "browser.opera-vivaldi",
            "browser.comet-orion-zen",
            "browser.service-worker",
            "browser.old-versions",
        ]
        XCTAssertTrue(legacyIDs.isSubset(of: Set(catalog.ruleTargets.map(\.legacyRuleID))))
    }

    func testSplitLegacyRulesKeepEveryTargetUnderTheSameLegacyID() {
        XCTAssertEqual(
            catalog.targets(legacyRuleID: "cache.user-essentials").map(\.id),
            ["cache.user-essentials.caches", "cache.user-essentials.logs"]
        )
        XCTAssertEqual(
            catalog.targets(legacyRuleID: "developer.rust-go-docker").map(\.id),
            ["developer.rust-go", "developer.docker"]
        )
        XCTAssertEqual(
            catalog.targets(legacyRuleID: "browser.chrome").map(\.id),
            ["browser.chrome", "browser.chrome.service-worker"]
        )
    }

    // MARK: - Glob ownership

    func testTargetIDsAreUniqueAndNonEmpty() {
        let ids = catalog.targets.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertFalse(ids.contains { $0.isEmpty })
        for target in catalog.targets {
            XCTAssertEqual(catalog.target(id: target.id)?.id, target.id)
        }
    }

    // MARK: - Reserved roots

    func testReservedRootPathsAreNonEmptyNormalizedAbsolutePaths() {
        let home = "/Users/diskclean-tests"
        for target in catalog.targets {
            if target.id.hasPrefix("purge.") {
                // Only allowed empty class: scan roots are user-configured; the catalog has no fixed prefix.
                // Reserved roots come from the expansion source at runtime; see
                // `DiskCleanScanEngineTests.testDeveloperArtifactScanReservesConfiguredRoots`.
                XCTAssertTrue(target.reservedRootPaths.isEmpty, "developer-artifact target must not hardcode reserved roots: \(target.id)")
            } else {
                XCTAssertFalse(target.reservedRootPaths.isEmpty, "target missing reserved roots: \(target.id)")
            }
            for path in target.expandedReservedRootPaths(homeDirectory: home) {
                XCTAssertTrue(path.hasPrefix("/"), "reserved root is not absolute: \(target.id) \(path)")
                XCTAssertFalse(path.contains { "*?[".contains($0) }, "reserved root contains glob: \(target.id) \(path)")
                XCTAssertFalse(path.contains("//"), "reserved root not normalized: \(target.id) \(path)")
                XCTAssertFalse(path.hasSuffix("/"), "reserved root has trailing slash: \(target.id) \(path)")
                XCTAssertEqual(
                    path,
                    (path as NSString).standardizingPath,
                    "reserved root not normalized: \(target.id) \(path)"
                )
            }
        }
    }

    /// The real criterion is **no path component may be a symlink** — the sizing root opener uses `O_NOFOLLOW_ANY`
    /// (see `DiskCleanRootOpener` docs); intermediate symlinks also fail with ELOOP.
    /// A final-component symlink is a legitimate candidate (measured as the link, not followed).
    ///
    /// Only runtime `realpath(3)` can decide that, and catalog globs often point at paths that may not exist on this machine,
    /// so here we statically block the three well-known macOS symlink prefixes (`/var -> private/var`,
    /// `/tmp -> private/tmp`, `/etc -> private/etc`). Future system directories must use `/private/...` physical paths.
    /// Note `resolvingSymlinksInPath()` does not help: it tends to strip `/private` rather than add it.
    func testNoTargetPathStartsWithSymlinkedSystemPrefix() {
        let symlinkedRoots = ["/var", "/tmp", "/etc"]
        for target in catalog.targets {
            for path in target.pathGlobs + target.reservedRootPaths {
                for root in symlinkedRoots {
                    XCTAssertNotEqual(path, root, "path must use /private physical path: \(target.id) \(path)")
                    XCTAssertFalse(
                        path.hasPrefix(root + "/"),
                        "path traverses a symlinked directory; rewrite to /private physical path: \(target.id) \(path)"
                    )
                }
            }
        }
    }

    /// Reserved roots must equal the deduped set of glob fixed-directory prefixes — recompute independently so hand-edited globs cannot drift.

    func testDynamicTargetReservedRootsCoverProviderScopes() {
        XCTAssertEqual(
            catalog.target(id: "developer.simulator-unavailable")?.reservedRootPaths,
            ["~/Library/Developer/CoreSimulator/Devices"]
        )
        XCTAssertEqual(
            catalog.target(id: "developer.jetbrains-toolbox-old-versions")?.reservedRootPaths,
            ["~/Library/Application Support/JetBrains/Toolbox/apps"]
        )
        XCTAssertEqual(
            catalog.target(id: "browser.old-versions")?.reservedRootPaths.first,
            "~/Library/Application Support/Google/GoogleUpdater"
        )
    }

    // MARK: - Risk and category

    func testDynamicTargetsAreAtLeastMediumRisk() {
        let dynamicTargets = catalog.targets.filter(\.isDynamic)
        XCTAssertEqual(dynamicTargets.count, 4)
        XCTAssertEqual(
            Set(dynamicTargets.map(\.id)),
            [
                "developer.simulator-unavailable",
                "developer.jetbrains-toolbox-old-versions",
                "developer.ai-agent-old-versions",
                "browser.old-versions"
            ]
        )
        for target in dynamicTargets {
            XCTAssertGreaterThanOrEqual(target.risk, .medium, "dynamic target risk too low: \(target.id)")
        }
    }

    // MARK: - Locking and FDA

    func testProcessLockedTargetsAlsoDeclareBundleIDs() {
        for target in catalog.targets where !target.skipWhenProcessIsRunning.isEmpty {
            XCTAssertFalse(
                target.lockedByBundleIDs.isEmpty,
                "declares process names but no bundle IDs: \(target.id)"
            )
        }
    }

    /// TCC-protected prefix table (design §9).
    ///
    /// Declared **independently in the test**; marks are reverse-derived from it: a catalog that sets
    /// `requiresFullDiskAccess` wrongly, or omits it when required, fails either way. New targets whose
    /// full glob set lands in protected ranges without the mark are also caught here.
    ///
    /// Rationale is in `DiskCleanRuleCatalogV2` docs; briefly: containers use macOS 14+
    /// `kTCCServiceSystemPolicyAppData` (prompts), Safari caches and Suggestions/Calendars/AddressBook
    /// are FDA / Calendar / Contacts protected (silent EPERM).
    private static let tccProtectedPrefixes = [
        "~/Library/Containers/",
        "~/Library/Group Containers/",
        "~/Library/Caches/com.apple.Safari",
        "~/Library/Safari",
        "~/Library/Suggestions",
        "~/Library/Calendars",
        "~/Library/Application Support/AddressBook"
    ]

    func testFullDiskAccessMarksAreDerivableFromTCCProtectedPrefixes() {
        for target in catalog.ruleTargets where !target.pathGlobs.isEmpty {
            let allProtected = target.pathGlobs.allSatisfy { glob in
                Self.tccProtectedPrefixes.contains { glob.hasPrefix($0) }
            }
            XCTAssertEqual(
                target.requiresFullDiskAccess,
                allProtected,
                allProtected
                    ? "all globs are TCC-protected but not marked: \(target.id)"
                    : "contains non-protected globs yet marked FDA, which would skip cleanable paths too: \(target.id)"
            )
        }
    }

    /// Mark-set snapshot. Prevents silent coverage changes for unauthorized users when a target is split without carrying the mark.

    /// Dynamic and synthetic targets are never marked: the former degrades via their provider, the latter never goes through rule expansion;
    /// a mark would only make `fdaRestricted` report a target id the user cannot map to content.

    /// Split-out FDA targets must keep the parent category and risk — the only reason to split is TCC,
    /// not to change what the user sees.

    // MARK: - P2 synthetic targets

    func testExternalTargetsCoverEveryPurgeAndInstallerKind() {
        XCTAssertEqual(
            catalog.targets(in: .developerArtifacts).map(\.id),
            DiskCleanPurgeKind.allCases.map(\.targetID)
        )
        XCTAssertEqual(
            catalog.targets(in: .installers).map(\.id),
            DiskCleanInstallerKind.allCases.map(\.targetID)
        )
        for target in catalog.targets(in: .developerArtifacts) + catalog.targets(in: .installers) {
            XCTAssertTrue(target.isExternallyDiscovered, "P2 target should be external: \(target.id)")
            XCTAssertTrue(target.pathGlobs.isEmpty, "P2 target must not have globs: \(target.id)")
            // Fallback risk must be >= medium: if the expansion source omits an override, default to not selected.
            XCTAssertGreaterThanOrEqual(target.risk, .medium, "P2 fallback risk too low: \(target.id)")
        }
    }

    /// Synthetic targets must actually exist in the catalog — `DiskCleanPlanner.makePlan` looks up by targetID,
    /// throws `unknownTarget` if missing, and P2 candidates become permanently uncleansable dead items.

    // MARK: - Helpers

    /// Last complete path component before the first glob metacharacter. Without metacharacters, the path itself.
}
