import CFNetwork
import CryptoKit
import Foundation

public struct SemanticVersion: Comparable, Sendable, Equatable, Hashable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: [String]

    public init(major: Int, minor: Int, patch: Int, prerelease: [String] = []) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prerelease
    }

    public init?(_ raw: String) {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if value.hasPrefix("v") || value.hasPrefix("V") {
            value.removeFirst()
        }
        if let plusIndex = value.firstIndex(of: "+") {
            value = String(value[..<plusIndex])
        }

        let corePart: String
        let prereleasePart: String?
        if let dashIndex = value.firstIndex(of: "-") {
            corePart = String(value[..<dashIndex])
            let suffix = String(value[value.index(after: dashIndex)...])
            prereleasePart = suffix.isEmpty ? nil : suffix
        } else {
            corePart = value
            prereleasePart = nil
        }

        let components = corePart.split(separator: ".", omittingEmptySubsequences: false)
        guard components.count == 2 || components.count == 3 else { return nil }
        guard let major = Int(components[0]), major >= 0,
              let minor = Int(components[1]), minor >= 0 else {
            return nil
        }
        let patch: Int
        if components.count == 3 {
            guard let parsedPatch = Int(components[2]), parsedPatch >= 0 else { return nil }
            patch = parsedPatch
        } else {
            patch = 0
        }

        let prereleaseIdentifiers: [String]
        if let prereleasePart {
            let parts = prereleasePart.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            guard !parts.contains(where: \.isEmpty) else { return nil }
            prereleaseIdentifiers = parts
        } else {
            prereleaseIdentifiers = []
        }

        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prereleaseIdentifiers
    }

    public var description: String {
        let base = "\(major).\(minor).\(patch)"
        if prerelease.isEmpty {
            return base
        }
        return "\(base)-\(prerelease.joined(separator: "."))"
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }

        switch (lhs.prerelease.isEmpty, rhs.prerelease.isEmpty) {
        case (true, true):
            return false
        case (true, false):
            return false
        case (false, true):
            return true
        case (false, false):
            let count = min(lhs.prerelease.count, rhs.prerelease.count)
            for idx in 0..<count {
                let left = lhs.prerelease[idx]
                let right = rhs.prerelease[idx]
                if left == right { continue }
                switch (Int(left), Int(right)) {
                case let (lNum?, rNum?):
                    return lNum < rNum
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                case (nil, nil):
                    return left < right
                }
            }
            return lhs.prerelease.count < rhs.prerelease.count
        }
    }
}

public struct AppUpdateRelease: Sendable, Equatable {
    public let version: SemanticVersion
    public let tagName: String
    public let releaseNotes: String
    public let htmlURL: URL
    public let zipAssetName: String
    public let zipDownloadURL: URL
    public let zipAPIURL: URL?
    public let zipSizeBytes: Int64?
    public let sha256DownloadURL: URL?
    public let sha256APIURL: URL?
    public let publishedAt: Date?

    public init(
        version: SemanticVersion,
        tagName: String,
        releaseNotes: String,
        htmlURL: URL,
        zipAssetName: String,
        zipDownloadURL: URL,
        zipAPIURL: URL? = nil,
        zipSizeBytes: Int64? = nil,
        sha256DownloadURL: URL? = nil,
        sha256APIURL: URL? = nil,
        publishedAt: Date? = nil
    ) {
        self.version = version
        self.tagName = tagName
        self.releaseNotes = releaseNotes
        self.htmlURL = htmlURL
        self.zipAssetName = zipAssetName
        self.zipDownloadURL = zipDownloadURL
        self.zipAPIURL = zipAPIURL
        self.zipSizeBytes = zipSizeBytes
        self.sha256DownloadURL = sha256DownloadURL
        self.sha256APIURL = sha256APIURL
        self.publishedAt = publishedAt
    }
}

public enum AppUpdateError: LocalizedError, Sendable, Equatable {
    case invalidCurrentVersion(String)
    case httpError(Int)
    case rateLimited
    case invalidResponse
    case noMatchingAsset
    case missingChecksum
    case checksumMismatch(expected: String, actual: String)
    case extractionFailed(String)
    case invalidBundleStructure
    case notInstallable(String)

