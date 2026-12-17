import AppKit
import GhosttyTerminal
import PhasmCore

@MainActor
final class TerminalControllerPool {
    static let shared = TerminalControllerPool()

    let controller: TerminalController
    private let hasGhosttyConfigFile: Bool
    private var currentTheme: PhasmTheme = .system
    private var currentPalette: PhasmColorPalette?
    private var currentTerminalFontName: String?
    private var currentTerminalFontSize: Double?

    private init() {
        let configURL = GhosttyThemeParser.defaultConfigURL
        let exists = FileManager.default.fileExists(atPath: configURL.path)
        self.hasGhosttyConfigFile = exists
        if exists {
            self.controller = TerminalController(configFilePath: configURL.path, theme: TerminalTheme())
        } else {
            let ayuDarkConfig = Self.makeTerminalConfiguration(
                from: PhasmThemePresets.ayuDark,
                startingFrom: .default,
                fontName: nil,
                fontSize: nil
            )
            self.controller = TerminalController(configuration: ayuDarkConfig, theme: TerminalTheme())
        }
    }

    func applyAppearance(
        theme: PhasmTheme,
        palette: PhasmColorPalette?,
        terminalFontName: String?,
        terminalFontSize: Double?
    ) {
        currentTheme = theme
        currentPalette = palette
        currentTerminalFontName = Self.normalizedFontName(terminalFontName)
        currentTerminalFontSize = Self.normalizedFontSize(terminalFontSize)
        reapplyConfiguration()
    }

    private func reapplyConfiguration() {
        let ghosttyExists = FileManager.default.fileExists(atPath: GhosttyThemeParser.defaultConfigURL.path)
        let fontName = currentTerminalFontName
        let fontSize = currentTerminalFontSize
        let hasFontOverrides = fontName != nil || fontSize != nil

        if currentTheme == .ghostty && ghosttyExists {
            let config = hasFontOverrides
                ? Self.applyingFontOverrides(fontName: fontName, fontSize: fontSize, to: TerminalConfiguration())
                : TerminalConfiguration()
            _ = controller.setTerminalConfiguration(config)
            return
        }

        if let palette = currentPalette {
            let base: TerminalConfiguration = hasGhosttyConfigFile ? TerminalConfiguration() : .default
            let config = Self.makeTerminalConfiguration(
                from: palette,
                startingFrom: base,
                fontName: fontName,
                fontSize: fontSize
            )
            _ = controller.setTerminalConfiguration(config)
            return
        }

        if hasGhosttyConfigFile {
            let config = hasFontOverrides
                ? Self.applyingFontOverrides(fontName: fontName, fontSize: fontSize, to: TerminalConfiguration())
                : TerminalConfiguration()
            _ = controller.setTerminalConfiguration(config)
        } else {
            let fallbackPalette = (currentTheme == .light) ? PhasmThemePresets.catppuccinLatte : PhasmThemePresets.ayuDark
            let config = Self.makeTerminalConfiguration(
                from: fallbackPalette,
                startingFrom: .default,
                fontName: fontName,
                fontSize: fontSize
            )
            _ = controller.setTerminalConfiguration(config)
        }
    }

    private static func normalizedFontName(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func normalizedFontSize(_ raw: Double?) -> Double? {
        guard let raw, raw.isFinite, raw > 0 else { return nil }
        return min(32, max(9, raw))
    }

    private static func resolveGhosttyFontFamily(_ fontName: String) -> String {
        NSFont(name: fontName, size: 13)?.familyName ?? fontName
    }

    private static func applyFontOverrides(
        fontName: String?,
        fontSize: Double?,
        to builder: inout TerminalConfiguration.Builder
    ) {
        if let fontName {
            builder.withFontFamily(resolveGhosttyFontFamily(fontName))
        }
        if let fontSize {
            builder.withFontSize(Float(fontSize))
        }
    }

    private static func applyingFontOverrides(
        fontName: String?,
        fontSize: Double?,
        to base: TerminalConfiguration
    ) -> TerminalConfiguration {
        TerminalConfiguration(startingFrom: base) { builder in
            applyFontOverrides(fontName: fontName, fontSize: fontSize, to: &builder)
        }
    }

    private static func makeTerminalConfiguration(
        from palette: PhasmColorPalette,
        startingFrom base: TerminalConfiguration,
        fontName: String?,
        fontSize: Double?
    ) -> TerminalConfiguration {
        TerminalConfiguration(startingFrom: base) { builder in
            builder.withBackground(palette.background)
            builder.withForeground(palette.foreground)
            builder.withSelectionBackground(palette.selectionBackground)
            builder.withSelectionForeground(palette.foreground)
            builder.withCursorColor(palette.cursor)
            builder.withCursorText(palette.background)
            for (index, color) in palette.ansiPalette.prefix(16).enumerated() {
                builder.withPalette(index, color: color)
            }
            applyFontOverrides(fontName: fontName, fontSize: fontSize, to: &builder)
        }
    }
}

@MainActor
final class TerminalTabContentView: NSView, PhasmThemeRefreshable {
    var onTitleChanged: ((UUID, String) -> Void)?
    var onDirectoryChanged: ((UUID, URL) -> Void)?
    var onBell: ((UUID) -> Void)?
    var onCommandFinished: ((UUID, Int?, UInt64) -> Void)?
    var onProgressChanged: ((UUID, TerminalActivityState) -> Void)?
    var onProgramStatusReported: ((UUID, ProgramStatusReport) -> Void)?
    var onLeafFocused: ((UUID, UUID) -> Void)?
    var onCloseLeaf: ((UUID, UUID, Bool) -> Void)?
    var onOpenFileLink: ((URL, Int?, Int?) -> Void)?
    var onResumeSession: ((AgentDiscoveredSession) -> Void)?

    let tabID: UUID

    private let controller: TerminalController
    private let splitContainerView = NSView()
    private let promptFABView = AgentPromptFABView()
    private let promptPanelController = AgentPromptPanelController()
    private var promptOverlayView: AgentPromptOverlayView {
        promptPanelController.overlayView
    }

