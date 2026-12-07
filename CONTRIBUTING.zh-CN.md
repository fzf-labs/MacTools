# 贡献指南

[English](CONTRIBUTING.md) · **简体中文**

欢迎提交问题修复、插件、翻译与界面改进。请保持每个 PR 聚焦单一问题并完成验证。

## 环境与本地运行

```bash
brew install xcodegen
make setup
```

在 `LocalConfig.xcconfig` 中填写 `DEVELOPMENT_TEAM` 与 `BUNDLE_IDENTIFIER_PREFIX` 后运行：

```bash
make run
```

## 验证与规范

- 运行 `make generate`、`make script-tests` 与相关测试（`make test TEST_FILTER=<ClassName>`）。
- 用户可见变更请在 `changes/unreleased/` 添加简明英文条目，并运行 `make validate-changelog`。
- 遵循 [LICENSE](LICENSE)（`GPL-3.0-only`），第三方声明维护在 `Sources/Resources/ThirdPartyNotices/manifest.json`。
