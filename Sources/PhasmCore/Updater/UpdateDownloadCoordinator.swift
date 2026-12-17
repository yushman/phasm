import Foundation

public enum AppUpdateInstallStage: Sendable, Equatable {
    case downloading(assetName: String, bytesWritten: Int64, totalBytes: Int64)
    case verifyingChecksum
    case extracting
    case installing
}

public final class UpdateDownloadCoordinator: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var destinationURL: URL?
    private var progressHandler: (@Sendable (Int64, Int64) -> Void)?
    private var continuation: CheckedContinuation<Void, Error>?
    private var isCancelled = false

    public override init() {
        super.init()
    }

    public func download(
        from url: URL,
        to destinationURL: URL,
        acceptHeader: String? = nil,
        onProgress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            lock.lock()
            if isCancelled {
                lock.unlock()
                continuation.resume(throwing: CancellationError())
                return
            }
            self.destinationURL = destinationURL
            self.progressHandler = onProgress
            self.continuation = continuation

            let config = AppUpdateService.makeURLSessionConfiguration()
            config.timeoutIntervalForRequest = 30
            config.timeoutIntervalForResource = 600
            let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
            self.session = session

            var request = URLRequest(url: url)
            if let acceptHeader {
                request.setValue(acceptHeader, forHTTPHeaderField: "Accept")
            }
            request.setValue("Phasm/\(AppUpdateService.currentAppVersion())", forHTTPHeaderField: "User-Agent")
            let downloadTask = session.downloadTask(with: request)
            self.task = downloadTask
            lock.unlock()

            downloadTask.resume()
        }
    }

    public func cancel() {
        lock.lock()
        isCancelled = true
        let activeTask = task
        let activeSession = session
        let cont = continuation
        continuation = nil
        task = nil
        session = nil
        lock.unlock()

        activeTask?.cancel()
        activeSession?.invalidateAndCancel()
        cont?.resume(throwing: CancellationError())
    }

    private func finish(with result: Result<Void, Error>) {
        lock.lock()
        let cont = continuation
        let activeSession = session
        continuation = nil
        task = nil
        session = nil
        progressHandler = nil
        lock.unlock()

        activeSession?.finishTasksAndInvalidate()
        switch result {
        case .success:
            cont?.resume()
        case .failure(let error):
            cont?.resume(throwing: error)
        }
    }

    public func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        lock.lock()
        let handler = progressHandler
        lock.unlock()
        handler?(totalBytesWritten, totalBytesExpectedToWrite)
    }

    public func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            if http.statusCode == 429 || (http.statusCode == 403 && http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0") {
                finish(with: .failure(AppUpdateError.rateLimited))
            } else {
                finish(with: .failure(AppUpdateError.httpError(http.statusCode)))
            }
            return
        }

        lock.lock()
        let dest = destinationURL
        lock.unlock()

        guard let dest else {
            finish(with: .failure(AppUpdateError.invalidResponse))
            return
        }

        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: dest.path) {
                try fm.removeItem(at: dest)
            }
            try fm.moveItem(at: location, to: dest)
            finish(with: .success(()))
        } catch {
            finish(with: .failure(error))
        }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        if (error as NSError).code == NSURLErrorCancelled {
            finish(with: .failure(CancellationError()))
        } else {
            finish(with: .failure(error))
        }
    }
}

public final class AppUpdateInstaller: @unchecked Sendable {
    private let lock = NSLock()
    private var activeCoordinator: UpdateDownloadCoordinator?
    private var isCancelled = false

    public init() {}

    public func cancel() {
        lock.lock()
        isCancelled = true
        let coordinator = activeCoordinator
        activeCoordinator = nil
        lock.unlock()
        coordinator?.cancel()
    }

    public func install(
        release: AppUpdateRelease,
        currentAppURL: URL,
        onStage: @escaping @Sendable (AppUpdateInstallStage) -> Void
    ) async throws {
        let stagingDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-update-\(UUID().uuidString)", isDirectory: true)
        let downloadedZipURL = stagingDirectory.appendingPathComponent(release.zipAssetName)

        do {
            try FileManager.default.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)

            guard let shaURL = release.sha256DownloadURL else {
                throw AppUpdateError.missingChecksum
            }

            let assetName = release.zipAssetName
            let performZipDownload: (URL, String?) async throws -> Void = { url, acceptHeader in
                let coordinator = UpdateDownloadCoordinator()
                try self.setActiveCoordinator(coordinator)

                try await coordinator.download(
                    from: url,
                    to: downloadedZipURL,
                    acceptHeader: acceptHeader,
                    onProgress: { [weak coordinator] written, expected in
                        guard self.isActiveCoordinator(coordinator) else { return }
                        onStage(.downloading(assetName: assetName, bytesWritten: written, totalBytes: expected))
                    }
                )
            }

            if let zipAPIURL = release.zipAPIURL, zipAPIURL != release.zipDownloadURL {
                do {
                    try await performZipDownload(zipAPIURL, "application/octet-stream")
                } catch AppUpdateError.httpError, AppUpdateError.rateLimited {
                    try Task.checkCancellation()
                    clearActiveCoordinator()
                    onStage(.downloading(assetName: assetName, bytesWritten: 0, totalBytes: 0))
                    try await performZipDownload(release.zipDownloadURL, nil)
                }
            } else {
                try await performZipDownload(release.zipDownloadURL, nil)
            }

            try Task.checkCancellation()
            clearActiveCoordinator()
            onStage(.verifyingChecksum)

            let expectedSHA = try await AppUpdateService.fetchExpectedSHA256(
                apiURL: release.sha256APIURL,
                browserURL: shaURL
            )
            try Task.checkCancellation()

            let actualSHA = try await Task.detached(priority: .userInitiated) {
                try AppUpdateService.sha256Hex(forFileAt: downloadedZipURL)
            }.value

            guard actualSHA == expectedSHA else {
                throw AppUpdateError.checksumMismatch(expected: expectedSHA, actual: actualSHA)
            }

            try Task.checkCancellation()
            onStage(.extracting)

            let extractDir = stagingDirectory.appendingPathComponent("extracted", isDirectory: true)
            let newAppURL = try await Task.detached(priority: .userInitiated) {
                try AppUpdateService.extractAppBundle(fromZip: downloadedZipURL, to: extractDir)
            }.value

            try Task.checkCancellation()
            onStage(.installing)

            try AppUpdateService.launchSwapAndRelaunchHelper(
                currentAppURL: currentAppURL,
                newAppURL: newAppURL,
                stagingDirectory: stagingDirectory
            )
        } catch {
            clearActiveCoordinator()
            try? FileManager.default.removeItem(at: stagingDirectory)
            throw error
        }
    }

    private func setActiveCoordinator(_ coordinator: UpdateDownloadCoordinator) throws {
        try lock.withLock {
            if isCancelled {
                throw CancellationError()
            }
            activeCoordinator = coordinator
        }
    }

    private func isActiveCoordinator(_ coordinator: UpdateDownloadCoordinator?) -> Bool {
        lock.withLock {
            !isCancelled && activeCoordinator === coordinator
        }
    }

    private func clearActiveCoordinator() {
        lock.withLock {
            activeCoordinator = nil
        }
    }
}