    private var leafHosts: [UUID: TerminalLeafHost] = [:]
    private var renderedSplitRoot: TerminalSplitNode?
    private var activeLeafIDValue: UUID?
    private var pendingWorkingDirectories: [UUID: URL] = [:]
    private var pendingFocusLeafID: UUID?
    private var repositoryRoot: URL?
    private var isActiveSurface = false

    private var promptState = TerminalPromptState()
    private var currentPromptContext: AgentPromptContext?
    private var currentAgentPreset: AgentPreset?
    private var showPromptButton = true
    private var isPromptOverlayOpen = false
    private var promptOverlayLeafID: UUID?
    private var pendingEnterTask: Task<Void, Never>?
    private var sessionsLoadTask: Task<Void, Never>?
    private var activeThreadLoadTask: Task<Void, Never>?
    private var loadedActiveThreadSessionID: String?
    private var detailThreadLoadTask: Task<Void, Never>?
    private var capabilitiesLoadTask: Task<Void, Never>?

    deinit {
        pendingEnterTask?.cancel()
        sessionsLoadTask?.cancel()
        activeThreadLoadTask?.cancel()
        detailThreadLoadTask?.cancel()
        capabilitiesLoadTask?.cancel()
    }

    init(
        tabID: UUID,
        controller: TerminalController = TerminalControllerPool.shared.controller
    ) {
        self.tabID = tabID
        self.controller = controller
        super.init(frame: .zero)
        setupHierarchy()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        updatePromptOverlaySizing()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil, isPromptOverlayOpen {
            dismissPromptOverlay(restoreFocus: false)
        }
    }

    func refreshTheme() {
        promptPanelController.refreshTheme()
    }

    var activeLeafID: UUID? {
        if let activeLeafIDValue, leafHosts[activeLeafIDValue] != nil {
            return activeLeafIDValue
        }
        return renderedSplitRoot?.leafSessionIDs.first
    }

    var canTogglePromptEditor: Bool {
        currentPromptContext != nil && activeLeafID != nil
    }

    func togglePromptEditor() {
        if isPromptOverlayOpen {
            dismissPromptOverlay(restoreFocus: true)
        } else {
            presentPromptOverlay()
        }
    }

    func dismissPromptOverlay(restoreFocus: Bool = true) {
        guard isPromptOverlayOpen else { return }
        cancelPromptOverlayTasks()
        if let openLeafID = promptOverlayLeafID ?? activeLeafID {
            promptState.setDraft(promptOverlayView.currentText, for: openLeafID)
            promptState.setAttachments(promptOverlayView.currentAttachments, for: openLeafID)
        }
        isPromptOverlayOpen = false
        promptOverlayLeafID = nil
        promptPanelController.dismiss(restoreParentKey: restoreFocus)
        updatePromptFABVisibility()
        if restoreFocus {
            focusActiveLeaf()
        }
    }

    private func cancelPromptOverlayTasks() {
        sessionsLoadTask?.cancel()
        sessionsLoadTask = nil
        activeThreadLoadTask?.cancel()
        activeThreadLoadTask = nil
        detailThreadLoadTask?.cancel()
        detailThreadLoadTask = nil
        capabilitiesLoadTask?.cancel()
        capabilitiesLoadTask = nil
    }

    func workingDirectory(forLeaf leafID: UUID) -> URL? {
        leafHosts[leafID]?.workingDirectory
    }

    func setInitialWorkingDirectory(_ url: URL, forLeaf leafID: UUID) {
        pendingWorkingDirectories[leafID] = url.standardizedFileURL
    }

    func requestFocus(leafID: UUID) {
        pendingFocusLeafID = leafID
        if let host = leafHosts[leafID] {
            pendingFocusLeafID = nil
            DispatchQueue.main.async {
                _ = host.terminalView.acquireProgrammaticFocus()
            }
        }
    }

    func focusActiveLeaf() {
        guard let leafID = activeLeafID else { return }
        requestFocus(leafID: leafID)
    }

    @discardableResult
    func pasteText(_ text: String) -> Bool {
        guard !text.isEmpty,
              let leafID = activeLeafID,
              let host = leafHosts[leafID] else {
            return false
        }
        return host.terminalView.paste(text: text)
    }

    func clearActiveTerminal() {
        if let responder = window?.firstResponder as? PhasmTerminalSurfaceView {
            _ = responder.performBindingAction("clear_screen")
            return
        }
        guard let leafID = activeLeafID else { return }
        _ = leafHosts[leafID]?.terminalView.performBindingAction("clear_screen")
    }

    func setSurfaceActive(_ active: Bool) {
        isActiveSurface = active
        if !active, isPromptOverlayOpen {
            dismissPromptOverlay(restoreFocus: false)
        }
        for host in leafHosts.values {
            host.terminalView.setSurfaceVisible(active)
        }
    }

