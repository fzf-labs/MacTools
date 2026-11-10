import Foundation
import MacToolsPluginKit
import XCTest
@testable import LANFileSharePlugin

final class LANFileShareAddressTests: XCTestCase {
    func testShareableAddressesPreferPrivateLANInterfaces() {
        let addresses = LANInterfaceAddresses.shareable([
            ("lo0", "127.0.0.1"),
            ("awdl0", "192.168.1.20"),
            ("en1", "10.0.0.8"),
            ("en0", "192.168.1.20"),
            ("utun0", "100.64.1.2"),
            ("utun4", "198.19.0.1"),
            ("utun6", "192.168.9.250"),
            ("en0", "169.254.1.1"),
            ("en2", "8.8.8.8"),
            ("en0", "192.168.001.2"),
        ])

        XCTAssertEqual(addresses.map(\.interfaceName), ["en0", "en1", "en2"])
        XCTAssertEqual(addresses.map(\.address), ["192.168.1.20", "10.0.0.8", "8.8.8.8"])
    }

    func testIPv4ParserRejectsLeadingZeros() {
        XCTAssertEqual(LANInterfaceAddresses.ipv4Octets("10.1.2.3"), [10, 1, 2, 3])
        XCTAssertNil(LANInterfaceAddresses.ipv4Octets("192.168.001.1"))
        XCTAssertNil(LANInterfaceAddresses.ipv4Octets("10.1.2"))
    }
}

final class LANFileShareImportTests: XCTestCase {
    func testImportsSeveralFilesAndRejectsFolders() throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appendingPathComponent("notes.txt")
        let second = root.appendingPathComponent("photo.jpg")
        try Data("hello".utf8).write(to: first)
        try Data("image".utf8).write(to: second)
        let folder = root.appendingPathComponent("Photos")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("day".utf8).write(to: folder.appendingPathComponent("b.txt"))

        let result = LANShareImporter.importURLs([first, second, folder])
        XCTAssertEqual(result.error, .filesOnly)
        XCTAssertEqual(result.selections.map(\.name), ["notes.txt", "photo.jpg"])
        XCTAssertEqual(result.selections.flatMap(\.files).map(\.relativePath), ["notes.txt", "photo.jpg"])
    }

    func testRejectsTooManyFiles() throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = root.appendingPathComponent("a.txt")
        let second = root.appendingPathComponent("b.txt")
        try Data("a".utf8).write(to: first)
        try Data("b".utf8).write(to: second)

        let result = LANShareImporter.importURLs([first, second], maximumFileCount: 1)
        XCTAssertEqual(result.selections.map(\.name), ["a.txt"])
        XCTAssertEqual(result.error, .tooManyFiles(limit: 1))
    }
}

final class LANFileShareHTTPTests: XCTestCase {
    func testIndexEscapesFileNamesAndRejectsPathTraversal() throws {
        let file = LANShareFile(
            id: "file-1",
            selectionID: "selection",
            relativePath: "a<b>&c.txt",
            fileURL: URL(fileURLWithPath: "/tmp/does-not-need-to-exist"),
            byteCount: 3
        )
        let html = LANFileShareHTTP.indexHTML(files: [file])
        XCTAssertTrue(html.contains("a&lt;b&gt;&amp;c.txt"))
        XCTAssertFalse(html.contains("<b>"))
        XCTAssertTrue(html.contains("lang=\"zh-Hans\""))
        XCTAssertTrue(html.contains("下载全部"))
        XCTAssertTrue(html.contains("Download all"))
        XCTAssertTrue(html.contains(">中文<"))
        XCTAssertTrue(html.contains(">English<"))
        XCTAssertTrue(html.contains("class=\"download\""))

        let nested = LANShareFile(
            id: "nested",
            selectionID: "selection",
            relativePath: "Photos/Trip/b.txt",
            fileURL: URL(fileURLWithPath: "/tmp/does-not-need-to-exist"),
            byteCount: 3
        )
        let listed = LANFileShareHTTP.indexHTML(files: [nested])
        XCTAssertFalse(listed.contains("<summary>"))
        XCTAssertTrue(listed.contains(">b.txt<"))
        XCTAssertTrue(listed.contains("href=\"/f/nested\""))
        XCTAssertFalse(listed.contains(">Photos/Trip/b.txt<"))

        let traversal = try XCTUnwrap(LANHTTPRequest.parse("GET /f/../../etc/passwd HTTP/1.1\r\nHost: mac\r\n\r\n"))
        XCTAssertEqual(LANFileShareHTTP.plan(for: traversal, files: [file]).status, 404)
        let missing = try XCTUnwrap(LANHTTPRequest.parse("GET /f/other HTTP/1.1\r\nHost: mac\r\n\r\n"))
        XCTAssertEqual(LANFileShareHTTP.plan(for: missing, files: [file]).status, 404)
    }

