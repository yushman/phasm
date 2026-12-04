import AppKit
import os
import PhasmCore

@MainActor
final class UpdateWindowController: NSWindowController, NSWindowDelegate, PhasmThemeRefreshable {
    enum Mode {
        case checking
        case upToDate(current: SemanticVersion, latest: SemanticVersion)
        case available(current: SemanticVersion, release: AppUpdateRelease, installability: AppUpdateInstallability)
        case error(message: String, release: AppUpdateRelease?)
    }

    var onSkipVersion: ((SemanticVersion) -> Void)?
    var onRequestRelaunch: (() -> Void)?
    var onRetryCheck: (() -> Void)?
    var onDismiss: (() -> Void)?

    private static let logger = Logger(subsystem: "dev.phasm.app", category: "Updater")

    private var mode: Mode
    private var activeInstallTask: Task<Void, Never>?
    private var activeDownloadCoordinator: UpdateDownloadCoordinator?
    private var isInstalling = false

    private let updateWindow: UpdatePanelWindow
    private let rootView = UpdateRootView()

    // Header
    private let iconBadge = UpdateIconBadgeView()
    private let titleLabel = UpdateLabel(text: "", size: 15, weight: .semibold, role: .primary)
    private let subtitleLabel = UpdateLabel(text: "", size: 12.5, weight: .regular, role: .secondary)

    // Warning banner (non-writable / non-bundle fallback)
    private let warningBanner = UpdateWarningBannerView()

    // Release notes container
    private let notesCard = UpdateCardView()
    private let notesHeaderLabel = UpdateLabel(text: "Release Notes", size: 11.5, weight: .semibold, role: .secondary)
    private let notesScrollView = NSScrollView()
    private let notesTextView = NSTextView()

    // Progress / status area
    private let progressContainer = NSStackView()
    private let progressBar = NSProgressIndicator()
    private let statusLabel = UpdateLabel(text: "", size: 12, weight: .regular, role: .secondary)

    // Checking spinner
    private let checkingContainer = NSStackView()
    private let checkingSpinner = NSProgressIndicator()
    private let checkingLabel = UpdateLabel(text: "Checking for updates…", size: 13, weight: .medium, role: .secondary)

    // Footer
    private let footerDivider = PhasmHairlineView()
    private let footerView = UpdateFooterView()
    private let skipButton = PhasmPillButton(title: "Skip This Version", fontSize: 12, weight: .medium, horizontalPadding: 11, verticalPadding: 5)
    private let copyCommandButton = PhasmPillButton(
        title: "Copy Command",
        symbolName: "doc.on.doc",
        lucideName: "copy",
        iconSize: 12,
        fontSize: 12,
        weight: .medium,
        horizontalPadding: 11,
        verticalPadding: 5
    )
    private let laterButton = PhasmPillButton(title: "Later", fontSize: 12, weight: .medium, horizontalPadding: 12, verticalPadding: 5)
    private let primaryButton = PhasmPillButton(title: "Install & Relaunch", fontSize: 12, weight: .semibold, horizontalPadding: 14, verticalPadding: 5)

    init(mode: Mode) {
        self.mode = mode
        let window = UpdatePanelWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 420),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Software Update"
        window.titleVisibility = .visible
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.appearance = NSApp.appearance
        self.updateWindow = window

        super.init(window: window)
        window.delegate = self
        window.onEscape = { [weak self] in
            guard let self, !self.isInstalling else { return }
            self.close()
        }