    func update(
        session: TerminalSession,
        repositoryRoot: URL?,
        isActive: Bool,
        envVars: [String: String] = [:],
        showAgentStatus: Bool = false,
        showPromptButton: Bool = true,
        agentPreset: AgentPreset? = nil
    ) {
        self.repositoryRoot = repositoryRoot?.standardizedFileURL
        self.promptOverlayView.repositoryRoot = self.repositoryRoot
        self.currentAgentPreset = agentPreset
        self.isActiveSurface = isActive
        self.showPromptButton = showPromptButton

        let leaves = session.splitRoot.leafSessionIDs
        let validLeafIDs = Set(leaves)
        let isMultiPane = leaves.count > 1

        for (leafID, host) in leafHosts where !validLeafIDs.contains(leafID) {
            host.terminalView.delegate = nil
            host.containerView.removeFromSuperview()
            leafHosts.removeValue(forKey: leafID)
            pendingWorkingDirectories.removeValue(forKey: leafID)
        }
        promptState.prune(keeping: validLeafIDs)

        for leafID in leaves {
            let launchCommand: String? = (leafID == session.id) ? session.initialCommand : nil
            let host = ensureLeafHost(
                leafID: leafID,
                defaultDirectory: session.workingDirectory,
                initialCommand: launchCommand,
                envVars: envVars,
                context: isMultiPane ? .split : .window
            )
            host.repositoryRoot = self.repositoryRoot
        }

        if activeLeafIDValue.map({ !leaves.contains($0) }) ?? true {
            activeLeafIDValue = leaves.first
        }

        if renderedSplitRoot != session.splitRoot {
            rebuildSplitHierarchy(for: session.splitRoot)
        }

        let focusedLeaf = activeLeafID
        for leafID in leaves {
            guard let host = leafHosts[leafID] else { continue }
            host.containerView.updateFocusBorder(
                enabled: isMultiPane,
                focused: isMultiPane && leafID == focusedLeaf
            )
            host.terminalView.setSurfaceVisible(isActive)
        }

        let previousExternalSessionID = currentPromptContext?.externalSessionID
        currentPromptContext = AgentPromptContext(session: session, showAgentStatus: showAgentStatus)
        if !isActive {
            if isPromptOverlayOpen {
                dismissPromptOverlay(restoreFocus: false)
            }
        } else if let context = currentPromptContext {
            if isPromptOverlayOpen {
                let targetLeafID = promptOverlayLeafID.flatMap { validLeafIDs.contains($0) ? $0 : nil } ?? activeLeafID
                if let targetLeafID {
                    if promptOverlayLeafID != targetLeafID {
                        promptOverlayLeafID = targetLeafID
                        promptOverlayView.setDraftText(promptState.draft(for: targetLeafID))
                        promptOverlayView.setAttachments(promptState.attachments(for: targetLeafID))
                    }
                    promptOverlayView.update(
                        context: context,
                        history: promptState.history(for: targetLeafID)
                    )
                    if previousExternalSessionID != context.externalSessionID {
                        loadActiveThread()
                    }
                } else {
                    dismissPromptOverlay(restoreFocus: false)
                }
            }
        } else if isPromptOverlayOpen {
            dismissPromptOverlay(restoreFocus: false)
        }
        updatePromptFABVisibility()

        if let focusID = pendingFocusLeafID, let host = leafHosts[focusID] {
            pendingFocusLeafID = nil
            DispatchQueue.main.async {
                _ = host.terminalView.acquireProgrammaticFocus()
            }
        }
    }

    func tearDown() {
        pendingEnterTask?.cancel()
        pendingEnterTask = nil
        loadedActiveThreadSessionID = nil
        cancelPromptOverlayTasks()
        dismissPromptOverlay(restoreFocus: false)
        for host in leafHosts.values {
            host.terminalView.delegate = nil
        }
        leafHosts.removeAll()
        for view in splitContainerView.subviews {
            view.removeFromSuperview()
        }
        for view in subviews {
            view.removeFromSuperview()
        }
    }

    private func ensureLeafHost(
        leafID: UUID,
        defaultDirectory: URL,
        initialCommand: String?,
        envVars: [String: String],
        context: TerminalSurfaceContext
    ) -> TerminalLeafHost {
        if let existing = leafHosts[leafID] {
            return existing
        }

        let candidateDirectory = pendingWorkingDirectories.removeValue(forKey: leafID) ?? defaultDirectory
        let initialDirectory = Self.resolvedExistingDirectory(candidateDirectory, fallback: repositoryRoot)
        let resolvedCommand = initialCommand.flatMap { Self.loginShellCommand(for: $0) }
        let host = TerminalLeafHost(
            leafID: leafID,
            tabID: tabID,
            controller: controller,
            workingDirectory: initialDirectory,
            command: resolvedCommand,
            envVars: envVars,
            context: context
        )
        host.onTitleChanged = { [weak self] host, title in
            self?.handleTitleChanged(from: host, title: title)
        }
        host.onDirectoryChanged = { [weak self] host, url in
            self?.handleDirectoryChanged(from: host, url: url)
        }
        host.onBell = { [weak self] host in
            self?.handleBell(from: host)
        }
        host.onCommandFinished = { [weak self] host, exitCode, durationNanos in
            self?.onCommandFinished?(host.tabID, exitCode, durationNanos)
        }
        host.onProgressChanged = { [weak self] host, activity in
            self?.onProgressChanged?(host.tabID, activity)
        }
        host.onProgramStatusReported = { [weak self] host, report in
            self?.onProgramStatusReported?(host.tabID, report)
        }
        host.onFocusChanged = { [weak self] host, focused in
            self?.handleFocusChanged(from: host, focused: focused)
        }
        host.onCloseRequested = { [weak self] host, processAlive in
            self?.onCloseLeaf?(host.tabID, host.leafID, processAlive)
        }
        host.onOpenFileLink = { [weak self] url, line, column in
            self?.onOpenFileLink?(url, line, column)
        }
        host.repositoryRoot = repositoryRoot

        leafHosts[leafID] = host
        return host
    }

