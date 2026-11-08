import Foundation

struct AppReleaseVersion: Comparable, Equatable, Sendable {
    var components: [Int]

    var displayString: String {
        components.map(String.init).joined(separator: ".")
    }

    static func parse(_ raw: String) -> AppReleaseVersion? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return nil
        }
        if text.first == "v" || text.first == "V" {
            text.removeFirst()
        }
        if let separator = text.firstIndex(where: { $0 == "-" || $0 == "+" }) {
            text = String(text[..<separator])
        }

        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty else {
            return nil
        }

        var numbers: [Int] = []
        numbers.reserveCapacity(parts.count)
        for part in parts {
            guard !part.isEmpty, part.allSatisfy(\.isNumber), let number = Int(part) else {
                return nil
            }
            numbers.append(number)
        }
        return AppReleaseVersion(components: numbers)
    }

    static func == (lhs: AppReleaseVersion, rhs: AppReleaseVersion) -> Bool {
        !(lhs < rhs) && !(rhs < lhs)
    }

    static func < (lhs: AppReleaseVersion, rhs: AppReleaseVersion) -> Bool {
        let count = max(lhs.components.count, rhs.components.count)
        for index in 0..<count {
            let left = index < lhs.components.count ? lhs.components[index] : 0
            let right = index < rhs.components.count ? rhs.components[index] : 0
            if left != right {
                return left < right
            }
        }
        return false
    }
}

struct GitHubLatestRelease: Equatable, Sendable {
    var tagName: String

    static func decode(_ data: Data) -> GitHubLatestRelease? {
        struct Payload: Decodable {
            var tagName: String

            enum CodingKeys: String, CodingKey {
                case tagName = "tag_name"
            }
        }

        guard let payload = try? JSONDecoder().decode(Payload.self, from: data),
              !payload.tagName.isEmpty else {
            return nil
        }
        return GitHubLatestRelease(tagName: payload.tagName)
    }
}

enum GitHubReleaseFetchError: Error {
    case noRelease
    case failed
}

protocol GitHubReleaseFetching: Sendable {
    func latestRelease() async throws -> GitHubLatestRelease
}

enum GitHubReleaseUpdateSource {
    static let latestReleaseURL = URL(string: "https://api.github.com/repos/fzf-labs/MacTools/releases/latest")!

    static func releasePageURL(version: AppReleaseVersion) -> URL? {
        URL(string: "https://github.com/fzf-labs/MacTools/releases/tag/v\(version.displayString)")
    }

    static func isTrustedReleasePage(_ url: URL) -> Bool {
        url.scheme == "https"
            && url.host == "github.com"
            && url.path.hasPrefix("/fzf-labs/MacTools/releases/tag/")
    }
}

enum GitHubReleaseUpdateDecision {
    static func make(currentVersion: String?, release: GitHubLatestRelease) -> AppUpdateProbeResult {
        guard let current = currentVersion.flatMap(AppReleaseVersion.parse) else {
            return .error(message: AppL10n.settings(
                "about.update.error.currentVersion",
                defaultValue: "无法读取当前版本号。"
            ))
        }
        guard let latest = AppReleaseVersion.parse(release.tagName),
              let pageURL = GitHubReleaseUpdateSource.releasePageURL(version: latest) else {
            return .error(message: Self.unavailableMessage)
        }
        guard latest > current else {
            return .upToDate
        }
        return .updateAvailable(version: latest.displayString, pageURL: pageURL)
    }

    static var unavailableMessage: String {
        AppL10n.settings(
            "about.update.error.unavailable",
            defaultValue: "暂时无法获取更新信息，请稍后再试。"
        )
    }

    static var noReleaseMessage: String {
        AppL10n.settings(
            "about.update.error.noRelease",
            defaultValue: "仓库里还没有可下载的 Release。"
        )
    }
}

struct GitHubLatestReleaseClient: GitHubReleaseFetching {
    var url: URL
    var session: URLSession

    init(
        url: URL = GitHubReleaseUpdateSource.latestReleaseURL,
        session: URLSession = .shared
    ) {
        self.url = url
        self.session = session
    }

    func latestRelease() async throws -> GitHubLatestRelease {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("MacTools", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw GitHubReleaseFetchError.failed
        }

        guard let http = response as? HTTPURLResponse else {
            throw GitHubReleaseFetchError.failed
        }
        if http.statusCode == 404 {
            throw GitHubReleaseFetchError.noRelease
        }
        guard (200..<300).contains(http.statusCode),
              let release = GitHubLatestRelease.decode(data) else {
            throw GitHubReleaseFetchError.failed
        }
        return release
    }
}
