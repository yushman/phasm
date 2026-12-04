import CFNetwork
import Foundation
import Testing
@testable import PhasmCore

@Suite("AppUpdateServiceTests")
struct AppUpdateServiceTests {
    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-updater-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("compares semantic versions and parses GitHub release assets with sha256")
    func comparesSemanticVersionsAndParsesGitHubRelease() throws {
        let v014 = try #require(SemanticVersion("0.14.0"))
        let v0141 = try #require(SemanticVersion("v0.14.1"))
        let v015 = try #require(SemanticVersion("0.15.0"))
        let v100Beta = try #require(SemanticVersion("1.0.0-beta.1"))
        let v100 = try #require(SemanticVersion("1.0.0"))

        #expect(v014 < v0141)
        #expect(v0141 < v015)
        #expect(v015 < v100Beta)
        #expect(v100Beta < v100)
        #expect(v0141.description == "0.14.1")
        #expect(SemanticVersion("not-a-version") == nil)

        let json = """
        {
          "tag_name": "v0.15.0",
          "body": "## What's Changed\\n- Native in-app updater",
          "html_url": "https://github.com/yushman/phasm/releases/tag/v0.15.0",
          "draft": false,
          "prerelease": false,
          "published_at": "2026-04-01T10:00:00Z",
          "assets": [
            {
              "name": "Phasm-0.15.0-arm64.zip",
              "browser_download_url": "https://github.com/yushman/phasm/releases/download/v0.15.0/Phasm-0.15.0-arm64.zip",
              "size": 12345678
            },
            {
              "name": "Phasm-0.15.0-arm64.zip.sha256",
              "browser_download_url": "https://github.com/yushman/phasm/releases/download/v0.15.0/Phasm-0.15.0-arm64.zip.sha256",
              "size": 92
            }
          ]
        }
        """

        let release = try AppUpdateService.parseRelease(from: Data(json.utf8))
        #expect(release.version == v015)
        #expect(release.tagName == "v0.15.0")
        #expect(release.releaseNotes.contains("Native in-app updater"))
        #expect(release.zipAssetName == "Phasm-0.15.0-arm64.zip")
        #expect(release.zipDownloadURL.absoluteString == "https://github.com/yushman/phasm/releases/download/v0.15.0/Phasm-0.15.0-arm64.zip")
        #expect(release.zipAPIURL == nil)
        #expect(release.zipSizeBytes == 12345678)
        #expect(release.sha256DownloadURL?.absoluteString == "https://github.com/yushman/phasm/releases/download/v0.15.0/Phasm-0.15.0-arm64.zip.sha256")
        #expect(release.sha256APIURL == nil)

        let shaText = "A1B2C3D4E5F60718293A4B5C6D7E8F90A1B2C3D4E5F60718293A4B5C6D7E8F90  Phasm-0.15.0-arm64.zip\n"
        #expect(AppUpdateService.parseSHA256Text(shaText) == "a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90")
        #expect(AppUpdateService.parseSHA256Text("not-a-hash") == nil)

        let checkAvailable = try AppUpdateService.evaluateUpdate(currentVersionString: "0.14.0", release: release)
        #expect(checkAvailable == .updateAvailable(currentVersion: v014, release: release))

        let checkUpToDate = try AppUpdateService.evaluateUpdate(currentVersionString: "0.15.0", release: release)
        #expect(checkUpToDate == .upToDate(currentVersion: v015, latestVersion: v015))
    }

    @Test("verifies SHA-256 checksum for files using CryptoKit")
    func verifiesFileSHA256() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileURL = dir.appendingPathComponent("payload.zip")
        let payload = Data("phasm-release-binary-payload".utf8)
        try payload.write(to: fileURL)