    func testByteRangeParsesSingleRanges() {
        XCTAssertEqual(LANFileShareHTTP.byteRange("bytes=2-5", size: 10), 2..<6)
        XCTAssertEqual(LANFileShareHTTP.byteRange("bytes=8-", size: 10), 8..<10)
        XCTAssertEqual(LANFileShareHTTP.byteRange("bytes=-3", size: 10), 7..<10)
        XCTAssertNil(LANFileShareHTTP.byteRange("bytes=10-12", size: 10))
        XCTAssertNil(LANFileShareHTTP.byteRange("bytes=0-1,2-3", size: 10))
    }

    func testStoredZipRoundTripsFileBytes() throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("note.txt")
        try Data("hello zip".utf8).write(to: source)
        let member = try XCTUnwrap(LANZipNames.uniqued([
            LANShareFile(
                id: "1",
                selectionID: "s",
                relativePath: "note.txt",
                fileURL: source,
                byteCount: 9
            ),
        ])?.first)
        let archive = root.appendingPathComponent("files.zip")
        let data = try LANZipStream(members: [member], now: Date(timeIntervalSince1970: 0)).readAll()
        XCTAssertEqual(UInt64(data.count), LANZipArchive.contentLength(members: [member]))
        try data.write(to: archive)

        let listing = try launchCommand("/usr/bin/unzip", ["-Z1", archive.path])
        XCTAssertEqual(listing.trimmingCharacters(in: .whitespacesAndNewlines), "note.txt")
        let payload = try launchCommand("/usr/bin/unzip", ["-p", archive.path])
        XCTAssertEqual(payload, "hello zip")
    }
}

@MainActor
final class LANFileShareSessionTests: XCTestCase {
    func testPortPreferenceRoundTripsWithoutFilePaths() async throws {
        let (storage, cleanup) = makeStorage()
        defer { cleanup() }
        let model = makeModel(storage: storage)
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("secret-name.txt")
        try Data("secret".utf8).write(to: file)
        model.add(urls: [file])
        try await waitUntil { !model.isImporting && model.fileCount == 1 }

        model.portText = "9000"
        XCTAssertTrue(model.commitPortText())
        let backup = try XCTUnwrap(model.makePortablePreferencesBackup())
        XCTAssertFalse(String(decoding: backup, as: UTF8.self).contains("secret-name"))

        model.portText = "9001"
        XCTAssertTrue(model.commitPortText())
        XCTAssertFalse(model.restorePortablePreferences(from: Data("{}".utf8)))
        XCTAssertEqual(model.port, 9001)
        XCTAssertTrue(model.restorePortablePreferences(from: backup))
        XCTAssertEqual(model.port, 9000)
    }

    func testLocalServerDownloadsOnlyTheSelectedFile() async throws {
        let (storage, cleanup) = makeStorage()
        defer { cleanup() }
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("hello.txt")
        try Data("abcdefghij".utf8).write(to: file)
        let model = makeModel(storage: storage)
        model.listenPortOverride = 0
        model.addressProvider = { [LANInterfaceAddress(interfaceName: "en0", address: "192.168.9.9")] }
        model.add(urls: [file])
        try await waitUntil { !model.isImporting && model.fileCount == 1 }
        model.startSharing()
        try await waitUntil { model.isSharing || model.notice != nil }
        XCTAssertTrue(model.isSharing, "\(String(describing: model.notice))")
        let port = try XCTUnwrap(model.activePort)
        let fileID = try XCTUnwrap(model.selections.first?.files.first?.id)

        let whole = try await response(url: "http://127.0.0.1:\(port)/f/\(fileID)")
        XCTAssertEqual(whole.status, 200)
        XCTAssertEqual(whole.body, Data("abcdefghij".utf8))
        XCTAssertEqual(whole.header("Content-Disposition")?.contains("hello.txt"), true)

        let partial = try await response(url: "http://127.0.0.1:\(port)/f/\(fileID)", range: "bytes=2-5")
        XCTAssertEqual(partial.status, 206)
        XCTAssertEqual(partial.body, Data("cdef".utf8))

        let index = try await response(url: "http://127.0.0.1:\(port)/", headers: ["Accept-Language": "zh-CN"])
        XCTAssertEqual(index.status, 200)
        XCTAssertTrue(String(decoding: index.body, as: UTF8.self).contains("hello.txt"))

        let missing = try await response(url: "http://127.0.0.1:\(port)/f/not-shared")
        XCTAssertEqual(missing.status, 404)
        model.stopSharing()
    }