    public var errorDescription: String? {
        switch self {
        case .invalidCurrentVersion(let version):
            return "Unable to parse current application version (\(version))."
        case .httpError(let status):
            return "GitHub Releases request failed with HTTP status \(status)."
        case .rateLimited:
            return "GitHub API rate limit reached. Please try again later or check the Releases page."
        case .invalidResponse:
            return "Received an unexpected response from GitHub Releases."
        case .noMatchingAsset:
            return "No compatible Apple Silicon (arm64) release archive was found for this release."
        case .missingChecksum:
            return "The release does not include a valid SHA-256 checksum file."
        case .checksumMismatch(let expected, let actual):
            return "Downloaded archive failed SHA-256 verification (expected \(expected.prefix(12))…, got \(actual.prefix(12))…)."
        case .extractionFailed(let detail):
            return "Failed to extract update archive: \(detail)"
        case .invalidBundleStructure:
            return "The downloaded archive does not contain a valid Phasm.app bundle."
        case .notInstallable(let reason):
            return reason
        }
    }
}

public enum AppUpdateInstallability: Sendable, Equatable {
    case installable(appURL: URL)
    case notAppBundle
    case notWritable(appURL: URL, reason: String)
}

public enum AppUpdateCheckResult: Sendable, Equatable {
    case upToDate(currentVersion: SemanticVersion, latestVersion: SemanticVersion)
    case updateAvailable(currentVersion: SemanticVersion, release: AppUpdateRelease)
}

public struct AppUpdateStateStore: @unchecked Sendable {
    public static let defaultCheckInterval: TimeInterval = 24 * 60 * 60

    private let userDefaults: UserDefaults
    private let lastCheckKey: String
    private let skippedVersionKey: String

    public init(userDefaults: UserDefaults = .standard, keyPrefix: String = "dev.phasm.updater.") {
        self.userDefaults = userDefaults
        self.lastCheckKey = "\(keyPrefix)lastCheckTimestamp"
        self.skippedVersionKey = "\(keyPrefix)skippedVersion"
    }

    public var lastCheckDate: Date? {
        let timestamp = userDefaults.double(forKey: lastCheckKey)
        return timestamp > 0 ? Date(timeIntervalSince1970: timestamp) : nil
    }

    public var skippedVersion: String? {
        userDefaults.string(forKey: skippedVersionKey)
    }

    public func shouldPerformAutomaticCheck(
        now: Date = Date(),
        interval: TimeInterval = defaultCheckInterval
    ) -> Bool {
        guard let last = lastCheckDate else { return true }
        return now.timeIntervalSince(last) >= interval
    }

    public func recordCheck(at date: Date = Date()) {
        userDefaults.set(date.timeIntervalSince1970, forKey: lastCheckKey)
    }

    public func skipVersion(_ version: SemanticVersion) {
        userDefaults.set(version.description, forKey: skippedVersionKey)
    }

    public func isVersionSkipped(_ version: SemanticVersion) -> Bool {
        guard let skipped = skippedVersion, let skippedSemver = SemanticVersion(skipped) else {
            return false
        }
        return skippedSemver == version
    }

    public func clearSkippedVersion() {
        userDefaults.removeObject(forKey: skippedVersionKey)
    }
}

public enum AppUpdateService: Sendable {
    public static let repositorySlug = "yushman/phasm"
    public static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/yushman/phasm/releases/latest")!
    public static let releasesPageURL = URL(string: "https://github.com/yushman/phasm/releases")!

    private struct GitHubReleasePayload: Decodable {
        struct Asset: Decodable {
            let name: String
            let url: String?
            let browserDownloadURL: String
            let size: Int64?

            enum CodingKeys: String, CodingKey {
                case name
                case url
                case browserDownloadURL = "browser_download_url"
                case size
            }
        }

