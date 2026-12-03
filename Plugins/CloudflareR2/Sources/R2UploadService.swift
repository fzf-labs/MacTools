import CryptoKit
import Foundation
import MacToolsPluginKit
import UniformTypeIdentifiers

struct R2UploadResult: Equatable, Sendable {
    let objectKey: String
    let url: URL?
}

protocol R2Uploading: Sendable {
    func upload(
        fileURL: URL,
        objectName: String?,
        configuration: R2Configuration,
        secretAccessKey: String,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> R2UploadResult
}

protocol R2ObjectChecking: Sendable {
    func objectExists(
        objectName: String,
        configuration: R2Configuration,
        secretAccessKey: String
    ) async throws -> Bool
}

protocol R2HTTPObjectChecking: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

protocol R2HTTPUploading: Sendable {
    func upload(
        for request: URLRequest,
        fromFile fileURL: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> (Data, URLResponse)
}

struct R2UploadService: R2Uploading, R2ObjectChecking {
    private let httpClient: any R2HTTPUploading
    private let objectCheckClient: any R2HTTPObjectChecking
    private let now: @Sendable () -> Date

    init(
        httpClient: any R2HTTPUploading = R2URLSessionHTTPUploader(),
        objectCheckClient: any R2HTTPObjectChecking = R2URLSessionHTTPObjectChecker(),
        now: @escaping @Sendable () -> Date = { .now }
    ) {
        self.httpClient = httpClient
        self.objectCheckClient = objectCheckClient
        self.now = now
    }

    func objectExists(
        objectName: String,
        configuration: R2Configuration,
        secretAccessKey: String
    ) async throws -> Bool {
        guard configuration.isComplete else {
            throw R2UploadError.incompleteConfiguration
        }
        let objectKey = try makeObjectKey(
            objectName: objectName,
            configuration: configuration
        )
        let request = try makeRequest(
            method: "HEAD", objectKey: objectKey, contentType: "application/octet-stream",
            configuration: configuration, secret: secretAccessKey
        )
        let (_, response) = try await objectCheckClient.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw R2UploadError.invalidResponse
        }
        switch httpResponse.statusCode {
        case 200..<300:
            return true
        case 404:
            return false
        default:
            throw R2UploadError.httpStatus(httpResponse.statusCode)
        }
    }

    func upload(
        fileURL: URL,
        objectName: String? = nil,
        configuration: R2Configuration,
        secretAccessKey: String,
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> R2UploadResult {
        guard configuration.isComplete else {
            throw R2UploadError.incompleteConfiguration
        }
        guard fileURL.isFileURL else {
            throw R2UploadError.invalidFile
        }
        guard try fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw R2UploadError.invalidFile
        }

        let objectKey = try makeObjectKey(
            fileName: fileURL.lastPathComponent,
            objectName: objectName,
            configuration: configuration
        )
        let request = try makeRequest(
            method: "PUT", objectKey: objectKey, contentType: contentType(for: fileURL),
            configuration: configuration, secret: secretAccessKey
        )

        let (_, response) = try await httpClient.upload(
            for: request,
            fromFile: fileURL,
            progress: progress
        )
        guard let httpResponse = response as? HTTPURLResponse else {
            throw R2UploadError.invalidResponse
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw R2UploadError.httpStatus(httpResponse.statusCode)
        }

        return R2UploadResult(
            objectKey: objectKey,
            url: R2PublicURLValidator.objectURL(
                objectKey: objectKey,
                baseURLString: configuration.publicBaseURL
            )
        )
    }

    private func makeRequest(
        method: String, objectKey: String, contentType: String,
        configuration: R2Configuration, secret: String
    ) throws -> URLRequest {
        guard var address = configuration.provider.address(for: configuration, objectKey: objectKey) else {
            throw R2UploadError.invalidConfiguration
        }
        if configuration.provider == .azureBlobStorage {
            address.percentEncodedQuery = try AzureBlobSAS.query(from: secret)
        }
        guard let url = address.url else { throw R2UploadError.invalidConfiguration }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        switch configuration.provider {
        case .azureBlobStorage:
            if method == "PUT" {
                request.setValue("BlockBlob", forHTTPHeaderField: "x-ms-blob-type")
            }
        case .alibabaOSS:
            try R2RequestSigner.sign(
                request: &request,
                canonicalURI: R2S3URIEncoder.canonicalURI(bucket: configuration.bucket, objectKey: objectKey),
                payloadHash: "UNSIGNED-PAYLOAD",
                accessKeyID: configuration.accessKeyID, secretAccessKey: secret,
                date: now(), region: configuration.region, format: .oss
            )
        case .cloudflareR2, .amazonS3, .googleCloudStorage, .tencentCOS, .huaweiOBS:
            try R2RequestSigner.sign(
                request: &request, canonicalURI: address.percentEncodedPath,
                payloadHash: "UNSIGNED-PAYLOAD",
                accessKeyID: configuration.accessKeyID, secretAccessKey: secret,
                date: now(), region: configuration.provider.requiresRegion ? configuration.region : "auto"
            )
        }
        return request
    }

