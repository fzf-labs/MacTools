# Native UI refresh evidence

Date: 2026-11-09  
Environment: Apple silicon MacBook Pro, macOS 27.2, Xcode toolchain at `/Applications/Xcode.app/Contents/Developer`.

## Shared component renders

The following images were rendered at 2x using SwiftUI `ImageRenderer` and the compiled PluginKit framework. They use synthetic data and exercise the actual `PluginWorkspacePage`, `PluginPanelCardBackground`, `PluginMetricValue`, section header, navigation label, and editor-surface components.

- [Light appearance](shared-ui-light.png)
- [Dark appearance](shared-ui-dark.png)

Manual inspection found no clipped labels, numeric readouts, or editor boundaries in these samples. The original and polished card variants share content and dimensions, with their respective corner treatments.

These are component layout renders. They do not show a running menu-bar popover or validate native glass refraction, its arrow, shadows, keyboard focus, paste behavior, or desktop performance. On-device acceptance remains open in the [proposal](../../specs/2026-11-08-native-ui-refresh-proposal.md#10-acceptance).

## Automated validation

`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer make ci` passed:

- 257 repository script tests, including the minimum-host inventory, localization, generated data, and changelog checks.
- 3,419 XCTest cases passed; 6 cases were skipped; no test failures.
- The frozen PluginKit v7 binary compatibility client passed.

The full test run also emitted runtime warnings, including screenshot constraint recovery and test-helper thread/QoS diagnostics outside this change's source paths. A passing result does not establish that those unrelated warnings are resolved.

`git diff --check` and local documentation-link checks passed. No release, tag, commit, or installed-app replacement was performed during that initial implementation check.

## Polished default activation

The user subsequently requested enabling the optimized appearance. `polished` is now the single fallback used by both AppKit shell resolution and the SwiftUI content preference. Missing or invalid values select the polished solid variant; explicit comparison choices remain supported.

The local development app had an explicit `glass` preference. It was changed to `polished` at the user's request, followed by a normal `make run` build, verified installation, and restart. The installed executable matches the build product, signature verification passed, and the running app's stored variant was verified as `polished`.

The focused `MenuBarPanelChromeTests` run passed all 3 cases, including the updated default, invalid-value fallback, retained explicit choices, and material/accessibility policies. Changelog validation passed. The earlier full CI result above was not rerun for this host-only default change.

Live native screenshots and accessibility state were reviewed in the current light appearance:

- Opened the dashboard through Command Palette and inspected existing chart and numeric widgets.
- Switched to the feature panel and inspected title/subtitle hierarchy, truncated long text, switches, and action buttons.
- Entered layout editing and used Done to return to normal browsing without moving or adding items.
- Closed with Escape and reopened the dashboard successfully.

The inspected content showed no overlapping labels, displaced controls, or unexpected layout shifts. These are restrained typography, geometry, and control-treatment changes within the existing layout. Glass and polished already share content, so switching this machine from glass to polished primarily changes the outer material.

The live captures contain user data and were not copied into the repository. The linked PNGs remain synthetic shared-component renders. This follow-up does not validate dark appearance, older macOS versions, multi-display placement, or rendering performance.
