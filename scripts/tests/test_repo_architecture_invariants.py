#!/usr/bin/env python3
from __future__ import annotations

import json
import re
import unittest
from pathlib import Path


REPO_ROOT = Path(__file__).resolve().parents[2]
PLUGINS_ROOT = REPO_ROOT / "Plugins"
SOURCES_ROOT = REPO_ROOT / "Sources"
ALL_PLUGINS_CONTRACT_TEST = REPO_ROOT / "Tests/Core/Plugins/Dynamic/AllPluginsRuntimeContractTests.swift"
ACTION_SNAPSHOT_TEST = REPO_ROOT / "Tests/Core/Plugins/Dynamic/PluginRuntimeActionSnapshotTests.swift"

STANDALONE_HELPER_PREFIXES = (
    "Plugins/FanControl/SMCHelper/",
    "Plugins/ClipboardHistory/PasteboardReaderHelper/",
    "Plugins/SystemSoftRestart/RestartHelper/",
)

BARE_PRINT_EXEMPT_PREFIXES = (
    "Sources/MacToolsCLI/",
) + STANDALONE_HELPER_PREFIXES


def strip_swift_comments_and_strings(source: str) -> str:
    """Strip Swift comments and string literals so identifier checks stay exact."""
    pattern = re.compile(
        r'//[^\n]*'
        r'|/\*[\s\S]*?\*/'
        r'|"""[\s\S]*?"""'
        r'|"(?:\\.|[^"\\])*"'
    )
    return pattern.sub(" ", source)