    private func makeObjectKey(
        fileName: String,
        objectName: String?,
        configuration: R2Configuration
    ) throws -> String {
        let resolvedName: String
        if let objectName {
            resolvedName = try R2ObjectNameValidator.normalized(objectName)
        } else {
            resolvedName = fileName
        }

        return try makeObjectKey(objectName: resolvedName, configuration: configuration)
    }

    private func makeObjectKey(
        objectName: String,
        configuration: R2Configuration
    ) throws -> String {
        let normalizedName = try R2ObjectNameValidator.normalized(objectName)
        let prefix = try R2ObjectPrefixValidator.normalizedPrefix(
            from: configuration.objectPrefix
        )
        return prefix.isEmpty ? normalizedName : "\(prefix)/\(normalizedName)"
    }

    private func contentType(for url: URL) -> String {
        UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
            ?? "application/octet-stream"
    }
}

enum R2ObjectNameValidator {
    static func normalized(_ value: String) throws -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty
            && trimmed != "."
            && trimmed != ".."
            && !trimmed.contains("/")
            && !trimmed.contains("\0") else {
            throw R2UploadError.invalidObjectName
        }
        return trimmed
    }

    static func isValid(_ value: String) -> Bool {
        (try? normalized(value)) != nil
    }
}

enum R2ObjectPrefixValidator {
    static func normalizedPrefix(from value: String) throws -> String {
        let segments = value.split(separator: "/").map(String.init)
        guard !segments.contains(where: { $0 == "." || $0 == ".." }) else {
            throw R2UploadError.invalidObjectPrefix
        }
        return segments.joined(separator: "/")
    }

    static func isValid(_ value: String) -> Bool {
        (try? normalizedPrefix(from: value)) != nil
    }
}

enum R2S3URIEncoder {
    static func canonicalURI(bucket: String, objectKey: String) -> String {
        "/\(encode(bucket, preservingSlashes: false))/\(encode(objectKey, preservingSlashes: true))"
    }

    static func requestURL(accountID: String, canonicalURI: String) -> URL? {
        guard !accountID.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "\(accountID).r2.cloudflarestorage.com"
        components.percentEncodedPath = canonicalURI
        return components.url
    }

    static func encode(_ value: String, preservingSlashes: Bool) -> String {
        value.utf8.map { byte in
            if isUnreserved(byte) || (preservingSlashes && byte == 0x2F) {
                return String(UnicodeScalar(byte))
            }
            return String(format: "%%%02X", byte)
        }.joined()
    }

    private static func isUnreserved(_ byte: UInt8) -> Bool {
        (0x41...0x5A).contains(byte)
            || (0x61...0x7A).contains(byte)
            || (0x30...0x39).contains(byte)
            || [0x2D, 0x2E, 0x5F, 0x7E].contains(byte)
    }
}

enum R2PublicURLValidator {
    static func baseURL(from value: String) -> URL? {
        guard let components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              components.host?.isEmpty == false,
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil else {
            return nil
        }
        return components.url
    }

    static func objectURL(objectKey: String, baseURLString: String) -> URL? {
        baseURL(from: baseURLString)?.appendingPathComponent(objectKey)
    }
}

enum AzureBlobSAS {
    static func query(from token: String) throws -> String {
        let query = token.hasPrefix("?") ? String(token.dropFirst()) : token
        guard let components = URLComponents(string: "https://example.com/?\(query)"),
              components.percentEncodedFragment == nil, components.percentEncodedQuery == query,
              let items = components.queryItems,
              Set(items.map(\.name)).count == items.count,
              let signature = items.first(where: { $0.name == "sig" })?.value, !signature.isEmpty,
              let version = items.first(where: { $0.name == "sv" })?.value, !version.isEmpty,
              let permissions = items.first(where: { $0.name == "sp" })?.value,
              permissions.contains("r"), permissions.contains("w"),
              items.first(where: { $0.name == "sr" })?.value == "c" else {
            throw R2UploadError.invalidSASToken
        }
        return query
    }
}

