import XCTest
@testable import ProgrammingPlugin

final class UUIDGeneratorTests: XCTestCase {
    private let utc = TimeZone(secondsFromGMT: 0)!

    func testNilAndMaxAreConstants() {
        XCTAssertEqual(
            UUIDGenerator.generate(version: .nilUUID, count: 2).map { $0.formatted(.lowercase) },
            [UUIDGenerator.nilText, UUIDGenerator.nilText]
        )
        XCTAssertEqual(
            UUIDGenerator.generate(version: .maxUUID, count: 1).map { $0.formatted(.uppercase) },
            ["FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF"]
        )
        let nilInspection = UUIDGenerator.inspect(UUIDGenerator.parse(UUIDGenerator.nilText)!, timeZone: utc)
        let maxInspection = UUIDGenerator.inspect(UUIDGenerator.parse(UUIDGenerator.maxText)!, timeZone: utc)
        XCTAssertEqual(nilInspection.identity, .nilUUID)
        XCTAssertEqual(maxInspection.identity, .maxUUID)
        XCTAssertNil(nilInspection.variant)
        XCTAssertNil(maxInspection.variant)
        XCTAssertNil(nilInspection.localTime)
    }

    func testNameBasedVersionsMatchRFC4122Vectors() throws {
        let dns = try XCTUnwrap(UUIDGenerator.parse(UUIDGenerator.dnsNamespace)).bytes
        let v3 = UUIDGenerator.generate(version: .v3, count: 3, namespace: dns, name: "www.example.com")
        let v5 = UUIDGenerator.generate(version: .v5, count: 1, namespace: dns, name: "www.example.com")
        XCTAssertEqual(
            v3.map { $0.formatted(.lowercase) },
            Array(repeating: "5df41881-3aed-3515-88a7-2f4a814cf09e", count: 3)
        )
        XCTAssertEqual(v5.first?.formatted(.lowercase), "2ed6657d-e927-568b-95e1-2665a8aea6a2")
        XCTAssertEqual(UUIDGenerator.generate(version: .v3, count: 1, namespace: [1, 2], name: "x"), [])
    }

    func testFormatsRoundTrip() throws {
        let value = try XCTUnwrap(UUIDGenerator.parse("2ed6657d-e927-568b-95e1-2665a8aea6a2"))
        let styles: [(UUIDTextStyle, String)] = [
            (.lowercase, "2ed6657d-e927-568b-95e1-2665a8aea6a2"),
            (.uppercase, "2ED6657D-E927-568B-95E1-2665A8AEA6A2"),
            (.compact, "2ed6657de927568b95e12665a8aea6a2"),
            (.braces, "{2ed6657d-e927-568b-95e1-2665a8aea6a2}"),
            (.urn, "urn:uuid:2ed6657d-e927-568b-95e1-2665a8aea6a2"),
        ]
        for (style, text) in styles {
            XCTAssertEqual(value.formatted(style), text)
            XCTAssertEqual(UUIDGenerator.parse(text), value)
        }
        XCTAssertEqual(UUIDGenerator.parse("URN:UUID:{2ED6657D-E927-568B-95E1-2665A8AEA6A2}"), value)
        XCTAssertEqual(
            UUIDGenerator.parse("id 2ed6657d-e927-568b-95e1-2665a8aea6a2 trailing"),
            value
        )
    }

    func testRejectsHashesAndMalformedText() {
        XCTAssertEqual(UUIDGenerator.parse("  \n"), nil)
        XCTAssertEqual(UUIDGenerator.parse("not-a-uuid"), nil)
        XCTAssertEqual(UUIDGenerator.parse("2ed6657d-e927-568b-95e1-2665a8aea6"), nil)
        XCTAssertEqual(
            UUIDGenerator.parse("e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"),
            nil
        )
        XCTAssertEqual(UUIDGenerator.parse("prefix-e3b0c44298fc1c149afbf4c8996fb924"), nil)
        XCTAssertEqual(UUIDGenerator.inspect(""), .empty)
        XCTAssertEqual(UUIDGenerator.inspect("   "), .empty)
        XCTAssertEqual(UUIDGenerator.inspect("nope"), .invalid)
    }

