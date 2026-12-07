# Contributing to MacTools

**English** · [简体中文](CONTRIBUTING.zh-CN.md)

Bug fixes, plugins, translations, and focused improvements are welcome. Keep each pull request scoped to one problem and verify your changes.

## Setup and Local Run

Use macOS with Xcode (Swift 6) and XcodeGen:

```bash
brew install xcodegen
make setup
```

Set `DEVELOPMENT_TEAM` and `BUNDLE_IDENTIFIER_PREFIX` in `LocalConfig.xcconfig`, then run:

```bash
make run
```

## Validation & PRs

- Run `make generate`, `make script-tests`, and focused XCTest (`make test TEST_FILTER=<ClassName>`).
- Add concise English user-facing fragments under `changes/unreleased/` when changing user-visible behavior (`make validate-changelog`).
- Follow [LICENSE](LICENSE) (`GPL-3.0-only`) and keep third-party notices updated in `Sources/Resources/ThirdPartyNotices/manifest.json`.
- For agent guidelines, see [AGENTS.md](AGENTS.md).
