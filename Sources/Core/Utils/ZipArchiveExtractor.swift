import Foundation

enum ZipArchiveExtractor {
    /// Extracts a ZIP archive via `/usr/bin/ditto`, mapping non-zero exit output with `makeError`.
    static func extract(
        zipURL: URL,
        destinationURL: URL,
        makeError: @escaping @Sendable (String) -> any Error
    ) async throws {
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            process.arguments = [
                "-x",
                "-k",
                "--sequesterRsrc",
                "--rsrc",
                zipURL.path,
                destinationURL.path
            ]

            let pipe = Pipe()
            process.standardError = pipe

            try process.run()
            process.waitUntilExit()

            guard process.terminationStatus == 0 else {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                let message = String(data: data, encoding: .utf8) ?? "ditto \(process.terminationStatus)"
                throw makeError(message)
            }
        }.value
    }
}