        setupUI()
        applyMode()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func present(relativeTo parentWindow: NSWindow?) {
        refreshTheme()
        applyMode()

        if !updateWindow.isVisible {
            PhasmFloatingPanelPositioner.position(updateWindow, relativeTo: parentWindow)
        }
        updateWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func update(mode: Mode) {
        cancelActiveInstall()
        self.mode = mode
        applyMode()
    }

    func refreshTheme() {
        updateWindow.appearance = NSApp.appearance
        updateWindow.backgroundColor = PhasmColors.mainBackground.resolvedColor(for: updateWindow.effectiveAppearance)
        refreshPhasmThemeHierarchy(in: updateWindow.contentView)
        applyNotesTextAppearance()
    }

    func windowWillClose(_ notification: Notification) {
        cancelActiveInstall()
        onDismiss?()
    }

    // MARK: - UI Setup

    private func setupUI() {
        rootView.translatesAutoresizingMaskIntoConstraints = false
        updateWindow.contentView = rootView
        updateWindow.backgroundColor = PhasmColors.mainBackground.resolvedColor(for: updateWindow.effectiveAppearance)

        let bodyStack = NSStackView()
        bodyStack.orientation = .vertical
        bodyStack.alignment = .leading
        bodyStack.spacing = 12
        bodyStack.translatesAutoresizingMaskIntoConstraints = false

        // Header row
        let titleStack = NSStackView(views: [titleLabel, subtitleLabel])
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 3
        titleStack.translatesAutoresizingMaskIntoConstraints = false

        let headerRow = NSStackView(views: [iconBadge, titleStack])
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 12
        headerRow.translatesAutoresizingMaskIntoConstraints = false

        // Checking spinner view
        checkingSpinner.style = .spinning
        checkingSpinner.controlSize = .regular
        checkingSpinner.translatesAutoresizingMaskIntoConstraints = false
        checkingContainer.orientation = .horizontal
        checkingContainer.alignment = .centerY
        checkingContainer.spacing = 10
        checkingContainer.translatesAutoresizingMaskIntoConstraints = false
        checkingContainer.addArrangedSubview(checkingSpinner)
        checkingContainer.addArrangedSubview(checkingLabel)

        // Notes card
        notesTextView.isEditable = false
        notesTextView.isSelectable = true
        notesTextView.drawsBackground = false
        notesTextView.textContainerInset = NSSize(width: 8, height: 8)
        notesTextView.isVerticallyResizable = true
        notesTextView.isHorizontallyResizable = false
        notesTextView.autoresizingMask = [.width]
        notesTextView.textContainer?.widthTracksTextView = true

        notesScrollView.translatesAutoresizingMaskIntoConstraints = false
        notesScrollView.drawsBackground = false
        notesScrollView.hasVerticalScroller = true
        notesScrollView.hasHorizontalScroller = false
        notesScrollView.autohidesScrollers = true
        notesScrollView.borderType = .noBorder
        notesScrollView.documentView = notesTextView

        let notesStack = NSStackView(views: [notesHeaderLabel, notesScrollView])
        notesStack.orientation = .vertical
        notesStack.alignment = .leading
        notesStack.spacing = 6
        notesStack.translatesAutoresizingMaskIntoConstraints = false
        notesCard.addSubview(notesStack)
        NSLayoutConstraint.activate([
            notesStack.topAnchor.constraint(equalTo: notesCard.topAnchor, constant: 10),
            notesStack.leadingAnchor.constraint(equalTo: notesCard.leadingAnchor, constant: 12),
            notesStack.trailingAnchor.constraint(equalTo: notesCard.trailingAnchor, constant: -12),
            notesStack.bottomAnchor.constraint(equalTo: notesCard.bottomAnchor, constant: -10),
            notesScrollView.widthAnchor.constraint(equalTo: notesStack.widthAnchor),
            notesScrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 150),
        ])

        // Progress container
        progressBar.style = .bar
        progressBar.isIndeterminate = false
        progressBar.minValue = 0
        progressBar.maxValue = 1
        progressBar.doubleValue = 0
        progressBar.translatesAutoresizingMaskIntoConstraints = false

        progressContainer.orientation = .vertical
        progressContainer.alignment = .leading
        progressContainer.spacing = 6
        progressContainer.translatesAutoresizingMaskIntoConstraints = false
        progressContainer.addArrangedSubview(progressBar)
        progressContainer.addArrangedSubview(statusLabel)
        progressBar.widthAnchor.constraint(equalTo: progressContainer.widthAnchor).isActive = true

        bodyStack.addArrangedSubview(headerRow)
        bodyStack.addArrangedSubview(checkingContainer)
        bodyStack.addArrangedSubview(warningBanner)
        bodyStack.addArrangedSubview(notesCard)
        bodyStack.addArrangedSubview(progressContainer)

        headerRow.widthAnchor.constraint(equalTo: bodyStack.widthAnchor).isActive = true
        warningBanner.widthAnchor.constraint(equalTo: bodyStack.widthAnchor).isActive = true
        notesCard.widthAnchor.constraint(equalTo: bodyStack.widthAnchor).isActive = true
        progressContainer.widthAnchor.constraint(equalTo: bodyStack.widthAnchor).isActive = true

        // Footer
        skipButton.target = self
        skipButton.action = #selector(skipVersionTapped)
        copyCommandButton.target = self
        copyCommandButton.action = #selector(copyCommandTapped)
        laterButton.target = self
        laterButton.action = #selector(laterTapped)
        primaryButton.target = self
        primaryButton.action = #selector(primaryActionTapped)

        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let footerStack = NSStackView(views: [skipButton, copyCommandButton, spacer, laterButton, primaryButton])
        footerStack.orientation = .horizontal
        footerStack.alignment = .centerY
        footerStack.spacing = 8
        footerStack.translatesAutoresizingMaskIntoConstraints = false
        footerView.addSubview(footerStack)

        rootView.addSubview(bodyStack)
        rootView.addSubview(footerDivider)
        rootView.addSubview(footerView)

        NSLayoutConstraint.activate([
            bodyStack.topAnchor.constraint(equalTo: rootView.topAnchor, constant: 40),
            bodyStack.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 20),
            bodyStack.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -20),
            bodyStack.bottomAnchor.constraint(lessThanOrEqualTo: footerDivider.topAnchor, constant: -14),

            footerDivider.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            footerDivider.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            footerDivider.bottomAnchor.constraint(equalTo: footerView.topAnchor),

            footerView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            footerView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            footerView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
            footerView.heightAnchor.constraint(equalToConstant: 52),

            footerStack.leadingAnchor.constraint(equalTo: footerView.leadingAnchor, constant: 20),
            footerStack.trailingAnchor.constraint(equalTo: footerView.trailingAnchor, constant: -20),
            footerStack.centerYAnchor.constraint(equalTo: footerView.centerYAnchor),
        ])

        applyNotesTextAppearance()
    }

    private func applyNotesTextAppearance() {
        notesTextView.font = .systemFont(ofSize: 12.5)
        notesTextView.textColor = PhasmColors.textPrimary
    }

    private func applyMode() {
        isInstalling = false
        checkingSpinner.stopAnimation(nil)
        progressBar.stopAnimation(nil)

        switch mode {
        case .checking:
            titleLabel.stringValue = "Checking for Updates"
            subtitleLabel.stringValue = "Contacting GitHub Releases for yushman/phasm…"
            checkingContainer.isHidden = false
            checkingSpinner.startAnimation(nil)
            warningBanner.isHidden = true
            notesCard.isHidden = true
            progressContainer.isHidden = true

            skipButton.isHidden = true
            copyCommandButton.isHidden = true
            laterButton.isHidden = false
            laterButton.title = "Cancel"
            laterButton.isEnabled = true
            primaryButton.isHidden = true
            resizeWindow(height: 200)

        case .upToDate(let current, let latest):
            titleLabel.stringValue = "Phasm is Up to Date"
            if current > latest {
                subtitleLabel.stringValue = "Phasm \(current) is newer than the latest public release (\(latest))."
            } else {
                subtitleLabel.stringValue = "Phasm \(current) is currently the newest version available."
            }
            checkingContainer.isHidden = true
            warningBanner.isHidden = true
            notesCard.isHidden = true
            progressContainer.isHidden = true

            skipButton.isHidden = true
            copyCommandButton.isHidden = true
            laterButton.isHidden = true
            primaryButton.isHidden = false
            primaryButton.title = "OK"
            primaryButton.isEnabled = true
            resizeWindow(height: 190)

        case .available(let current, let release, let installability):
            titleLabel.stringValue = "Phasm \(release.version) is Available"
            var subtitle = "You are currently running Phasm \(current)."
            if let sizeBytes = release.zipSizeBytes, sizeBytes > 0 {
                let formattedSize = ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
                subtitle += " Download size: \(formattedSize)."
            }
            subtitleLabel.stringValue = subtitle

            checkingContainer.isHidden = true
            progressContainer.isHidden = true

            let notes = release.releaseNotes.trimmingCharacters(in: .whitespacesAndNewlines)
            notesTextView.string = notes.isEmpty ? "No release notes were provided for \(release.tagName)." : notes
            applyNotesTextAppearance()
            notesCard.isHidden = false

            skipButton.isHidden = false
            skipButton.isEnabled = true
            laterButton.isHidden = false
            laterButton.title = "Later"
            laterButton.isEnabled = true
            primaryButton.isHidden = false
            primaryButton.isEnabled = true

            switch installability {
            case .installable:
                warningBanner.isHidden = true
                copyCommandButton.isHidden = true
                primaryButton.title = "Install & Relaunch"
            case .notAppBundle:
                warningBanner.text = "In-app installation requires running a packaged Phasm.app bundle. Download the release manually or copy the install command."
                warningBanner.isHidden = false
                copyCommandButton.isHidden = false
                copyCommandButton.title = "Copy Command"
                primaryButton.title = "Open Release Page"
            case .notWritable(_, let reason):
                warningBanner.text = "\(reason) Open the release page or copy the install command to update manually."
                warningBanner.isHidden = false
                copyCommandButton.isHidden = false
                copyCommandButton.title = "Copy Command"
                primaryButton.title = "Open Release Page"
            }
            resizeWindow(height: warningBanner.isHidden ? 420 : 475)

        case .error(let message, let release):
            titleLabel.stringValue = "Update Check Failed"
            subtitleLabel.stringValue = message
            checkingContainer.isHidden = true
            warningBanner.isHidden = true
            notesCard.isHidden = true
            progressContainer.isHidden = true

            skipButton.isHidden = true
            copyCommandButton.isHidden = true
            laterButton.isHidden = false
            laterButton.title = "Close"
            laterButton.isEnabled = true
            primaryButton.isHidden = false
            primaryButton.title = release != nil ? "Open Release Page" : "Try Again"
            primaryButton.isEnabled = true
            resizeWindow(height: 210)
        }
    }

    private func resizeWindow(height: CGFloat) {
        var frame = updateWindow.frame
        let delta = height - frame.size.height
        guard abs(delta) > 1 else { return }
        frame.origin.y -= delta
        frame.size.height = height
        updateWindow.setFrame(frame, display: true, animate: updateWindow.isVisible)
    }

    // MARK: - Actions

    @objc private func skipVersionTapped() {
        guard case .available(_, let release, _) = mode else { return }
        onSkipVersion?(release.version)
        close()
    }

    @objc private func copyCommandTapped() {
        guard case .available(_, let release, _) = mode else { return }
        let command = AppUpdateService.manualInstallCommand(for: release)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
        copyCommandButton.title = "Copied!"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            self?.copyCommandButton.title = "Copy Command"
        }
    }

    @objc private func laterTapped() {
        if isInstalling {
            cancelActiveInstall()
            applyMode()
            return
        }
        close()
    }

    @objc private func primaryActionTapped() {
        switch mode {
        case .checking:
            break
        case .upToDate:
            close()
        case .error(_, let release):
            if let release {
                NSWorkspace.shared.open(release.htmlURL)
                close()
            } else {
                onRetryCheck?()
            }
        case .available(_, let release, let installability):
            switch installability {
            case .installable(let currentAppURL):
                startDownloadAndInstall(release: release, currentAppURL: currentAppURL)
            case .notAppBundle, .notWritable:
                NSWorkspace.shared.open(release.htmlURL)
                close()
            }
        }
    }

    // MARK: - Download, Verify, Extract, Swap & Relaunch

    private func cancelActiveInstall() {
        activeDownloadCoordinator?.cancel()
        activeDownloadCoordinator = nil
        activeInstallTask?.cancel()
        activeInstallTask = nil
        isInstalling = false
    }

    private func startDownloadAndInstall(release: AppUpdateRelease, currentAppURL: URL) {
        guard !isInstalling else { return }
        isInstalling = true

        skipButton.isEnabled = false
        primaryButton.isEnabled = false
        laterButton.title = "Cancel"
        laterButton.isEnabled = true

        progressContainer.isHidden = false
        progressBar.isIndeterminate = false
        progressBar.doubleValue = 0
        statusLabel.stringValue = "Downloading \(release.zipAssetName)…"

        let stagingDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-update-\(UUID().uuidString)", isDirectory: true)
        let downloadedZipURL = stagingDirectory.appendingPathComponent(release.zipAssetName)

        activeInstallTask = Task { [weak self] in
            do {
                try FileManager.default.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)

                guard let shaURL = release.sha256DownloadURL else {
                    throw AppUpdateError.missingChecksum
                }

                // 1. Download archive with live progress
                let performZipDownload: (URL, String?) async throws -> Void = { [weak self] url, acceptHeader in
                    let coordinator = UpdateDownloadCoordinator()
                    await MainActor.run { [weak self] in
                        self?.activeDownloadCoordinator = coordinator
                    }

                    try await coordinator.download(
                        from: url,
                        to: downloadedZipURL,
                        acceptHeader: acceptHeader,
                        onProgress: { [weak self, weak coordinator] written, expected in
                            Task { @MainActor [weak self, weak coordinator] in
                                guard let self,
                                      self.isInstalling,
                                      let coordinator,
                                      self.activeDownloadCoordinator === coordinator else {
                                    return
                                }
                                let writtenStr = ByteCountFormatter.string(fromByteCount: written, countStyle: .file)
                                if expected > 0 {
                                    let fraction = min(1.0, max(0.0, Double(written) / Double(expected)))
                                    self.progressBar.isIndeterminate = false
                                    self.progressBar.doubleValue = fraction
                                    let totalStr = ByteCountFormatter.string(fromByteCount: expected, countStyle: .file)
                                    self.statusLabel.stringValue = "Downloading \(release.zipAssetName)… \(writtenStr) / \(totalStr)"
                                } else {
                                    self.progressBar.isIndeterminate = true
                                    self.progressBar.startAnimation(nil)
                                    self.statusLabel.stringValue = "Downloading \(release.zipAssetName)… \(writtenStr)"
                                }
                            }
                        }
                    )
                }

                if let zipAPIURL = release.zipAPIURL, zipAPIURL != release.zipDownloadURL {
                    do {
                        try await performZipDownload(zipAPIURL, "application/octet-stream")
                    } catch AppUpdateError.httpError, AppUpdateError.rateLimited {
                        try Task.checkCancellation()
                        await MainActor.run { [weak self] in
                            guard let self else { return }
                            self.activeDownloadCoordinator = nil
                            self.progressBar.stopAnimation(nil)
                            self.progressBar.isIndeterminate = false
                            self.progressBar.doubleValue = 0
                            self.statusLabel.stringValue = "Downloading \(release.zipAssetName)…"
                        }
                        try await performZipDownload(release.zipDownloadURL, nil)
                    }
                } else {
                    try await performZipDownload(release.zipDownloadURL, nil)
                }

                try Task.checkCancellation()

                // 2. Fetch expected SHA-256 and verify file off main actor
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.activeDownloadCoordinator = nil
                    self.progressBar.isIndeterminate = true
                    self.progressBar.startAnimation(nil)
                    self.statusLabel.stringValue = "Verifying SHA-256 checksum…"
                }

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

                // 3. Extract Phasm.app via ditto
                await MainActor.run { [weak self] in
                    self?.statusLabel.stringValue = "Extracting update…"
                }

                let extractDir = stagingDirectory.appendingPathComponent("extracted", isDirectory: true)
                let newAppURL = try await Task.detached(priority: .userInitiated) {
                    try AppUpdateService.extractAppBundle(fromZip: downloadedZipURL, to: extractDir)
                }.value

                try Task.checkCancellation()

                // 4. Launch detached swap & relaunch helper, then terminate
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.laterButton.isEnabled = false
                    self.statusLabel.stringValue = "Installing and relaunching Phasm…"
                }

                try AppUpdateService.launchSwapAndRelaunchHelper(
                    currentAppURL: currentAppURL,
                    newAppURL: newAppURL,
                    stagingDirectory: stagingDirectory
                )

                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.isInstalling = false
                    if let onRequestRelaunch = self.onRequestRelaunch {
                        onRequestRelaunch()
                    } else {
                        NSApp.terminate(nil)
                    }
                }
            } catch is CancellationError {
                try? FileManager.default.removeItem(at: stagingDirectory)
            } catch {
                Self.logger.error("Update download/install failed for \(release.tagName, privacy: .public): \(error.localizedDescription, privacy: .public)")
                try? FileManager.default.removeItem(at: stagingDirectory)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.activeDownloadCoordinator = nil
                    self.isInstalling = false
                    self.progressBar.stopAnimation(nil)
                    self.mode = .error(message: error.localizedDescription, release: release)
                    self.applyMode()
                }
            }
        }
    }
}