    private func setupHierarchy() {
        splitContainerView.translatesAutoresizingMaskIntoConstraints = false

        promptFABView.isHidden = true
        promptFABView.onTap = { [weak self] in
            self?.togglePromptEditor()
        }

        promptPanelController.onToggleShortcut = { [weak self] in
            self?.togglePromptEditor()
        }
        promptPanelController.onPreferredSizeChanged = { [weak self] in
            self?.updatePromptOverlaySizing()
        }

        promptOverlayView.onDismiss = { [weak self] in
            self?.dismissPromptOverlay(restoreFocus: true)
        }
        promptOverlayView.onDraftChanged = { [weak self] draft in
            guard let self, let leafID = self.promptOverlayLeafID ?? self.activeLeafID else { return }
            self.promptState.setDraft(draft, for: leafID)
        }
        promptOverlayView.onAttachmentsChanged = { [weak self] attachments in
            guard let self, let leafID = self.promptOverlayLeafID ?? self.activeLeafID else { return }
            self.promptState.setAttachments(attachments, for: leafID)
        }
        promptOverlayView.onSubmit = { [weak self] text in
            self?.submitPrompt(text, sendEnter: true)
        }
        promptOverlayView.onPasteWithoutSending = { [weak self] text in
            self?.submitPrompt(text, sendEnter: false)
        }
        promptOverlayView.onTabSelected = { [weak self] tab in
            guard let self else { return }
            switch tab {
            case .sessions:
                if self.promptOverlayView.selectedDetailSession == nil {
                    self.loadSessions(includeAllProjects: self.promptOverlayView.includeAllProjects)
                }
            case .compose:
                self.sessionsLoadTask?.cancel()
                self.sessionsLoadTask = nil
                self.detailThreadLoadTask?.cancel()
                self.detailThreadLoadTask = nil
                self.loadActiveThread()
            }
        }
        promptOverlayView.onRequestSessions = { [weak self] includeAll in
            self?.loadSessions(includeAllProjects: includeAll)
        }
        promptOverlayView.onResumeSession = { [weak self] session in
            guard let self else { return }
            self.dismissPromptOverlay(restoreFocus: false)
            self.onResumeSession?(session)
        }
        promptOverlayView.onRequestSessionDetail = { [weak self] session in
            self?.loadDetailThread(for: session)
        }
        promptOverlayView.onRequestActiveThread = { [weak self] in
            self?.loadActiveThread()
        }
        promptOverlayView.onRequestCapabilities = { [weak self] in
            self?.loadCapabilities()
        }
        promptOverlayView.onOpenFile = { [weak self] url in
            guard let self else { return }
            self.dismissPromptOverlay(restoreFocus: false)
            self.onOpenFileLink?(url, nil, nil)
        }

        addSubview(splitContainerView)
        addSubview(promptFABView)

        let defaultMargin = CGFloat(PromptOverlaySizing.defaultMargin)
        NSLayoutConstraint.activate([
            splitContainerView.topAnchor.constraint(equalTo: topAnchor),
            splitContainerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            splitContainerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            splitContainerView.bottomAnchor.constraint(equalTo: bottomAnchor),

            promptFABView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -defaultMargin),
            promptFABView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -defaultMargin),
        ])
    }

    private func presentPromptOverlay() {
        guard window != nil,
              bounds.width >= 1,
              bounds.height >= 1,
              let context = currentPromptContext,
              let leafID = activeLeafID
        else { return }

        cancelPromptOverlayTasks()
        promptOverlayLeafID = leafID
        isPromptOverlayOpen = true
        promptOverlayView.repositoryRoot = repositoryRoot
        promptOverlayView.currentWorkingDirectory = activeWorkingDirectoryPath()
        promptOverlayView.resetForPresent()
        promptOverlayView.selectTab(.compose, notify: false)
        promptOverlayView.update(
            context: context,
            history: promptState.history(for: leafID)
        )
        promptOverlayView.setDraftText(promptState.draft(for: leafID))
        promptOverlayView.setAttachments(promptState.attachments(for: leafID))
        let sizing = PromptOverlaySizing(
            containerWidth: Double(bounds.width),
            containerHeight: Double(bounds.height)
        )
        promptPanelController.show(relativeTo: self, sizing: sizing)
        updatePromptFABVisibility()
        loadActiveThread()
    }

    private func activeWorkingDirectoryPath() -> String? {
        if let leafID = promptOverlayLeafID ?? activeLeafID,
           let dir = leafHosts[leafID]?.workingDirectory {
            return dir.path
        }
        return repositoryRoot?.path
    }

    private func loadSessions(includeAllProjects: Bool) {
        sessionsLoadTask?.cancel()
        sessionsLoadTask = nil

        guard let agentKind = currentPromptContext?.agentKind else {
            promptOverlayView.setSessions([])
            return
        }

        let preset = currentAgentPreset
        let cwd = activeWorkingDirectoryPath()
        promptOverlayView.currentWorkingDirectory = cwd
        promptOverlayView.setSessionsLoading(true)

        sessionsLoadTask = Task { [weak self] in
            let sessions = await Task.detached(priority: .userInitiated) {
                AgentSessionDiscovery.listSessions(
                    agentKind: agentKind,
                    preset: preset,
                    currentWorkingDirectory: cwd,
                    includeAllProjects: includeAllProjects
                )
            }.value
            guard !Task.isCancelled, let self else { return }
            self.promptOverlayView.setSessions(sessions)
        }
    }

    private func loadActiveThread() {
        activeThreadLoadTask?.cancel()
        activeThreadLoadTask = nil

        guard let agentKind = currentPromptContext?.agentKind,
              let sessionID = currentPromptContext?.externalSessionID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !sessionID.isEmpty
        else {
            loadedActiveThreadSessionID = nil
            promptOverlayView.setActiveThreadMessages([], sessionID: nil)
            return
        }

        let preset = currentAgentPreset
        let cwdURL = activeWorkingDirectoryPath().map { URL(fileURLWithPath: $0, isDirectory: true) }
        let existingLoadedSessionID = loadedActiveThreadSessionID
        let hasExistingMessages = promptOverlayView.hasActiveThreadMessages
        let shouldShowLoading = !hasExistingMessages
            || (agentKind != .agy && sessionID != existingLoadedSessionID)
        if shouldShowLoading {
            promptOverlayView.setActiveThreadLoading(true)
        }

        activeThreadLoadTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { () -> (resolvedSessionID: String, messages: [AgentThreadMessage], isSubagentOnly: Bool) in
                if agentKind == .agy,
                   AgentSessionThreadLoader.isAgySubagentSession(
                       sessionID: sessionID,
                       preset: preset
                   )
                {
                    if let fallbackSessionID = existingLoadedSessionID,
                       fallbackSessionID != sessionID,
                       !AgentSessionThreadLoader.isAgySubagentSession(
                           sessionID: fallbackSessionID,
                           preset: preset
                       )
                    {
                        let fallbackMessages = AgentSessionThreadLoader.loadThread(
                            agentKind: agentKind,
                            sessionID: fallbackSessionID,
                            sourcePath: nil,
                            preset: preset,
                            currentWorkingDirectory: cwdURL
                        )
                        return (fallbackSessionID, fallbackMessages, false)
                    }
                    return (sessionID, [], true)
                }
                let messages = AgentSessionThreadLoader.loadThread(
                    agentKind: agentKind,
                    sessionID: sessionID,
                    sourcePath: nil,
                    preset: preset,
                    currentWorkingDirectory: cwdURL
                )
                return (sessionID, messages, false)
            }.value
            guard !Task.isCancelled, let self else { return }
            if result.isSubagentOnly {
                self.promptOverlayView.setActiveThreadLoading(false)
                return
            }
            if result.messages.isEmpty,
               result.resolvedSessionID == self.loadedActiveThreadSessionID,
               self.promptOverlayView.hasActiveThreadMessages
            {
                self.promptOverlayView.setActiveThreadLoading(false)
                return
            }
            self.loadedActiveThreadSessionID = result.resolvedSessionID
            self.promptOverlayView.setActiveThreadMessages(result.messages, sessionID: result.resolvedSessionID)
        }
    }

    private func loadDetailThread(for session: AgentDiscoveredSession) {
        detailThreadLoadTask?.cancel()
        detailThreadLoadTask = nil

        let agentKind = session.agentKind
        let sessionID = session.id
        let sourcePath = session.sourcePath
        let preset = currentAgentPreset
        let cwdURL = activeWorkingDirectoryPath().map { URL(fileURLWithPath: $0, isDirectory: true) }
        promptOverlayView.setDetailThreadLoading(true, session: session)

        detailThreadLoadTask = Task { [weak self] in
            let messages = await Task.detached(priority: .userInitiated) {
                AgentSessionThreadLoader.loadThread(
                    agentKind: agentKind,
                    sessionID: sessionID,
                    sourcePath: sourcePath,
                    preset: preset,
                    currentWorkingDirectory: cwdURL
                )
            }.value
            guard !Task.isCancelled, let self else { return }
            self.promptOverlayView.setDetailThreadMessages(messages, session: session)
        }
    }

    private func loadCapabilities() {
        capabilitiesLoadTask?.cancel()
        capabilitiesLoadTask = nil

        guard let agentKind = currentPromptContext?.agentKind else {
            promptOverlayView.setCapabilities(.empty)
            return
        }

        let preset = currentAgentPreset
        let cwdURL = activeWorkingDirectoryPath().map { URL(fileURLWithPath: $0, isDirectory: true) }
        let repoRoot = repositoryRoot
        let externalSessionID = currentPromptContext?.externalSessionID
        promptOverlayView.setCapabilitiesLoading(true)

        capabilitiesLoadTask = Task { [weak self] in
            let snapshot = await Task.detached(priority: .userInitiated) {
                AgentCapabilitiesLoader.load(
                    agentKind: agentKind,
                    preset: preset,
                    workingDirectory: cwdURL,
                    repositoryRoot: repoRoot,
                    externalSessionID: externalSessionID
                )
            }.value
            guard !Task.isCancelled, let self else { return }
            self.promptOverlayView.setCapabilities(snapshot)
        }
    }

    private func submitPrompt(_ rawText: String, sendEnter: Bool) {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let leafID = promptOverlayLeafID ?? activeLeafID,
              let host = leafHosts[leafID]
        else { return }

        promptState.recordSubmission(trimmed, for: leafID)
        promptOverlayView.setDraftText("")
        promptOverlayView.setAttachments([])
        isPromptOverlayOpen = false
        promptOverlayLeafID = nil
        promptPanelController.dismiss(restoreParentKey: true)
        updatePromptFABVisibility()

        _ = host.terminalView.acquireProgrammaticFocus()
        let pasted = host.terminalView.paste(text: trimmed)

        pendingEnterTask?.cancel()
        pendingEnterTask = nil
        if sendEnter && pasted {
            pendingEnterTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(40))
                guard !Task.isCancelled,
                      let self,
                      let targetHost = self.leafHosts[leafID]
                else { return }
                _ = targetHost.terminalView.sendKey(.enter)
            }
        }
    }

    private func updatePromptFABVisibility() {
        promptFABView.isHidden = !(showPromptButton && currentPromptContext != nil)
        promptFABView.isOpen = isPromptOverlayOpen
    }

    private func updatePromptOverlaySizing() {
        guard isPromptOverlayOpen, bounds.width >= 1, bounds.height >= 1 else { return }
        let sizing = PromptOverlaySizing(
            containerWidth: Double(bounds.width),
            containerHeight: Double(bounds.height)
        )
        promptPanelController.reposition(relativeTo: self, sizing: sizing)
    }

    private func rebuildSplitHierarchy(for splitRoot: TerminalSplitNode) {
        let existingResponderLeafID: UUID? = {
            guard let responder = window?.firstResponder as? PhasmTerminalSurfaceView else { return nil }
            return leafHosts.values.first { $0.terminalView === responder }?.leafID
        }()

        for view in splitContainerView.subviews {
            view.removeFromSuperview()
        }

        let rootView = buildSplitView(from: splitRoot)
        rootView.translatesAutoresizingMaskIntoConstraints = false
        splitContainerView.addSubview(rootView)
        NSLayoutConstraint.activate([
            rootView.topAnchor.constraint(equalTo: splitContainerView.topAnchor),
            rootView.leadingAnchor.constraint(equalTo: splitContainerView.leadingAnchor),
            rootView.trailingAnchor.constraint(equalTo: splitContainerView.trailingAnchor),
            rootView.bottomAnchor.constraint(equalTo: splitContainerView.bottomAnchor),
        ])

        renderedSplitRoot = splitRoot

        if pendingFocusLeafID == nil,
           let restoreID = existingResponderLeafID,
           let host = leafHosts[restoreID] {
            DispatchQueue.main.async {
                _ = host.terminalView.acquireProgrammaticFocus()
            }
        }
    }

    private func buildSplitView(from node: TerminalSplitNode) -> NSView {
        switch node {
        case .leaf(let sessionID):
            return leafHosts[sessionID]?.containerView ?? NSView()

        case .split(let axis, let ratio, let first, let second):
            let splitView = TerminalSplitView(axis: axis, initialRatio: ratio)
            splitView.addArrangedSubview(buildSplitView(from: first))
            splitView.addArrangedSubview(buildSplitView(from: second))
            return splitView
        }
    }

    private func handleTitleChanged(from host: TerminalLeafHost, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        host.title = trimmed
        let currentActive = activeLeafID
        if currentActive == nil || currentActive == host.leafID {
            onTitleChanged?(host.tabID, trimmed)
        }
    }

    private func handleDirectoryChanged(from host: TerminalLeafHost, url: URL) {
        host.workingDirectory = url
        let currentActive = activeLeafID
        if currentActive == nil || currentActive == host.leafID {
            onDirectoryChanged?(host.tabID, url)
        }
    }

    private func handleBell(from host: TerminalLeafHost) {
        let isFocusedLeaf = (window?.firstResponder === host.terminalView) && isActiveSurface
        if !isFocusedLeaf {
            onBell?(host.tabID)
        }
    }

    private func handleFocusChanged(from host: TerminalLeafHost, focused: Bool) {
        guard focused else { return }
        if isPromptOverlayOpen, promptOverlayLeafID != host.leafID {
            cancelPromptOverlayTasks()
            if let previousLeafID = promptOverlayLeafID {
                promptState.setDraft(promptOverlayView.currentText, for: previousLeafID)
                promptState.setAttachments(promptOverlayView.currentAttachments, for: previousLeafID)
            }
            promptOverlayView.dismissTransientPopovers()
            promptOverlayLeafID = host.leafID
            if let context = currentPromptContext {
                promptOverlayView.update(
                    context: context,
                    history: promptState.history(for: host.leafID)
                )
            }
            promptOverlayView.setDraftText(promptState.draft(for: host.leafID))
            promptOverlayView.setAttachments(promptState.attachments(for: host.leafID))
            if promptOverlayView.activeTab == .compose {
                loadActiveThread()
            } else if promptOverlayView.activeTab == .sessions,
                      promptOverlayView.selectedDetailSession == nil
            {
                loadSessions(includeAllProjects: promptOverlayView.includeAllProjects)
            }
        }
        activeLeafIDValue = host.leafID
        let leaves = renderedSplitRoot?.leafSessionIDs ?? []
        let isMultiPane = leaves.count > 1
        for leafID in leaves {
            leafHosts[leafID]?.containerView.updateFocusBorder(
                enabled: isMultiPane,
                focused: isMultiPane && leafID == host.leafID
            )
        }
        onLeafFocused?(host.tabID, host.leafID)
        if let title = host.title {
            onTitleChanged?(host.tabID, title)
        }
        onDirectoryChanged?(host.tabID, host.workingDirectory)
    }

    private static func resolvedExistingDirectory(_ candidate: URL, fallback: URL?) -> URL {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        let normalized = candidate.standardizedFileURL
        if fm.fileExists(atPath: normalized.path, isDirectory: &isDir), isDir.boolValue {
            return normalized
        }
        if let fallback {
            let normalizedFallback = fallback.standardizedFileURL
            if fm.fileExists(atPath: normalizedFallback.path, isDirectory: &isDir), isDir.boolValue {
                return normalizedFallback
            }
        }
        return fm.homeDirectoryForCurrentUser.standardizedFileURL
    }

    private static func loginShellCommand(for rawCommand: String) -> String? {
        let trimmed = rawCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let script = "\(trimmed); if [ -n \"$PHASM_CLI\" ] && [ -x \"$PHASM_CLI\" ]; then \"$PHASM_CLI\" event session_exit >/dev/null 2>&1; elif command -v phasm >/dev/null 2>&1; then phasm event session_exit >/dev/null 2>&1; fi; exec zsh -il"
        let escaped = script.replacingOccurrences(of: "'", with: "'\\''")
        return "/bin/zsh -ilc '\(escaped)'"
    }
}