        let tagName: String
        let body: String?
        let htmlURL: String
        let draft: Bool?
        let prerelease: Bool?
        let publishedAt: String?
        let assets: [Asset]

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case body
            case htmlURL = "html_url"
            case draft
            case prerelease
            case publishedAt = "published_at"
            case assets
        }
    }

    public static func currentAppVersion(bundle: Bundle = .main) -> String {
        if let short = bundle.infoDictionary?["CFBundleShortVersionString"] as? String {
            let trimmed = short.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return "0.0.0"
    }

    public static func parseRelease(from data: Data) throws -> AppUpdateRelease {
        let payload: GitHubReleasePayload
        do {
            payload = try JSONDecoder().decode(GitHubReleasePayload.self, from: data)
        } catch {
            throw AppUpdateError.invalidResponse
        }

        guard payload.draft != true else {
            throw AppUpdateError.noMatchingAsset
        }

        guard let version = SemanticVersion(payload.tagName),
              let htmlURL = URL(string: payload.htmlURL) else {
            throw AppUpdateError.invalidResponse
        }

        let expectedZipName = "phasm-\(version.description)-arm64.zip"
        let zipAsset = payload.assets.first(where: { $0.name.lowercased() == expectedZipName })
            ?? payload.assets.first(where: { $0.name.lowercased().hasSuffix("-arm64.zip") })

        guard let zipAsset, let zipURL = URL(string: zipAsset.browserDownloadURL) else {
            throw AppUpdateError.noMatchingAsset
        }
        let zipAPIURL = zipAsset.url.flatMap(URL.init(string:))

        let expectedSHAName = "\(zipAsset.name).sha256".lowercased()
        let shaAsset = payload.assets.first(where: { $0.name.lowercased() == expectedSHAName })
            ?? payload.assets.first(where: { $0.name.lowercased().hasSuffix("-arm64.zip.sha256") })
            ?? payload.assets.first(where: { $0.name.lowercased().hasSuffix(".sha256") })
        let shaURL = shaAsset.flatMap { URL(string: $0.browserDownloadURL) }
        let shaAPIURL = shaAsset?.url.flatMap(URL.init(string:))

        let publishedDate: Date?
        if let rawDate = payload.publishedAt {
            let formatter = ISO8601DateFormatter()
            publishedDate = formatter.date(from: rawDate)
        } else {
            publishedDate = nil
        }

        return AppUpdateRelease(
            version: version,
            tagName: payload.tagName,
            releaseNotes: payload.body ?? "",
            htmlURL: htmlURL,
            zipAssetName: zipAsset.name,
            zipDownloadURL: zipURL,
            zipAPIURL: zipAPIURL,
            zipSizeBytes: zipAsset.size,
            sha256DownloadURL: shaURL,
            sha256APIURL: shaAPIURL,
            publishedAt: publishedDate
        )
    }

    public static func parseSHA256Text(_ text: String) -> String? {
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            guard let firstToken = trimmed.split(whereSeparator: \.isWhitespace).first else { continue }
            let candidate = firstToken.lowercased()
            guard candidate.count == 64,
                  candidate.unicodeScalars.allSatisfy({
                      ($0.value >= 0x30 && $0.value <= 0x39) || ($0.value >= 0x61 && $0.value <= 0x66)
                  }) else {
                return nil
            }
            return candidate
        }
        return nil
    }

    public static func sha256Hex(for data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func sha256Hex(forFileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        var hasher = SHA256()
        let chunkSize = 256 * 1024
        while true {
            let chunk = try handle.read(upToCount: chunkSize)
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func verifySHA256(fileURL: URL, expectedHex: String) throws -> Bool {
        let normalizedExpected = expectedHex.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard normalizedExpected.count == 64 else { return false }
        let actual = try sha256Hex(forFileAt: fileURL)
        return actual == normalizedExpected
    }

    public static func evaluateInstallability(
        bundleURL: URL = Bundle.main.bundleURL,
        fileManager: FileManager = .default
    ) -> AppUpdateInstallability {
        let standardized = bundleURL.standardizedFileURL
        guard standardized.pathExtension.lowercased() == "app" else {
            return .notAppBundle
        }

        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: standardized.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            return .notAppBundle
        }

        if standardized.path.contains("/AppTranslocation/") {
            return .notWritable(
                appURL: standardized,
                reason: "Phasm is running from a translocated path. Move Phasm.app to /Applications to enable in-app updates."
            )
        }

        let parentDir = standardized.deletingLastPathComponent()
        guard fileManager.isWritableFile(atPath: standardized.path),
              fileManager.isWritableFile(atPath: parentDir.path) else {
            return .notWritable(
                appURL: standardized,
                reason: "Phasm does not have write permission to replace \(standardized.path)."
            )
        }

        return .installable(appURL: standardized)
    }

    public static func evaluateUpdate(
        currentVersionString: String,
        release: AppUpdateRelease
    ) throws -> AppUpdateCheckResult {
        guard let currentVersion = SemanticVersion(currentVersionString) else {
            throw AppUpdateError.invalidCurrentVersion(currentVersionString)
        }
        if currentVersion < release.version {
            return .updateAvailable(currentVersion: currentVersion, release: release)
        }
        return .upToDate(currentVersion: currentVersion, latestVersion: release.version)
    }

    private struct ParsedProxy {
        enum Kind {
            case http
            case https
            case socks
        }

        let kind: Kind
        let host: String
        let port: Int
    }

    private final class LoginShellProxyCache: @unchecked Sendable {
        struct Key: Hashable {
            let shellPath: String
            let home: String?
        }

        private let lock = NSLock()
        private var storage: [Key: [String: String]] = [:]

        func value(for key: Key) -> [String: String]? {
            lock.lock()
            defer { lock.unlock() }
            return storage[key]
        }

        func setValue(_ value: [String: String], for key: Key) {
            lock.lock()
            storage[key] = value
            lock.unlock()
        }
    }

    private static let loginShellProxyCache = LoginShellProxyCache()
    private static let proxyTriggerKeys = [
        "HTTPS_PROXY", "https_proxy",
        "HTTP_PROXY", "http_proxy",
        "ALL_PROXY", "all_proxy",
    ]
    private static let allProxyEnvKeys = [
        "HTTPS_PROXY", "https_proxy",
        "HTTP_PROXY", "http_proxy",
        "ALL_PROXY", "all_proxy",
        "NO_PROXY", "no_proxy",
    ]

    public static func proxyDictionary(from environment: [String: String]) -> [AnyHashable: Any]? {
        let allProxy = envValue("ALL_PROXY", fallback: "all_proxy", in: environment).flatMap(parseProxyURL)
        let httpProxy = envValue("HTTP_PROXY", fallback: "http_proxy", in: environment).flatMap(parseProxyURL)
        let httpsProxy = envValue("HTTPS_PROXY", fallback: "https_proxy", in: environment).flatMap(parseProxyURL)

        var dict: [AnyHashable: Any] = [:]
        var hasProxy = false

        if let allProxy {
            switch allProxy.kind {
            case .socks:
                dict[kCFNetworkProxiesSOCKSEnable as String] = 1
                dict[kCFNetworkProxiesSOCKSProxy as String] = allProxy.host
                dict[kCFNetworkProxiesSOCKSPort as String] = allProxy.port
                hasProxy = true
            case .http, .https:
                dict[kCFNetworkProxiesHTTPEnable as String] = 1
                dict[kCFNetworkProxiesHTTPProxy as String] = allProxy.host
                dict[kCFNetworkProxiesHTTPPort as String] = allProxy.port
                dict[kCFNetworkProxiesHTTPSEnable as String] = 1
                dict[kCFNetworkProxiesHTTPSProxy as String] = allProxy.host
                dict[kCFNetworkProxiesHTTPSPort as String] = allProxy.port
                hasProxy = true
            }
        }

        if let httpProxy {
            switch httpProxy.kind {
            case .socks:
                dict[kCFNetworkProxiesSOCKSEnable as String] = 1
                dict[kCFNetworkProxiesSOCKSProxy as String] = httpProxy.host
                dict[kCFNetworkProxiesSOCKSPort as String] = httpProxy.port
                hasProxy = true
            case .http, .https:
                dict[kCFNetworkProxiesHTTPEnable as String] = 1
                dict[kCFNetworkProxiesHTTPProxy as String] = httpProxy.host
                dict[kCFNetworkProxiesHTTPPort as String] = httpProxy.port
                hasProxy = true
            }
        }

        if let httpsProxy {
            switch httpsProxy.kind {
            case .socks:
                dict[kCFNetworkProxiesSOCKSEnable as String] = 1
                dict[kCFNetworkProxiesSOCKSProxy as String] = httpsProxy.host
                dict[kCFNetworkProxiesSOCKSPort as String] = httpsProxy.port
                hasProxy = true
            case .http, .https:
                dict[kCFNetworkProxiesHTTPSEnable as String] = 1
                dict[kCFNetworkProxiesHTTPSProxy as String] = httpsProxy.host
                dict[kCFNetworkProxiesHTTPSPort as String] = httpsProxy.port
                hasProxy = true
            }
        }

        guard hasProxy else { return nil }

        if let rawNoProxy = envValue("NO_PROXY", fallback: "no_proxy", in: environment) {
            let exceptions = rawNoProxy
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if !exceptions.isEmpty {
                dict[kCFNetworkProxiesExceptionsList as String] = exceptions
            }
        }

        return dict
    }

    public static func makeURLSessionConfiguration(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 20

        let resolvedProxyDict: [AnyHashable: Any]?
        if let direct = proxyDictionary(from: environment) {
            resolvedProxyDict = direct
        } else if !hasConfiguredProxyKeys(in: environment) {
            let shellEnv = loginShellProxyEnvironment(environment: environment)
            resolvedProxyDict = proxyDictionary(from: shellEnv)
        } else {
            resolvedProxyDict = nil
        }

        if let resolvedProxyDict {
            config.connectionProxyDictionary = resolvedProxyDict
        }
        return config
    }

    public static func makeURLSession(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URLSession {
        URLSession(configuration: makeURLSessionConfiguration(environment: environment))
    }

    private static func envValue(_ primary: String, fallback: String, in environment: [String: String]) -> String? {
        if let value = environment[primary]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
            return value
        }
        if let value = environment[fallback]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
            return value
        }
        return nil
    }

    private static func hasConfiguredProxyKeys(in environment: [String: String]) -> Bool {
        proxyTriggerKeys.contains { key in
            guard let value = environment[key]?.trimmingCharacters(in: .whitespacesAndNewlines) else {
                return false
            }
            return !value.isEmpty
        }
    }

    private static func parseProxyURL(_ rawValue: String) -> ParsedProxy? {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let normalized = trimmed.contains("://") ? trimmed : "http://\(trimmed)"
        guard let components = URLComponents(string: normalized),
              let host = components.host,
              !host.isEmpty else {
            return nil
        }

        let scheme = (components.scheme ?? "http").lowercased()
        let kind: ParsedProxy.Kind
        let defaultPort: Int
        switch scheme {
        case "http":
            kind = .http
            defaultPort = 80
        case "https":
            kind = .https
            defaultPort = 443
        case "socks5", "socks5h", "socks":
            kind = .socks
            defaultPort = 1080
        default:
            return nil
        }

        let port = components.port ?? defaultPort
        guard (1...65535).contains(port) else { return nil }
        return ParsedProxy(kind: kind, host: host, port: port)
    }

    private static func loginShellProxyEnvironment(
        environment: [String: String],
        timeout: TimeInterval = 2.0
    ) -> [String: String] {
        let configuredShell = environment["SHELL"].flatMap { $0.isEmpty ? nil : $0 }
        let shellPath: String
        if let configuredShell, FileManager.default.isExecutableFile(atPath: configuredShell) {
            shellPath = configuredShell
        } else {
            shellPath = "/bin/zsh"
        }

        let cacheKey = LoginShellProxyCache.Key(
            shellPath: shellPath,
            home: environment["HOME"]
        )
        if let cached = loginShellProxyCache.value(for: cacheKey) {
            return cached
        }

        let marker = "__PHASM_PROXY_ENV__"
        let shellCommand: String
        if URL(fileURLWithPath: shellPath).lastPathComponent == "fish" {
            let pairs = allProxyEnvKeys.map { "'\($0)='\"$\($0)\"" }.joined(separator: " ")
            shellCommand = "printf '%s\\0' '\(marker)' \(pairs)"
        } else {
            let format = "\(marker)\\0" + allProxyEnvKeys.map { "\($0)=%s\\0" }.joined()
            let args = allProxyEnvKeys.map { "\"${\($0):-}\"" }.joined(separator: " ")
            shellCommand = "printf '\(format)' \(args)"
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: shellPath)
        process.arguments = ["-lc", shellCommand]
        process.environment = environment

        let stdoutPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        final class DataBox: @unchecked Sendable {
            var data = Data()
        }

        let dataBox = DataBox()
        let readDone = DispatchSemaphore(value: 0)
        let terminated = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            terminated.signal()
        }

        do {
            try process.run()
        } catch {
            loginShellProxyCache.setValue([:], for: cacheKey)
            return [:]
        }

        let readHandle = stdoutPipe.fileHandleForReading
        DispatchQueue.global(qos: .utility).async {
            dataBox.data = (try? readHandle.readToEnd()) ?? Data()
            readDone.signal()
        }

        if terminated.wait(timeout: .now() + timeout) == .timedOut {
            if process.isRunning {
                process.terminate()
            }
            try? readHandle.close()
            return [:]
        }

        if readDone.wait(timeout: .now() + 0.5) == .timedOut {
            try? readHandle.close()
            return [:]
        }

        guard process.terminationStatus == 0 else {
            loginShellProxyCache.setValue([:], for: cacheKey)
            return [:]
        }

        let parsed = parseNullDelimitedEnv(dataBox.data, marker: marker)
        loginShellProxyCache.setValue(parsed, for: cacheKey)
        return parsed
    }

    private static func parseNullDelimitedEnv(_ data: Data, marker: String) -> [String: String] {
        guard !data.isEmpty else { return [:] }
        let segments = data.split(separator: 0, omittingEmptySubsequences: false)
        var startIndex = 0
        if let markerData = marker.data(using: .utf8),
           let markerIdx = segments.firstIndex(where: { $0.suffix(markerData.count) == markerData }) {
            startIndex = markerIdx + 1
        }

        var result: [String: String] = [:]
        for segment in segments[startIndex...] {
            guard !segment.isEmpty,
                  let text = String(data: Data(segment), encoding: .utf8),
                  let eqIdx = text.firstIndex(of: "=") else {
                continue
            }
            let key = String(text[..<eqIdx])
            let value = String(text[text.index(after: eqIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty {
                result[key] = value
            }
        }
        return result
    }

    public static func fetchLatestRelease(
        session: URLSession? = nil,
        apiURL: URL = latestReleaseAPIURL
    ) async throws -> AppUpdateRelease {
        let activeSession = session ?? makeURLSession()
        let ownsSession = (session == nil)
        defer {
            if ownsSession {
                activeSession.finishTasksAndInvalidate()
            }
        }

        var request = URLRequest(url: apiURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Phasm/\(currentAppVersion())", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20

        let (data, response) = try await activeSession.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AppUpdateError.invalidResponse
        }
        if http.statusCode == 403 || http.statusCode == 429 {
            if http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0" || http.statusCode == 429 {
                throw AppUpdateError.rateLimited
            }
        }
        guard (200...299).contains(http.statusCode) else {
            throw AppUpdateError.httpError(http.statusCode)
        }
        return try parseRelease(from: data)
    }

    public static func fetchExpectedSHA256(
        from url: URL,
        session: URLSession? = nil
    ) async throws -> String {
        try await fetchExpectedSHA256(apiURL: nil, browserURL: url, session: session)
    }

    public static func fetchExpectedSHA256(
        apiURL: URL?,
        browserURL: URL,
        session: URLSession? = nil
    ) async throws -> String {
        let activeSession = session ?? makeURLSession()
        let ownsSession = (session == nil)
        defer {
            if ownsSession {
                activeSession.finishTasksAndInvalidate()
            }
        }

        if let apiURL {
            do {
                return try await performSHA256Request(
                    url: apiURL,
                    acceptHeader: "application/octet-stream",
                    session: activeSession
                )
            } catch AppUpdateError.httpError, AppUpdateError.rateLimited {
            }
        }

        return try await performSHA256Request(
            url: browserURL,
            acceptHeader: nil,
            session: activeSession
        )
    }

    private static func performSHA256Request(
        url: URL,
        acceptHeader: String?,
        session: URLSession
    ) async throws -> String {
        var request = URLRequest(url: url)
        if let acceptHeader {
            request.setValue(acceptHeader, forHTTPHeaderField: "Accept")
        }
        request.setValue("Phasm/\(currentAppVersion())", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AppUpdateError.invalidResponse
        }
        if http.statusCode == 403 || http.statusCode == 429 {
            if http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0" || http.statusCode == 429 {
                throw AppUpdateError.rateLimited
            }
        }
        guard (200...299).contains(http.statusCode) else {
            throw AppUpdateError.httpError(http.statusCode)
        }
        guard let text = String(data: data, encoding: .utf8),
              let hex = parseSHA256Text(text) else {
            throw AppUpdateError.missingChecksum
        }
        return hex
    }

    public static func checkForUpdates(
        currentVersionString: String? = nil,
        session: URLSession? = nil,
        apiURL: URL = latestReleaseAPIURL
    ) async throws -> AppUpdateCheckResult {
        let resolvedVersion = currentVersionString ?? currentAppVersion()
        let release = try await fetchLatestRelease(session: session, apiURL: apiURL)
        return try evaluateUpdate(currentVersionString: resolvedVersion, release: release)
    }

    public static func extractAppBundle(fromZip zipURL: URL, to stagingDirectory: URL) throws -> URL {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-xk", zipURL.path, stagingDirectory.path]
        let errorPipe = Pipe()
        process.standardError = errorPipe
        process.standardOutput = FileHandle.nullDevice

        try process.run()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            let errData = errorPipe.fileHandleForReading.readDataToEndOfFile()
            let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "ditto exited with status \(process.terminationStatus)"
            throw AppUpdateError.extractionFailed(errText)
        }

        let contents = try fileManager.contentsOfDirectory(
            at: stagingDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )

        let appBundle = contents.first(where: { $0.lastPathComponent.lowercased() == "phasm.app" })
            ?? contents.first(where: { $0.pathExtension.lowercased() == "app" })

        guard let appBundle else {
            throw AppUpdateError.invalidBundleStructure
        }

        let macOSDir = appBundle.appendingPathComponent("Contents/MacOS", isDirectory: true)
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: macOSDir.path, isDirectory: &isDir), isDir.boolValue else {
            throw AppUpdateError.invalidBundleStructure
        }

        return appBundle.standardizedFileURL
    }

    public static func buildSwapAndRelaunchScript(
        pid: Int32,
        currentAppURL: URL,
        newAppURL: URL,
        stagingDirectory: URL
    ) -> String {
        let currentPath = shellQuote(currentAppURL.standardizedFileURL.path)
        let newPath = shellQuote(newAppURL.standardizedFileURL.path)
        let stagingPath = shellQuote(stagingDirectory.standardizedFileURL.path)
        let backupPath = shellQuote("\(currentAppURL.standardizedFileURL.path).backup.\(pid)")

        return """
        #!/bin/sh
        set -u
        PID=\(pid)
        CURRENT_APP=\(currentPath)
        NEW_APP=\(newPath)
        BACKUP_APP=\(backupPath)
        STAGING_DIR=\(stagingPath)

        cleanup() {
            rm -rf "$STAGING_DIR" 2>/dev/null || true
            rm -f "$0" 2>/dev/null || true
        }
        trap cleanup EXIT

        TRIES=0
        while kill -0 "$PID" 2>/dev/null; do
            TRIES=$((TRIES + 1))
            if [ "$TRIES" -ge 300 ]; then
                exit 1
            fi
            sleep 0.1
        done

        rm -rf "$BACKUP_APP" 2>/dev/null || true
        if ! mv "$CURRENT_APP" "$BACKUP_APP"; then
            exit 1
        fi

        if ! mv "$NEW_APP" "$CURRENT_APP"; then
            mv "$BACKUP_APP" "$CURRENT_APP" 2>/dev/null || true
            exit 1
        fi

        /usr/bin/xattr -cr "$CURRENT_APP" 2>/dev/null || true
        rm -rf "$BACKUP_APP" 2>/dev/null || true
        /usr/bin/open -n "$CURRENT_APP"
        """
    }

    public static func launchSwapAndRelaunchHelper(
        pid: Int32 = ProcessInfo.processInfo.processIdentifier,
        currentAppURL: URL,
        newAppURL: URL,
        stagingDirectory: URL
    ) throws {
        let script = buildSwapAndRelaunchScript(
            pid: pid,
            currentAppURL: currentAppURL,
            newAppURL: newAppURL,
            stagingDirectory: stagingDirectory
        )
        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-updater-\(pid)-\(UUID().uuidString).sh")
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [scriptURL.path]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    public static func manualInstallCommand(for release: AppUpdateRelease) -> String {
        "curl -fsSL \(shellQuote(release.zipDownloadURL.absoluteString)) -o /tmp/\(release.zipAssetName) && ditto -xk /tmp/\(release.zipAssetName) /Applications && xattr -cr /Applications/Phasm.app"
    }

    private static func shellQuote(_ value: String) -> String {
        "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
    }
}