enum R2RequestSigner {
    enum Format {
        case s3
        case oss

        var headerPrefix: String { self == .oss ? "x-oss" : "x-amz" }
        var algorithm: String { self == .oss ? "OSS4-HMAC-SHA256" : "AWS4-HMAC-SHA256" }
        var keyPrefix: String { self == .oss ? "aliyun_v4" : "AWS4" }
        var service: String { self == .oss ? "oss" : "s3" }
        var terminator: String { self == .oss ? "aliyun_v4_request" : "aws4_request" }
    }

    static func sign(
        request: inout URLRequest,
        canonicalURI: String,
        payloadHash: String,
        accessKeyID: String,
        secretAccessKey: String,
        date: Date,
        region: String = "auto",
        format: Format = .s3
    ) throws {
        guard let url = request.url, let host = url.host else {
            throw R2UploadError.invalidConfiguration
        }
        let authority = url.port.map { "\(host):\($0)" } ?? host
        let timestamp = formatted(date, pattern: "yyyyMMdd'T'HHmmss'Z'")
        let day = String(timestamp.prefix(8))
        let dateHeader = "\(format.headerPrefix)-date"
        let hashHeader = "\(format.headerPrefix)-content-sha256"
        request.setValue(authority, forHTTPHeaderField: "Host")
        request.setValue(timestamp, forHTTPHeaderField: dateHeader)
        request.setValue(payloadHash, forHTTPHeaderField: hashHeader)

        let contentType = request.value(forHTTPHeaderField: "Content-Type") ?? "application/octet-stream"
        let canonicalHeaders = "content-type:\(contentType)\nhost:\(authority)\n\(hashHeader):\(payloadHash)\n\(dateHeader):\(timestamp)\n"
        // OSS implicitly signs Content-Type and x-oss-* headers.
        let signedHeaders = format == .oss ? "host" : "content-type;host;\(hashHeader);\(dateHeader)"
        let headerField = format == .oss ? "AdditionalHeaders" : "SignedHeaders"
        let canonicalRequest = [
            request.httpMethod ?? "PUT", canonicalURI, "", canonicalHeaders, signedHeaders, payloadHash,
        ].joined(separator: "\n")
        let scope = "\(day)/\(region)/\(format.service)/\(format.terminator)"
        let canonicalRequestHash = SHA256.hash(data: Data(canonicalRequest.utf8)).hexString
        let stringToSign = "\(format.algorithm)\n\(timestamp)\n\(scope)\n\(canonicalRequestHash)"

        let dateKey = hmac(key: Data("\(format.keyPrefix)\(secretAccessKey)".utf8), value: day)
        let regionKey = hmac(key: dateKey, value: region)
        let serviceKey = hmac(key: regionKey, value: format.service)
        let signingKey = hmac(key: serviceKey, value: format.terminator)
        let signature = hmac(key: signingKey, value: stringToSign).hexString
        request.setValue(
            "\(format.algorithm) Credential=\(accessKeyID)/\(scope), \(headerField)=\(signedHeaders), Signature=\(signature)",
            forHTTPHeaderField: "Authorization"
        )
    }

    private static func hmac(key: Data, value: String) -> Data {
        Data(HMAC<SHA256>.authenticationCode(
            for: Data(value.utf8),
            using: SymmetricKey(data: key)
        ))
    }

    private static func formatted(_ date: Date, pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}

struct R2URLSessionHTTPUploader: R2HTTPUploading {
    func upload(
        for request: URLRequest,
        fromFile fileURL: URL,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> (Data, URLResponse) {
        try await R2URLSessionUploadOperation(progress: progress).start(
            request: request,
            fileURL: fileURL
        )
    }
}

struct R2URLSessionHTTPObjectChecker: R2HTTPObjectChecking {
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let session = URLSession(configuration: .ephemeral, delegate: R2NoRedirectDelegate(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = request
        request.cachePolicy = .reloadIgnoringLocalCacheData
        return try await session.data(for: request)
    }
}

class R2NoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    // The signed request and its file are scoped to the configured endpoint.
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

final class R2URLSessionUploadOperation: R2NoRedirectDelegate, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let progress: @Sendable (Double) -> Void
    private let onTaskResume: @Sendable () -> Void