// MARK: - Download Coordinator

private final class UpdateDownloadCoordinator: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var destinationURL: URL?
    private var progressHandler: (@Sendable (Int64, Int64) -> Void)?
    private var continuation: CheckedContinuation<Void, Error>?
    private var isCancelled = false

    func download(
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

    func cancel() {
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

    func urlSession(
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

    func urlSession(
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

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        if (error as NSError).code == NSURLErrorCancelled {
            finish(with: .failure(CancellationError()))
        } else {
            finish(with: .failure(error))
        }
    }
}

// MARK: - Window & Themed Subviews

private final class UpdatePanelWindow: NSWindow {
    var onEscape: (() -> Void)?

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

@MainActor
private final class UpdateRootView: NSView, PhasmThemeRefreshable {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        refreshTheme()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTheme()
    }

    func refreshTheme() {
        layer?.backgroundColor = PhasmColors.mainBackground.resolvedColor(for: effectiveAppearance).cgColor
    }
}

@MainActor
private final class UpdateCardView: NSView, PhasmThemeRefreshable {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.m
        layer?.borderWidth = 1
        refreshTheme()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTheme()
    }

    func refreshTheme() {
        layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedColor(for: effectiveAppearance).cgColor
        layer?.borderColor = PhasmColors.panelBorder.resolvedColor(for: effectiveAppearance).cgColor
    }
}

@MainActor
private final class UpdateFooterView: NSView, PhasmThemeRefreshable {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        refreshTheme()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTheme()
    }

    func refreshTheme() {
        layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedColor(for: effectiveAppearance).cgColor
    }
}

