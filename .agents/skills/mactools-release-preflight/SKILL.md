---
name: mactools-release-preflight
description: Prepare MacTools app or plugin releases by consolidating unreleased changelogs and auditing PluginKit compatibility, plugin release scope, old/new app behavior, and release prerequisites. Use for release readiness checks, not release execution.
---

# MacTools Release Preflight

Produce an evidence-based readiness report.

## Authority
- Edit, merge, rename, or remove ONLY `changes/unreleased/*.md` (plus write temporary report artifacts).
- Do NOT edit source code, `Configs/AppVersion.xcconfig`, `plugin.json` versions/`minHostVersion`, `CHANGELOG.md`, release scripts, or signed catalogs; describe needed fixes instead.
- Do NOT run `make release`, commit, push, tag, sign, notarize, or publish.

## Changelog Consolidation
- Group `changes/unreleased/*.md` by channel (`release: app` vs `release: plugin`), type, and feature; merge incremental fixes on unshipped features; drop internal test/refactor noise with no user or maintainer impact.
- Verify claims against the diff from the latest released tag; keep app and plugin impacts distinct; run `make validate-changelog` and `git diff --check`.

## PluginKit & Compatibility Matrix
- Check `Sources/MacToolsPluginKit/` diff against the latest released app tag (not just `AppVersion.xcconfig`).
- Distinguish binary ABI compatibility (keep `PluginKitCompatibility.currentVersion = 7` for additive optional protocols/APIs) from API availability (`NEW_API_MINIMUM_HOSTS` + consumer `plugin.json.minHostVersion`).
- Evaluate all 5 scenarios:
  1. Old app + already installed old plugin (continues loading unless disabled/replaced)
  2. Old app + newly published plugin (`minHostVersion` / ABI gating)
  3. Old app + first install or reinstall (catalog replaces entries per ID with latest package; check whether older hosts lose compatible discovery without historical fallback)
  4. New app + old plugin (loading before update, offline startup, failed update)
  5. New app + newly published plugin (runtime vs manifest/catalog alignment)

## Release Scope & Ordering
- Inspect `scripts/plugins/plan-plugin-release.py` (`auto` selects all plugins whenever `Sources/MacToolsPluginKit/` changes, vs `selected` vs `all`); distinguish tooling-wide rebuilds from per-plugin runtime changes.
- When an app release depends on updated plugin metadata/catalog entries, publish and verify the compatible plugin batch/catalog before the app release.
- Explicitly list remaining unverified steps (signing, notarization, remote deployment) and exact manual actions vs release-script-owned steps.