    private var continuation: CheckedContinuation<(Data, URLResponse), Error>?
    private var task: URLSessionUploadTask?
    private var session: URLSession?
    private var response: URLResponse?
    private var data = Data()
    private var isCancelled = false

    init(
        progress: @escaping @Sendable (Double) -> Void,
        onTaskResume: @escaping @Sendable () -> Void = {}
    ) {
        self.progress = progress
        self.onTaskResume = onTaskResume
    }

    func start(request: URLRequest, fileURL: URL) async throws -> (Data, URLResponse) {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let session = URLSession(
                    configuration: .ephemeral,
                    delegate: self,
                    delegateQueue: nil
                )
                let task = session.uploadTask(with: request, fromFile: fileURL)
                let didResume = lock.withLock {
                    self.continuation = continuation
                    self.session = session
                    self.task = task
                    guard !isCancelled else { return false }
                    task.resume()
                    return true
                }

                guard didResume else {
                    task.cancel()
                    return
                }
                onTaskResume()
            }
        } onCancel: { [weak self] in
            self?.cancel()
        }
    }

    func cancel() {
        let task = lock.withLock {
            isCancelled = true
            return self.task
        }
        task?.cancel()
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didSendBodyData bytesSent: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        guard totalBytesExpectedToSend > 0 else { return }
        let fraction = Double(totalBytesSent) / Double(totalBytesExpectedToSend)
        progress(min(1, max(0, fraction)))
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        lock.withLock {
            self.response = response
        }
        completionHandler(.allow)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive data: Data
    ) {
        lock.withLock {
            self.data.append(data)
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        let completion = lock.withLock { () -> (
            CheckedContinuation<(Data, URLResponse), Error>?,
            Data,
            URLResponse?
        ) in
            let continuation = self.continuation
            self.continuation = nil
            self.task = nil
            self.session = nil
            return (continuation, data, response)
        }
        session.finishTasksAndInvalidate()

        guard let continuation = completion.0 else { return }
        if let error {
            continuation.resume(throwing: error)
            return
        }
        guard let response = completion.2 else {
            continuation.resume(throwing: R2UploadError.invalidResponse)
            return
        }
        progress(1)
        continuation.resume(returning: (completion.1, response))
    }
}

enum R2UploadError: LocalizedError, Equatable {
    case incompleteConfiguration
    case invalidConfiguration
    case invalidObjectName
    case invalidObjectPrefix
    case missingSecret
    case invalidSASToken
    case invalidFile
    case invalidResponse
    case httpStatus(Int)

    var errorDescription: String? {
        message(localization: PluginLocalization(bundle: .main))
    }

    func message(localization: PluginLocalization) -> String {
        switch self {
        case .incompleteConfiguration:
            localization.string(
                "error.configuration.incomplete",
                defaultValue: "请先在设置中选择上传目标。"
            )
        case .invalidConfiguration:
            localization.string(
                "error.configuration.invalid",
                defaultValue: "请检查上传目标配置。"
            )
        case .invalidObjectName:
            localization.string("error.objectName.invalid", defaultValue: "文件名无效。")
        case .invalidObjectPrefix:
            localization.string(
                "error.objectPrefix.invalid",
                defaultValue: "对象路径前缀不能包含 . 或 ..。"
            )
        case .missingSecret:
            localization.string(
                "error.secret.missing",
                defaultValue: "请先保存凭据。"
            )
        case .invalidSASToken:
            localization.string(
                "error.secret.invalidSAS",
                defaultValue: "请输入包含读取和写入权限的容器 SAS 令牌。"
            )
        case .invalidFile:
            localization.string("error.file.invalid", defaultValue: "请选择有效的文件。")
        case .invalidResponse:
            localization.string(
                "error.response.invalid",
                defaultValue: "存储服务返回了无效响应。"
            )
        case let .httpStatus(status):
            localization.format(
                "error.upload.http",
                defaultValue: "上传失败（HTTP %d）。",
                status
            )
        }
    }
}

private extension Digest {
    var hexString: String {
        map { String(format: "%02x", $0) }.joined()
    }
}

private extension Data {
    var hexString: String {
        map { String(format: "%02x", $0) }.joined()
    }
}