    func testSharingStartsBeforeFilesAreSelected() async throws {
        let (storage, cleanup) = makeStorage()
        defer { cleanup() }
        let model = makeModel(storage: storage)
        model.listenPortOverride = 0
        model.addressProvider = { [LANInterfaceAddress(interfaceName: "en0", address: "192.168.1.20")] }
        model.startSharing()
        try await waitUntil { model.isSharing || model.notice != nil }
        XCTAssertTrue(model.isSharing, "\(String(describing: model.notice))")
        let port = try XCTUnwrap(model.activePort)

        let empty = try await response(url: "http://127.0.0.1:\(port)/")
        XCTAssertEqual(empty.status, 200)

        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("later.txt")
        try Data("later".utf8).write(to: file)
        model.add(urls: [file])
        try await waitUntil { !model.isImporting && model.fileCount == 1 }
        let listed = try await response(url: "http://127.0.0.1:\(port)/")
        XCTAssertTrue(String(decoding: listed.body, as: UTF8.self).contains("later.txt"))
        model.stopSharing()
    }

    func testDeactivateStopsSharingAndClearsTheSelection() async throws {
        let (storage, cleanup) = makeStorage()
        defer { cleanup() }
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("gone.txt")
        try Data("bye".utf8).write(to: file)
        let localization = PluginLocalization(bundle: .main)
        let plugin = LANFileSharePlugin(localization: localization, storage: storage, localOnly: true)
        plugin.model.listenPortOverride = 0
        plugin.model.add(urls: [file])
        try await waitUntil { !plugin.model.isImporting && plugin.model.fileCount == 1 }
        plugin.model.startSharing()
        try await waitUntil { plugin.model.isSharing || plugin.model.notice != nil }
        XCTAssertTrue(plugin.model.isSharing)
        let port = try XCTUnwrap(plugin.model.activePort)

        plugin.deactivate(reason: .disabled)

        XCTAssertFalse(plugin.model.isSharing)
        XCTAssertTrue(plugin.model.selections.isEmpty)
        var stopped = false
        for _ in 0..<10 {
            do {
                _ = try await response(url: "http://127.0.0.1:\(port)/")
                try await Task.sleep(nanoseconds: 100_000_000)
            } catch {
                stopped = true
                break
            }
        }
        XCTAssertTrue(stopped)
    }

    private func makeModel(storage: any PluginStorage) -> LANFileShareModel {
        LANFileShareModel(localization: PluginLocalization(bundle: .main), storage: storage, localOnly: true)
    }

    private func makeStorage() -> (any PluginStorage, () -> Void) {
        let name = "lan-file-share-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (UserDefaultsPluginStorage(pluginID: "lan-file-share", userDefaults: defaults), {
            defaults.removePersistentDomain(forName: name)
        })
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<50 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTFail("Timed out waiting for LAN file share")
    }

    private func response(
        url: String,
        range: String? = nil,
        headers: [String: String] = [:]
    ) async throws -> HTTPResult {
        var request = URLRequest(url: try XCTUnwrap(URL(string: url)))
        request.timeoutInterval = 3
        if let range { request.setValue(range, forHTTPHeaderField: "Range") }
        for (field, value) in headers { request.setValue(value, forHTTPHeaderField: field) }
        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try XCTUnwrap(response as? HTTPURLResponse)
        return HTTPResult(status: http.statusCode, body: data, headers: http.allHeaderFields)
    }
}

private struct HTTPResult {
    let status: Int
    let body: Data
    let headers: [AnyHashable: Any]

    func header(_ name: String) -> String? {
        headers.first { String(describing: $0.key).caseInsensitiveCompare(name) == .orderedSame }?.value as? String
    }
}

private func makeTemporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("lan-file-share-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func launchCommand(_ executable: String, _ arguments: [String]) throws -> String {
    let process = Process()
    let output = Pipe()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    process.standardOutput = output
    process.standardError = Pipe()
    try process.run()
    process.waitUntilExit()
    XCTAssertEqual(process.terminationStatus, 0)
    return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
}