@MainActor
private final class UpdateIconBadgeView: NSView, PhasmThemeRefreshable {
    private let imageView = NSImageView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.m
        layer?.borderWidth = 1

        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.image = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: "Software Update")
        imageView.symbolConfiguration = .init(pointSize: 20, weight: .medium)
        addSubview(imageView)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 40),
            heightAnchor.constraint(equalToConstant: 40),
            imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        refreshTheme()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTheme()
    }

    func refreshTheme() {
        let accent = PhasmColors.accentBlue.resolvedColor(for: effectiveAppearance)
        layer?.backgroundColor = accent.withAlphaComponent(0.14).cgColor
        layer?.borderColor = accent.withAlphaComponent(0.30).cgColor
        imageView.contentTintColor = accent
    }
}

@MainActor
private final class UpdateWarningBannerView: NSView, PhasmThemeRefreshable {
    private let label = UpdateLabel(text: "", size: 11.5, weight: .regular, role: .primary)

    var text: String {
        get { label.stringValue }
        set { label.stringValue = newValue }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.s
        layer?.borderWidth = 1

        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
        ])
        refreshTheme()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTheme()
    }

    func refreshTheme() {
        let amber = PhasmColors.bellAmber.resolvedColor(for: effectiveAppearance)
        layer?.backgroundColor = amber.withAlphaComponent(0.12).cgColor
        layer?.borderColor = amber.withAlphaComponent(0.35).cgColor
    }
}

@MainActor
private final class UpdateLabel: NSTextField, PhasmThemeRefreshable {
    enum Role {
        case primary
        case secondary
    }

    private let role: Role

    init(text: String, size: CGFloat, weight: NSFont.Weight, role: Role) {
        self.role = role
        super.init(frame: .zero)
        stringValue = text
        font = .systemFont(ofSize: size, weight: weight)
        isEditable = false
        isSelectable = false
        isBezeled = false
        drawsBackground = false
        lineBreakMode = .byWordWrapping
        maximumNumberOfLines = 0
        translatesAutoresizingMaskIntoConstraints = false
        refreshTheme()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTheme()
    }

    func refreshTheme() {
        switch role {
        case .primary:
            textColor = PhasmColors.textPrimary
        case .secondary:
            textColor = PhasmColors.textSecondary
        }
    }
}
