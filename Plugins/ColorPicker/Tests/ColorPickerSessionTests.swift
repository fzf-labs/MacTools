import XCTest
import MacToolsPluginKit
@testable import ColorPickerPlugin

@MainActor
final class ColorPickerSessionTests: XCTestCase {
    func testPickCopiesPreferredFormatAndKeepsRecentColors() async throws {
        let copier = ColorCopyRecorder()
        let sampler = ScriptedColorSampler()
        sampler.result = try XCTUnwrap(ColorSample(red: 1, green: 0, blue: 0))
        let session = makeSession(sampler: sampler, copier: copier)

        let picked = await session.pick()
        XCTAssertTrue(picked)
        XCTAssertEqual(session.current?.identity, "#FF0000")
        XCTAssertEqual(copier.values, ["#FF0000"])
        XCTAssertEqual(session.history.map(\.identity), ["#FF0000"])

        sampler.result = try XCTUnwrap(ColorSample(red: 0, green: 0, blue: 1))
        _ = await session.pick()
        sampler.result = try XCTUnwrap(ColorSample(red: 1, green: 0, blue: 0))
        _ = await session.pick()
        XCTAssertEqual(session.history.map(\.identity), ["#FF0000", "#0000FF"])
    }

    func testCancelledPickKeepsTheCurrentColor() async throws {
        let sampler = ScriptedColorSampler()
        let session = makeSession(sampler: sampler, copier: ColorCopyRecorder())
        sampler.result = try XCTUnwrap(ColorSample(red: 0, green: 1, blue: 0))
        _ = await session.pick()
        sampler.result = nil
        let picked = await session.pick()
        XCTAssertFalse(picked)
        XCTAssertEqual(session.current?.identity, "#00FF00")
    }

    func testClearHistoryKeepsTheCurrentColorLocally() async throws {
        let storage = MemoryPluginStorage()
        let session = ColorPickerSession(storage: storage, sampler: ScriptedColorSampler(), copier: ColorCopyRecorder())
        session.select(try XCTUnwrap(ColorTextCodec.parse("#1E90FF")))
        XCTAssertEqual(session.current?.identity, "#1E90FF")
        session.clearHistory()
        XCTAssertEqual(session.current?.identity, "#1E90FF")
        XCTAssertTrue(session.history.isEmpty)

        let restored = ColorPickerSession(storage: storage, sampler: ScriptedColorSampler(), copier: ColorCopyRecorder())
        XCTAssertEqual(restored.current?.identity, "#1E90FF")
        XCTAssertTrue(restored.history.isEmpty)
    }

    func testCopyFormatAndCaseAreSaved() async throws {
        let storage = MemoryPluginStorage()
        let copier = ColorCopyRecorder()
        let sampler = ScriptedColorSampler()
        let session = ColorPickerSession(storage: storage, sampler: sampler, copier: copier)
        session.setFormat(.rgb)
        session.setUppercaseHex(false)
        session.setCopyOnPick(false)
        sampler.result = try XCTUnwrap(ColorSample(red: 1, green: 0, blue: 0))
        _ = await session.pick()
        XCTAssertTrue(copier.values.isEmpty)
        XCTAssertEqual(ColorTextCodec.hex(try XCTUnwrap(session.current), uppercase: false), "#ff0000")

        let restored = ColorPickerSession(storage: storage, sampler: ScriptedColorSampler(), copier: ColorCopyRecorder())
        XCTAssertEqual(restored.store.format, .rgb)
        XCTAssertFalse(restored.store.uppercaseHex)
        XCTAssertFalse(restored.store.copyOnPick)
    }

    func testHistoryKeepsSixteenDistinctColors() throws {
        var store = ColorPickerStore()
        for index in 0..<20 {
            store.remember(ColorSample(red: Double(index) / 255, green: 0, blue: 0)!)
        }
        XCTAssertEqual(store.history.count, 16)
        XCTAssertEqual(store.history.first?.identity, "#130000")
    }

    private func makeSession(sampler: ScriptedColorSampler, copier: ColorCopyRecorder) -> ColorPickerSession {
        ColorPickerSession(storage: MemoryPluginStorage(), sampler: sampler, copier: copier)
    }
}

@MainActor
final class MemoryPluginStorage: PluginStorage {
    var values: [String: Any] = [:]
    func object(forKey key: String) -> Any? { values[key] }
    func data(forKey key: String) -> Data? { values[key] as? Data }
    func string(forKey key: String) -> String? { values[key] as? String }
    func stringArray(forKey key: String) -> [String]? { values[key] as? [String] }
    func integer(forKey key: String) -> Int { values[key] as? Int ?? 0 }
    func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    func set(_ value: Any?, forKey key: String) {
        if let value { values[key] = value } else { values.removeValue(forKey: key) }
    }
    func removeObject(forKey key: String) { values.removeValue(forKey: key) }
    func migrateValueIfNeeded(fromLegacyKey legacyKey: String, to key: String) {}
}

@MainActor
final class ScriptedColorSampler: ScreenColorSampling {
    var result: ColorSample?
    func sampleColor() async -> ColorSample? { result?.quantized() }
}

@MainActor
final class ColorCopyRecorder: ColorTextCopying {
    var values: [String] = []
    func copy(_ text: String) { values.append(text) }
}