    func testRandomVersionsSetVersionAndVariantBits() {
        var zeros = ScriptedUUIDEntropy(values: Array(repeating: 0, count: 64))
        var ones = ScriptedUUIDEntropy(values: Array(repeating: 0xFF, count: 64))
        let zero = UUIDGenerator.generate(version: .v4, count: 1, entropy: &zeros)[0]
        let filled = UUIDGenerator.generate(version: .v4, count: 1, entropy: &ones)[0]
        XCTAssertEqual(zero.formatted(.lowercase), "00000000-0000-4000-8000-000000000000")
        XCTAssertEqual(filled.formatted(.lowercase), "ffffffff-ffff-4fff-bfff-ffffffffffff")
        XCTAssertEqual(UUIDGenerator.generate(version: .nilUUID, count: 0), [])
        XCTAssertEqual(UUIDGenerator.generate(version: .nilUUID, count: 150).count, 100)
    }

    func testTimeVersionsShareAnInstantAndStayOrdered() throws {
        let now = Date(timeIntervalSince1970: 1_794_024_225)
        var v1Entropy = ScriptedUUIDEntropy(values: Array(repeating: 0, count: 16))
        var v6Entropy = ScriptedUUIDEntropy(values: Array(repeating: 0, count: 16))
        let v1 = UUIDGenerator.generate(version: .v1, count: 2, now: now, entropy: &v1Entropy)
        let v6 = UUIDGenerator.generate(version: .v6, count: 3, now: now, entropy: &v6Entropy)
        let first = UUIDGenerator.inspect(v1[0], timeZone: utc)
        let second = UUIDGenerator.inspect(v1[1], timeZone: utc)
        let sortable = UUIDGenerator.inspect(v6[0], timeZone: utc)
        XCTAssertEqual(first.identity, .version(1))
        XCTAssertEqual(sortable.identity, .version(6))
        XCTAssertEqual(first.variant, .rfc4122)
        XCTAssertEqual(first.utcTime, "2026-11-07 04:03:45.000")
        XCTAssertEqual(first.localTime, "2026-11-07 04:03:45.000 · UTC")
        XCTAssertEqual(first.unixMilliseconds, "1794024225000")
        XCTAssertEqual(first.unixMilliseconds, second.unixMilliseconds)
        XCTAssertEqual(first.unixMilliseconds, sortable.unixMilliseconds)
        XCTAssertEqual(first.clockSequence, "0")
        XCTAssertEqual(first.node, "03:00:00:00:00:00")
        XCTAssertEqual(first.nodeIsRandom, true)
        XCTAssertEqual(first.node, sortable.node)
        XCTAssertEqual(first.clockSequence, sortable.clockSequence)
        let ordered = v6.map { $0.formatted(.lowercase) }
        XCTAssertEqual(ordered, ordered.sorted())
        XCTAssertNotEqual(v1[0].formatted(.lowercase), v6[0].formatted(.lowercase))
    }

    func testVersion7UsesUnixMillisecondsAndSortsWithinTheBatch() {
        let now = Date(timeIntervalSince1970: 1_794_024_225)
        var entropy = ScriptedUUIDEntropy(values: Array(repeating: 0xAB, count: 64))
        let values = UUIDGenerator.generate(version: .v7, count: 2, now: now, entropy: &entropy)
        let inspection = UUIDGenerator.inspect(values[0], timeZone: utc)
        XCTAssertEqual(inspection.identity, .version(7))
        XCTAssertEqual(inspection.variant, .rfc4122)
        XCTAssertEqual(inspection.unixMilliseconds, "1794024225000")
        XCTAssertEqual(inspection.utcTime, "2026-11-07 04:03:45.000")
        XCTAssertNil(inspection.clockSequence)
        XCTAssertNil(inspection.node)
        XCTAssertEqual(values[0].bytes[6] >> 4, 7)
        XCTAssertEqual(values[1].bytes[6] >> 4, 7)
        XCTAssertLessThan(values[0].formatted(.lowercase), values[1].formatted(.lowercase))
    }

