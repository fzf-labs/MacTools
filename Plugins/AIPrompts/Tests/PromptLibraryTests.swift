@testable import AIPromptsPlugin
import Foundation
import MacToolsPluginKit
import XCTest

@MainActor
final class PromptLibraryTests: XCTestCase {
    func testSearchRanksTitleBeforeBodyThenFavoritesAndRecency() {
        let old = Date(timeIntervalSince1970: 100)
        let recent = Date(timeIntervalSince1970: 200)
        let title = SavedPrompt(title: "Ｃafé 摘要", body: "Notes", editedAt: old)
        let used = SavedPrompt(title: "Cafe 摘要 for work", body: "Notes", editedAt: old, usedAt: recent)
        let favorite = SavedPrompt(title: "Cafe 摘要 template", body: "Notes", isFavorite: true, editedAt: old)
        let body = SavedPrompt(title: "Other", body: "cafe 摘要", isFavorite: true, editedAt: recent)
        let prompts = [body, title, favorite, used]
        let result = SavedPrompt.search(prompts, query: "cafe 摘要", locale: Locale(identifier: "en"))
        XCTAssertEqual(result.map(\.id), [favorite.id, used.id, title.id, body.id])
    }

    func testRepeatedFieldsRenderMultilineValuesAsLiteralText() {
        let template = PromptTemplate("{{原文}}\n{{Tone Name}}\n{{原文}} {{unclosed")
        XCTAssertEqual(template.fields, ["原文", "Tone Name"])
        XCTAssertEqual(
            template.render(["原文": "first\n{{Tone Name}}", "Tone Name": "brief"]),
            "first\n{{Tone Name}}\nbrief\nfirst\n{{Tone Name}} {{unclosed"
        )
    }

    func testDeletingAllPromptsDoesNotRestoreExamplesAfterRelaunch() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let example = SavedPrompt(title: "Example", body: "Text")
        let initialLibrary = PromptLibrary(directory: directory)
        let initial = try await initialLibrary.load(examples: [example])
        XCTAssertEqual(initial, [example])

        try await initialLibrary.save([])
        let reopened = try await PromptLibrary(directory: directory).load(examples: [example])
        XCTAssertTrue(reopened.isEmpty)
    }

    func testFailedSaveKeepsCommittedPromptsAndAllowsRetryingTheDraft() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let support = directory.appendingPathComponent("support")
        let backup = directory.appendingPathComponent("backup")
        let plugin = AIPromptsPlugin(context: PluginRuntimeContext(pluginID: "ai-prompts", supportDirectory: support))
        await plugin.load()
        let original = try XCTUnwrap(plugin.prompts.first)
        var draft = original
        draft.title = "Retry this title"
        draft.body = "  Keep these spaces.\n"

        try FileManager.default.moveItem(at: support, to: backup)
        try Data().write(to: support)
        let failed = await plugin.saveEditor(draft)
        XCTAssertFalse(failed)
        XCTAssertEqual(plugin.prompts.first, original)
        let previous = try await PromptLibrary(directory: backup).load(examples: [])
        XCTAssertEqual(previous.first, original)

        try FileManager.default.removeItem(at: support)
        try FileManager.default.moveItem(at: backup, to: support)
        let succeeded = await plugin.saveEditor(draft)
        XCTAssertTrue(succeeded)
        let reopened = try await PromptLibrary(directory: support).load(examples: [])
        XCTAssertEqual(reopened.first?.title, draft.title)
        XCTAssertEqual(reopened.first?.body, draft.body)
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
