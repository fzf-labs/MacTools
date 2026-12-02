@testable import AIPromptsPlugin
import Foundation
import MacToolsPluginKit
import XCTest

@MainActor
final class PromptLibraryTests: XCTestCase {
    func testSearchRanksTitleBeforeBodyThenFavoritesUsageAndLastEdit() {
        let locale = Locale(identifier: "en")
        let old = Date(timeIntervalSince1970: 100)
        let recent = Date(timeIntervalSince1970: 200)
        let latestUse = Date(timeIntervalSince1970: 300)
        let title = SavedPrompt(title: "Ｃafé 摘要", body: "Notes", editedAt: recent)
        let used = SavedPrompt(title: "Cafe 摘要 for work", body: "Notes", editedAt: old)
        let legacy = SavedPrompt(title: "Cafe 摘要 archive", body: "Notes", editedAt: old, usedAt: latestUse)
        let favorite = SavedPrompt(title: "Cafe 摘要 template", body: "Notes", isFavorite: true, editedAt: old)
        let body = SavedPrompt(title: "Other", body: "cafe 摘要", isFavorite: true, editedAt: recent)
        let prompts = [body, title, favorite, legacy, used]
        let scores = [used.id: 2.0, body.id: 3.0]

        let result = SavedPrompt.search(prompts, query: "cafe 摘要", locale: locale, usageScores: scores)
        XCTAssertEqual(result.map(\.id), [favorite.id, used.id, title.id, legacy.id, body.id])
        let library = SavedPrompt.search(prompts, query: "", locale: locale, usageScores: scores)
        XCTAssertEqual(library.map(\.id), [body.id, favorite.id, used.id, title.id, legacy.id])
    }

    func testLegacyUsageStartsAtZeroAndNewUsageDecaysAcrossExportAndImport() throws {
        let start = Date(timeIntervalSince1970: 300)
        let monthLater = start.addingTimeInterval(30 * 24 * 60 * 60)
        let twoMonthsLater = monthLater.addingTimeInterval(30 * 24 * 60 * 60)
        let legacy = SavedPrompt(title: "Legacy", body: "Text", usedAt: start)

        let legacyData = try PromptLibrary.exportData([legacy])
        var prompt = try XCTUnwrap(PromptLibrary.prompts(from: legacyData).first)
        XCTAssertEqual(prompt.decayedUsageScore(at: start), 0)

        prompt.recordUse(at: start)
        prompt.recordUse(at: monthLater)
        XCTAssertEqual(prompt.decayedUsageScore(at: monthLater), 1.5, accuracy: 0.0001)

        let scoredData = try PromptLibrary.exportData([prompt])
        let imported = try XCTUnwrap(PromptLibrary.prompts(from: scoredData).first)
        XCTAssertEqual(imported.decayedUsageScore(at: twoMonthsLater), 0.75, accuracy: 0.0001)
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

    func testDamagedFileIsKeptWhenStartingEmpty() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("prompts.json")
        try Data("{".utf8).write(to: file)
        let library = PromptLibrary(directory: directory)
        do {
            _ = try await library.load(examples: [])
            XCTFail("Expected a damaged library to fail")
        } catch PromptLibrary.StorageError.invalid {
        } catch {
            XCTFail("Unexpected error \(error)")
        }

        let started = try await library.quarantineAndStartEmpty()
        XCTAssertTrue(started.isEmpty)
        let kept = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("prompts-unreadable-") }
        XCTAssertEqual(kept.count, 1)
        XCTAssertEqual(try Data(contentsOf: kept[0]), Data("{".utf8))
        let reopened = try await PromptLibrary(directory: directory).load(examples: [SavedPrompt(title: "Example", body: "Text")])
        XCTAssertTrue(reopened.isEmpty)
    }

    func testImportUpdatesTheSamePromptAndAppendsNewOnes() throws {
        let existing = SavedPrompt(title: "Old", body: "A")
        var replacement = existing
        replacement.title = "New"
        let added = SavedPrompt(title: "Added", body: "B")
        let unchanged = try XCTUnwrap(PromptLibrary.merging(existing: [existing], imported: [existing]))
        XCTAssertEqual(unchanged.changed, 0)
        let merged = try XCTUnwrap(PromptLibrary.merging(existing: [existing], imported: [replacement, added]))
        XCTAssertEqual(merged.changed, 2)
        XCTAssertEqual(merged.prompts.map(\.title), ["New", "Added"])
    }

    func testInvalidImportIsRejected() {
        XCTAssertThrowsError(try PromptLibrary.prompts(from: Data("[]".utf8))) { error in
            XCTAssertEqual(error as? PromptLibrary.StorageError, .invalid)
        }
    }

    func testDuplicateTitleAvoidsExistingNames() {
        let taken: Set<String> = ["Note Copy", "Note Copy 2"]
        XCTAssertEqual(PromptLibrary.copiedTitle("Note", suffix: "Copy", taken: taken), "Note Copy 3")
    }

    func testDuplicatePromptStartsWithNoUsageAndKeepsTheOriginal() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var original = SavedPrompt(title: "Example", body: "Text", isFavorite: true)
        original.recordUse(at: .now)
        let library = PromptLibrary(directory: directory)
        try await library.save([original])
        let plugin = AIPromptsPlugin(context: PluginRuntimeContext(pluginID: "ai-prompts", supportDirectory: directory))
        await plugin.load()

        await plugin.duplicate(original)

        XCTAssertEqual(plugin.prompts.count, 2)
        let copy = try XCTUnwrap(plugin.prompts.first { $0.id != original.id && $0.body == original.body && $0.title != original.title })
        XCTAssertFalse(copy.isFavorite)
        XCTAssertNil(copy.usedAt)
        XCTAssertNil(copy.usageScore)
        let reopened = try await library.load(examples: [])
        XCTAssertTrue(reopened.contains(original))
        XCTAssertTrue(reopened.contains(copy))
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