@MainActor
private final class TerminalLeafHost:
    TerminalSurfaceTitleDelegate,
    TerminalSurfacePwdDelegate,
    TerminalSurfaceBellDelegate,
    TerminalSurfaceFocusDelegate,
    TerminalSurfaceCloseDelegate,
    TerminalSurfaceOpenURLDelegate,
    TerminalSurfaceCommandFinishedDelegate,
    TerminalSurfaceProgressReportDelegate,
    TerminalSurfaceProgramStatusDelegate,
    TerminalSurfaceLifecycleDelegate,
    TerminalSurfaceGridResizeDelegate
{
    let leafID: UUID
    let tabID: UUID
    var workingDirectory: URL
    var repositoryRoot: URL?
    var title: String?
    let containerView: TerminalPaneContainerView
    let terminalView: PhasmTerminalSurfaceView

    var onTitleChanged: ((TerminalLeafHost, String) -> Void)?
    var onDirectoryChanged: ((TerminalLeafHost, URL) -> Void)?
    var onBell: ((TerminalLeafHost) -> Void)?
    var onCommandFinished: ((TerminalLeafHost, Int?, UInt64) -> Void)?
    var onProgressChanged: ((TerminalLeafHost, TerminalActivityState) -> Void)?
    var onProgramStatusReported: ((TerminalLeafHost, ProgramStatusReport) -> Void)?
    var onFocusChanged: ((TerminalLeafHost, Bool) -> Void)?
    var onCloseRequested: ((TerminalLeafHost, Bool) -> Void)?
    var onOpenFileLink: ((URL, Int?, Int?) -> Void)?

    private var handledOpenURLInClick = false

    init(
        leafID: UUID,
        tabID: UUID,
        controller: TerminalController,
        workingDirectory: URL,
        command: String?,
        envVars: [String: String] = [:],
        context: TerminalSurfaceContext
    ) {
        self.leafID = leafID
        self.tabID = tabID
        self.workingDirectory = workingDirectory.standardizedFileURL

        let terminalView = PhasmTerminalSurfaceView(frame: .zero)
        terminalView.translatesAutoresizingMaskIntoConstraints = false
        terminalView.controller = controller
        terminalView.configuration = TerminalSurfaceOptions(
            workingDirectory: workingDirectory.standardizedFileURL.path,
            envVars: envVars,
            command: command,
            waitAfterCommand: command == nil ? nil : false,
            context: context
        )
        self.terminalView = terminalView
        self.containerView = TerminalPaneContainerView(terminalView: terminalView, controller: controller)
        terminalView.onPrepareCmdClick = { [weak self] in
            self?.handledOpenURLInClick = false
        }
        terminalView.consumeHandledOpenURL = { [weak self] in
            guard let self else { return false }
            let handled = self.handledOpenURLInClick
            self.handledOpenURLInClick = false
            return handled
        }
        terminalView.onDetectedExternalURL = { url in
            NSWorkspace.shared.open(url)
        }
        terminalView.onDetectedFileLink = { [weak self] link in
            guard let self, let resolved = self.resolveExistingLink(link) else { return false }
            self.onOpenFileLink?(resolved, link.line, link.column)
            return true
        }
        terminalView.delegate = self
    }

    func terminalDidChangeTitle(_ title: String) {
        onTitleChanged?(self, title)
    }

    func terminalDidChangeWorkingDirectory(_ path: String) {
        let resolved: URL
        if path.hasPrefix("file://"), let parsed = URL(string: path), parsed.isFileURL {
            resolved = parsed.standardizedFileURL
        } else {
            resolved = URL(fileURLWithPath: path).standardizedFileURL
        }
        onDirectoryChanged?(self, resolved)
    }

    func terminalDidRingBell() {
        onBell?(self)
    }

    func terminalDidFinishCommand(exitCode: Int?, durationNanos: UInt64) {
        onCommandFinished?(self, exitCode, durationNanos)
    }

    func terminalDidReportProgress(state: TerminalProgressState, percent: Int?) {
        switch state {
        case .set, .indeterminate:
            onProgressChanged?(self, .running)
        case .remove, .error, .pause:
            onProgressChanged?(self, .idle)
        }
    }

    func terminalDidReportProgramStatus(_ report: TerminalProgramStatusReport) {
        let state: ProgramStatusState
        switch report.state {
        case .idle: state = .idle
        case .working: state = .working
        case .done: state = .done
        case .blocked: state = .blocked
        case .error: state = .error
        case .clear: state = .clear
        }
        let blockKind: AgentBlockKind? = report.blockKind.map { kind in
            switch kind {
            case .permission: return .permission
            case .question: return .question
            case .auth: return .auth
            }
        }
        onProgramStatusReported?(
            self,
            ProgramStatusReport(
                state: state,
                id: report.id,
                blockKind: blockKind,
                progress: report.progress,
                app: report.app,
                title: report.title,
                message: report.message
            )
        )
    }

    func terminalDidChangeFocus(_ focused: Bool) {
        onFocusChanged?(self, focused)
    }

    func terminalDidClose(processAlive: Bool) {
        onCloseRequested?(self, processAlive)
    }

    func terminalDidAttachSurface(_ surface: TerminalSurface) {
        terminalView.attachedSurface = surface
    }

    func terminalDidDetachSurface() {
        terminalView.attachedSurface = nil
    }

    func terminalDidResize(_ size: TerminalGridMetrics) {
        terminalView.gridMetrics = size
    }

    func terminalDidRequestOpenURL(_ url: String, kind _: TerminalOpenURLKind) {
        handledOpenURLInClick = true

        if let parsed = TerminalLinkDetector.parseFileURL(url) {
            let fileURL = URL(fileURLWithPath: parsed.path).standardizedFileURL
            if FileManager.default.fileExists(atPath: fileURL.path) {
                onOpenFileLink?(fileURL, parsed.line, parsed.column)
                return
            }
        }

        if let externalURL = TerminalLinkDetector.parseExternalURL(url) {
            NSWorkspace.shared.open(externalURL)
            return
        }

        if let link = TerminalLinkDetector.detectLinks(in: url).first,
           let resolved = resolveExistingLink(link) {
            onOpenFileLink?(resolved, link.line, link.column)
            return
        }

        let bareLink = TerminalFileLink(path: url, range: url.startIndex..<url.endIndex)
        if let resolved = resolveExistingLink(bareLink) {
            onOpenFileLink?(resolved, nil, nil)
        }
    }

    private func resolveExistingLink(_ link: TerminalFileLink) -> URL? {
        let candidates = link.resolvedCandidates(
            workingDirectory: workingDirectory,
            repositoryRoot: repositoryRoot
        )
        return candidates.first {
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: $0.path, isDirectory: &isDir) && !isDir.boolValue
        }
    }
}