        let expected = AppUpdateService.sha256Hex(for: payload)
        #expect(expected.count == 64)
        #expect(try AppUpdateService.sha256Hex(forFileAt: fileURL) == expected)
        #expect(try AppUpdateService.verifySHA256(fileURL: fileURL, expectedHex: expected.uppercased()) == true)
        #expect(try AppUpdateService.verifySHA256(fileURL: fileURL, expectedHex: String(repeating: "0", count: 64)) == false)
    }

    @Test("evaluates installability for writable app bundle, non-bundle binary, and read-only bundle")
    func evaluatesInstallability() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let nonBundle = dir.appendingPathComponent("PhasmApp")
        try Data().write(to: nonBundle)
        #expect(AppUpdateService.evaluateInstallability(bundleURL: nonBundle) == .notAppBundle)

        let appBundle = dir.appendingPathComponent("Phasm.app", isDirectory: true)
        try FileManager.default.createDirectory(at: appBundle, withIntermediateDirectories: true)
        #expect(AppUpdateService.evaluateInstallability(bundleURL: appBundle) == .installable(appURL: appBundle.standardizedFileURL))

        let lockedParent = dir.appendingPathComponent("LockedApps", isDirectory: true)
        let lockedApp = lockedParent.appendingPathComponent("Phasm.app", isDirectory: true)
        try FileManager.default.createDirectory(at: lockedApp, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: lockedParent.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: lockedParent.path)
        }

        let lockedResult = AppUpdateService.evaluateInstallability(bundleURL: lockedApp)
        if case .notWritable(let url, _) = lockedResult {
            #expect(url == lockedApp.standardizedFileURL)
        } else {
            Issue.record("Expected .notWritable for read-only parent directory, got \(lockedResult)")
        }
    }

    @Test("tracks 24h automatic check throttle and skipped version state")
    func tracks24hThrottleAndSkippedVersion() throws {
        let suiteName = "dev.phasm.updater.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = AppUpdateStateStore(userDefaults: defaults)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        #expect(store.shouldPerformAutomaticCheck(now: t0) == true)

        store.recordCheck(at: t0)
        #expect(store.shouldPerformAutomaticCheck(now: t0.addingTimeInterval(60 * 60)) == false)
        #expect(store.shouldPerformAutomaticCheck(now: t0.addingTimeInterval(23 * 60 * 60)) == false)
        #expect(store.shouldPerformAutomaticCheck(now: t0.addingTimeInterval(24 * 60 * 60)) == true)

        let v015 = try #require(SemanticVersion("0.15.0"))
        let v016 = try #require(SemanticVersion("0.16.0"))

        #expect(store.isVersionSkipped(v015) == false)
        store.skipVersion(v015)
        #expect(store.isVersionSkipped(v015) == true)
        #expect(store.isVersionSkipped(v016) == false)

        store.clearSkippedVersion()
        #expect(store.isVersionSkipped(v015) == false)
    }

    @Test("builds safe atomic swap and relaunch script with backup rollback and xattr quarantine removal")
    func buildsSafeSwapScript() {
        let script = AppUpdateService.buildSwapAndRelaunchScript(
            pid: 4242,
            currentAppURL: URL(fileURLWithPath: "/Applications/Phasm.app"),
            newAppURL: URL(fileURLWithPath: "/tmp/phasm-stage/Phasm.app"),
            stagingDirectory: URL(fileURLWithPath: "/tmp/phasm-stage")
        )

        #expect(script.contains("4242"))
        #expect(script.contains("/Applications/Phasm.app"))
        #expect(script.contains(".backup."))
        #expect(script.contains("xattr -cr"))
        #expect(script.contains("/usr/bin/open"))
    }

    @Test("builds CFNetwork proxy dictionary from environment variables")
    func buildsProxyDictionaryFromEnvironment() throws {
        // Empty environment -> nil
        #expect(AppUpdateService.proxyDictionary(from: [:]) == nil)
        #expect(AppUpdateService.proxyDictionary(from: ["NO_PROXY": "localhost,127.0.0.1"]) == nil)
        #expect(AppUpdateService.proxyDictionary(from: ["HTTPS_PROXY": "   "]) == nil)

        // HTTPS_PROXY
        let httpsDict = try #require(AppUpdateService.proxyDictionary(from: [
            "HTTPS_PROXY": " http://127.0.0.1:8888 ",
        ]))
        #expect(httpsDict[kCFNetworkProxiesHTTPSEnable as String] as? Int == 1)
        #expect(httpsDict[kCFNetworkProxiesHTTPSProxy as String] as? String == "127.0.0.1")
        #expect(httpsDict[kCFNetworkProxiesHTTPSPort as String] as? Int == 8888)
        #expect(httpsDict[kCFNetworkProxiesHTTPEnable as String] == nil)

        // HTTP_PROXY (including bare host:port)
        let httpDict = try #require(AppUpdateService.proxyDictionary(from: [
            "HTTP_PROXY": "proxy.local:3128",
        ]))
        #expect(httpDict[kCFNetworkProxiesHTTPEnable as String] as? Int == 1)
        #expect(httpDict[kCFNetworkProxiesHTTPProxy as String] as? String == "proxy.local")
        #expect(httpDict[kCFNetworkProxiesHTTPPort as String] as? Int == 3128)
        #expect(httpDict[kCFNetworkProxiesHTTPSEnable as String] == nil)

        // ALL_PROXY with HTTP sets both HTTP and HTTPS
        let allHTTPDict = try #require(AppUpdateService.proxyDictionary(from: [
            "ALL_PROXY": "http://127.0.0.1:8888",
        ]))
        #expect(allHTTPDict[kCFNetworkProxiesHTTPEnable as String] as? Int == 1)
        #expect(allHTTPDict[kCFNetworkProxiesHTTPProxy as String] as? String == "127.0.0.1")
        #expect(allHTTPDict[kCFNetworkProxiesHTTPPort as String] as? Int == 8888)
        #expect(allHTTPDict[kCFNetworkProxiesHTTPSEnable as String] as? Int == 1)
        #expect(allHTTPDict[kCFNetworkProxiesHTTPSProxy as String] as? String == "127.0.0.1")
        #expect(allHTTPDict[kCFNetworkProxiesHTTPSPort as String] as? Int == 8888)

        // ALL_PROXY with SOCKS5
        let allSocksDict = try #require(AppUpdateService.proxyDictionary(from: [
            "ALL_PROXY": "socks5h://127.0.0.1:1080",
        ]))
        #expect(allSocksDict[kCFNetworkProxiesSOCKSEnable as String] as? Int == 1)
        #expect(allSocksDict[kCFNetworkProxiesSOCKSProxy as String] as? String == "127.0.0.1")
        #expect(allSocksDict[kCFNetworkProxiesSOCKSPort as String] as? Int == 1080)
        #expect(allSocksDict[kCFNetworkProxiesHTTPSEnable as String] == nil)

        // NO_PROXY and case precedence (uppercase beats lowercase; empty uppercase falls back to lowercase)
        let precedenceDict = try #require(AppUpdateService.proxyDictionary(from: [
            "HTTPS_PROXY": "http://upper.proxy:9000",
            "https_proxy": "http://lower.proxy:9001",
            "HTTP_PROXY": "   ",
            "http_proxy": "http://fallback.proxy:8080",
            "NO_PROXY": "localhost, 127.0.0.1 , , .corp.local ",
            "no_proxy": "ignored.local",
        ]))
        #expect(precedenceDict[kCFNetworkProxiesHTTPSProxy as String] as? String == "upper.proxy")
        #expect(precedenceDict[kCFNetworkProxiesHTTPSPort as String] as? Int == 9000)
        #expect(precedenceDict[kCFNetworkProxiesHTTPProxy as String] as? String == "fallback.proxy")
        #expect(precedenceDict[kCFNetworkProxiesHTTPPort as String] as? Int == 8080)
        #expect(precedenceDict[kCFNetworkProxiesExceptionsList as String] as? [String] == ["localhost", "127.0.0.1", ".corp.local"])
    }

    @Test("parses zipAPIURL and sha256APIURL from release JSON when present")
    func parsesAssetAPIURLsWhenPresent() throws {
        let json = """
        {
          "tag_name": "v0.16.0",
          "body": "Release notes",
          "html_url": "https://github.com/yushman/phasm/releases/tag/v0.16.0",
          "draft": false,
          "prerelease": false,
          "published_at": "2026-05-01T10:00:00Z",
          "assets": [
            {
              "name": "Phasm-0.16.0-arm64.zip",
              "url": "https://api.github.com/repos/yushman/phasm/releases/assets/1001",
              "browser_download_url": "https://github.com/yushman/phasm/releases/download/v0.16.0/Phasm-0.16.0-arm64.zip",
              "size": 9876543
            },
            {
              "name": "Phasm-0.16.0-arm64.zip.sha256",
              "url": "https://api.github.com/repos/yushman/phasm/releases/assets/1002",
              "browser_download_url": "https://github.com/yushman/phasm/releases/download/v0.16.0/Phasm-0.16.0-arm64.zip.sha256",
              "size": 92
            }
          ]
        }
        """

        let release = try AppUpdateService.parseRelease(from: Data(json.utf8))
        #expect(release.zipAPIURL?.absoluteString == "https://api.github.com/repos/yushman/phasm/releases/assets/1001")
        #expect(release.sha256APIURL?.absoluteString == "https://api.github.com/repos/yushman/phasm/releases/assets/1002")
        #expect(release.zipDownloadURL.absoluteString == "https://github.com/yushman/phasm/releases/download/v0.16.0/Phasm-0.16.0-arm64.zip")
        #expect(release.sha256DownloadURL?.absoluteString == "https://github.com/yushman/phasm/releases/download/v0.16.0/Phasm-0.16.0-arm64.zip.sha256")
    }

    @Test("fetchExpectedSHA256 prefers apiURL with octet-stream Accept and falls back to browserURL on 403 or 429")
    func fetchExpectedSHA256PrefersAPIURLAndFallsBack() async throws {
        let expectedHex = "a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90"
        let shaBody = Data("\(expectedHex)  Phasm-0.16.0-arm64.zip\n".utf8)

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockSHAURLProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        // 1. apiURL succeeds -> browserURL is never called
        do {
            let token = UUID().uuidString
            let apiURL = URL(string: "https://api.github.com/repos/yushman/phasm/releases/assets/\(token)")!
            let browserURL = URL(string: "https://github.com/yushman/phasm/releases/download/\(token)/Phasm.zip.sha256")!
            let recorded = RecordedRequests()

            MockSHAURLProtocol.register(url: apiURL) { request in
                recorded.append(request)
                let response = HTTPURLResponse(url: apiURL, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (response, shaBody)
            }
            MockSHAURLProtocol.register(url: browserURL) { request in
                recorded.append(request)
                let response = HTTPURLResponse(url: browserURL, statusCode: 500, httpVersion: nil, headerFields: nil)!
                return (response, Data())
            }
            defer {
                MockSHAURLProtocol.unregister(url: apiURL)
                MockSHAURLProtocol.unregister(url: browserURL)
            }

            let hex = try await AppUpdateService.fetchExpectedSHA256(apiURL: apiURL, browserURL: browserURL, session: session)
            #expect(hex == expectedHex)
            let requests = recorded.all()
            #expect(requests.count == 1)
            #expect(requests[0].url == apiURL)
            #expect(requests[0].value(forHTTPHeaderField: "Accept") == "application/octet-stream")
            #expect(requests[0].value(forHTTPHeaderField: "User-Agent")?.hasPrefix("Phasm/") == true)
        }

        // 2. apiURL returns 403 -> falls back to browserURL without Accept: application/octet-stream
        for fallbackStatus in [403, 429] {
            let token = UUID().uuidString
            let apiURL = URL(string: "https://api.github.com/repos/yushman/phasm/releases/assets/\(token)")!
            let browserURL = URL(string: "https://github.com/yushman/phasm/releases/download/\(token)/Phasm.zip.sha256")!
            let recorded = RecordedRequests()

            MockSHAURLProtocol.register(url: apiURL) { request in
                recorded.append(request)
                let response = HTTPURLResponse(url: apiURL, statusCode: fallbackStatus, httpVersion: nil, headerFields: nil)!
                return (response, Data())
            }
            MockSHAURLProtocol.register(url: browserURL) { request in
                recorded.append(request)
                let response = HTTPURLResponse(url: browserURL, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (response, shaBody)
            }
            defer {
                MockSHAURLProtocol.unregister(url: apiURL)
                MockSHAURLProtocol.unregister(url: browserURL)
            }

            let hex = try await AppUpdateService.fetchExpectedSHA256(apiURL: apiURL, browserURL: browserURL, session: session)
            #expect(hex == expectedHex)
            let requests = recorded.all()
            #expect(requests.count == 2)
            #expect(requests[0].url == apiURL)
            #expect(requests[0].value(forHTTPHeaderField: "Accept") == "application/octet-stream")
            #expect(requests[1].url == browserURL)
            #expect(requests[1].value(forHTTPHeaderField: "Accept") == nil)
        }
    }
}

private final class RecordedRequests: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [URLRequest] = []

    func append(_ request: URLRequest) {
        lock.lock()
        items.append(request)
        lock.unlock()
    }

    func all() -> [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }
}

private final class MockSHAURLProtocol: URLProtocol {
    typealias Handler = @Sendable (URLRequest) -> (HTTPURLResponse, Data)

    private final class HandlerStore: @unchecked Sendable {
        private let lock = NSLock()
        private var handlers: [String: Handler] = [:]

        func register(_ handler: @escaping Handler, for key: String) {
            lock.lock()
            handlers[key] = handler
            lock.unlock()
        }

        func unregister(for key: String) {
            lock.lock()
            handlers.removeValue(forKey: key)
            lock.unlock()
        }

        func handler(for key: String) -> Handler? {
            lock.lock()
            defer { lock.unlock() }
            return handlers[key]
        }
    }

    private static let store = HandlerStore()

    static func register(url: URL, handler: @escaping Handler) {
        store.register(handler, for: url.absoluteString)
    }

    static func unregister(url: URL) {
        store.unregister(for: url.absoluteString)
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url,
              let handler = Self.store.handler(for: url.absoluteString) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        let (response, data) = handler(request)
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
