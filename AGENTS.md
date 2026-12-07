# MacTools

- Native macOS 14+ Swift 6 (SwiftUI + AppKit) menu-bar app and plugins under `Plugins/<Name>/`.
- Run `make generate` after branch changes or adding/removing files.
- Validate with `make test TEST_FILTER=<TestClass>`, `make script-tests`, `make validate-changelog`, and `make ci`.
- User-facing UI copy is concise Chinese; code, comments, docs, and `changes/unreleased/*.md` are English.
- Do not commit, tag, push, or touch real user files or accounts.