@MainActor
final class PhasmTerminalSurfaceView: AppTerminalView {
    var attachedSurface: TerminalSurface?
    var gridMetrics: TerminalGridMetrics?
    var onPrepareCmdClick: (() -> Void)?
    var consumeHandledOpenURL: (() -> Bool)?
    var onDetectedExternalURL: ((URL) -> Bool)?
    var onDetectedFileLink: ((TerminalFileLink) -> Bool)?
    private var suppressNextMouseUp = false

    override func mouseDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard mods == .command else {
            suppressNextMouseUp = false
            super.mouseDown(with: event)
            return
        }

        onPrepareCmdClick?()
        super.mouseDown(with: event)

        if consumeHandledOpenURL?() == true {
            releaseCmdClickState()
            return
        }

        if detectAndOpenPlainTextLink(with: event) {
            releaseCmdClickState()
        }
    }

    override func mouseUp(with event: NSEvent) {
        if suppressNextMouseUp {
            suppressNextMouseUp = false
            return
        }
        super.mouseUp(with: event)
    }

    private func detectAndOpenPlainTextLink(with event: NSEvent) -> Bool {
        guard let surface = attachedSurface else { return false }
        guard bounds.width > 1, bounds.height > 1 else { return false }

        let viewPoint = convert(event.locationInWindow, from: nil)
        let x = Double(viewPoint.x)
        let y = Double(bounds.height - viewPoint.y)

        surface.sendMousePos(x: x, y: y, modifiers: TerminalInputModifiers(from: event.modifierFlags))

        let row: UInt32
        let column: UInt32
        if let cell = surface.viewportCellAtCursor() {
            row = cell.row
            column = cell.column
        } else if let metrics = surface.gridMetrics() ?? gridMetrics,
                  metrics.columns > 0,
                  metrics.rows > 0 {
            let rawRow: Int
            let rawColumn: Int
            if metrics.cellWidthPixels > 0 && metrics.cellHeightPixels > 0 {
                let scale = Double(window?.backingScaleFactor ?? 1.0)
                let gridWidth = Double(metrics.columns) * Double(metrics.cellWidthPixels)
                let gridHeight = Double(metrics.rows) * Double(metrics.cellHeightPixels)
                let padX = max(0, (Double(metrics.widthPixels) - gridWidth) / 2.0)
                let padY = max(0, (Double(metrics.heightPixels) - gridHeight) / 2.0)
                rawColumn = Int((x * scale - padX) / Double(metrics.cellWidthPixels))
                rawRow = Int((y * scale - padY) / Double(metrics.cellHeightPixels))
            } else {
                rawColumn = Int((x / Double(bounds.width)) * Double(metrics.columns))
                rawRow = Int((y / Double(bounds.height)) * Double(metrics.rows))
            }
            row = UInt32(max(0, min(Int(metrics.rows) - 1, rawRow)))
            column = UInt32(max(0, min(Int(metrics.columns) - 1, rawColumn)))
        } else {
            return false
        }

        guard var line = surface.readViewportRow(row), !line.isEmpty else { return false }
        while line.last?.isNewline == true {
            line.removeLast()
        }
        guard !line.isEmpty else { return false }

        if let externalURL = TerminalLinkDetector.detectExternalURL(in: line, atColumn: Int(column)) {
            return onDetectedExternalURL?(externalURL) ?? false
        }

        if let link = TerminalLinkDetector.detectLink(in: line, aroundColumn: Int(column))
            ?? TerminalLinkDetector.detectBarePath(in: line, atColumn: Int(column)) {
            return onDetectedFileLink?(link) ?? false
        }
        return false
    }

    private func releaseCmdClickState() {
        suppressNextMouseUp = true
        guard let surface = attachedSurface else { return }
        _ = surface.sendMouseButton(
            state: .init(rawValue: 0),
            button: .init(rawValue: 1),
            modifiers: []
        )
        surface.sendMousePos(x: -1, y: -1, modifiers: [])
    }

    override func keyDown(with event: NSEvent) {
        if shouldYieldToMainMenu(event) {
            nextResponder?.keyDown(with: event)
            return
        }
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown {
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            let lowerKey = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if mods == .command && (lowerKey == "q" || event.keyCode == 12) {
                NSApp.terminate(nil)
                return true
            }
        }
        if shouldYieldToMainMenu(event) {
            return false
        }
        return super.performKeyEquivalent(with: event)
    }

    private func shouldYieldToMainMenu(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let rawKey = event.charactersIgnoringModifiers ?? ""
        let lowerKey = rawKey.lowercased()
        let f12Key = String(UnicodeScalar(NSF12FunctionKey)!)

        if mods == .option && (rawKey == f12Key || event.keyCode == 111) {
            return true
        }

        guard mods.contains(.command), !mods.contains(.control), !mods.contains(.option) else {
            return false
        }

        if mods == .command {
            let keys: Set<String> = ["t", "d", "w", "k", "j", "o", "e", "s", "n", "\\", "1", "2", "9", "q", "h", "m", "c", "v", "x", "a", "z", ",", "[", "]"]
            let keyCodes: Set<UInt16> = [17, 2, 13, 40, 38, 31, 14, 1, 45, 42, 18, 19, 25, 12, 4, 46, 8, 9, 7, 0, 6, 43, 33, 30]
            return keys.contains(lowerKey) || keyCodes.contains(event.keyCode)
        }
        if mods == [.command, .shift] {
            let keys: Set<String> = ["d", "o", "e", "f", "n", "p", "\\", "z"]
            let keyCodes: Set<UInt16> = [2, 31, 14, 3, 45, 35, 42, 6]
            return keys.contains(lowerKey) || keyCodes.contains(event.keyCode) || rawKey == f12Key || event.keyCode == 111
        }
        return false
    }
}