    func testDNSNamespaceDecodesToItsTimestamp() throws {
        let value = try XCTUnwrap(UUIDGenerator.parse(UUIDGenerator.dnsNamespace))
        let inspection = UUIDGenerator.inspect(value, timeZone: utc)
        XCTAssertEqual(inspection.identity, .version(1))
        XCTAssertEqual(inspection.variant, .rfc4122)
        XCTAssertEqual(inspection.utcTime, "1998-02-04 22:13:53.151")
        XCTAssertEqual(inspection.unixMilliseconds, "886630433151")
        XCTAssertEqual(inspection.clockSequence, "180")
        XCTAssertEqual(inspection.node, "00:C0:4F:D4:30:C8")
        XCTAssertEqual(inspection.nodeIsRandom, false)
    }

    func testVariantBits() {
        XCTAssertEqual(variant(version: 4, clock: 0x00), .ncs)
        XCTAssertEqual(variant(version: 4, clock: 0x80), .rfc4122)
        XCTAssertEqual(variant(version: 4, clock: 0xC0), .microsoft)
        XCTAssertEqual(variant(version: 4, clock: 0xE0), .reserved)
        if case .value(let inspection) = UUIDGenerator.inspect(hexUUID(version: 2, clock: 0x80)) {
            XCTAssertEqual(inspection.identity, .version(2))
            XCTAssertNil(inspection.localTime)
        } else {
            XCTFail("Expected a version 2 UUID.")
        }
    }

    @MainActor
    func testFreshDraftOpensOnVersion4() {
        let draft = UUIDGeneratorDraft()
        XCTAssertEqual(draft.version, .v4)
        draft.prepare()
        XCTAssertEqual(draft.version, .v4)
        XCTAssertEqual(draft.results.count, 10)
        XCTAssertTrue(draft.results.allSatisfy { value in
            UUIDGenerator.inspect(value, timeZone: utc).identity == .version(4)
        })
        draft.prepare()
        XCTAssertEqual(draft.results.count, 10)
    }

    @MainActor
    func testDraftGeneratesTheRFCNameAndClampsCount() {
        let draft = UUIDGeneratorDraft()
        draft.version = .v3
        draft.namespaceKind = .dns
        draft.name = "www.example.com"
        draft.countText = "2"
        draft.regenerate()
        XCTAssertFalse(draft.namespaceIsInvalid)
        XCTAssertEqual(draft.countText, "2")
        XCTAssertEqual(
            draft.results.map { $0.formatted(.lowercase) },
            ["5df41881-3aed-3515-88a7-2f4a814cf09e"]
        )
        draft.version = .v4
        draft.regenerate()
        XCTAssertEqual(draft.results.count, 2)

        draft.version = .v5
        draft.namespaceKind = .custom
        draft.customNamespace = "not-a-uuid"
        draft.regenerate()
        XCTAssertTrue(draft.namespaceIsInvalid)
        XCTAssertTrue(draft.results.isEmpty)

        draft.version = .v4
        draft.countText = "250"
        draft.normalizeCount(restoreEmpty: false)
        XCTAssertEqual(draft.countText, "100")
        XCTAssertEqual(draft.results.count, 100)
        draft.countText = ""
        draft.normalizeCount(restoreEmpty: false)
        XCTAssertEqual(draft.countText, "")
        draft.normalizeCount(restoreEmpty: true)
        XCTAssertEqual(draft.countText, "100")
    }

    private func variant(version: Int, clock: UInt8) -> UUIDVariant? {
        guard case .value(let inspection) = UUIDGenerator.inspect(hexUUID(version: version, clock: clock)) else {
            return nil
        }
        return inspection.variant
    }

    private func hexUUID(version: Int, clock: UInt8) -> String {
        var bytes = [UInt8](repeating: 0x11, count: 16)
        bytes[6] = UInt8(version << 4)
        bytes[8] = clock
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}

private struct ScriptedUUIDEntropy: UUIDEntropy {
    var values: [UInt8]
    var offset = 0

    mutating func bytes(_ count: Int) -> [UInt8] {
        let end = min(offset + count, values.count)
        let slice = Array(values[offset..<end])
        offset = end
        return slice
    }
}