class RepoArchitectureInvariantsTests(unittest.TestCase):
    def test_plugin_layout_and_runtime_test_registration(self) -> None:
        contract_test_text = ALL_PLUGINS_CONTRACT_TEST.read_text(encoding="utf-8")
        action_test_text = ACTION_SNAPSHOT_TEST.read_text(encoding="utf-8")
        registered_contract_ids = set(re.findall(r'pluginID:\s*"([^"]+)"', contract_test_text))
        registered_action_ids = set(re.findall(r'pluginID:\s*"([^"]+)"', action_test_text))

        manifests = sorted(PLUGINS_ROOT.glob("*/plugin.json"))
        self.assertTrue(manifests, "Expected plugin manifests under Plugins/")

        for manifest_path in manifests:
            plugin_dir = manifest_path.parent
            manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
            plugin_id = manifest["id"]

            with self.subTest(plugin=plugin_dir.name):
                self.assertTrue((plugin_dir / "Sources").is_dir(), f"{plugin_dir.name} missing Sources/")
                self.assertTrue(
                    list((plugin_dir / "Sources").rglob("*.swift")),
                    f"{plugin_dir.name}/Sources has no Swift files",
                )
                self.assertTrue((plugin_dir / "Bundle").is_dir(), f"{plugin_dir.name} missing Bundle/")
                self.assertTrue(
                    list((plugin_dir / "Bundle").rglob("*.swift")),
                    f"{plugin_dir.name}/Bundle has no Swift files",
                )
                build = manifest.get("build", {})
                self.assertEqual(build.get("project"), "../../MacTools.xcodeproj")
                self.assertTrue(str(build.get("scheme", "")).endswith("Plugin"))

                self.assertIn(
                    plugin_id,
                    registered_contract_ids,
                    f"{plugin_id} must be registered in AllPluginsRuntimeContractTests.swift",
                )

                plugin_swift = "\n".join(
                    p.read_text(encoding="utf-8")
                    for p in sorted((plugin_dir / "Sources").rglob("*.swift"))
                )
                conforms_action_providing = re.search(
                    r"\bPluginActionProviding\b",
                    strip_swift_comments_and_strings(plugin_swift),
                ) is not None
                if "actions" in manifest or conforms_action_providing:
                    self.assertIn(
                        plugin_id,
                        registered_action_ids,
                        f"{plugin_id} provides actions and must be registered in PluginRuntimeActionSnapshotTests.swift",
                    )

    def test_plugins_stay_isolated_from_host_app_and_legacy_workspace(self) -> None:
        violations: list[str] = []
        for plugin_dir in sorted(PLUGINS_ROOT.iterdir()):
            if not (plugin_dir / "plugin.json").is_file():
                continue
            for sub in ("Sources", "Bundle"):
                base = plugin_dir / sub
                if not base.is_dir():
                    continue
                for swift_file in sorted(base.rglob("*.swift")):
                    rel = swift_file.relative_to(REPO_ROOT).as_posix()
                    code = strip_swift_comments_and_strings(swift_file.read_text(encoding="utf-8"))
                    if re.search(r"^\s*import\s+MacTools\b", code, flags=re.MULTILINE):
                        violations.append(f"{rel}: imports host MacTools target")
                    if re.search(r"\bSettingsStyle\b", code):
                        violations.append(f"{rel}: references host SettingsStyle instead of PluginSettingsTheme")
                    if re.search(r"(?:PluginSettingsPage\s*\.|\.)workspace\s*(?:\(|\{)", code):
                        violations.append(f"{rel}: constructs deprecated PluginSettingsPage.workspace")

        self.assertEqual(violations, [], "\n".join(violations))

    def test_no_bare_print_in_app_or_plugin_sources(self) -> None:
        violations: list[str] = []
        candidates = list(SOURCES_ROOT.rglob("*.swift"))
        for plugin_dir in sorted(PLUGINS_ROOT.iterdir()):
            if not (plugin_dir / "plugin.json").is_file():
                continue
            for sub in ("Sources", "Bundle"):
                if (plugin_dir / sub).is_dir():
                    candidates.extend((plugin_dir / sub).rglob("*.swift"))

        for swift_file in sorted(candidates):
            rel = swift_file.relative_to(REPO_ROOT).as_posix()
            if rel.startswith(BARE_PRINT_EXEMPT_PREFIXES):
                continue
            code = strip_swift_comments_and_strings(swift_file.read_text(encoding="utf-8"))
            if re.search(r"(?<![A-Za-z0-9_.])print\s*\(", code):
                violations.append(f"{rel}: uses bare print(); use AppLog / OSLog instead")

        self.assertEqual(violations, [], "\n".join(violations))

    def test_root_project_and_plugins_avoid_private_framework_links_and_per_plugin_targets(self) -> None:
        root_project = (REPO_ROOT / "project.yml").read_text(encoding="utf-8")
        self.assertIsNone(
            re.search(r"(?m)^\s{2}[A-Za-z0-9]+Plugin(?:Core)?:\s*$", root_project),
            "Root project.yml must not declare per-plugin targets; let generate-plugin-project-config.rb generate them",
        )
        for fragment in sorted(PLUGINS_ROOT.glob("*/project.yml")):
            text = fragment.read_text(encoding="utf-8")
            self.assertNotIn(
                "PrivateFrameworks",
                text,
                f"{fragment.relative_to(REPO_ROOT)} must load private frameworks dynamically via dlopen",
            )

    def test_no_committed_signing_secrets_or_team_ids(self) -> None:
        xcconfigs = [REPO_ROOT / "LocalConfig.sample.xcconfig"] + sorted(
            (REPO_ROOT / "Configs").glob("*.xcconfig")
        )
        for path in xcconfigs:
            text = path.read_text(encoding="utf-8")
            for match in re.finditer(r"(?m)^[ \t]*DEVELOPMENT_TEAM[ \t]*=[ \t]*([^\r\n]*)$", text):
                value = match.group(1).strip()
                if value and value != "$(DEVELOPMENT_TEAM)":
                    self.fail(f"{path.relative_to(REPO_ROOT)} commits DEVELOPMENT_TEAM={value}")
            for match in re.finditer(r"(?m)^[ \t]*LOCAL_CODE_SIGN_IDENTITY[ \t]*=[ \t]*([^\r\n]*)$", text):
                value = match.group(1).strip()
                if value:
                    self.fail(f"{path.relative_to(REPO_ROOT)} commits LOCAL_CODE_SIGN_IDENTITY")
            self.assertNotIn("PLUGIN_CATALOG_PRIVATE_KEY_BASE64", text)

    def test_plugin_documentation_urls_resolve_to_tracked_files(self) -> None:
        missing: list[str] = []
        pattern = re.compile(r"https://github\.com/[^/]+/MacTools/blob/main/([^\s\"#?]+)")
        for manifest_path in sorted(PLUGINS_ROOT.glob("*/plugin.json")):
            manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
            url = (manifest.get("presentation") or {}).get("documentationURL") or ""
            match = pattern.match(url)
            if match:
                rel_path = match.group(1)
                if not (REPO_ROOT / rel_path).is_file():
                    missing.append(f"{manifest_path.relative_to(REPO_ROOT)} -> {rel_path}")
        self.assertEqual(missing, [], "Broken documentationURL target(s):\n" + "\n".join(missing))

    def test_markdown_relative_links_resolve(self) -> None:
        broken: list[str] = []
        link_re = re.compile(r"!?\[[^\]]*\]\(([^)]+)\)")
        for md_path in sorted(REPO_ROOT.rglob("*.md")):
            rel = md_path.relative_to(REPO_ROOT).as_posix()
            if any(
                rel.startswith(prefix)
                for prefix in (
                    "build/",
                    "site/node_modules/",
                    ".build/",
                    "changes/unreleased/",
                    "docs/pr-assets/",
                    "docs/superpowers/",
                )
            ):
                continue
            text = md_path.read_text(encoding="utf-8", errors="ignore")
            # Ignore fenced code blocks
            text_no_code = re.sub(r"```[\s\S]*?```", "", text)
            for match in link_re.finditer(text_no_code):
                raw_target = match.group(1).strip()
                if not raw_target or raw_target.startswith(("#", "http://", "https://", "mailto:", "mactools://")):
                    continue
                target_path = raw_target.split("#", 1)[0].split(" ", 1)[0]
                if not target_path:
                    continue
                resolved = (md_path.parent / target_path).resolve()
                if not resolved.exists():
                    broken.append(f"{rel} -> {raw_target}")
        self.assertEqual(broken, [], "Broken relative Markdown links:\n" + "\n".join(broken))


if __name__ == "__main__":
    unittest.main()
