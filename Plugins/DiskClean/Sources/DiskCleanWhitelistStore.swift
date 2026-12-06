import Darwin
import Foundation

struct DiskCleanWhitelistRule: Identifiable, Hashable, Sendable {
    enum Source: Hashable, Sendable {
        case defaultRule
        case custom
    }

    let rawPattern: String
    let expandedPattern: String
    let source: Source

    var id: String { expandedPattern }
}

enum DiskCleanWhitelistValidationError: Error, Equatable, Sendable {
    case empty
    case relativePath
    case traversal
    case controlCharacters
    case protectedSystemRoot
}

struct DiskCleanWhitelistStore: Sendable {
    static let finderMetadataSentinel = "FINDER_METADATA"

    static let defaultRulePatterns: [String] = [
        "$HOME/Library/Caches/ms-playwright*",
        "$HOME/.cache/huggingface*",
        "$HOME/.m2/repository/*",
        "$HOME/.gradle/caches/*",
        "$HOME/.gradle/daemon/*",
        "$HOME/.ollama/models/*",
        "$HOME/Library/Caches/com.nssurge.surge-mac/*",
        "$HOME/Library/Application Support/com.nssurge.surge-mac/*",
        "$HOME/Library/Caches/org.R-project.R/R/renv/*",
        "$HOME/Library/Caches/pypoetry/virtualenvs*",
        "$HOME/Library/Caches/JetBrains*",
        "$HOME/Library/Caches/com.jetbrains.toolbox*",
        "$HOME/Library/Caches/tealdeer/tldr-pages",
        "$HOME/Library/Application Support/JetBrains*",
        "$HOME/Library/Caches/com.apple.finder",
        "$HOME/Library/Mobile Documents*",
        "$HOME/Library/Caches/com.apple.FontRegistry*",
        "$HOME/Library/Caches/com.apple.spotlight*",
        "$HOME/Library/Caches/com.apple.Spotlight*",
        "$HOME/Library/Caches/CloudKit*",
        finderMetadataSentinel
    ]

    let homeDirectory: String

    private let rules: [DiskCleanWhitelistRule]
    private let customRules: [DiskCleanWhitelistRule]

    init(
        homeDirectory: String = NSHomeDirectory(),
        includeDefaults: Bool = true,
        customRules: [String] = []
    ) {
        let home = Self.normalizeSlashes(homeDirectory)
        let custom = Self.unique(customRules.compactMap {
            try? Self.makeRule($0, source: .custom, home: home)
        })
        let defaults = includeDefaults ? Self.defaultRulePatterns.compactMap {
            try? Self.makeRule($0, source: .defaultRule, home: home)
        } : []
        self.init(homeDirectory: home, rules: Self.unique(defaults + custom), customRules: custom)
    }

    private init(homeDirectory: String, rules: [DiskCleanWhitelistRule], customRules: [DiskCleanWhitelistRule]) {
        self.homeDirectory = homeDirectory
        self.rules = rules
        self.customRules = customRules
    }

    func excludingDefaultCleanupRules() -> Self {
        Self(homeDirectory: homeDirectory, rules: customRules, customRules: customRules)
    }

    func expandedRules() -> [DiskCleanWhitelistRule] { rules }

    func validateCustomRule(_ rawPattern: String) throws -> DiskCleanWhitelistRule {
        try Self.makeRule(rawPattern, source: .custom, home: homeDirectory)
    }

    func matchingRule(for path: String) -> DiskCleanWhitelistRule? {
        let normalizedPath = Self.normalizeSlashes(Self.stripTrailingSlash(Self.expandHome(in: path, home: homeDirectory)))
        guard !normalizedPath.isEmpty else { return nil }

        for rule in rules {
            let pattern = Self.normalizeSlashes(Self.stripTrailingSlash(rule.expandedPattern))

            if pattern == Self.finderMetadataSentinel {
                if URL(fileURLWithPath: normalizedPath).lastPathComponent == ".DS_Store" {
                    return rule
                }
                continue
            }

            let hasGlob = Self.containsGlob(pattern)
            if normalizedPath == pattern || Self.fnmatch(pattern: pattern, path: normalizedPath) {
                return rule
            }

            if DiskCleanPathHierarchy.isDescendant(pattern, of: normalizedPath) {
                return rule
            }

            if !hasGlob && DiskCleanPathHierarchy.isDescendant(normalizedPath, of: pattern) {
                return rule
            }

            if !hasGlob && Self.sameItemAtSharedDepth(normalizedPath, pattern) {
                return rule
            }
        }

        return nil
    }

    private static func makeRule(
        _ rawPattern: String,
        source: DiskCleanWhitelistRule.Source,
        home: String
    ) throws -> DiskCleanWhitelistRule {
        let trimmed = rawPattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw DiskCleanWhitelistValidationError.empty
        }

