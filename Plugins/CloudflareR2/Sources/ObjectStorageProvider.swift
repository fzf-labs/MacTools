import Foundation

enum ObjectStorageProvider: String, CaseIterable, Codable, Sendable {
    case cloudflareR2
    case alibabaOSS
    case tencentCOS
    case huaweiOBS
    case amazonS3
    case googleCloudStorage
    case azureBlobStorage

    var title: String {
        switch self {
        case .cloudflareR2: "Cloudflare R2"
        case .alibabaOSS: "Alibaba Cloud OSS"
        case .tencentCOS: "Tencent Cloud COS"
        case .huaweiOBS: "Huawei Cloud OBS"
        case .amazonS3: "Amazon S3"
        case .googleCloudStorage: "Google Cloud Storage"
        case .azureBlobStorage: "Azure Blob Storage"
        }
    }

    var requiresRegion: Bool {
        switch self {
        case .alibabaOSS, .tencentCOS, .huaweiOBS, .amazonS3: true
        case .cloudflareR2, .googleCloudStorage, .azureBlobStorage: false
        }
    }

    var regionExample: String? {
        switch self {
        case .alibabaOSS: "cn-hangzhou"
        case .tencentCOS: "ap-guangzhou"
        case .huaweiOBS: "cn-north-4"
        case .amazonS3: "us-east-1"
        case .cloudflareR2, .googleCloudStorage, .azureBlobStorage: nil
        }
    }

    func address(for configuration: R2Configuration, objectKey: String) -> URLComponents? {
        let bucket = configuration.bucket
        let region = configuration.region
        let bucketPath = R2S3URIEncoder.canonicalURI(bucket: bucket, objectKey: objectKey)
        let objectPath = "/" + R2S3URIEncoder.encode(objectKey, preservingSlashes: true)
        guard !requiresRegion || Self.isDNSLabel(region) else { return nil }

        var address = URLComponents()
        address.scheme = "https"
        address.percentEncodedPath = objectPath

        switch self {
        case .cloudflareR2:
            guard Self.isDNSLabel(configuration.accountID) else { return nil }
            address.host = "\(configuration.accountID).r2.cloudflarestorage.com"
            address.percentEncodedPath = bucketPath
        case .alibabaOSS:
            if configuration.endpoint.isEmpty {
                address.host = "\(bucket).oss-\(region).aliyuncs.com"
            } else {
                guard let endpoint = Self.customEndpoint(configuration.endpoint) else { return nil }
                address.host = endpoint.host
                address.port = endpoint.port
            }
        case .tencentCOS:
            address.host = "\(bucket).cos.\(region).myqcloud.com"
        case .huaweiOBS:
            address.host = "\(bucket).obs.\(region).myhuaweicloud.com"
        case .amazonS3:
            let suffix = region.hasPrefix("cn-") ? "amazonaws.com.cn" : "amazonaws.com"
            let regionalHost = "s3.\(region).\(suffix)"
            // Dotted bucket names do not match the virtual-hosted endpoint's TLS certificate.
            if bucket.contains(".") {
                address.host = regionalHost
                address.percentEncodedPath = bucketPath
            } else {
                address.host = "\(bucket).\(regionalHost)"
            }
        case .googleCloudStorage:
            address.host = "storage.googleapis.com"
            address.percentEncodedPath = bucketPath
        case .azureBlobStorage:
            guard Self.isDNSLabel(configuration.accountID) else { return nil }
            address.host = "\(configuration.accountID).blob.core.windows.net"
            address.percentEncodedPath = bucketPath
        }
        return address
    }

    func isValidBucket(_ bucket: String) -> Bool {
        switch self {
        case .cloudflareR2, .amazonS3, .googleCloudStorage:
            return bucket.utf8.count >= 3 && bucket.utf8.count <= (self == .googleCloudStorage ? 222 : 63)
                && bucket.split(separator: ".", omittingEmptySubsequences: false).allSatisfy {
                    Self.isDNSLabel(String($0), allowsUnderscores: self == .googleCloudStorage)
                }
        case .tencentCOS:
            guard let appID = bucket.split(separator: "-").last, bucket.contains("-"),
                  appID.utf8.allSatisfy({ (48...57).contains($0) }) else { return false }
            return Self.isDNSLabel(bucket)
        case .alibabaOSS, .huaweiOBS, .azureBlobStorage:
            return bucket.utf8.count >= 3 && Self.isDNSLabel(bucket)
        }
    }

    static func customEndpoint(_ value: String) -> URLComponents? {
        guard let components = URLComponents(string: value),
              components.scheme?.lowercased() == "https",
              let host = components.host,
              host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ isDNSLabel(String($0)) }),
              components.path.isEmpty || components.path == "/",
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil else { return nil }
        return components
    }

    private static func isDNSLabel(_ value: String, allowsUnderscores: Bool = false) -> Bool {
        func isAlphanumeric(_ byte: UInt8) -> Bool {
            (97...122).contains(byte) || (48...57).contains(byte)
        }

        let bytes = value.utf8
        guard let first = bytes.first, let last = bytes.last, bytes.count <= 63,
              isAlphanumeric(first), isAlphanumeric(last) else { return false }
        return bytes.allSatisfy { isAlphanumeric($0) || $0 == 45 || (allowsUnderscores && $0 == 95) }
    }
}