@MainActor
private final class TerminalPaneContainerView: NSView {
    private let controller: TerminalController
    private var focusEnabled = false
    private var isFocused = false

    init(terminalView: NSView, controller: TerminalController) {
        self.controller = controller
        super.init(frame: .zero)
        wantsLayer = true
        applyAppearance()

        addSubview(terminalView)
        NSLayoutConstraint.activate([
            terminalView.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            terminalView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            terminalView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            terminalView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func updateFocusBorder(enabled: Bool, focused: Bool) {
        focusEnabled = enabled
        isFocused = focused
        applyAppearance()
    }

    private func applyAppearance() {
        layer?.backgroundColor = Self.nsColor(from: controller.backgroundColor).resolvedCGColor(in: self)
        guard focusEnabled else {
            layer?.borderWidth = 0
            layer?.borderColor = nil
            return
        }
        layer?.borderWidth = 1
        let border = isFocused ? PhasmColors.focusBorder : PhasmColors.hairline
        layer?.borderColor = border.resolvedCGColor(in: self)
    }

    private static func nsColor(from color: TerminalColor) -> NSColor {
        NSColor(
            srgbRed: CGFloat(color.red) / 255.0,
            green: CGFloat(color.green) / 255.0,
            blue: CGFloat(color.blue) / 255.0,
            alpha: 1
        )
    }
}

extension TerminalPaneContainerView: PhasmThemeRefreshable {
    func refreshTheme() {
        applyAppearance()
    }
}

@MainActor
private final class TerminalSplitView: PhasmSplitView {
    private let initialRatio: CGFloat
    private var didApplyInitialRatio = false

    init(axis: TerminalSplitAxis, initialRatio: Double) {
        self.initialRatio = CGFloat(min(max(initialRatio, 0.1), 0.9))
        super.init(frame: .zero)
        isVertical = (axis == .vertical)
        dividerStyle = .thin
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        guard !didApplyInitialRatio, arrangedSubviews.count == 2 else { return }
        let total = isVertical ? bounds.width : bounds.height
        guard total > 40 else { return }
        didApplyInitialRatio = true
        setPosition(total * initialRatio, ofDividerAt: 0)
    }
}