        guard !Self.containsControlCharacter(trimmed) else {
            throw DiskCleanWhitelistValidationError.controlCharacters
        }

        if trimmed == Self.finderMetadataSentinel {
            return DiskCleanWhitelistRule(
                rawPattern: trimmed,
                expandedPattern: trimmed,
                source: source
            )
        }

        let expanded = normalizeSlashes(stripTrailingSlash(expandHome(in: trimmed, home: home)))

        guard expanded.hasPrefix("/") else {
            throw DiskCleanWhitelistValidationError.relativePath
        }

        guard !DiskCleanPathHierarchy.containsTraversal(expanded) else {
            throw DiskCleanWhitelistValidationError.traversal
        }

        if isProtectedSystemRoot(expanded) {
            throw DiskCleanWhitelistValidationError.protectedSystemRoot
        }

        return DiskCleanWhitelistRule(
            rawPattern: trimmed,
            expandedPattern: expanded,
            source: source
        )
    }

    private static func expandHome(in pattern: String, home: String) -> String {
        if pattern == "~" || pattern == "$HOME" || pattern == "${HOME}" {
            return home
        }
        if pattern.hasPrefix("~/") {
            return home + String(pattern.dropFirst())
        }
        if pattern.hasPrefix("$HOME/") {
            return home + String(pattern.dropFirst("$HOME".count))
        }
        if pattern.hasPrefix("${HOME}/") {
            return home + String(pattern.dropFirst("${HOME}".count))
        }
        return pattern
    }

    private static func unique(_ rules: [DiskCleanWhitelistRule]) -> [DiskCleanWhitelistRule] {
        var seenPatterns = Set<String>()
        return rules.filter { seenPatterns.insert($0.expandedPattern).inserted }
    }

    private static func normalizeSlashes(_ path: String) -> String {
        var normalized = path
        while normalized.contains("//") {
            normalized = normalized.replacingOccurrences(of: "//", with: "/")
        }
        return normalized
    }

    private static func stripTrailingSlash(_ path: String) -> String {
        guard path.count > 1 else { return path }
        return String(path.dropLast(path.hasSuffix("/") ? 1 : 0))
    }

    private static func containsControlCharacter(_ pattern: String) -> Bool {
        pattern.unicodeScalars.contains { scalar in
            scalar.value < 32 || scalar.value == 127
        }
    }

    private static func containsGlob(_ pattern: String) -> Bool {
        pattern.rangeOfCharacter(from: CharacterSet(charactersIn: "*?[")) != nil
    }

    private static func fnmatch(pattern: String, path: String) -> Bool {
        pattern.withCString { patternPointer in
            path.withCString { pathPointer in
                Darwin.fnmatch(patternPointer, pathPointer, 0) == 0
            }
        }
    }

    private static func sameItemAtSharedDepth(_ path: String, _ pattern: String) -> Bool {
        let pathBytes = path.utf8
        let patternBytes = pattern.utf8
        let pathParts = pathBytes.split(separator: DiskCleanPathHierarchy.separator)
        let patternParts = patternBytes.split(separator: DiskCleanPathHierarchy.separator)
        let depth = min(pathParts.count, patternParts.count)
        guard depth > 0 else { return false }
        let pathPrefix = String(decoding: pathBytes[..<pathParts[depth - 1].endIndex], as: UTF8.self)
        let rulePrefix = String(decoding: patternBytes[..<patternParts[depth - 1].endIndex], as: UTF8.self)
        guard pathPrefix.caseInsensitiveCompare(rulePrefix) == .orderedSame else { return false }

        // Check both names on disk so case-sensitive volumes keep protecting
        // only the object addressed by the rule. Preserve leaf symlink identity.
        var pathStatus = stat()
        var ruleStatus = stat()
        return lstat(pathPrefix, &pathStatus) == 0 && lstat(rulePrefix, &ruleStatus) == 0
            && pathStatus.st_dev == ruleStatus.st_dev && pathStatus.st_ino == ruleStatus.st_ino
    }

    private static func isProtectedSystemRoot(_ pattern: String) -> Bool {
        let path = stripTrailingGlob(from: stripTrailingSlash(pattern))
        if path == "/" {
            return true
        }

        let protectedRoots = [
            "/System",
            "/bin",
            "/sbin",
            "/usr",
            "/etc",
            "/private",
            "/var",
            "/Library"
        ]

        return protectedRoots.contains { root in
            DiskCleanPathHierarchy.isEqualOrDescendant(path, of: root)
        }
    }

    private static func stripTrailingGlob(from pattern: String) -> String {
        guard let globRange = pattern.rangeOfCharacter(from: CharacterSet(charactersIn: "*?[")) else {
            return pattern
        }
        return stripTrailingSlash(String(pattern[..<globRange.lowerBound]))
    }
}
