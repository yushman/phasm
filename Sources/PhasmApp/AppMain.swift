import AppKit
import PhasmCore
import os

@main
@MainActor
final class PhasmAppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, NSMenuDelegate {
    private static let updaterLogger = Logger(subsystem: "dev.phasm.app", category: "Updater")

    static let isDevMode: Bool = {
        if CommandLine.arguments.contains("--dev") {
            return true
        }
        if let env = ProcessInfo.processInfo.environment["PHASM_DEV"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
           env == "1" || env == "true" {
            return true
        }
        return Bundle.main.bundleIdentifier?.hasSuffix(".dev") == true
    }()

    private let projectStore: PhasmProjectStore = {
        guard PhasmAppDelegate.isDevMode else {
            return PhasmProjectStore()
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return PhasmProjectStore(baseDirectory: appSupport.appendingPathComponent("Phasm-Dev", isDirectory: true))
    }()
    private var windowControllers: [MainWindowController] = []
    private weak var lastActiveWindowController: MainWindowController?
    private var pendingOpenURLs: [URL] = []
    private var hasFinishedLaunching = false
    private var isTerminating = false
    private var hasSavedSessionForTermination = false
    private var pendingSessionSaveWorkItem: DispatchWorkItem?
    private var themeMenu: NSMenu?
    private var newWindowMenu: NSMenu?
    private var scratchFilesMenu: NSMenu?

    private var globalConfig: PhasmConfig = PhasmConfigLoader.load()
    private let configWriteQueue = DispatchQueue(label: "dev.phasm.config-writer", qos: .userInitiated)
    private var controlServer: ControlSocketServer?
    private let notificationManager = AgentNotificationManager()
    private var onboardingController: OnboardingSheetController?
    private var keymapsController: KeymapsWindowController?
    private var cookbookController: CookbookWindowController?
    private lazy var cookbookIndex: CookbookIndex = CookbookResourceLocator.loadBundledIndex()
    private var settingsController: SettingsWindowController?
    private var customThemeController: CustomThemeWindowController?
    private var gitConsoleEntries: [GitCommandLogEntry] = []
    private var gitConsoleController: GitConsoleWindowController?
    private let updateStateStore = AppUpdateStateStore()
    private var updateWindowController: UpdateWindowController?
    private var updateCheckTask: Task<Void, Never>?
    private var isRelaunchingForUpdate = false

    private var activeWindowController: MainWindowController? {
        if let key = NSApp.keyWindow?.windowController as? MainWindowController,
           windowControllers.contains(where: { $0 === key }) {
            return key
        }
        if let main = NSApp.mainWindow?.windowController as? MainWindowController,
           windowControllers.contains(where: { $0 === main }) {
            return main
        }
        if let last = lastActiveWindowController,
           windowControllers.contains(where: { $0 === last }) {
            return last
        }
        return windowControllers.first
    }

    static func main() {
        let app = NSApplication.shared
        let delegate = PhasmAppDelegate()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        globalConfig = PhasmConfigLoader.load()
        NSApp.mainMenu = makeMainMenu()
        notificationManager.onSelectTerminal = { [weak self] workspaceID, tabID in
            self?.focusTerminalFromNotification(workspaceID: workspaceID, tabID: tabID)
        }
        notificationManager.activateIfSupported()
        syncAgentControlServer()
        refreshInstalledHooksIfNeeded()

        if let saved = projectStore.loadMultiWindow(), !saved.windows.isEmpty {
            for snapshot in saved.windows {
                let project = projectStore.loadProject(id: snapshot.projectID)
                    ?? makeFreshProject(id: snapshot.projectID, initialDirectory: nil)
                let controller = makeWindowController(
                    windowID: snapshot.id,
                    project: project,
                    initialFrame: snapshot.frame,
                    cascadeFrom: nil
                )
                controller.showWindow(nil)
            }
            let targetActive = windowControllers.first { $0.windowID == saved.activeWindowID }
                ?? windowControllers.last
            lastActiveWindowController = targetActive
            targetActive?.window?.makeKeyAndOrderFront(nil)
        } else {
            let initialProject = defaultProjectForNewWindow()
            let controller = makeWindowController(
                windowID: UUID(),
                project: initialProject,
                initialFrame: nil,
                cascadeFrom: nil
            )
            controller.showWindow(nil)
            lastActiveWindowController = controller
            controller.window?.makeKeyAndOrderFront(nil)
        }

        hasFinishedLaunching = true
        syncAgentControlServer()
        applyAppTheme(currentTheme)

        let openURLs = Set(windowControllers.flatMap { $0.openFileURLs() })
        Task.detached(priority: .utility) {
            ScratchFileStore.pruneExpired(excludingOpenURLs: openURLs)
        }

        let launchURLs = pendingOpenURLs + parseCLIURLs()
        pendingOpenURLs.removeAll()
        if !launchURLs.isEmpty {
            ensureActiveWindowController().openDroppedURLs(launchURLs)
        }

        saveMultiWindowSession()
        NSApp.activate(ignoringOtherApps: true)

        if !OnboardingSheetController.hasCompletedOnboarding {
            DispatchQueue.main.async { [weak self] in
                self?.showOnboarding(nil)
            }
        }

        scheduleAutomaticUpdateCheckIfNeeded()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard !urls.isEmpty else { return }
        if hasFinishedLaunching {
            let controller = ensureActiveWindowController()
            controller.openDroppedURLs(urls)
            NSApp.activate(ignoringOtherApps: true)
            controller.window?.makeKeyAndOrderFront(nil)
        } else {
            pendingOpenURLs.append(contentsOf: urls)
        }
    }

    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        let url = URL(fileURLWithPath: filename).standardizedFileURL
        application(sender, open: [url])
        return true
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        let urls = filenames.map { URL(fileURLWithPath: $0).standardizedFileURL }
        application(sender, open: urls)
        sender.reply(toOpenOrPrint: .success)
    }

    private func parseCLIURLs() -> [URL] {
        let fileManager = FileManager.default
        let currentDirectoryURL = URL(fileURLWithPath: fileManager.currentDirectoryPath, isDirectory: true)
        return CommandLine.arguments.dropFirst().compactMap { argument in
            guard !argument.isEmpty, !argument.hasPrefix("-") else { return nil }
            let expanded = (argument as NSString).expandingTildeInPath
            let candidateURL = expanded.hasPrefix("/")
                ? URL(fileURLWithPath: expanded)
                : URL(fileURLWithPath: expanded, relativeTo: currentDirectoryURL)
            let standardized = candidateURL.standardizedFileURL
            guard fileManager.fileExists(atPath: standardized.path) else { return nil }
            return standardized
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag || windowControllers.isEmpty {
            if let existing = activeWindowController {
                existing.showWindow(nil)
                existing.window?.makeKeyAndOrderFront(nil)
            } else {
                _ = openWindow(for: defaultProjectForNewWindow())
            }
        } else {
            activeWindowController?.window?.makeKeyAndOrderFront(nil)
        }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !windowControllers.isEmpty else {
            return .terminateNow
        }

        func cancelTermination() -> NSApplication.TerminateReply {
            isRelaunchingForUpdate = false
            for controller in windowControllers {
                controller.hasConfirmedTermination = false
            }
            return .terminateCancel
        }

        if isRelaunchingForUpdate {
            for controller in windowControllers where controller.hasDirtyFiles {
                controller.window?.makeKeyAndOrderFront(nil)
                guard controller.confirmTermination(promptIfClean: false) else {
                    return cancelTermination()
                }
            }
        } else if windowControllers.count == 1 {
            guard windowControllers[0].confirmTermination(promptIfClean: true) else {
                return cancelTermination()
            }
        } else {
            var promptedAny = false
            for controller in windowControllers where controller.hasDirtyFiles {
                promptedAny = true
                controller.window?.makeKeyAndOrderFront(nil)
                guard controller.confirmTermination(promptIfClean: false) else {
                    return cancelTermination()
                }
            }
            if !promptedAny {
                let alert = NSAlert()
                alert.messageText = "Quit Phasm?"
                alert.informativeText = "Are you sure you want to quit Phasm? You have \(windowControllers.count) open windows."
                alert.addButton(withTitle: "Quit")
                alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
                alert.hideAppIcon()
                guard alert.runModal() == .alertFirstButtonReturn else {
                    return cancelTermination()
                }
            }
        }

        isTerminating = true
        for controller in windowControllers {
            controller.isTerminating = true
            controller.saveStateImmediately()
        }
        saveMultiWindowSession()
        projectStore.flushPendingWrites()
        configWriteQueue.sync {}
        hasSavedSessionForTermination = true
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        pendingSessionSaveWorkItem?.cancel()
        pendingSessionSaveWorkItem = nil

        if !hasSavedSessionForTermination && !windowControllers.isEmpty {
            for controller in windowControllers {
                controller.saveStateImmediately()
            }
            saveMultiWindowSession()
        }
        projectStore.flushPendingWrites()
        configWriteQueue.sync {}
        for controller in windowControllers {
            controller.shutdownServices()
        }
        controlServer?.stop()
        controlServer = nil
    }

    // MARK: - Window Management

    @discardableResult
    private func openWindow(for project: PhasmProject) -> MainWindowController {
        let anchorWindow = activeWindowController?.window
        let controller = makeWindowController(
            windowID: UUID(),
            project: project,
            initialFrame: nil,
            cascadeFrom: anchorWindow
        )
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        lastActiveWindowController = controller

        syncAgentControlServer()
        saveMultiWindowSession()
        return controller
    }

    private func ensureActiveWindowController() -> MainWindowController {
        if let existing = activeWindowController {
            return existing
        }
        return openWindow(for: defaultProjectForNewWindow())
    }

    private func defaultProjectForNewWindow() -> PhasmProject {
        projectStore.listProjects().first
            ?? makeFreshProject(initialDirectory: FileManager.default.homeDirectoryForCurrentUser)
    }

    private func makeFreshProject(
        id: UUID = UUID(),
        initialDirectory: URL?
    ) -> PhasmProject {
        let defaultRatios: [SidebarSection: Double] = [
            .workspaces: 0.45,
            .git: 0.55,
        ]
        let initialState: AppWorkspaceState
        let projectName: String
        if let directory = initialDirectory?.standardizedFileURL {
            let folderName = directory.lastPathComponent
            projectName = folderName.isEmpty ? "Phasm" : folderName
            let initialWorkspace = WorkspaceContext(rootURL: directory)
            initialState = AppWorkspaceState(
                workspaces: [initialWorkspace],
                activeWorkspaceID: initialWorkspace.id,
                isSidebarVisible: true,
                focusedSection: .workspaces,
                sidebarWidth: globalConfig.leftSidebarWidth
            )
        } else {
            let existingCount = projectStore.listProjects().count
            projectName = "Project \(existingCount + 1)"
            initialState = AppWorkspaceState(
                workspaces: [],
                activeWorkspaceID: nil,
                isSidebarVisible: true,
                focusedSection: .workspaces,
                sidebarWidth: globalConfig.leftSidebarWidth
            )
        }
        let created = PhasmProject.snapshot(
            id: id,
            name: projectName,
            appState: initialState,
            sectionHeightRatios: defaultRatios
        )
        projectStore.saveProjectAsync(created)
        for controller in windowControllers {
            controller.invalidateProjectsCache()
        }
        return created
    }

    private func makeWindowController(
        windowID: UUID,
        project: PhasmProject,
        initialFrame: WindowFrame?,
        cascadeFrom: NSWindow?
    ) -> MainWindowController {
        let controller = MainWindowController(
            windowID: windowID,
            projectStore: projectStore,
            initialProject: project,
            initialFrame: initialFrame,
            cascadeFrom: cascadeFrom,
            globalConfig: globalConfig,
            controlSocketPathProvider: { [weak self] in
                self?.startAgentControlServerIfNeeded()
                return self?.controlServer?.socketURL.path
            },
            onGitCommandExecuted: { [weak self] entry in
                Task { @MainActor [weak self] in
                    self?.recordGitCommandLog(entry)
                }
            }
        )
        controller.onDidBecomeKey = { [weak self] win in
            self?.lastActiveWindowController = win
            self?.refreshSettingsWindow()
        }
        controller.onWillClose = { [weak self] win in
            self?.handleWindowWillClose(win)
        }
        controller.onDidChangeFrame = { [weak self] in
            self?.scheduleMultiWindowSessionSave()
        }
        controller.onProjectIdentityChanged = { [weak self] in
            self?.saveMultiWindowSession()
        }
        controller.onProjectsListChanged = { [weak self] in
            guard let self else { return }
            for controller in self.windowControllers {
                controller.invalidateProjectsCache()
            }
        }
        controller.onAgentControlConfigChanged = { [weak self] in
            self?.syncAgentControlServer()
            self?.refreshSettingsWindow()
        }
        controller.onRequestNewWindow = { [weak self] in
            self?.newWindow(nil)
        }
        controller.onRequestShowSettings = { [weak self] in
            self?.showSettings(nil)
        }
        controller.onOpenGitConsole = { [weak self] in
            self?.showGitConsole(nil)
        }
        controller.onOpenCookbook = { [weak self] pageID, anchor in
            self?.openCookbook(pageID: pageID, anchor: anchor)
        }
        controller.cookbookIndexProvider = { [weak self] in
            self?.cookbookIndex ?? .empty
        }
        controller.onRequestSelectTheme = { [weak self] theme in
            self?.selectTheme(theme)
        }
        controller.onRequestApplyTheme = { [weak self] theme in
            self?.applyAppTheme(theme)
        }
        controller.onRequestSetPinImportantNotifications = { [weak self] pinned in
            self?.setPinImportantNotifications(pinned)
        }
        controller.onPostNotification = { [weak self] title, body, workspaceID, tabID in
            self?.notificationManager.post(
                title: title,
                body: body,
                workspaceID: workspaceID,
                tabID: tabID
            )
        }
        windowControllers.append(controller)
        return controller
    }

    private func handleWindowWillClose(_ controller: MainWindowController) {
        if !isTerminating && windowControllers.count == 1 {
            // Preserve the last manually closed window so relaunch restores it.
            saveMultiWindowSession()
        }

        windowControllers.removeAll { $0 === controller }
        if lastActiveWindowController === controller {
            lastActiveWindowController = windowControllers.first
        }

        if !isTerminating {
            if !windowControllers.isEmpty {
                saveMultiWindowSession()
            }
            syncAgentControlServer()
            refreshSettingsWindow()
        }
    }

    private func scheduleMultiWindowSessionSave() {
        guard hasFinishedLaunching, !isTerminating else { return }
        pendingSessionSaveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.saveMultiWindowSession()
        }
        pendingSessionSaveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: item)
    }

    private func saveMultiWindowSession() {
        pendingSessionSaveWorkItem?.cancel()
        pendingSessionSaveWorkItem = nil

        let snapshots = windowControllers.map { controller in
            WindowSnapshot(
                id: controller.windowID,
                projectID: controller.projectID,
                frame: controller.currentWindowFrame
            )
        }
        let state = MultiWindowState(
            windows: snapshots,
            activeWindowID: activeWindowController?.windowID
        )
        projectStore.saveMultiWindowAsync(state)
    }

    // MARK: - App-level Agent Control & Notifications

    private var isAgentControlEnabled: Bool {
        globalConfig.enableAgentControl || windowControllers.contains(where: \.isAgentControlEnabled)
    }

    private func startAgentControlServerIfNeeded() {
        notificationManager.activateIfSupported()

        guard controlServer == nil else { return }
        let socketURL: URL
        let symlinkURL: URL?
        if Self.isDevMode {
            let devCacheDir = ControlSocketPath.devCacheDirectory
            socketURL = ControlSocketPath.socketURL(directory: devCacheDir)
            symlinkURL = ControlSocketPath.symlinkURL(directory: devCacheDir)
        } else {
            socketURL = ControlSocketPath.socketURL()
            symlinkURL = ControlSocketPath.symlinkURL()
        }
        let server = ControlSocketServer(socketURL: socketURL, symlinkURL: symlinkURL) { [weak self] request in
            await MainActor.run {
                guard let self else {
                    return ControlResponse.failure("app shutting down")
                }
                return self.handleControlRequest(request)
            }
        }
        do {
            try server.start()
            controlServer = server
        } catch {
            controlServer = nil
        }
    }

    private func syncAgentControlServer() {
        guard isAgentControlEnabled else {
            controlServer?.stop()
            controlServer = nil
            return
        }
        startAgentControlServerIfNeeded()
    }

    private func focusTerminalFromNotification(workspaceID: UUID, tabID: UUID) {
        if let owner = windowControllers.first(where: { $0.containsWorkspace(id: workspaceID) }) {
            owner.focusTerminalWork(workspaceID: workspaceID, tabID: tabID)
            owner.window?.makeKeyAndOrderFront(nil)
            return
        }
        activeWindowController?.focusTerminalWork(workspaceID: workspaceID, tabID: tabID)
        activeWindowController?.window?.makeKeyAndOrderFront(nil)
    }

    private func handleControlRequest(_ request: ControlRequest) -> ControlResponse {
        switch request {
        case .event(let event):
            if let sessionID = event.sessionID {
                if let owner = windowControllers.first(where: { $0.containsTerminalSession(id: sessionID) }),
                   owner.handleControlEvent(event) {
                    return .success
                }
                return .failure("unknown session_id")
            }
            if event.cwd != nil {
                var ordered: [MainWindowController] = []
                if let active = activeWindowController {
                    ordered.append(active)
                }
                for controller in windowControllers where !ordered.contains(where: { $0 === controller }) {
                    ordered.append(controller)
                }
                for controller in ordered where controller.handleControlEvent(event) {
                    return .success
                }
            }
            return .failure("unknown session_id")

        case .open(let path, let line, let column, let sessionID):
            let fileURL = URL(fileURLWithPath: path).standardizedFileURL
            let target = resolveControlTargetWindow(sessionID: sessionID, fileURL: fileURL)
                ?? ensureActiveWindowController()
            return target.handleControlOpen(path: path, line: line, column: column, sessionID: sessionID)

        case .diff(let path, let sessionID):
            let fileURL = URL(fileURLWithPath: path).standardizedFileURL
            let target = resolveControlTargetWindow(sessionID: sessionID, fileURL: fileURL)
                ?? ensureActiveWindowController()
            return target.handleControlDiff(path: path, sessionID: sessionID)

        case .notify(let sessionID, let title, let body):
            var workspaceID: UUID?
            var tabID: UUID?
            if let sessionID {
                for controller in windowControllers {
                    if let match = controller.terminalLocation(forSessionID: sessionID) {
                        workspaceID = match.workspaceID
                        tabID = match.tabID
                        break
                    }
                }
            }
            notificationManager.post(
                title: title,
                body: body,
                workspaceID: workspaceID,
                tabID: tabID
            )
            return .success
        }
    }

    private func resolveControlTargetWindow(sessionID: UUID?, fileURL: URL) -> MainWindowController? {
        if let sessionID,
           let owner = windowControllers.first(where: { $0.containsTerminalSession(id: sessionID) }) {
            return owner
        }
        if let active = activeWindowController, active.containsWorkspace(containingFileURL: fileURL) {
            return active
        }
        if let owner = windowControllers.first(where: { $0.containsWorkspace(containingFileURL: fileURL) }) {
            return owner
        }
        return activeWindowController
    }

    // MARK: - App-level Settings, Keymaps, Onboarding, Themes & Hooks

    private var currentTheme: PhasmTheme {
        activeWindowController?.currentTheme ?? globalConfig.theme
    }

    private var availableThemePalettes: [PhasmColorPalette] {
        activeWindowController?.availableThemePalettes ?? globalConfig.availableThemes()
    }

    private func makeSettingsState() -> SettingsWindowController.State {
        SettingsWindowController.State(
            editableSettings: PhasmConfigWriter.EditableSettings(config: globalConfig),
            availablePalettes: availableThemePalettes,
            agents: globalConfig.agents,
            favoriteAgentID: globalConfig.favoriteAgent,
            pluginHookAgents: activeWindowController?.pluginAgentsWithHooks()
                ?? globalConfig.agents.filter { $0.installHooksCommand != nil || $0.uninstallHooksCommand != nil },
            isAgentControlEffective: isAgentControlEnabled,
            activeProjectConfigURL: activeWindowController?.activeProjectConfigURL
        )
    }

    private func refreshSettingsWindow() {
        settingsController?.update(state: makeSettingsState())
    }

    private func applyGlobalSettingsUpdate(_ editable: PhasmConfigWriter.EditableSettings) {
        let clampedTabLimit = max(0, min(editable.tabLimit, 100))
        globalConfig.theme = editable.theme
        globalConfig.editorFontName = editable.editorFontName
        globalConfig.editorFontSize = editable.editorFontSize
        globalConfig.terminalFontName = editable.terminalFontName
        globalConfig.terminalFontSize = editable.terminalFontSize
        globalConfig.tabWidth = editable.tabWidth
        globalConfig.tabLimit = clampedTabLimit
        globalConfig.formatOnSave = editable.formatOnSave
        globalConfig.enableAgentControl = editable.enableAgentControl
        globalConfig.pinImportantNotifications = editable.pinImportantNotifications
        globalConfig.showPromptButton = editable.showPromptButton
        globalConfig.restoreTerminals = editable.restoreTerminals
        globalConfig.checkForUpdatesAutomatically = editable.checkForUpdatesAutomatically
        globalConfig.gitStagingMode = editable.gitStagingMode
        globalConfig.favoriteAgent = editable.favoriteAgent

        for controller in windowControllers {
            controller.applyBroadcastSettingsUpdate(editable)
        }

        syncAgentControlServer()
        applyAppTheme(editable.theme)
        refreshSettingsWindow()

        configWriteQueue.async { [weak self] in
            do {
                try PhasmConfigWriter.updateGlobalSettings(editable)
            } catch {
                Task { @MainActor [weak self] in
                    self?.showAppErrorAlert(error)
                }
            }
        }
    }

    private func setPinImportantNotifications(_ pinned: Bool) {
        guard globalConfig.pinImportantNotifications != pinned else { return }
        var editable = PhasmConfigWriter.EditableSettings(config: globalConfig)
        editable.pinImportantNotifications = pinned
        applyGlobalSettingsUpdate(editable)
    }

    private func applyGlobalAgentsUpdate(_ agents: [AgentPreset]) {
        globalConfig.agents = agents
        refreshSettingsWindow()

        configWriteQueue.async { [weak self] in
            do {
                try PhasmConfigWriter.updateGlobalAgents(agents)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    for controller in self.windowControllers {
                        controller.applyBroadcastAgentsUpdate(agents)
                    }
                    self.refreshSettingsWindow()
                }
            } catch {
                Task { @MainActor [weak self] in
                    self?.showAppErrorAlert(error)
                }
            }
        }
    }

    private func applyGlobalFavoriteAgentUpdate(_ favoriteAgent: String?) {
        let normalized = favoriteAgent
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : $0 }
        globalConfig.favoriteAgent = normalized
        for controller in windowControllers {
            controller.applyBroadcastFavoriteAgentUpdate(normalized)
        }
        refreshSettingsWindow()

        configWriteQueue.async { [weak self] in
            do {
                try PhasmConfigWriter.updateGlobalFavoriteAgent(normalized)
            } catch {
                Task { @MainActor [weak self] in
                    self?.showAppErrorAlert(error)
                }
            }
        }
    }

    private func selectTheme(_ theme: PhasmTheme) {
        var editable = PhasmConfigWriter.EditableSettings(config: globalConfig)
        editable.theme = theme
        let updatedEditable = editable

        globalConfig.theme = theme
        for controller in windowControllers {
            controller.applyBroadcastTheme(theme)
        }
        applyAppTheme(theme)
        refreshSettingsWindow()

        configWriteQueue.async { [weak self] in
            do {
                try PhasmConfigWriter.updateGlobalSettings(updatedEditable)
            } catch {
                Task { @MainActor [weak self] in
                    self?.showAppErrorAlert(error)
                }
            }
        }
    }

    @discardableResult
    private func saveAndApplyCustomTheme(_ palette: PhasmColorPalette) -> Bool {
        configWriteQueue.async { [weak self] in
            do {
                try PhasmConfigWriter.saveCustomTheme(palette, selectAsActive: true)
                let reloadedGlobal = PhasmConfigLoader.load()
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.globalConfig = reloadedGlobal
                    let theme = PhasmTheme(rawValue: palette.id) ?? .preset(palette.id.lowercased())
                    for controller in self.windowControllers {
                        controller.applyBroadcastCustomTheme(palette, globalThemes: self.globalConfig.themes)
                    }
                    self.applyAppTheme(theme)
                    self.refreshSettingsWindow()
                }
            } catch {
                Task { @MainActor [weak self] in
                    self?.showAppErrorAlert(error)
                }
            }
        }
        return true
    }

    static func applyGlobalAppearance(
        theme: PhasmTheme,
        palette: PhasmColorPalette?,
        terminalFontName: String? = nil,
        terminalFontSize: Double? = nil
    ) {
        PhasmColors.activePalette = palette

        switch theme {
        case .system:
            NSApp.appearance = nil
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .ghostty, .preset:
            if let palette {
                NSApp.appearance = NSAppearance(named: palette.appearance == .dark ? .darkAqua : .aqua)
            } else {
                NSApp.appearance = nil
            }
        }

        TerminalControllerPool.shared.applyAppearance(
            theme: theme,
            palette: palette,
            terminalFontName: terminalFontName,
            terminalFontSize: terminalFontSize
        )
    }

    private func applyAppTheme(_ theme: PhasmTheme) {
        let config = activeWindowController?.currentConfig ?? globalConfig
        let palette = (activeWindowController?.resolvePalette(for: theme)) ?? globalConfig.resolvePalette(for: theme)
        Self.applyGlobalAppearance(
            theme: theme,
            palette: palette,
            terminalFontName: config.terminalFontName,
            terminalFontSize: config.terminalFontSize
        )
        for controller in windowControllers {
            controller.refreshWindowTheme(theme: theme, palette: palette)
        }
        onboardingController?.updateSelectedTheme(theme)
        keymapsController?.refreshTheme()
        cookbookController?.refreshTheme()
        settingsController?.refreshTheme()
        customThemeController?.refreshTheme()
        gitConsoleController?.refreshTheme()
        updateWindowController?.refreshTheme()
    }

    private func openGlobalConfigFile() {
        let defaults = globalConfig
        configWriteQueue.async { [weak self] in
            do {
                let url = try PhasmConfigWriter.ensureGlobalConfigFile(defaults: defaults)
                Task { @MainActor [weak self] in
                    self?.ensureActiveWindowController().openFileInMainWindow(url)
                }
            } catch {
                Task { @MainActor [weak self] in
                    self?.showAppErrorAlert(error)
                }
            }
        }
    }

    private func openProjectConfigFile() {
        activeWindowController?.openProjectConfigFile()
    }

    private func toggleClaudeCodeHooks() {
        guard isAgentControlEnabled else { return }
        do {
            if Self.areClaudeHooksInstalled() {
                try ClaudeHooksInstaller.uninstall()
                showAppAlert(
                    title: "Claude Code Hooks Uninstalled",
                    message: "Removed Phasm hooks from \(ClaudeHooksInstaller.defaultSettingsURL.path)."
                )
            } else {
                guard let phasmPath = Self.resolvePhasmCLIPath() else {
                    showAppAlert(
                        title: "Cannot Install Claude Code Hooks",
                        message: "Could not locate the phasm CLI binary next to the app executable.",
                        style: .warning
                    )
                    return
                }
                try ClaudeHooksInstaller.install(phasmExecutablePath: phasmPath)
                showAppAlert(
                    title: "Claude Code Hooks Installed",
                    message: "Added Phasm hooks to \(ClaudeHooksInstaller.defaultSettingsURL.path)."
                )
            }
        } catch {
            showAppErrorAlert(error)
        }
    }

    private func toggleAntigravityHooks() {
        guard isAgentControlEnabled else { return }
        do {
            if Self.areAntigravityHooksInstalled() {
                try AgyHooksInstaller.uninstall()
                showAppAlert(
                    title: "Antigravity Hooks Uninstalled",
                    message: "Removed Phasm hooks from \(AgyHooksInstaller.defaultHooksURL.path)."
                )
            } else {
                guard let phasmPath = Self.resolvePhasmCLIPath() else {
                    showAppAlert(
                        title: "Cannot Install Antigravity Hooks",
                        message: "Could not locate the phasm CLI binary next to the app executable.",
                        style: .warning
                    )
                    return
                }
                try AgyHooksInstaller.install(phasmExecutablePath: phasmPath)
                showAppAlert(
                    title: "Antigravity Hooks Installed",
                    message: "Added Phasm hooks to \(AgyHooksInstaller.defaultHooksURL.path)."
                )
            }
        } catch {
            showAppErrorAlert(error)
        }
    }

    private func toggleCodexHooks() {
        guard isAgentControlEnabled else { return }
        do {
            let hooksURL = CodexHooksInstaller.defaultHooksURL
            if Self.areCodexHooksInstalled(hooksURL: hooksURL) {
                try CodexHooksInstaller.uninstall(hooksURL: hooksURL)
                showAppAlert(
                    title: "Codex Hooks Uninstalled",
                    message: "Removed Phasm hooks from \(hooksURL.path)."
                )
            } else {
                guard let phasmPath = Self.resolvePhasmCLIPath() else {
                    showAppAlert(
                        title: "Cannot Install Codex Hooks",
                        message: "Could not locate the phasm CLI binary next to the app executable.",
                        style: .warning
                    )
                    return
                }
                try CodexHooksInstaller.install(hooksURL: hooksURL, phasmExecutablePath: phasmPath)
                showAppAlert(
                    title: "Codex Hooks Installed",
                    message: "Added Phasm hooks to \(hooksURL.path)."
                )
            }
        } catch {
            showAppErrorAlert(error)
        }
    }

    private func toggleOpenCodeHooks() {
        guard isAgentControlEnabled else { return }
        do {
            let pluginURL = OpenCodeHooksInstaller.defaultPluginURL
            if Self.areOpenCodeHooksInstalled(pluginURL: pluginURL) {
                try OpenCodeHooksInstaller.uninstall(pluginURL: pluginURL)
                showAppAlert(
                    title: "OpenCode Hooks Uninstalled",
                    message: "Removed Phasm plugin from \(pluginURL.path)."
                )
            } else {
                guard let phasmPath = Self.resolvePhasmCLIPath() else {
                    showAppAlert(
                        title: "Cannot Install OpenCode Hooks",
                        message: "Could not locate the phasm CLI binary next to the app executable.",
                        style: .warning
                    )
                    return
                }
                try OpenCodeHooksInstaller.install(pluginURL: pluginURL, phasmExecutablePath: phasmPath)
                showAppAlert(
                    title: "OpenCode Hooks Installed",
                    message: "Installed Phasm plugin in \(pluginURL.path)."
                )
            }
        } catch {
            showAppErrorAlert(error)
        }
    }

    private func toggleAgentHookFromOnboarding(_ provider: OnboardingAgentHookProvider) -> Result<Bool, Error> {
        if !isAgentControlEnabled {
            var editable = PhasmConfigWriter.EditableSettings(config: globalConfig)
            editable.enableAgentControl = true
            applyGlobalSettingsUpdate(editable)
        }

        do {
            switch provider {
            case .claudeCode:
                if Self.areClaudeHooksInstalled() {
                    try ClaudeHooksInstaller.uninstall()
                    return .success(false)
                }
                guard let phasmPath = Self.resolvePhasmCLIPath() else {
                    return .failure(NSError(
                        domain: "PhasmOnboardingHooks",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "Could not locate the phasm CLI binary next to the app executable."]
                    ))
                }
                try ClaudeHooksInstaller.install(phasmExecutablePath: phasmPath)
                return .success(true)

            case .codex:
                let hooksURL = CodexHooksInstaller.defaultHooksURL
                if Self.areCodexHooksInstalled(hooksURL: hooksURL) {
                    try CodexHooksInstaller.uninstall(hooksURL: hooksURL)
                    return .success(false)
                }
                guard let phasmPath = Self.resolvePhasmCLIPath() else {
                    return .failure(NSError(
                        domain: "PhasmOnboardingHooks",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "Could not locate the phasm CLI binary next to the app executable."]
                    ))
                }
                try CodexHooksInstaller.install(hooksURL: hooksURL, phasmExecutablePath: phasmPath)
                return .success(true)

            case .antigravity:
                if Self.areAntigravityHooksInstalled() {
                    try AgyHooksInstaller.uninstall()
                    return .success(false)
                }
                guard let phasmPath = Self.resolvePhasmCLIPath() else {
                    return .failure(NSError(
                        domain: "PhasmOnboardingHooks",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "Could not locate the phasm CLI binary next to the app executable."]
                    ))
                }
                try AgyHooksInstaller.install(phasmExecutablePath: phasmPath)
                return .success(true)

            case .openCode:
                let pluginURL = OpenCodeHooksInstaller.defaultPluginURL
                if Self.areOpenCodeHooksInstalled(pluginURL: pluginURL) {
                    try OpenCodeHooksInstaller.uninstall(pluginURL: pluginURL)
                    return .success(false)
                }
                guard let phasmPath = Self.resolvePhasmCLIPath() else {
                    return .failure(NSError(
                        domain: "PhasmOnboardingHooks",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "Could not locate the phasm CLI binary next to the app executable."]
                    ))
                }
                try OpenCodeHooksInstaller.install(pluginURL: pluginURL, phasmExecutablePath: phasmPath)
                return .success(true)
            }
        } catch {
            return .failure(error)
        }
    }

    private func runPluginAgentHooks(agent: AgentPreset, install: Bool) {
        guard isAgentControlEnabled else { return }
        guard let command = install ? agent.installHooksCommand : agent.uninstallHooksCommand else { return }
        let workspaceRoot = activeWindowController?.activeWorkspaceRootURL
        let socketPath = controlServer?.socketURL.path
        let cliPath = Self.resolvePhasmCLIPath()

        Task {
            do {
                let result = try await PluginActionService.runHookCommand(
                    command,
                    agent: agent,
                    workspaceRoot: workspaceRoot,
                    socketPath: socketPath,
                    cliPath: cliPath
                )
                await MainActor.run {
                    let actionWord = install ? "Installed" : "Uninstalled"
                    let output = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                    let message = output.isEmpty
                        ? "\(agent.name) hooks \(actionWord.lowercased()) successfully."
                        : output
                    self.showAppAlert(title: "\(agent.name) Hooks \(actionWord)", message: message)
                }
            } catch {
                await MainActor.run {
                    let actionWord = install ? "Install" : "Uninstall"
                    self.showAppAlert(
                        title: "Failed to \(actionWord) \(agent.name) Hooks",
                        message: error.localizedDescription,
                        style: .warning
                    )
                }
            }
        }
    }

    static func resolvePhasmCLIPath() -> String? {
        if let execURL = Bundle.main.executableURL {
            let candidate = execURL.deletingLastPathComponent().appendingPathComponent("phasm")
            if FileManager.default.isExecutableFile(atPath: candidate.path) {
                return candidate.path
            }
        }
        if let firstArg = CommandLine.arguments.first {
            let execURL = URL(fileURLWithPath: firstArg).standardizedFileURL
            let candidate = execURL.deletingLastPathComponent().appendingPathComponent("phasm")
            if FileManager.default.isExecutableFile(atPath: candidate.path) {
                return candidate.path
            }
        }
        return nil
    }

    static func areClaudeHooksInstalled() -> Bool {
        guard let phasmPath = resolvePhasmCLIPath() else { return false }
        return ClaudeHooksInstaller.isInstalled(expectedExecutablePath: phasmPath)
    }

    static func areAntigravityHooksInstalled() -> Bool {
        guard let phasmPath = resolvePhasmCLIPath() else { return false }
        return AgyHooksInstaller.isInstalled(expectedExecutablePath: phasmPath)
    }

    static func areCodexHooksInstalled(hooksURL: URL = CodexHooksInstaller.defaultHooksURL) -> Bool {
        guard let phasmPath = resolvePhasmCLIPath() else { return false }
        return CodexHooksInstaller.isInstalled(hooksURL: hooksURL, expectedExecutablePath: phasmPath)
    }

    static func areOpenCodeHooksInstalled(pluginURL: URL = OpenCodeHooksInstaller.defaultPluginURL) -> Bool {
        guard let phasmPath = resolvePhasmCLIPath() else { return false }
        return OpenCodeHooksInstaller.isInstalled(pluginURL: pluginURL, expectedExecutablePath: phasmPath)
    }

    private func refreshInstalledHooksIfNeeded() {
        guard !Self.isDevMode else { return }
        guard let phasmPath = Self.resolvePhasmCLIPath() else { return }
        _ = try? ClaudeHooksInstaller.refreshIfInstalled(phasmExecutablePath: phasmPath)
        _ = try? AgyHooksInstaller.refreshIfInstalled(phasmExecutablePath: phasmPath)
        _ = try? CodexHooksInstaller.refreshIfInstalled(
            hooksURL: CodexHooksInstaller.defaultHooksURL,
            phasmExecutablePath: phasmPath
        )
        _ = try? OpenCodeHooksInstaller.refreshIfInstalled(
            pluginURL: OpenCodeHooksInstaller.defaultPluginURL,
            phasmExecutablePath: phasmPath
        )
    }

    private var preferredAlertWindow: NSWindow? {
        let candidates = [
            customThemeController?.window,
            settingsController?.window,
            activeWindowController?.window,
        ].compactMap { $0 }
        return candidates.first(where: \.isKeyWindow)
            ?? candidates.first(where: \.isVisible)
            ?? candidates.first
    }

    private func showAppAlert(
        title: String,
        message: String,
        style: NSAlert.Style = .informational
    ) {
        let alert = NSAlert()
        alert.alertStyle = style
        alert.messageText = title
        alert.informativeText = message
        alert.hideAppIcon()
        if let window = preferredAlertWindow {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    private func showAppErrorAlert(_ error: Error) {
        let alert = NSAlert(error: error)
        alert.hideAppIcon()
        if let window = preferredAlertWindow {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    // MARK: - Menu Actions

    @objc private func newWindow(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.canCreateDirectories = true
        panel.prompt = "Open"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        let project = makeFreshProject(initialDirectory: url)
        _ = openWindow(for: project)
    }

    @objc private func openProjectInNewWindowMenuItem(_ sender: NSMenuItem) {
        guard let projectID = sender.representedObject as? UUID else { return }
        if let existing = windowControllers.first(where: { $0.projectID == projectID }) {
            existing.showWindow(nil)
            existing.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        guard let project = projectStore.loadProject(id: projectID) else { return }
        _ = openWindow(for: project)
    }

    @objc private func newFile(_ sender: Any?) {
        ensureActiveWindowController().promptNewFile()
    }

    @objc private func openProject(_ sender: Any?) {
        ensureActiveWindowController().promptOpenProject()
    }

    @objc private func quickOpen(_ sender: Any?) {
        activeWindowController?.showQuickOpen()
    }

    @objc private func searchEverywhere(_ sender: Any?) {
        activeWindowController?.showSearchEverywhere()
    }

    @objc private func showRecentAndAgentFiles(_ sender: Any?) {
        activeWindowController?.showRecentAndAgentFiles()
    }

    @objc private func findInFiles(_ sender: Any?) {
        activeWindowController?.showFindInFiles()
    }

    @objc private func sendSelectionToAgent(_ sender: Any?) {
        activeWindowController?.sendSelectionToAgent()
    }

    @objc private func formatDocument(_ sender: Any?) {
        activeWindowController?.formatActiveDocument()
    }

    @objc private func newScratchFile(_ sender: Any?) {
        ensureActiveWindowController().createAndOpenScratchFile()
    }

    @objc private func openScratchFileMenuItem(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        ensureActiveWindowController().openFileInMainWindow(url)
    }

    @objc private func revealScratchesInFinder(_ sender: Any?) {
        let dir = ScratchFileStore.defaultDirectory()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    @objc private func toggleMarkdownPreview(_ sender: Any?) {
        activeWindowController?.toggleMarkdownPreviewInActiveEditor()
    }

    @objc private func toggleLineComment(_ sender: Any?) {
        activeWindowController?.toggleLineCommentInActiveEditor()
    }

    @objc private func moveLinesUp(_ sender: Any?) {
        activeWindowController?.moveLinesInActiveEditor(.up)
    }

    @objc private func moveLinesDown(_ sender: Any?) {
        activeWindowController?.moveLinesInActiveEditor(.down)
    }

    @objc private func showEditorFind(_ sender: Any?) {
        if let wc = activeWindowController, wc.canEditActiveDocument {
            wc.showFindBarInActiveEditor(replace: false)
        } else {
            NSApp.sendAction(#selector(NSResponder.performTextFinderAction(_:)), to: nil, from: sender)
        }
    }

    @objc private func showEditorFindAndReplace(_ sender: Any?) {
        if let wc = activeWindowController, wc.canEditActiveDocument {
            wc.showFindBarInActiveEditor(replace: true)
        } else {
            NSApp.sendAction(#selector(NSResponder.performTextFinderAction(_:)), to: nil, from: sender)
        }
    }

    @objc private func findNextInEditor(_ sender: Any?) {
        if let wc = activeWindowController, wc.canEditActiveDocument {
            wc.findNextInActiveEditor()
        } else {
            NSApp.sendAction(#selector(NSResponder.performTextFinderAction(_:)), to: nil, from: sender)
        }
    }

    @objc private func findPreviousInEditor(_ sender: Any?) {
        if let wc = activeWindowController, wc.canEditActiveDocument {
            wc.findPreviousInActiveEditor()
        } else {
            NSApp.sendAction(#selector(NSResponder.performTextFinderAction(_:)), to: nil, from: sender)
        }
    }

    @objc private func showGoToLine(_ sender: Any?) {
        activeWindowController?.showGoToLineInActiveEditor()
    }

    @objc private func addNextOccurrence(_ sender: Any?) {
        activeWindowController?.addNextOccurrenceInActiveEditor()
    }

    @objc private func addCursorAbove(_ sender: Any?) {
        activeWindowController?.addCursorVerticallyInActiveEditor(.up)
    }

    @objc private func addCursorBelow(_ sender: Any?) {
        activeWindowController?.addCursorVerticallyInActiveEditor(.down)
    }

    @objc private func foldCode(_ sender: Any?) {
        activeWindowController?.foldAtCursorInActiveEditor()
    }

    @objc private func unfoldCode(_ sender: Any?) {
        activeWindowController?.unfoldAtCursorInActiveEditor()
    }

    @objc private func foldAllCode(_ sender: Any?) {
        activeWindowController?.foldAllInActiveEditor()
    }

    @objc private func unfoldAllCode(_ sender: Any?) {
        activeWindowController?.unfoldAllInActiveEditor()
    }

    @objc private func saveActiveFile(_ sender: Any?) {
        activeWindowController?.saveActiveFile()
    }

    @objc private func closeActiveTab(_ sender: Any?) {
        activeWindowController?.closeActiveTab()
    }

    @objc private func commitChanges(_ sender: Any?) {
        activeWindowController?.commitFromShortcut()
    }

    @objc private func gitAmendLastCommit(_ sender: Any?) {
        activeWindowController?.amendLastCommitFromMenu()
    }

    @objc private func gitFetch(_ sender: Any?) {
        activeWindowController?.gitFetch()
    }

    @objc private func gitPull(_ sender: Any?) {
        activeWindowController?.gitPull()
    }

    @objc private func gitPush(_ sender: Any?) {
        activeWindowController?.gitPush()
    }

    @objc private func gitForcePush(_ sender: Any?) {
        activeWindowController?.gitForcePush()
    }

    @objc private func gitStageAll(_ sender: Any?) {
        activeWindowController?.gitStageAll()
    }

    @objc private func gitUnstageAll(_ sender: Any?) {
        activeWindowController?.gitUnstageAll()
    }

    @objc private func gitStashChanges(_ sender: Any?) {
        activeWindowController?.promptStashChanges()
    }

    @objc private func gitPopLatestStash(_ sender: Any?) {
        activeWindowController?.gitPopStash(reference: nil)
    }

    @objc private func gitNewBranch(_ sender: Any?) {
        activeWindowController?.promptNewBranch()
    }

    @objc private func gitBlameLine(_ sender: Any?) {
        activeWindowController?.showGitBlameForActiveLine()
    }

    @objc private func gitHistoryForActiveFile(_ sender: Any?) {
        activeWindowController?.showGitHistoryForActiveFile()
    }

    @objc private func gitHistoryForFileFromSender(_ sender: Any?) {
        if let fileURL = sender as? URL {
            activeWindowController?.showGitHistoryForFile(fileURL)
        } else {
            activeWindowController?.showGitHistoryForActiveFile()
        }
    }

    @objc private func nextDiffChange(_ sender: Any?) {
        activeWindowController?.nextDiffChange()
    }

    @objc private func previousDiffChange(_ sender: Any?) {
        activeWindowController?.previousDiffChange()
    }

    @objc private func newTerminalTab(_ sender: Any?) {
        activeWindowController?.newTerminalTabFromShortcut()
    }

    @objc private func splitTerminalVertically(_ sender: Any?) {
        activeWindowController?.splitTerminalFromShortcut(axis: .vertical)
    }

    @objc private func splitTerminalHorizontally(_ sender: Any?) {
        activeWindowController?.splitTerminalFromShortcut(axis: .horizontal)
    }

    @objc private func jumpToNextAttentionTerminal(_ sender: Any?) {
        activeWindowController?.jumpToNextAttentionTerminal()
    }

    @objc private func togglePromptEditor(_ sender: Any?) {
        activeWindowController?.togglePromptEditor()
    }

    @objc private func navigateFocusBack(_ sender: Any?) {
        activeWindowController?.navigateFocusBack()
    }

    @objc private func navigateFocusForward(_ sender: Any?) {
        activeWindowController?.navigateFocusForward()
    }

    @objc private func showSettings(_ sender: Any?) {
        if let existing = settingsController {
            existing.update(state: makeSettingsState())
            existing.present(relativeTo: activeWindowController?.window)
            return
        }

        let controller = SettingsWindowController(state: makeSettingsState())
        controller.onUpdateSettings = { [weak self] editable in
            self?.applyGlobalSettingsUpdate(editable)
        }
        controller.onUpdateAgents = { [weak self] agents in
            self?.applyGlobalAgentsUpdate(agents)
        }
        controller.onUpdateFavoriteAgent = { [weak self] favoriteID in
            self?.applyGlobalFavoriteAgentUpdate(favoriteID)
        }
        controller.onToggleClaudeHooks = { [weak self] in
            self?.toggleClaudeCodeHooks()
        }
        controller.onToggleAntigravityHooks = { [weak self] in
            self?.toggleAntigravityHooks()
        }
        controller.onToggleCodexHooks = { [weak self] in
            self?.toggleCodexHooks()
        }
        controller.onToggleOpenCodeHooks = { [weak self] in
            self?.toggleOpenCodeHooks()
        }
        controller.onRunPluginAgentHooks = { [weak self] agent, install in
            self?.runPluginAgentHooks(agent: agent, install: install)
        }
        controller.onOpenGlobalConfig = { [weak self] in
            self?.openGlobalConfigFile()
        }
        controller.onOpenProjectConfig = { [weak self] in
            self?.openProjectConfigFile()
        }
        controller.onRequestCustomizeTheme = { [weak self] in
            self?.showCustomThemeDialog(nil)
        }
        controller.onCheckForUpdates = { [weak self] in
            self?.checkForUpdates(nil)
        }
        controller.onDismiss = { [weak self] in
            self?.settingsController = nil
        }
        settingsController = controller
        controller.present(relativeTo: activeWindowController?.window)
    }

    @objc private func showCommandPalette(_ sender: Any?) {
        activeWindowController?.showCommandPalette()
    }

    @objc private func showOnboarding(_ sender: Any?) {
        guard onboardingController == nil else {
            onboardingController?.window?.makeKeyAndOrderFront(nil)
            return
        }
        let controller = OnboardingSheetController(
            currentTheme: currentTheme,
            availablePalettes: availableThemePalettes
        )
        controller.onSelectTheme = { [weak self] theme in
            self?.selectTheme(theme)
        }
        controller.onToggleAgentHook = { [weak self] provider in
            guard let self else {
                return .failure(NSError(
                    domain: "PhasmOnboardingHooks",
                    code: 2,
                    userInfo: [NSLocalizedDescriptionKey: "Application delegate is no longer available."]
                ))
            }
            return self.toggleAgentHookFromOnboarding(provider)
        }
        controller.onOpenFolder = { [weak self] in
            self?.ensureActiveWindowController().promptOpenProject()
        }
        controller.onDismiss = { [weak self] in
            self?.onboardingController = nil
        }
        onboardingController = controller
        controller.present(relativeTo: activeWindowController?.window)
    }

    @objc private func showKeymaps(_ sender: Any?) {
        guard keymapsController == nil else {
            keymapsController?.window?.makeKeyAndOrderFront(nil)
            return
        }
        let controller = KeymapsWindowController()
        controller.onDismiss = { [weak self] in
            self?.keymapsController = nil
        }
        keymapsController = controller
        controller.present(relativeTo: activeWindowController?.window)
    }

    @objc private func showCookbook(_ sender: Any?) {
        openCookbook(pageID: nil, anchor: nil)
    }

    private func openCookbook(pageID: String?, anchor: String?) {
        if let existing = cookbookController {
            existing.present(relativeTo: activeWindowController?.window, pageID: pageID, anchor: anchor)
            return
        }
        let controller = CookbookWindowController(index: cookbookIndex)
        controller.onDismiss = { [weak self] in
            self?.cookbookController = nil
        }
        cookbookController = controller
        controller.present(relativeTo: activeWindowController?.window, pageID: pageID, anchor: anchor)
    }

    @objc private func showGitConsole(_ sender: Any?) {
        if let existing = gitConsoleController {
            existing.update(entries: gitConsoleEntries)
            existing.present(relativeTo: activeWindowController?.window)
            return
        }
        let controller = GitConsoleWindowController(entries: gitConsoleEntries)
        controller.onClear = { [weak self] in
            self?.clearGitCommandLog()
        }
        controller.onDismiss = { [weak self] in
            self?.gitConsoleController = nil
        }
        gitConsoleController = controller
        controller.present(relativeTo: activeWindowController?.window)
    }

    private func recordGitCommandLog(_ entry: GitCommandLogEntry) {
        gitConsoleEntries.append(entry)
        if gitConsoleEntries.count > 200 {
            gitConsoleEntries.removeFirst(gitConsoleEntries.count - 200)
        }
        gitConsoleController?.update(entries: gitConsoleEntries)
    }

    private func clearGitCommandLog() {
        gitConsoleEntries.removeAll()
        gitConsoleController?.update(entries: gitConsoleEntries)
    }

    @objc private func checkForUpdates(_ sender: Any?) {
        updateCheckTask?.cancel()
        presentUpdateWindow(mode: .checking)

        updateCheckTask = Task { [weak self] in
            do {
                let result = try await AppUpdateService.checkForUpdates()
                guard let self, !Task.isCancelled else { return }
                self.updateStateStore.recordCheck()
                switch result {
                case .upToDate(let current, let latest):
                    self.presentUpdateWindow(mode: .upToDate(current: current, latest: latest))
                case .updateAvailable(let current, let release):
                    let installability = AppUpdateService.evaluateInstallability()
                    self.presentUpdateWindow(
                        mode: .available(current: current, release: release, installability: installability)
                    )
                }
            } catch is CancellationError {
                return
            } catch {
                Self.updaterLogger.error("Manual update check failed: \(error.localizedDescription, privacy: .public)")
                guard let self, !Task.isCancelled else { return }
                self.presentUpdateWindow(mode: .error(message: error.localizedDescription, release: nil))
            }
        }
    }

    private func scheduleAutomaticUpdateCheckIfNeeded() {
        guard globalConfig.checkForUpdatesAutomatically else { return }
        guard !Self.isDevMode else { return }
        guard AppUpdateService.currentAppVersion() != "0.0.0" else { return }
        guard updateStateStore.shouldPerformAutomaticCheck() else { return }

        updateCheckTask?.cancel()
        updateCheckTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, !Task.isCancelled else { return }
            guard self.globalConfig.checkForUpdatesAutomatically else { return }
            do {
                let result = try await AppUpdateService.checkForUpdates()
                guard !Task.isCancelled else { return }
                self.updateStateStore.recordCheck()
                if case .updateAvailable(let current, let release) = result,
                   !self.updateStateStore.isVersionSkipped(release.version) {
                    let installability = AppUpdateService.evaluateInstallability()
                    self.presentUpdateWindow(
                        mode: .available(current: current, release: release, installability: installability)
                    )
                }
            } catch is CancellationError {
                return
            } catch {
                Self.updaterLogger.error("Automatic update check failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func presentUpdateWindow(mode: UpdateWindowController.Mode) {
        if let existing = updateWindowController {
            existing.update(mode: mode)
            existing.present(relativeTo: activeWindowController?.window)
            return
        }

        let controller = UpdateWindowController(mode: mode)
        controller.onSkipVersion = { [weak self] version in
            self?.updateStateStore.skipVersion(version)
        }
        controller.onRetryCheck = { [weak self] in
            self?.checkForUpdates(nil)
        }
        controller.onRequestRelaunch = { [weak self] in
            self?.isRelaunchingForUpdate = true
            NSApp.terminate(nil)
        }
        controller.onDismiss = { [weak self] in
            self?.updateCheckTask?.cancel()
            self?.updateCheckTask = nil
            self?.updateWindowController = nil
        }
        updateWindowController = controller
        controller.present(relativeTo: activeWindowController?.window)
    }

    @objc private func showAbout(_ sender: Any?) {
        let info = Bundle.main.infoDictionary
        let appName = (info?["CFBundleDisplayName"] as? String)
            ?? (Self.isDevMode ? "Phasm Dev" : "Phasm")
        let shortVersion = (info?["CFBundleShortVersionString"] as? String)
            .flatMap { $0.isEmpty ? nil : $0 } ?? "Dev"
        let buildVersion = (info?["CFBundleVersion"] as? String)
            .flatMap { $0.isEmpty ? nil : $0 } ?? ""
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .center
        paragraphStyle.lineSpacing = 4

        let credits = NSMutableAttributedString(
            string: "Native macOS workspace built around CLI AI agents, Ghostty terminal, and built-in Git.\n\n",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .regular),
                .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: paragraphStyle,
            ]
        )
        let linkFont = NSFont.systemFont(ofSize: 11, weight: .medium)
        let links: [(title: String, url: String)] = [
            ("GitHub", "https://github.com/yushman/phasm"),
            ("Website", "https://yushman.github.io/phasm/"),
        ]
        for (index, item) in links.enumerated() {
            if index > 0 {
                credits.append(NSAttributedString(
                    string: "  ·  ",
                    attributes: [
                        .font: linkFont,
                        .foregroundColor: NSColor.tertiaryLabelColor,
                        .paragraphStyle: paragraphStyle,
                    ]
                ))
            }
            var attrs: [NSAttributedString.Key: Any] = [
                .font: linkFont,
                .paragraphStyle: paragraphStyle,
            ]
            if let url = URL(string: item.url) {
                attrs[.link] = url
            }
            credits.append(NSAttributedString(string: item.title, attributes: attrs))
        }

        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: appName,
            .applicationVersion: shortVersion,
            .version: buildVersion,
            .credits: NSAttributedString(attributedString: credits),
        ])
    }

    @objc private func selectThemeMenuItem(_ sender: NSMenuItem) {
        guard let rawTheme = sender.representedObject as? String,
              let theme = PhasmTheme(rawValue: rawTheme) else { return }
        selectTheme(theme)
    }

    @objc private func showCustomThemeDialog(_ sender: Any?) {
        if let existing = customThemeController {
            existing.present(relativeTo: activeWindowController?.window)
            return
        }
        let resolvedPalette = activeWindowController?.resolvePalette(for: currentTheme)
            ?? globalConfig.resolvePalette(for: currentTheme)
        let effectiveAppearance = activeWindowController?.window?.effectiveAppearance
            ?? NSApp.effectiveAppearance
        let startingConfig = CustomThemeWindowController.makeStartingConfiguration(
            activeTheme: currentTheme,
            resolvedPalette: resolvedPalette,
            customThemes: globalConfig.themes,
            effectiveAppearance: effectiveAppearance
        )
        let controller = CustomThemeWindowController(startingConfig: startingConfig)
        controller.onApply = { [weak self] palette in
            self?.saveAndApplyCustomTheme(palette) ?? true
        }
        controller.onDismiss = { [weak self] in
            self?.customThemeController = nil
        }
        customThemeController = controller
        controller.present(relativeTo: activeWindowController?.window)
    }

    @objc private func openProjectTree(_ sender: Any?) {
        activeWindowController?.openProjectTreeInActiveWorkspace()
    }

    @objc private func toggleWorkspacesSidebar(_ sender: Any?) {
        activeWindowController?.toggleSidebar(section: .workspaces)
    }

    @objc private func toggleGitSidebar(_ sender: Any?) {
        activeWindowController?.toggleSidebar(section: .git)
    }

    @objc private func toggleGitHistorySidebar(_ sender: Any?) {
        activeWindowController?.toggleGitTab(.history)
    }

    @objc private func splitMainPaneRight(_ sender: Any?) {
        activeWindowController?.splitActiveMainGroup(axis: .vertical)
    }

    @objc private func splitMainPaneDown(_ sender: Any?) {
        activeWindowController?.splitActiveMainGroup(axis: .horizontal)
    }

    @objc private func closeMainPane(_ sender: Any?) {
        activeWindowController?.closeActiveMainGroup()
    }

    private func makeMainMenu() -> NSMenu {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Phasm", action: #selector(showAbout(_:)), keyEquivalent: "")
        appMenu.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Settings…", action: #selector(showSettings(_:)), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Phasm", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "New File...", action: #selector(newFile(_:)), keyEquivalent: "n")
        let newScratchItem = fileMenu.addItem(
            withTitle: "New Scratch File",
            action: #selector(newScratchFile(_:)),
            keyEquivalent: "n"
        )
        newScratchItem.keyEquivalentModifierMask = [.command, .shift]
        let scratchFilesItem = NSMenuItem(title: "Scratch Files", action: nil, keyEquivalent: "")
        let scratchFilesMenu = NSMenu(title: "Scratch Files")
        scratchFilesMenu.delegate = self
        self.scratchFilesMenu = scratchFilesMenu
        populateScratchFilesMenu(scratchFilesMenu)
        scratchFilesItem.submenu = scratchFilesMenu
        fileMenu.addItem(scratchFilesItem)
        let newWindowItem = NSMenuItem(title: "New Window", action: nil, keyEquivalent: "")
        let newWindowMenu = NSMenu(title: "New Window")
        newWindowMenu.delegate = self
        self.newWindowMenu = newWindowMenu
        populateNewWindowMenu(newWindowMenu)
        newWindowItem.submenu = newWindowMenu
        fileMenu.addItem(newWindowItem)
        fileMenu.addItem(withTitle: "Open...", action: #selector(openProject(_:)), keyEquivalent: "o")
        let quickOpenItem = fileMenu.addItem(withTitle: "Quick Open...", action: #selector(quickOpen(_:)), keyEquivalent: "o")
        quickOpenItem.keyEquivalentModifierMask = [.command, .shift]
        fileMenu.addItem(withTitle: "Search Everywhere...", action: #selector(searchEverywhere(_:)), keyEquivalent: "")
        let recentFilesItem = fileMenu.addItem(withTitle: "Recent & Agent Files...", action: #selector(showRecentAndAgentFiles(_:)), keyEquivalent: "e")
        recentFilesItem.keyEquivalentModifierMask = [.command]
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Save", action: #selector(saveActiveFile(_:)), keyEquivalent: "s")
        fileMenu.addItem(withTitle: "Close Tab", action: #selector(closeActiveTab(_:)), keyEquivalent: "w")
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(.separator())
        let findItem = editMenu.addItem(
            withTitle: "Find...",
            action: #selector(showEditorFind(_:)),
            keyEquivalent: "f"
        )
        findItem.tag = NSTextFinder.Action.showFindInterface.rawValue
        let replaceItem = editMenu.addItem(
            withTitle: "Find and Replace...",
            action: #selector(showEditorFindAndReplace(_:)),
            keyEquivalent: "f"
        )
        replaceItem.keyEquivalentModifierMask = [.command, .option]
        replaceItem.tag = NSTextFinder.Action.showReplaceInterface.rawValue
        let findNextItem = editMenu.addItem(
            withTitle: "Find Next",
            action: #selector(findNextInEditor(_:)),
            keyEquivalent: "g"
        )
        findNextItem.tag = NSTextFinder.Action.nextMatch.rawValue
        let findPrevItem = editMenu.addItem(
            withTitle: "Find Previous",
            action: #selector(findPreviousInEditor(_:)),
            keyEquivalent: "g"
        )
        findPrevItem.keyEquivalentModifierMask = [.command, .shift]
        findPrevItem.tag = NSTextFinder.Action.previousMatch.rawValue
        let findInFilesItem = editMenu.addItem(
            withTitle: "Find in Files...",
            action: #selector(findInFiles(_:)),
            keyEquivalent: "f"
        )
        findInFilesItem.keyEquivalentModifierMask = [.command, .shift]
        let goToLineItem = editMenu.addItem(
            withTitle: "Go to Line...",
            action: #selector(showGoToLine(_:)),
            keyEquivalent: "l"
        )
        goToLineItem.keyEquivalentModifierMask = [.command]
        editMenu.addItem(.separator())
        let sendSelectionItem = editMenu.addItem(
            withTitle: "Send Selection to Agent",
            action: #selector(sendSelectionToAgent(_:)),
            keyEquivalent: "l"
        )
        sendSelectionItem.keyEquivalentModifierMask = [.command, .shift]
        let formatDocumentItem = editMenu.addItem(
            withTitle: "Format Document",
            action: #selector(formatDocument(_:)),
            keyEquivalent: "f"
        )
        formatDocumentItem.keyEquivalentModifierMask = [.option, .shift]
        editMenu.addItem(.separator())
        let toggleCommentItem = editMenu.addItem(
            withTitle: "Toggle Comment",
            action: #selector(toggleLineComment(_:)),
            keyEquivalent: "/"
        )
        toggleCommentItem.keyEquivalentModifierMask = [.command]
        let upArrowKey = String(UnicodeScalar(NSUpArrowFunctionKey)!)
        let moveLineUpItem = editMenu.addItem(
            withTitle: "Move Line Up",
            action: #selector(moveLinesUp(_:)),
            keyEquivalent: upArrowKey
        )
        moveLineUpItem.keyEquivalentModifierMask = [.option]
        let downArrowKey = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        let moveLineDownItem = editMenu.addItem(
            withTitle: "Move Line Down",
            action: #selector(moveLinesDown(_:)),
            keyEquivalent: downArrowKey
        )
        moveLineDownItem.keyEquivalentModifierMask = [.option]
        editMenu.addItem(.separator())
        let addNextOccurrenceItem = editMenu.addItem(
            withTitle: "Add Next Occurrence",
            action: #selector(addNextOccurrence(_:)),
            keyEquivalent: "d"
        )
        addNextOccurrenceItem.keyEquivalentModifierMask = [.command]
        let addCursorAboveItem = editMenu.addItem(
            withTitle: "Add Cursor Above",
            action: #selector(addCursorAbove(_:)),
            keyEquivalent: upArrowKey
        )
        addCursorAboveItem.keyEquivalentModifierMask = [.option, .command]
        let addCursorBelowItem = editMenu.addItem(
            withTitle: "Add Cursor Below",
            action: #selector(addCursorBelow(_:)),
            keyEquivalent: downArrowKey
        )
        addCursorBelowItem.keyEquivalentModifierMask = [.option, .command]
        editMenu.addItem(.separator())
        let foldingMenuItem = NSMenuItem(title: "Folding", action: nil, keyEquivalent: "")
        let foldingMenu = NSMenu(title: "Folding")
        let foldItem = foldingMenu.addItem(
            withTitle: "Fold",
            action: #selector(foldCode(_:)),
            keyEquivalent: "["
        )
        foldItem.keyEquivalentModifierMask = [.command, .option]
        let unfoldItem = foldingMenu.addItem(
            withTitle: "Unfold",
            action: #selector(unfoldCode(_:)),
            keyEquivalent: "]"
        )
        unfoldItem.keyEquivalentModifierMask = [.command, .option]
        foldingMenu.addItem(.separator())
        let foldAllItem = foldingMenu.addItem(
            withTitle: "Fold All",
            action: #selector(foldAllCode(_:)),
            keyEquivalent: "["
        )
        foldAllItem.keyEquivalentModifierMask = [.command, .option, .shift]
        let unfoldAllItem = foldingMenu.addItem(
            withTitle: "Unfold All",
            action: #selector(unfoldAllCode(_:)),
            keyEquivalent: "]"
        )
        unfoldAllItem.keyEquivalentModifierMask = [.command, .option, .shift]
        foldingMenuItem.submenu = foldingMenu
        editMenu.addItem(foldingMenuItem)
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let viewMenuItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        let commandPaletteItem = viewMenu.addItem(
            withTitle: "Command Palette...",
            action: #selector(showCommandPalette(_:)),
            keyEquivalent: "p"
        )
        commandPaletteItem.keyEquivalentModifierMask = [.command, .shift]
        let themeMenuItem = NSMenuItem(title: "Theme", action: nil, keyEquivalent: "")
        let themeMenu = NSMenu(title: "Theme")
        themeMenu.delegate = self
        self.themeMenu = themeMenu
        themeMenuItem.submenu = themeMenu
        viewMenu.addItem(themeMenuItem)
        let toggleMarkdownPreviewItem = viewMenu.addItem(
            withTitle: "Toggle Markdown Preview",
            action: #selector(toggleMarkdownPreview(_:)),
            keyEquivalent: "v"
        )
        toggleMarkdownPreviewItem.keyEquivalentModifierMask = [.command, .shift]
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "Navigate Back", action: #selector(navigateFocusBack(_:)), keyEquivalent: "[")
        viewMenu.addItem(withTitle: "Navigate Forward", action: #selector(navigateFocusForward(_:)), keyEquivalent: "]")
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "Project Files", action: #selector(openProjectTree(_:)), keyEquivalent: "1")
        viewMenu.addItem(withTitle: "Workspaces", action: #selector(toggleWorkspacesSidebar(_:)), keyEquivalent: "2")
        viewMenu.addItem(withTitle: "Git Changes", action: #selector(toggleGitSidebar(_:)), keyEquivalent: "9")
        viewMenu.addItem(withTitle: "Git History", action: #selector(toggleGitHistorySidebar(_:)), keyEquivalent: "")
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "Split Pane Right", action: #selector(splitMainPaneRight(_:)), keyEquivalent: "\\")
        let splitDownItem = viewMenu.addItem(withTitle: "Split Pane Down", action: #selector(splitMainPaneDown(_:)), keyEquivalent: "\\")
        splitDownItem.keyEquivalentModifierMask = [.command, .shift]
        viewMenu.addItem(withTitle: "Close Pane", action: #selector(closeMainPane(_:)), keyEquivalent: "")
        viewMenuItem.submenu = viewMenu
        mainMenu.addItem(viewMenuItem)

        let gitMenuItem = NSMenuItem()
        let gitMenu = NSMenu(title: "Git")
        gitMenu.addItem(withTitle: "Commit", action: #selector(commitChanges(_:)), keyEquivalent: "k")
        gitMenu.addItem(withTitle: "Amend Last Commit", action: #selector(gitAmendLastCommit(_:)), keyEquivalent: "")
        gitMenu.addItem(.separator())
        gitMenu.addItem(withTitle: "Fetch", action: #selector(gitFetch(_:)), keyEquivalent: "")
        gitMenu.addItem(withTitle: "Pull", action: #selector(gitPull(_:)), keyEquivalent: "")
        gitMenu.addItem(withTitle: "Push...", action: #selector(gitPush(_:)), keyEquivalent: "")
        gitMenu.addItem(withTitle: "Force Push...", action: #selector(gitForcePush(_:)), keyEquivalent: "")
        gitMenu.addItem(.separator())
        gitMenu.addItem(withTitle: "Stage All", action: #selector(gitStageAll(_:)), keyEquivalent: "")
        gitMenu.addItem(withTitle: "Unstage All", action: #selector(gitUnstageAll(_:)), keyEquivalent: "")
        gitMenu.addItem(.separator())
        gitMenu.addItem(withTitle: "Stash Changes...", action: #selector(gitStashChanges(_:)), keyEquivalent: "")
        gitMenu.addItem(withTitle: "Pop Latest Stash", action: #selector(gitPopLatestStash(_:)), keyEquivalent: "")
        gitMenu.addItem(.separator())
        gitMenu.addItem(withTitle: "New Branch...", action: #selector(gitNewBranch(_:)), keyEquivalent: "")
        gitMenu.addItem(.separator())
        let blameLineItem = gitMenu.addItem(
            withTitle: "Git Blame Line",
            action: #selector(gitBlameLine(_:)),
            keyEquivalent: "b"
        )
        blameLineItem.keyEquivalentModifierMask = [.command, .option]
        gitMenu.addItem(
            withTitle: "Git History for File",
            action: #selector(gitHistoryForActiveFile(_:)),
            keyEquivalent: ""
        )
        gitMenu.addItem(.separator())
        let f7Key = String(UnicodeScalar(NSF7FunctionKey)!)
        let nextChangeItem = gitMenu.addItem(
            withTitle: "Next Change",
            action: #selector(nextDiffChange(_:)),
            keyEquivalent: f7Key
        )
        nextChangeItem.keyEquivalentModifierMask = []
        let prevChangeItem = gitMenu.addItem(
            withTitle: "Previous Change",
            action: #selector(previousDiffChange(_:)),
            keyEquivalent: f7Key
        )
        prevChangeItem.keyEquivalentModifierMask = [.shift]
        gitMenu.addItem(.separator())
        gitMenu.addItem(withTitle: "Git Console...", action: #selector(showGitConsole(_:)), keyEquivalent: "")
        gitMenuItem.submenu = gitMenu
        mainMenu.addItem(gitMenuItem)

        let terminalMenuItem = NSMenuItem()
        let terminalMenu = NSMenu(title: "Terminal")
        terminalMenu.addItem(withTitle: "New Terminal Tab", action: #selector(newTerminalTab(_:)), keyEquivalent: "t")
        terminalMenu.addItem(withTitle: "Split Vertically", action: #selector(splitTerminalVertically(_:)), keyEquivalent: "d")
        let splitHorizItem = terminalMenu.addItem(
            withTitle: "Split Horizontally",
            action: #selector(splitTerminalHorizontally(_:)),
            keyEquivalent: "d"
        )
        splitHorizItem.keyEquivalentModifierMask = [.command, .shift]
        terminalMenu.addItem(.separator())
        let togglePromptEditorItem = terminalMenu.addItem(
            withTitle: "Toggle Prompt Editor",
            action: #selector(togglePromptEditor(_:)),
            keyEquivalent: "e"
        )
        togglePromptEditorItem.keyEquivalentModifierMask = [.command, .shift]
        terminalMenu.addItem(
            withTitle: "Next Attention Terminal",
            action: #selector(jumpToNextAttentionTerminal(_:)),
            keyEquivalent: "j"
        )
        terminalMenuItem.submenu = terminalMenu
        mainMenu.addItem(terminalMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)
        NSApp.windowsMenu = windowMenu

        let helpMenuItem = NSMenuItem()
        let helpMenu = NSMenu(title: "Help")
        helpMenu.addItem(withTitle: "Welcome Guide", action: #selector(showOnboarding(_:)), keyEquivalent: "")
        helpMenu.addItem(withTitle: "Phasm Cookbook", action: #selector(showCookbook(_:)), keyEquivalent: "")
        helpMenu.addItem(withTitle: "Keyboard Shortcuts", action: #selector(showKeymaps(_:)), keyEquivalent: "")
        helpMenu.addItem(.separator())
        helpMenu.addItem(withTitle: "About Phasm", action: #selector(showAbout(_:)), keyEquivalent: "")
        helpMenuItem.submenu = helpMenu
        mainMenu.addItem(helpMenuItem)
        NSApp.helpMenu = helpMenu

        return mainMenu
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(sendSelectionToAgent(_:)) {
            return activeWindowController?.canSendSelectionToAgent ?? false
        }
        if menuItem.action == #selector(formatDocument(_:)) {
            return activeWindowController?.canFormatActiveDocument ?? false
        }
        if menuItem.action == #selector(toggleMarkdownPreview(_:)) {
            let enabled = activeWindowController?.canToggleMarkdownPreview ?? false
            menuItem.state = (enabled && activeWindowController?.isMarkdownPreviewActive == true) ? .on : .off
            return enabled
        }
        if menuItem.action == #selector(showEditorFind(_:))
            || menuItem.action == #selector(showEditorFindAndReplace(_:))
            || menuItem.action == #selector(findNextInEditor(_:))
            || menuItem.action == #selector(findPreviousInEditor(_:)) {
            if activeWindowController?.canEditActiveDocument == true {
                return true
            }
            return NSApp.target(
                forAction: #selector(NSResponder.performTextFinderAction(_:)),
                to: nil,
                from: menuItem
            ) != nil
        }
        if menuItem.action == #selector(addNextOccurrence(_:)) {
            return activeWindowController?.isEditorFirstResponder ?? false
        }
        if menuItem.action == #selector(toggleLineComment(_:))
            || menuItem.action == #selector(moveLinesUp(_:))
            || menuItem.action == #selector(moveLinesDown(_:))
            || menuItem.action == #selector(showGoToLine(_:))
            || menuItem.action == #selector(addCursorAbove(_:))
            || menuItem.action == #selector(addCursorBelow(_:))
            || menuItem.action == #selector(foldCode(_:))
            || menuItem.action == #selector(unfoldCode(_:))
            || menuItem.action == #selector(foldAllCode(_:))
            || menuItem.action == #selector(unfoldAllCode(_:)) {
            return activeWindowController?.canEditActiveDocument ?? false
        }
        if menuItem.action == #selector(nextDiffChange(_:))
            || menuItem.action == #selector(previousDiffChange(_:)) {
            return activeWindowController?.canNavigateDiffChanges ?? false
        }
        if menuItem.action == #selector(gitFetch(_:))
            || menuItem.action == #selector(gitPull(_:))
            || menuItem.action == #selector(gitPush(_:))
            || menuItem.action == #selector(gitForcePush(_:)) {
            return activeWindowController?.canRunGitRemoteOperation ?? false
        }
        if menuItem.action == #selector(gitStageAll(_:)) {
            return activeWindowController?.canStageAllGitChanges ?? false
        }
        if menuItem.action == #selector(gitUnstageAll(_:)) {
            return activeWindowController?.canUnstageAllGitChanges ?? false
        }
        if menuItem.action == #selector(gitStashChanges(_:)) {
            return activeWindowController?.canStashGitChanges ?? false
        }
        if menuItem.action == #selector(gitPopLatestStash(_:)) {
            return activeWindowController?.canPopGitStash ?? false
        }
        if menuItem.action == #selector(gitNewBranch(_:))
            || menuItem.action == #selector(gitAmendLastCommit(_:)) {
            return activeWindowController?.hasActiveGitRepository ?? false
        }
        if menuItem.action == #selector(gitBlameLine(_:)) {
            return activeWindowController?.canGitBlameLine ?? false
        }
        if menuItem.action == #selector(navigateFocusBack(_:)) {
            return activeWindowController?.canNavigateFocusBack ?? false
        }
        if menuItem.action == #selector(navigateFocusForward(_:)) {
            return activeWindowController?.canNavigateFocusForward ?? false
        }
        if menuItem.action == #selector(gitHistoryForActiveFile(_:)) {
            return activeWindowController?.canShowGitHistoryForActiveFile ?? false
        }
        if menuItem.action == #selector(closeMainPane(_:)) {
            return activeWindowController?.canCloseActiveMainGroup ?? false
        }
        if menuItem.action == #selector(togglePromptEditor(_:)) {
            return activeWindowController?.canTogglePromptEditor ?? false
        }
        return true
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === themeMenu {
            populateThemeMenu(menu)
        } else if menu === newWindowMenu {
            populateNewWindowMenu(menu)
        } else if menu === scratchFilesMenu {
            populateScratchFilesMenu(menu)
        }
    }

    private func populateScratchFilesMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        let items = ScratchFileStore.listScratchFiles()
        if items.isEmpty {
            let emptyItem = NSMenuItem(title: "No Scratch Files", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            menu.addItem(emptyItem)
        } else {
            for scratch in items {
                let item = NSMenuItem(
                    title: scratch.name,
                    action: #selector(openScratchFileMenuItem(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = scratch.url
                menu.addItem(item)
            }
            menu.addItem(.separator())
            let revealItem = NSMenuItem(
                title: "Reveal Scratches in Finder",
                action: #selector(revealScratchesInFinder(_:)),
                keyEquivalent: ""
            )
            revealItem.target = self
            menu.addItem(revealItem)
        }
    }

    private func populateNewWindowMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        let projects = projectStore.listProjects().prefix(10)
        let openProjectIDs = Set(windowControllers.map(\.projectID))

        for project in projects {
            let item = NSMenuItem(
                title: project.name,
                action: #selector(openProjectInNewWindowMenuItem(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = project.id
            item.state = openProjectIDs.contains(project.id) ? .on : .off
            menu.addItem(item)
        }

        if !projects.isEmpty {
            menu.addItem(.separator())
        }

        let openFolderItem = NSMenuItem(
            title: "Open Folder...",
            action: #selector(newWindow(_:)),
            keyEquivalent: ""
        )
        openFolderItem.target = self
        menu.addItem(openFolderItem)
    }

    private func populateThemeMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        let current = currentTheme

        let modes: [(title: String, theme: PhasmTheme)] = [
            ("System", .system),
            ("Dark", .dark),
            ("Light", .light),
            ("Ghostty (Auto)", .ghostty),
        ]
        for mode in modes {
            let item = NSMenuItem(
                title: mode.title,
                action: #selector(selectThemeMenuItem(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = mode.theme.rawValue
            item.state = (current == mode.theme) ? .on : .off
            menu.addItem(item)
        }

        let palettes = availableThemePalettes
            .filter { $0.id.caseInsensitiveCompare("ghostty") != .orderedSame }
        if !palettes.isEmpty {
            menu.addItem(.separator())
            for palette in palettes {
                let theme = PhasmTheme(rawValue: palette.id) ?? .preset(palette.id.lowercased())
                let item = NSMenuItem(
                    title: palette.name,
                    action: #selector(selectThemeMenuItem(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = theme.rawValue
                item.state = (current == theme) ? .on : .off
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())
        let customItem = NSMenuItem(
            title: "Custom...",
            action: #selector(showCustomThemeDialog(_:)),
            keyEquivalent: ""
        )
        customItem.target = self
        menu.addItem(customItem)
    }
}

@MainActor
final class MainWindowController: NSWindowController, NSWindowDelegate {
    let windowID: UUID
    var isTerminating = false

    var onDidBecomeKey: ((MainWindowController) -> Void)?
    var onWillClose: ((MainWindowController) -> Void)?
    var onDidChangeFrame: (() -> Void)?
    var onProjectIdentityChanged: (() -> Void)?
    var onProjectsListChanged: (() -> Void)?
    var onAgentControlConfigChanged: (() -> Void)?
    var onRequestNewWindow: (() -> Void)?
    var onRequestShowSettings: (() -> Void)?
    var onOpenGitConsole: (() -> Void)?
    var onOpenCookbook: ((String?, String?) -> Void)?
    var cookbookIndexProvider: (() -> CookbookIndex)?
    var onRequestSelectTheme: ((PhasmTheme) -> Void)?
    var onRequestApplyTheme: ((PhasmTheme) -> Void)?
    var onRequestSetPinImportantNotifications: ((Bool) -> Void)?
    var onPostNotification: ((String, String?, UUID?, UUID?) -> Void)?

    private static let groupTabsDefaultsKey = "phasm.ui.groupTabs"

    private let projectStore: PhasmProjectStore
    private let controlSocketPathProvider: (() -> String?)?
    private var currentProject: PhasmProject
    private var appState: AppWorkspaceState
    private var groupTabs: Bool = (UserDefaults.standard.object(forKey: MainWindowController.groupTabsDefaultsKey) as? Bool) ?? true
    private var sectionHeightRatios: [SidebarSection: Double]
    private var globalConfig: PhasmConfig
    private let gitService: GitService
    private var pendingSaveWorkItem: DispatchWorkItem?
    private var cachedProjects: [PhasmProject]?
    private var quickOpenIndexTask: Task<Void, Never>?
    private var searchEverywhereIndexTask: Task<Void, Never>?
    private var shiftEventMonitor: Any?
    private var notificationOutsideClickMonitor: Any?
    private var shiftPressInProgress = false
    private var lastShiftTapTime: TimeInterval = 0
    private var hasFinishedInit = false
    var hasConfirmedTermination = false

    private var fileWatchers: [UUID: FileWatcher] = [:]
    private var pendingWatchedChanges: [UUID: [URL]] = [:]
    private var pendingWatchedGitMetadataChanges: Set<UUID> = []
    private var pendingWatchedChangeTasks: [UUID: Task<Void, Never>] = [:]
    private var gitStatuses: [UUID: GitRepositoryStatus] = [:]
    private var gitBranches: [UUID: [String]] = [:]
    private var gitRemoteBranches: [UUID: [String]] = [:]
    private var gitRecentBranches: [UUID: [String]] = [:]
    private var gitStashes: [UUID: [GitStashEntry]] = [:]
    private var turnDiffTrackers: [UUID: WorkspaceTurnDiffTracker] = [:]
    private var turnDiffBaselineGenerations: [UUID: UInt64] = [:]
    private var turnDiffCaptureGenerations: [UUID: UInt64] = [:]
    private var turnDiffBaselineTasks: [UUID: Task<Void, Never>] = [:]
    private var turnDiffCaptureTasks: [UUID: Task<Void, Never>] = [:]
    private var gitWorktrees: [UUID: [WorkspaceWorktreeSummary]] = [:]
    private var activeGitTab: GitPanelTab = .changes
    private var gitHistoryStates: [UUID: GitHistoryViewState] = [:]
    private var gitHistoryGenerations: [UUID: UInt64] = [:]
    private var gitCommitFilesGenerations: [UUID: UInt64] = [:]
    private var gitBlameGeneration: UInt64 = 0
    private var activeBlamePopover: GitBlamePopoverController?
    private let gitHistoryPageSize = 100
    private var busyGitRemoteWorkspaces: Set<UUID> = []
    private var gitRefreshGenerations: [UUID: UInt64] = [:]
    private var gitRefreshTasks: [UUID: Task<Void, Never>] = [:]
    private var pendingGitRefreshWorkspaces: Set<UUID> = []
    private var pendingGitRefreshIncludeWorktrees: Set<UUID> = []
    private var diffLoadGenerations: [UUID: UInt64] = [:]
    private var gitGutterGenerations: [UUID: UInt64] = [:]
    private var configLoadGenerations: [UUID: UInt64] = [:]
    private var configs: [UUID: PhasmConfig] = [:]
    private var diffCache: [UUID: CachedDiffEntry] = [:]
    private var pushPreviewStates: [UUID: PushPreviewViewState] = [:]
    private var pushPreviewLoadGenerations: [UUID: UInt64] = [:]
    private var pushPreviewCommitFilesGenerations: [String: UInt64] = [:]
    private var pushPreviewDiffGenerations: [String: UInt64] = [:]
    private var formattingTabIDs: Set<UUID> = []
    private var pendingSaveTabIDs: Set<UUID> = []
    private var temporaryHookSettingsURLs: [URL] = []

    private var rootController: RootContainerViewController?
    private let toolRail = ToolRailView()
    private let splitViewController = PhasmSplitViewController()
    private let leftController = LeftSidebarViewController()
    private let mainAreaController = MainAreaViewController()
    private let quickOpenController = QuickOpenPanelController()
    private let searchEverywhereController = SearchEverywherePanelController()
    private let findInFilesController = FindInFilesPanelController()
    private let notificationBus: NotificationEventBus
    private var notificationBusToken: UUID?
    private let notificationOverlay = NotificationCenterOverlayView()
    private let commandPaletteController = CommandPalettePanelController()
    private var focusHistory = FocusHistory()
    private var isReplayingFocusHistory = false

    private lazy var leftItem: NSSplitViewItem = {
        let item = NSSplitViewItem(viewController: leftController)
        item.canCollapse = true
        item.minimumThickness = 220
        item.maximumThickness = 540
        item.holdingPriority = NSLayoutConstraint.Priority(260)
        return item
    }()

    private lazy var mainItem: NSSplitViewItem = {
        let item = NSSplitViewItem(viewController: mainAreaController)
        item.canCollapse = false
        item.minimumThickness = 280
        item.holdingPriority = NSLayoutConstraint.Priority(240)
        return item
    }()

    var projectID: UUID {
        currentProject.id
    }

    var currentWindowFrame: WindowFrame? {
        guard let frame = window?.frame else { return nil }
        return WindowFrame(
            x: Double(frame.origin.x),
            y: Double(frame.origin.y),
            width: Double(frame.size.width),
            height: Double(frame.size.height)
        )
    }

    var activeWorkspaceRootURL: URL? {
        appState.activeWorkspace?.rootURL
    }

    var hasDirtyFiles: Bool {
        !dirtyFileTabs().isEmpty
    }

    init(
        windowID: UUID = UUID(),
        projectStore: PhasmProjectStore = PhasmProjectStore(),
        initialProject: PhasmProject,
        initialFrame: WindowFrame? = nil,
        cascadeFrom: NSWindow? = nil,
        globalConfig: PhasmConfig = PhasmConfigLoader.load(),
        controlSocketPathProvider: (() -> String?)? = nil,
        onGitCommandExecuted: (@Sendable (GitCommandLogEntry) -> Void)? = nil
    ) {
        self.windowID = windowID
        self.projectStore = projectStore
        self.globalConfig = globalConfig
        self.notificationBus = NotificationEventBus(pinImportantNotifications: globalConfig.pinImportantNotifications)
        self.controlSocketPathProvider = controlSocketPathProvider
        self.gitService = GitService(onCommandExecuted: onGitCommandExecuted)

        let restored = initialProject.restoreAppState(restoreTerminals: globalConfig.restoreTerminals)
        self.currentProject = initialProject
        self.cachedProjects = [initialProject]
        self.appState = restored.appState
        self.sectionHeightRatios = restored.sectionHeightRatios

        for index in self.appState.workspaces.indices {
            let workspace = self.appState.workspaces[index]
            self.configs[workspace.id] = globalConfig
            self.appState.workspaces[index].tabLimit = globalConfig.tabLimit
        }

        let defaultSize = NSSize(width: 1360, height: 840)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Phasm"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.backgroundColor = PhasmColors.mainBackground

        super.init(window: window)
        window.delegate = self

        setupLayout()
        installShiftShiftMonitor()
        leftController.applySectionHeightRatios(sectionHeightRatios)
        applyInitialFrame(initialFrame, cascadeFrom: cascadeFrom, defaultSize: defaultSize)

        applyTheme(activeConfig.theme)
        let targetWidth = max(PhasmDesign.defaultSidebarWidth, CGFloat(appState.sidebarWidth))
        leftItem.maximumThickness = max(540, targetWidth)
        startWatchersAndRefreshWorkspaces()
        prepareRestoredTerminals()
        hasFinishedInit = true
        syncUI()
        reloadWorkspaceConfigsAsync(for: appState.workspaces.map { ($0.id, $0.rootURL) })
        refreshProjectsCacheAsync()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func applyInitialFrame(_ savedFrame: WindowFrame?, cascadeFrom anchorWindow: NSWindow?, defaultSize: NSSize) {
        guard let window else { return }

        if let savedFrame {
            let width = max(640, savedFrame.width)
            let height = max(440, savedFrame.height)
            let rect = NSRect(x: savedFrame.x, y: savedFrame.y, width: width, height: height)
            let clamped = Self.clampFrameToVisibleScreens(rect)
            window.setFrame(clamped, display: false)
            return
        }

        if let anchorWindow {
            let anchorFrame = anchorWindow.frame
            let offset: CGFloat = 28
            let candidate = NSRect(
                x: anchorFrame.origin.x + offset,
                y: anchorFrame.origin.y - offset,
                width: anchorFrame.size.width,
                height: anchorFrame.size.height
            )
            let screen = anchorWindow.screen ?? NSScreen.main ?? NSScreen.screens.first
            if let visible = screen?.visibleFrame {
                var origin = candidate.origin
                if origin.x + candidate.width > visible.maxX {
                    origin.x = visible.minX + offset
                }
                if origin.y < visible.minY {
                    origin.y = visible.maxY - candidate.height - offset
                }
                let finalRect = NSRect(origin: origin, size: candidate.size)
                window.setFrame(Self.clampFrameToVisibleScreens(finalRect), display: false)
            } else {
                window.setFrame(candidate, display: false)
            }
            return
        }

        window.setContentSize(defaultSize)
        window.center()
    }

    private static func clampFrameToVisibleScreens(_ rect: NSRect) -> NSRect {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return rect }

        let targetScreen = screens.first { screen in
            let visible = screen.visibleFrame
            let intersection = visible.intersection(rect)
            return !intersection.isNull && intersection.width >= 120 && intersection.height >= 80
        } ?? NSScreen.main ?? screens[0]

        let visible = targetScreen.visibleFrame
        let width = min(rect.width, visible.width)
        let height = min(rect.height, visible.height)
        let minX = visible.minX
        let maxX = max(visible.minX, visible.maxX - width)
        let minY = visible.minY
        let maxY = max(visible.minY, visible.maxY - height)
        let x = min(max(rect.origin.x, minX), maxX)
        let y = min(max(rect.origin.y, minY), maxY)
        return NSRect(x: x, y: y, width: width, height: height)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if isTerminating {
            return true
        }
        return confirmClose()
    }

    func windowWillClose(_ notification: Notification) {
        saveStateImmediately()
        projectStore.flushPendingWrites()
        shutdownServices()
        onWillClose?(self)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard hasFinishedInit else { return }
        onDidBecomeKey?(self)
        refreshActiveGitState()
        if let activeWorkspace = appState.activeWorkspace {
            refreshOpenDiffTabs(in: activeWorkspace)
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard hasFinishedInit else { return }
        notificationOverlay.collapse(animated: false)
    }

    func windowDidMove(_ notification: Notification) {
        guard hasFinishedInit else { return }
        onDidChangeFrame?()
    }

    func windowDidResize(_ notification: Notification) {
        guard hasFinishedInit else { return }
        onDidChangeFrame?()
    }

    func confirmClose() -> Bool {
        let dirtyTabs = dirtyFileTabs()
        let activeTerminalCount = appState.allTerminalWorks().count

        if dirtyTabs.isEmpty && activeTerminalCount == 0 {
            return true
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Close Window?"

        if dirtyTabs.isEmpty {
            let termWord = activeTerminalCount == 1 ? "terminal" : "terminals"
            alert.informativeText = "This window has \(activeTerminalCount) open \(termWord). Are you sure you want to close it?"
            alert.addButton(withTitle: "Close Window")
            alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
            alert.hideAppIcon()
            return alert.runModal() == .alertFirstButtonReturn
        }

        let fileWord = dirtyTabs.count == 1 ? "file" : "files"
        var info = "You have \(dirtyTabs.count) unsaved \(fileWord) in this window."
        if activeTerminalCount > 0 {
            let termWord = activeTerminalCount == 1 ? "terminal" : "terminals"
            info += " Closing will also terminate \(activeTerminalCount) open \(termWord)."
        }
        info += " Do you want to save your changes before closing?"
        alert.informativeText = info
        alert.addButton(withTitle: "Save & Close")
        alert.addButton(withTitle: "Don't Save")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.hideAppIcon()

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return saveDirtyTabs(dirtyTabs)
        case .alertSecondButtonReturn:
            return true
        default:
            return false
        }
    }

    func confirmTermination(promptIfClean: Bool = true) -> Bool {
        if hasConfirmedTermination {
            return true
        }

        let dirtyTabs = dirtyFileTabs()
        if dirtyTabs.isEmpty && !promptIfClean {
            hasConfirmedTermination = true
            saveStateImmediately()
            return true
        }

        let alert = NSAlert()
        alert.messageText = "Quit Phasm?"

        if dirtyTabs.isEmpty {
            alert.informativeText = "Are you sure you want to quit Phasm?"
            alert.addButton(withTitle: "Quit")
            alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
            alert.hideAppIcon()

            guard alert.runModal() == .alertFirstButtonReturn else {
                return false
            }
        } else {
            let fileWord = dirtyTabs.count == 1 ? "file" : "files"
            alert.informativeText = "You have \(dirtyTabs.count) unsaved \(fileWord). Do you want to save your changes before quitting?"
            alert.addButton(withTitle: "Save & Quit")
            alert.addButton(withTitle: "Don't Save")
            alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
            alert.hideAppIcon()

            switch alert.runModal() {
            case .alertFirstButtonReturn:
                guard saveDirtyTabs(dirtyTabs) else {
                    return false
                }
            case .alertSecondButtonReturn:
                break
            default:
                return false
            }
        }

        hasConfirmedTermination = true
        saveStateImmediately()
        return true
    }

    func saveStateImmediately() {
        saveCurrentProjectNow(force: true)
    }

    func shutdownServices() {
        pendingSaveWorkItem?.cancel()
        pendingSaveWorkItem = nil
        quickOpenIndexTask?.cancel()
        quickOpenIndexTask = nil
        searchEverywhereIndexTask?.cancel()
        searchEverywhereIndexTask = nil
        if let monitor = shiftEventMonitor {
            NSEvent.removeMonitor(monitor)
            shiftEventMonitor = nil
        }
        if let monitor = notificationOutsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            notificationOutsideClickMonitor = nil
        }

        for task in pendingWatchedChangeTasks.values {
            task.cancel()
        }
        pendingWatchedChangeTasks.removeAll()
        pendingWatchedChanges.removeAll()
        pendingWatchedGitMetadataChanges.removeAll()

        for task in gitRefreshTasks.values {
            task.cancel()
        }
        gitRefreshTasks.removeAll()
        pendingGitRefreshWorkspaces.removeAll()
        pendingGitRefreshIncludeWorktrees.removeAll()

        for task in turnDiffBaselineTasks.values {
            task.cancel()
        }
        turnDiffBaselineTasks.removeAll()
        for task in turnDiffCaptureTasks.values {
            task.cancel()
        }
        turnDiffCaptureTasks.removeAll()

        for watcher in fileWatchers.values {
            watcher.stop()
        }
        fileWatchers.removeAll()
        mainAreaController.tearDownAll()
        notificationOverlay.collapse(animated: false)
        if let token = notificationBusToken {
            notificationBus.unsubscribe(token)
            notificationBusToken = nil
        }
        notificationBus.invalidate()
        focusHistory.reset()
        cleanupTemporaryHookSettings()
    }

    private func cleanupTemporaryHookSettings() {
        let fm = FileManager.default
        for url in temporaryHookSettingsURLs {
            try? fm.removeItem(at: url)
        }
        temporaryHookSettingsURLs.removeAll()
    }

    private func prepareRestoredTerminals() {
        let phasmPath = isAgentControlEnabled ? PhasmAppDelegate.resolvePhasmCLIPath() : nil
        let needsPerSessionClaudeHooks: Bool = {
            guard let phasmPath else { return false }
            return !ClaudeHooksInstaller.isInstalled(expectedExecutablePath: phasmPath)
        }()

        for wsIndex in appState.workspaces.indices {
            let terminalTabIDs = appState.workspaces[wsIndex].terminalTabs().map(\.id)
            for tabID in terminalTabIDs {
                _ = appState.workspaces[wsIndex].updateTerminalSession(tabID: tabID) { session in
                    guard let rawBase = session.persistedInitialCommand?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !rawBase.isEmpty else {
                        return
                    }

                    var launchCommand = rawBase
                    if let extID = session.externalSessionID?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !extID.isEmpty {
                        launchCommand = AgentSessionResume.resumeCommand(
                            for: launchCommand,
                            externalSessionID: extID,
                            agentKind: session.externalAgentKind
                        )
                    }

                    if needsPerSessionClaudeHooks,
                       let phasmPath,
                       ClaudeHooksConfig.isClaudeCommand(rawBase) || session.externalAgentKind == .claude,
                       let settingsURL = self.writeClaudeHookSettings(sessionID: session.id, phasmPath: phasmPath) {
                        launchCommand = ClaudeHooksConfig.commandWithSettings(
                            launchCommand,
                            settingsFilePath: settingsURL.path
                        )
                    }

                    session.persistedInitialCommand = rawBase
                    session.initialCommand = launchCommand
                }
            }
        }
    }

    var isAgentControlEnabled: Bool {
        globalConfig.enableAgentControl || configs.values.contains(where: \.enableAgentControl)
    }

    func pluginAgentsWithHooks() -> [AgentPreset] {
        activeConfig.agents.filter {
            $0.installHooksCommand != nil || $0.uninstallHooksCommand != nil
        }
    }

    func containsTerminalSession(id sessionID: UUID) -> Bool {
        appState.workspaceID(forSessionID: sessionID) != nil
    }

    func containsWorkspace(id workspaceID: UUID) -> Bool {
        appState.workspaces.contains(where: { $0.id == workspaceID })
    }

    func containsWorkspace(containingFileURL fileURL: URL) -> Bool {
        let resolvedFilePath = fileURL.resolvingSymlinksInPath().path
        return appState.workspaces.contains { ws in
            let rootPath = ws.rootURL.resolvingSymlinksInPath().path
            let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
            return resolvedFilePath == rootPath || resolvedFilePath.hasPrefix(prefix)
        }
    }

    func terminalLocation(forSessionID sessionID: UUID) -> (workspaceID: UUID, tabID: UUID)? {
        guard let match = appState.allTerminalWorks().first(where: {
            $0.session.id == sessionID
                || $0.tabID == sessionID
                || $0.session.splitRoot.leafSessionIDs.contains(sessionID)
        }) else {
            return nil
        }
        return (match.workspaceID, match.tabID)
    }

    private func activeControlSocketPath() -> String? {
        guard isAgentControlEnabled else { return nil }
        return controlSocketPathProvider?()
    }

    private func terminalControlEnvironment(
        for workspace: WorkspaceContext,
        session: TerminalSession
    ) -> [String: String] {
        guard let socketPath = activeControlSocketPath() else {
            return [:]
        }

        var env: [String: String] = [
            "PHASM_SOCKET": socketPath,
            "PHASM_SESSION_ID": session.id.uuidString,
            "PHASM_WORKSPACE_ID": workspace.id.uuidString,
        ]

        if let phasmPath = PhasmAppDelegate.resolvePhasmCLIPath() {
            env["PHASM_CLI"] = phasmPath
            let binDir = URL(fileURLWithPath: phasmPath).deletingLastPathComponent().path
            let existingPath = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
            let pathComponents = existingPath.split(separator: ":").map(String.init)
            if !pathComponents.contains(binDir) {
                env["PATH"] = "\(binDir):\(existingPath)"
            }
        }

        return env
    }

    private func writeClaudeHookSettings(sessionID: UUID, phasmPath: String) -> URL? {
        guard let data = try? ClaudeHooksConfig.settingsJSONData(
            phasmExecutablePath: phasmPath,
            sessionID: sessionID,
            socketPath: activeControlSocketPath()
        ) else {
            return nil
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("phasm-claude-hooks-\(sessionID.uuidString).json", isDirectory: false)
        do {
            try data.write(to: url, options: .atomic)
            temporaryHookSettingsURLs.append(url)
            return url
        } catch {
            return nil
        }
    }

    func handleControlEvent(_ event: ControlAgentEvent) -> Bool {
        guard !isTerminating else {
            return false
        }
        let transition: (workspaceID: UUID, tabID: UUID, previousStatus: AgentSessionStatus, newStatus: AgentSessionStatus)?
        if let sessionID = event.sessionID {
            transition = appState.applyAgentEvent(event, matchingSessionID: sessionID)
        } else if let cwd = event.cwd {
            transition = appState.applyAgentEvent(
                event,
                matchingCWD: cwd,
                preferredAgentHint: event.externalAgentKind?.rawValue ?? "codex"
            )
        } else {
            transition = nil
        }
        guard let transition else {
            return false
        }

        postAgentStatusNotificationIfNeeded(transition: transition)
        handleTurnDiffTransition(
            workspaceID: transition.workspaceID,
            previousStatus: transition.previousStatus,
            newStatus: transition.newStatus
        )
        syncUI()
        return true
    }

    func handleProgramStatus(_ report: ProgramStatusReport, tabID: UUID) {
        guard !isTerminating else {
            return
        }
        guard let transition = appState.applyProgramStatus(report, matchingSessionID: tabID) else {
            return
        }
        postAgentStatusNotificationIfNeeded(transition: transition)
        handleTurnDiffTransition(
            workspaceID: transition.workspaceID,
            previousStatus: transition.previousStatus,
            newStatus: transition.newStatus
        )
        syncUI()
    }

    private func handleTurnDiffTransition(
        workspaceID: UUID,
        previousStatus: AgentSessionStatus,
        newStatus: AgentSessionStatus
    ) {
        guard let workspace = appState.workspaces.first(where: { $0.id == workspaceID }) else {
            return
        }
        let rootURL = workspace.rootURL
        guard gitStatuses[workspaceID] != nil
            || FileManager.default.fileExists(atPath: rootURL.appendingPathComponent(".git").path)
        else {
            return
        }
        var tracker = turnDiffTrackers[workspaceID] ?? WorkspaceTurnDiffTracker()
        let action = tracker.handleStatusTransition(from: previousStatus, to: newStatus)
        turnDiffTrackers[workspaceID] = tracker
        executeTurnDiffAction(action, workspaceID: workspaceID, rootURL: rootURL)
    }

    private func executeTurnDiffAction(
        _ action: WorkspaceTurnDiffAction,
        workspaceID: UUID,
        rootURL: URL
    ) {
        let service = gitService
        switch action {
        case .none:
            return

        case .captureBaseline:
            turnDiffBaselineTasks.removeValue(forKey: workspaceID)?.cancel()
            let generation = (turnDiffBaselineGenerations[workspaceID] ?? 0) &+ 1
            turnDiffBaselineGenerations[workspaceID] = generation
            turnDiffBaselineTasks[workspaceID] = Task(priority: .utility) { [weak self] in
                let treeSHA = try? await service.captureWorkingTreeSnapshot(in: rootURL)
                guard let self,
                      !Task.isCancelled,
                      !self.isTerminating,
                      self.turnDiffBaselineGenerations[workspaceID] == generation,
                      self.appState.workspaces.contains(where: { $0.id == workspaceID })
                else {
                    return
                }
                self.turnDiffBaselineTasks.removeValue(forKey: workspaceID)
                var tracker = self.turnDiffTrackers[workspaceID] ?? WorkspaceTurnDiffTracker()
                let nextAction = tracker.completeBaselineCapture(treeSHA: treeSHA)
                self.turnDiffTrackers[workspaceID] = tracker
                self.executeTurnDiffAction(nextAction, workspaceID: workspaceID, rootURL: rootURL)
            }

        case .captureAfter(let baselineTreeSHA, let finalize):
            turnDiffCaptureTasks.removeValue(forKey: workspaceID)?.cancel()
            let generation = (turnDiffCaptureGenerations[workspaceID] ?? 0) &+ 1
            turnDiffCaptureGenerations[workspaceID] = generation
            turnDiffCaptureTasks[workspaceID] = Task(priority: .utility) { [weak self] in
                let snapshot: GitTurnSnapshot?
                if let afterTreeSHA = try? await service.captureWorkingTreeSnapshot(in: rootURL),
                   !Task.isCancelled,
                   let files = try? await service.treeDiffFiles(
                       in: rootURL,
                       from: baselineTreeSHA,
                       to: afterTreeSHA
                   )
                {
                    snapshot = GitTurnSnapshot(
                        baselineTreeSHA: baselineTreeSHA,
                        afterTreeSHA: afterTreeSHA,
                        files: files,
                        isInProgress: !finalize
                    )
                } else {
                    snapshot = nil
                }
                guard let self,
                      !Task.isCancelled,
                      !self.isTerminating,
                      self.turnDiffCaptureGenerations[workspaceID] == generation,
                      self.appState.workspaces.contains(where: { $0.id == workspaceID })
                else {
                    return
                }
                self.turnDiffCaptureTasks.removeValue(forKey: workspaceID)
                guard let snapshot else { return }
                var tracker = self.turnDiffTrackers[workspaceID] ?? WorkspaceTurnDiffTracker()
                let previous = tracker.lastNonEmptySnapshot
                tracker.applyCapturedSnapshot(snapshot)
                self.turnDiffTrackers[workspaceID] = tracker
                if tracker.lastNonEmptySnapshot != previous {
                    self.syncUI()
                }
            }
        }
    }

    private func postAgentStatusNotificationIfNeeded(
        transition: (workspaceID: UUID, tabID: UUID, previousStatus: AgentSessionStatus, newStatus: AgentSessionStatus)
    ) {
        let isFocused = NSApp.isActive
            && (window?.isKeyWindow == true)
            && appState.activeWorkspaceID == transition.workspaceID
            && appState.activeWorkspace?.activeTab?.id == transition.tabID

        guard !isFocused,
              transition.previousStatus != transition.newStatus else {
            return
        }

        let work = appState.allTerminalWorks().first { $0.tabID == transition.tabID }
        let terminalTitle = work?.session.title ?? "Agent"
        guard let content = work?.session.agentState.notificationContent(terminalTitle: terminalTitle) else {
            return
        }
        onPostNotification?(
            content.title,
            content.body,
            transition.workspaceID,
            transition.tabID
        )
    }

    func handleControlOpen(path: String, line: Int?, column: Int?, sessionID: UUID?) -> ControlResponse {
        let fileURL = URL(fileURLWithPath: path).standardizedFileURL
        guard let workspaceID = resolveWorkspaceID(forFileURL: fileURL, sessionID: sessionID) else {
            return .failure("no workspace available")
        }
        appState.selectWorkspace(id: workspaceID)
        appState.updateWorkspace(id: workspaceID) { context in
            _ = context.openFile(fileURL, line: line, column: column)
        }
        applyTheme(activeConfig.theme)
        syncUI()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        return .success
    }

    func handleControlDiff(path: String, sessionID: UUID?) -> ControlResponse {
        let fileURL = URL(fileURLWithPath: path).standardizedFileURL
        guard let workspaceID = resolveWorkspaceID(forFileURL: fileURL, sessionID: sessionID) else {
            return .failure("no workspace available")
        }
        appState.selectWorkspace(id: workspaceID)
        var createdTab: MainTabItem?
        appState.updateWorkspace(id: workspaceID) { context in
            createdTab = context.openDiff(fileURL, staged: false)
        }
        applyTheme(activeConfig.theme)
        syncUI()
        if let createdTab {
            loadDiff(for: createdTab, in: workspaceID)
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        return .success
    }

    private func resolveWorkspaceID(forFileURL fileURL: URL, sessionID: UUID?) -> UUID? {
        if let sessionID, let wsID = appState.workspaceID(forSessionID: sessionID) {
            return wsID
        }
        let resolvedFilePath = fileURL.resolvingSymlinksInPath().path
        if let match = appState.workspaces.first(where: { ws in
            let rootPath = ws.rootURL.resolvingSymlinksInPath().path
            let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
            return resolvedFilePath == rootPath || resolvedFilePath.hasPrefix(prefix)
        }) {
            return match.id
        }
        return appState.activeWorkspaceID ?? appState.workspaces.first?.id
    }

    func jumpToNextAttentionTerminal() {
        let currentTabID = appState.activeWorkspace?.activeTab?.id
        guard let next = appState.nextAttentionTerminal(
            after: currentTabID,
            includeHookStatuses: isAgentControlEnabled
        ) else {
            return
        }
        focusTerminalWork(workspaceID: next.workspaceID, tabID: next.tabID)
    }

    var canNavigateFocusBack: Bool {
        focusHistory.canGoBack { appState.isFocusTargetAlive($0) }
    }

    var canNavigateFocusForward: Bool {
        focusHistory.canGoForward { appState.isFocusTargetAlive($0) }
    }

    func navigateFocusBack() {
        guard let target = focusHistory.goBack(isAlive: { appState.isFocusTargetAlive($0) }) else {
            return
        }
        applyFocusHistoryEntry(target)
    }

    func navigateFocusForward() {
        guard let target = focusHistory.goForward(isAlive: { appState.isFocusTargetAlive($0) }) else {
            return
        }
        applyFocusHistoryEntry(target)
    }

    private func recordCurrentFocusIfNeeded() {
        guard hasFinishedInit,
              !isReplayingFocusHistory,
              let workspace = appState.activeWorkspace,
              let activeTab = workspace.activeTab else {
            return
        }
        let leafID: UUID?
        if case .terminal(let session) = activeTab.kind {
            leafID = mainAreaController.activeLeafID(forTerminalTab: activeTab.id)
                ?? session.splitRoot.leafSessionIDs.first
        } else {
            leafID = nil
        }
        focusHistory.record(
            FocusHistoryEntry(
                workspaceID: workspace.id,
                tabID: activeTab.id,
                terminalLeafID: leafID
            )
        )
    }

    private func applyFocusHistoryEntry(_ entry: FocusHistoryEntry) {
        guard let wsIndex = appState.workspaces.firstIndex(where: { $0.id == entry.workspaceID }) else {
            return
        }
        isReplayingFocusHistory = true
        defer { isReplayingFocusHistory = false }

        appState.selectWorkspace(id: entry.workspaceID)
        var targetTab: MainTabItem?
        for group in appState.workspaces[wsIndex].mainPaneRoot.allTabGroups {
            if let tab = group.tabs.first(where: { $0.id == entry.tabID }) {
                appState.workspaces[wsIndex].mainPaneRoot.selectTab(id: entry.tabID, in: group.id)
                appState.workspaces[wsIndex].activeGroupID = group.id
                targetTab = tab
                break
            }
        }
        guard let targetTab else { return }

        if case .terminal = targetTab.kind {
            appState.workspaces[wsIndex].recordFocusedTerminal(tabID: targetTab.id)
            _ = appState.clearDoneAgentStatus(tabID: targetTab.id)
            clearTerminalBell(tabID: targetTab.id, syncAfter: false)
        }

        applyTheme(activeConfig.theme)
        syncUI()

        switch targetTab.kind {
        case .terminal(let session):
            let resolvedLeafID = entry.terminalLeafID
                ?? mainAreaController.activeLeafID(forTerminalTab: targetTab.id)
                ?? session.splitRoot.leafSessionIDs.first
            if entry.terminalLeafID == nil, let resolvedLeafID {
                focusHistory.replaceCurrent(
                    FocusHistoryEntry(
                        workspaceID: entry.workspaceID,
                        tabID: targetTab.id,
                        terminalLeafID: resolvedLeafID
                    )
                )
            }
            if let resolvedLeafID {
                mainAreaController.requestTerminalFocus(tabID: targetTab.id, leafID: resolvedLeafID)
            } else if let workspace = appState.activeWorkspace {
                mainAreaController.focusActiveTerminal(in: workspace)
            }
        case .file:
            mainAreaController.focusEditor(for: targetTab.id)
        default:
            if mainAreaController.isTerminalFirstResponder {
                window?.makeFirstResponder(window)
            }
        }
    }

    private func dirtyFileTabs(in workspaceID: UUID? = nil) -> [(workspaceID: UUID, tabID: UUID, fileURL: URL)] {
        var result: [(workspaceID: UUID, tabID: UUID, fileURL: URL)] = []
        var seenTabIDs = Set<UUID>()
        for workspace in appState.workspaces where workspaceID == nil || workspace.id == workspaceID {
            for group in workspace.mainPaneRoot.allTabGroups {
                for tab in group.tabs {
                    if case .file = tab.kind, tab.isDirty, let fileURL = tab.fileURL, seenTabIDs.insert(tab.id).inserted {
                        result.append((workspace.id, tab.id, fileURL))
                    }
                }
            }
        }
        return result
    }

    private func saveDirtyTabs(_ dirtyTabs: [(workspaceID: UUID, tabID: UUID, fileURL: URL)]) -> Bool {
        for item in dirtyTabs {
            guard let wsIndex = appState.workspaces.firstIndex(where: { $0.id == item.workspaceID }),
                  let content = mainAreaController.currentText(for: item.tabID)
            else { continue }

            do {
                try writeTabContent(content, to: item.fileURL, tabID: item.tabID, workspaceIndex: wsIndex)
            } catch {
                syncUI()
                showErrorAlert(error)
                return false
            }
        }
        syncUI()
        return true
    }

    private func writeTabContent(_ content: String, to fileURL: URL, tabID: UUID, workspaceIndex: Int) throws {
        appState.workspaces[workspaceIndex].agentTracker.recordEditorSave(for: fileURL)
        appState.workspaces[workspaceIndex].agentTracker.clearAgentTouch(for: fileURL)
        try content.write(to: fileURL, atomically: true, encoding: .utf8)
        appState.workspaces[workspaceIndex].markTabDirty(id: tabID, isDirty: false)
    }

    private func writeTabContentAsync(
        _ content: String,
        to fileURL: URL,
        tabID: UUID,
        workspaceIndex: Int,
        onSuccess: (@MainActor @Sendable () -> Void)? = nil,
        onError: (@MainActor @Sendable (Error) -> Void)? = nil
    ) {
        let wsID = appState.workspaces[workspaceIndex].id
        appState.workspaces[workspaceIndex].agentTracker.recordEditorSave(for: fileURL)
        appState.workspaces[workspaceIndex].agentTracker.clearAgentTouch(for: fileURL)

        Task { [weak self] in
            let writeError: Error? = await Task.detached(priority: .userInitiated) {
                do {
                    try content.write(to: fileURL, atomically: true, encoding: .utf8)
                    return nil
                } catch {
                    return error
                }
            }.value
            guard let self else { return }
            if let writeError {
                self.pendingSaveTabIDs.remove(tabID)
                onError?(writeError)
            } else {
                if let currentWSIndex = self.appState.workspaces.firstIndex(where: { $0.id == wsID }) {
                    let currentText = self.mainAreaController.currentText(for: tabID)
                    if currentText == nil || currentText == content {
                        self.appState.workspaces[currentWSIndex].markTabDirty(id: tabID, isDirty: false)
                    }
                }
                self.pendingSaveTabIDs.remove(tabID)
                onSuccess?()
            }
        }
    }

    private var activeConfig: PhasmConfig {
        guard let wsID = appState.activeWorkspaceID else { return globalConfig }
        return configs[wsID] ?? globalConfig
    }

    func promptOpenProject() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.canCreateDirectories = true
        panel.prompt = "Open"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        openDroppedURLs([url])
    }

    func createAndOpenScratchFile() {
        if appState.activeWorkspace == nil {
            let home = FileManager.default.homeDirectoryForCurrentUser
            _ = openOrSelectWorkspace(home, openDefaultTreeIfEmpty: false)
        }
        do {
            let url = try ScratchFileStore.createScratchFile()
            window?.makeKeyAndOrderFront(nil)
            openFileAndFocusEditor(url)
        } catch {
            showAlert(
                title: "Unable to Create Scratch File",
                message: error.localizedDescription,
                style: .warning
            )
        }
    }

    func openFileURLs() -> Set<URL> {
        var urls = Set<URL>()
        for workspace in appState.workspaces {
            for group in workspace.mainPaneRoot.allTabGroups {
                for tab in group.tabs {
                    if let fileURL = tab.fileURL {
                        urls.insert(fileURL.standardizedFileURL)
                    }
                }
            }
        }
        return urls
    }

    func promptNewFile() {
        if appState.activeWorkspace == nil {
            let home = FileManager.default.homeDirectoryForCurrentUser
            _ = openOrSelectWorkspace(home, openDefaultTreeIfEmpty: false)
        }
        guard let workspace = appState.activeWorkspace else { return }

        guard let rawPath = PhasmNamePrompt.run(
            title: "New File",
            subtitle: workspace.name,
            placeholder: "filename.swift",
            confirmTitle: "Create",
            relativeTo: window
        ) else { return }

        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if trimmed.hasPrefix("/") {
            showAlert(
                title: "Invalid File Path",
                message: "File path must be relative to the workspace root.",
                style: .warning
            )
            return
        }

        let relativePath = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !relativePath.isEmpty else { return }

        let components = relativePath.split(separator: "/", omittingEmptySubsequences: false)
        if components.contains("..") || components.contains(".") || components.contains("") {
            showAlert(
                title: "Invalid File Path",
                message: "File path cannot contain '..' or invalid path segments.",
                style: .warning
            )
            return
        }

        let rootURL = workspace.rootURL.standardizedFileURL
        let targetURL = rootURL.appendingPathComponent(relativePath).standardizedFileURL
        guard FileTreeOperations.isContained(targetURL, in: rootURL) else {
            showAlert(
                title: "Invalid File Path",
                message: "File path must stay inside the workspace root.",
                style: .warning
            )
            return
        }
        let parentDir = targetURL.deletingLastPathComponent()
        do {
            appState.updateActiveWorkspace { context in
                context.agentTracker.recordEditorSave(for: targetURL)
            }
            try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: targetURL.path) {
                try Data().write(to: targetURL)
            }
            openFileAndFocusEditor(targetURL)
            mainAreaController.refreshProjectTrees(in: workspace)
            refreshGitState(for: workspace.id, includeWorktrees: false)
        } catch {
            showErrorAlert(error)
        }
    }

    func openDroppedURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }

        var directories: [URL] = []
        var filesToOpen: [URL] = []

        for rawURL in urls {
            let url = rawURL.standardizedFileURL
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? url.hasDirectoryPath
            if isDirectory {
                directories.append(url)
            } else {
                filesToOpen.append(url)
            }
        }

        for dirURL in directories {
            _ = openOrSelectWorkspace(dirURL, openDefaultTreeIfEmpty: true)
        }

        if !filesToOpen.isEmpty {
            if appState.activeWorkspace == nil, let parent = filesToOpen.first?.deletingLastPathComponent() {
                _ = openOrSelectWorkspace(parent, openDefaultTreeIfEmpty: false)
            }
            appState.updateActiveWorkspace { context in
                for fileURL in filesToOpen {
                    context.openFile(fileURL)
                }
            }
        }

        syncUI()
    }

    func showQuickOpen() {
        guard let workspace = appState.activeWorkspace else { return }
        quickOpenIndexTask?.cancel()
        let rootURL = workspace.rootURL
        let ignoredNames = Set(activeConfig.ignoredDirectories)
        quickOpenController.show(
            mode: .projectFiles,
            relativeTo: window,
            rootURL: rootURL,
            entries: [],
            recentAndAgentFiles: workspace.recentAndAgentFiles(),
            agentTouchedPaths: workspace.agentTracker.agentTouchedPaths,
            isIndexing: true
        )
        quickOpenIndexTask = Task { [weak self] in
            let entries = await Task.detached(priority: .userInitiated) {
                ProjectFileIndex.collectFiles(
                    in: rootURL,
                    ignoredNames: ignoredNames
                )
            }.value
            guard let self, !Task.isCancelled else { return }
            self.quickOpenController.updateProjectEntries(
                entries,
                for: rootURL,
                isIndexing: false
            )
        }
    }

    func toggleSearchEverywhere() {
        if searchEverywhereController.isVisible {
            searchEverywhereController.closePanel()
        } else {
            showSearchEverywhere()
        }
    }

    func showSearchEverywhere() {
        guard let workspace = appState.activeWorkspace else { return }
        searchEverywhereIndexTask?.cancel()
        let rootURL = workspace.rootURL
        let ignoredNames = Set(activeConfig.ignoredDirectories)
        searchEverywhereController.show(
            relativeTo: window,
            rootURL: rootURL,
            files: [],
            symbols: [],
            agentTouchedPaths: workspace.agentTracker.agentTouchedPaths,
            isIndexing: true
        )
        searchEverywhereIndexTask = Task { [weak self] in
            let files = await Task.detached(priority: .userInitiated) {
                ProjectFileIndex.collectFiles(
                    in: rootURL,
                    ignoredNames: ignoredNames
                )
            }.value
            guard let self, !Task.isCancelled else { return }
            self.searchEverywhereController.updateEntries(
                files: files,
                symbols: [],
                for: rootURL,
                isIndexing: true
            )
            let symbols = await Task.detached(priority: .userInitiated) {
                ProjectSymbolIndex.collectSymbols(
                    in: rootURL,
                    files: files,
                    ignoredNames: ignoredNames
                )
            }.value
            guard !Task.isCancelled else { return }
            self.searchEverywhereController.updateEntries(
                files: files,
                symbols: symbols,
                for: rootURL,
                isIndexing: false
            )
        }
    }

    private func installShiftShiftMonitor() {
        shiftEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
            guard let self else { return event }
            if self.handleKeyWindowShortcut(event) {
                return nil
            }
            self.handleShiftShiftEvent(event)
            return event
        }
    }

    private func handleKeyWindowShortcut(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, window?.isKeyWindow == true else { return false }
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let rawKey = event.charactersIgnoringModifiers ?? ""
        let f12Key = String(UnicodeScalar(NSF12FunctionKey)!)
        if mods == .option && (rawKey == f12Key || event.keyCode == 111) {
            shiftPressInProgress = false
            lastShiftTapTime = 0
            toggleSidebar(section: .workspaces)
            return true
        }
        return false
    }

    private func handleShiftShiftEvent(_ event: NSEvent) {
        let isRelevantWindowKey = (window?.isKeyWindow == true) || (searchEverywhereController.window?.isKeyWindow == true)
        guard isRelevantWindowKey else {
            shiftPressInProgress = false
            lastShiftTapTime = 0
            return
        }

        if event.type == .keyDown {
            shiftPressInProgress = false
            lastShiftTapTime = 0
            return
        }

        guard event.type == .flagsChanged else { return }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let forbiddenModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .function]
        guard modifiers.isDisjoint(with: forbiddenModifiers) else {
            shiftPressInProgress = false
            lastShiftTapTime = 0
            return
        }

        let isShiftKey = event.keyCode == 56 || event.keyCode == 60
        guard isShiftKey else {
            shiftPressInProgress = false
            lastShiftTapTime = 0
            return
        }

        if modifiers.contains(.shift) {
            shiftPressInProgress = true
        } else if shiftPressInProgress {
            shiftPressInProgress = false
            let now = event.timestamp
            if lastShiftTapTime > 0 && (now - lastShiftTapTime) <= 0.35 {
                lastShiftTapTime = 0
                toggleSearchEverywhere()
            } else {
                lastShiftTapTime = now
            }
        }
    }

    func showRecentAndAgentFiles() {
        guard let workspace = appState.activeWorkspace else { return }
        quickOpenIndexTask?.cancel()
        quickOpenIndexTask = nil
        quickOpenController.show(
            mode: .recentAndAgent,
            relativeTo: window,
            rootURL: workspace.rootURL,
            entries: [],
            recentAndAgentFiles: workspace.recentAndAgentFiles(),
            agentTouchedPaths: workspace.agentTracker.agentTouchedPaths
        )
    }

    func showFindInFiles() {
        guard let workspace = appState.activeWorkspace else { return }
        findInFilesController.show(
            relativeTo: window,
            rootURL: workspace.rootURL,
            ignoredDirectories: activeConfig.ignoredDirectories
        )
    }

    func showCommandPalette() {
        let workspace = appState.activeWorkspace
        let socketPath = activeControlSocketPath()
        let context: PluginActionContextData
        if let workspace,
           let editorContext = mainAreaController.activeEditorActionContext(in: workspace, socketPath: socketPath) {
            context = editorContext
        } else {
            context = PluginActionContextData(
                workspaceRoot: workspace?.rootURL,
                socketPath: socketPath
            )
        }

        var activeContexts: Set<PluginActionContext> = [.global]
        if context.fileURL != nil {
            activeContexts.insert(.editor)
        }
        let matching = activeConfig.actions.filter {
            $0.matches(contexts: activeContexts, fileURL: context.fileURL)
        }
        commandPaletteController.show(
            relativeTo: window,
            actions: matching,
            pluginViews: activeConfig.pluginViews,
            themes: availableThemePalettes,
            activeTheme: currentTheme,
            includeGitFileCommands: canShowGitHistoryForActiveFile,
            canNavigateBack: canNavigateFocusBack,
            canNavigateForward: canNavigateFocusForward,
            cookbookIndex: cookbookIndexProvider?()
        )
    }

    private func openPluginView(_ pluginView: PluginView) {
        guard appState.activeWorkspace != nil else { return }
        appState.updateActiveWorkspace { context in
            _ = context.openPluginView(pluginView)
        }
        syncUI()
    }

    private func runPluginActionFromPalette(_ action: PluginAction) {
        let workspace = appState.activeWorkspace
        let socketPath = activeControlSocketPath()
        let context: PluginActionContextData
        if let workspace,
           let editorContext = mainAreaController.activeEditorActionContext(in: workspace, socketPath: socketPath) {
            context = editorContext
        } else {
            context = PluginActionContextData(
                workspaceRoot: workspace?.rootURL,
                socketPath: socketPath
            )
        }
        runPluginAction(action, context: context)
    }

    private func runEditorPluginAction(editorTabID: UUID, action: PluginAction) {
        guard let workspace = appState.workspaces.first(where: { $0.mainPaneRoot.tab(withID: editorTabID) != nil }) else {
            return
        }
        let socketPath = activeControlSocketPath()
        let context = mainAreaController.editorActionContext(
            for: editorTabID,
            in: workspace,
            socketPath: socketPath
        ) ?? PluginActionContextData(
            workspaceRoot: workspace.rootURL,
            socketPath: socketPath
        )
        runPluginAction(action, context: context)
    }

    private func runFileTreePluginAction(_ action: PluginAction, targetURL: URL?) {
        let workspace = appState.activeWorkspace
        let context = PluginActionContextData(
            workspaceRoot: workspace?.rootURL,
            fileURL: targetURL,
            socketPath: activeControlSocketPath()
        )
        runPluginAction(action, context: context)
    }

    private func runPluginAction(_ action: PluginAction, context: PluginActionContextData) {
        if action.inTerminal {
            let cmd = PluginActionService.terminalCommand(for: action, context: context)
            if let workspace = appState.activeWorkspace,
               let tabID = workspace.preferredTerminalTabID() {
                _ = pasteTextToTerminal(cmd + "\n", tabID: tabID, in: workspace.id)
                return
            }

            if appState.activeWorkspace == nil {
                _ = openOrSelectWorkspace(
                    context.workspaceRoot ?? FileManager.default.homeDirectoryForCurrentUser,
                    openDefaultTreeIfEmpty: false
                )
            }
            guard let workspace = appState.activeWorkspace else { return }
            let session = TerminalSession(
                title: action.name,
                workingDirectory: context.workspaceRoot ?? workspace.rootURL,
                foregroundProcess: action.name,
                activity: .running,
                initialCommand: cmd
            )
            var createdTabID: UUID?
            appState.updateActiveWorkspace { ctx in
                let tab = ctx.openTerminal(session)
                createdTabID = tab.id
            }
            syncUI()
            if let createdTabID {
                mainAreaController.requestTerminalFocus(tabID: createdTabID, leafID: session.id)
            }
            return
        }

        Task { [weak self] in
            do {
                _ = try await PluginActionService.runBackground(action: action, context: context)
            } catch {
                await MainActor.run {
                    self?.showAlert(
                        title: "Action Failed: \(action.name)",
                        message: error.localizedDescription,
                        style: .warning
                    )
                }
            }
        }
    }

    func saveActiveFile() {
        guard let workspace = appState.activeWorkspace else { return }
        mainAreaController.saveActiveDocument(in: workspace)
    }

    func closeActiveTab() {
        guard let workspace = appState.activeWorkspace else { return }
        if mainAreaController.isTerminalFirstResponder,
           let pair = mainAreaController.activeTerminalTabAndLeaf(in: workspace) {
            closeTerminalLeaf(tabID: pair.tabID, leafID: pair.leafID, requireConfirmation: true)
            return
        }
        guard let activeGroup = workspace.activeGroup else { return }
        if let activeTab = activeGroup.activeTab {
            closeTab(groupID: activeGroup.id, tabID: activeTab.id)
        } else if workspace.mainPaneRoot.allTabGroups.count > 1 {
            closeGroup(groupID: activeGroup.id)
        }
    }

    func commitFromShortcut() {
        guard let workspace = appState.activeWorkspace else { return }
        if mainAreaController.isTerminalFirstResponder {
            mainAreaController.clearActiveTerminal(in: workspace)
            return
        }
        if !appState.isSidebarVisible || !appState.visibleSections.contains(.git) || activeGitTab != .changes {
            appState.isSidebarVisible = true
            appState.visibleSections.insert(.git)
            appState.focusedSection = .git
            activeGitTab = .changes
            syncUI()
            leftController.focusCommitInput()
            return
        }
        leftController.submitCommitFromShortcut()
    }

    func amendLastCommitFromMenu() {
        guard appState.activeWorkspace != nil else { return }
        if !appState.isSidebarVisible || !appState.visibleSections.contains(.git) || activeGitTab != .changes {
            appState.isSidebarVisible = true
            appState.visibleSections.insert(.git)
            appState.focusedSection = .git
            activeGitTab = .changes
            syncUI()
        }
        leftController.amendCommitFromMenu()
    }

    private var isGitHistoryVisible: Bool {
        appState.isSidebarVisible && appState.visibleSections.contains(.git) && activeGitTab == .history
    }

    var canSendSelectionToAgent: Bool {
        guard let workspace = appState.activeWorkspace else { return false }
        return !mainAreaController.isTerminalFirstResponder && mainAreaController.canSendEditorSelection(in: workspace)
    }

    var canFormatActiveDocument: Bool {
        guard let workspace = appState.activeWorkspace else { return false }
        return !mainAreaController.isTerminalFirstResponder && mainAreaController.canFormatActiveDocument(in: workspace)
    }

    var canEditActiveDocument: Bool {
        canFormatActiveDocument
    }

    var isEditorFirstResponder: Bool {
        guard let workspace = appState.activeWorkspace else { return false }
        return !mainAreaController.isTerminalFirstResponder && mainAreaController.isEditorFirstResponder(in: workspace)
    }

    var canToggleMarkdownPreview: Bool {
        guard let workspace = appState.activeWorkspace else { return false }
        return !mainAreaController.isTerminalFirstResponder
            && mainAreaController.canToggleMarkdownPreview(in: workspace)
    }

    var canGitBlameLine: Bool {
        guard let workspace = appState.activeWorkspace,
              gitStatuses[workspace.id] != nil,
              !mainAreaController.isTerminalFirstResponder,
              let tabID = mainAreaController.activeEditorTabID(in: workspace),
              let editor = mainAreaController.editorController(for: tabID)
        else {
            return false
        }
        return editor.isEditableTextDocument
    }

    var canShowGitHistoryForActiveFile: Bool {
        guard let workspace = appState.activeWorkspace,
              gitStatuses[workspace.id] != nil,
              !mainAreaController.isTerminalFirstResponder
        else {
            return false
        }
        if let tabID = mainAreaController.activeEditorTabID(in: workspace),
           let tab = workspace.mainPaneRoot.tab(withID: tabID),
           tab.fileURL != nil {
            return true
        }
        if let activeTab = workspace.activeTab, activeTab.fileURL != nil {
            switch activeTab.kind {
            case .file, .diff, .commitDiff, .turnDiff:
                return true
            case .compareFiles, .pushPreview, .projectTree, .terminal, .pluginView:
                return false
            }
        }
        return false
    }

    func showGitBlameForActiveLine() {
        guard let workspace = appState.activeWorkspace,
              gitStatuses[workspace.id] != nil,
              let tabID = mainAreaController.activeEditorTabID(in: workspace),
              let editor = mainAreaController.editorController(for: tabID),
              let ctx = editor.currentBlameContext(),
              let relPath = PathUtilities.relativePath(for: ctx.fileURL, rootURL: workspace.rootURL),
              !relPath.isEmpty
        else {
            return
        }

        let rootURL = workspace.rootURL
        let service = gitService
        let line = ctx.line
        let content = ctx.content
        let fileURL = ctx.fileURL
        let anchorView = ctx.anchorView
        let anchorRect = ctx.anchorRect

        gitBlameGeneration &+= 1
        let generation = gitBlameGeneration

        Task { [weak self] in
            let result: Result<GitBlameLine?, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    let blame = try await service.blameLine(
                        in: rootURL,
                        path: relPath,
                        line: line,
                        contents: content
                    )
                    return .success(blame)
                } catch {
                    return .failure(error)
                }
            }.value

            guard let self, self.gitBlameGeneration == generation else { return }

            switch result {
            case .success(let blame?):
                self.activeBlamePopover?.close()
                let popover = GitBlamePopoverController(blame: blame)
                popover.onShowCommit = { [weak self] in
                    self?.showCommitFromBlame(
                        commitHash: blame.hash,
                        shortHash: blame.shortHash,
                        subject: blame.summary,
                        fileURL: fileURL
                    )
                }
                popover.onSendToAgent = { [weak self] in
                    self?.sendCommitToAgent(
                        shortHash: blame.shortHash,
                        subject: blame.summary,
                        fileURL: fileURL,
                        line: blame.lineNumber
                    )
                }
                self.activeBlamePopover = popover
                if anchorView.window != nil {
                    popover.show(relativeTo: anchorRect, of: anchorView, preferredEdge: .maxY)
                }
            case .success(nil):
                self.showAlert(
                    title: "Git Blame Unavailable",
                    message: "No blame information was found for line \(line)."
                )
            case .failure(let error):
                self.showAlert(
                    title: "Git Blame Unavailable",
                    message: error.localizedDescription
                )
            }
        }
    }

    func showGitHistoryForActiveFile() {
        guard let workspace = appState.activeWorkspace else { return }
        if let tabID = mainAreaController.activeEditorTabID(in: workspace),
           let tab = workspace.mainPaneRoot.tab(withID: tabID),
           let fileURL = tab.fileURL {
            showGitHistoryForFile(fileURL)
            return
        }
        if let activeTab = workspace.activeTab, let fileURL = activeTab.fileURL {
            showGitHistoryForFile(fileURL)
        }
    }

    var isMarkdownPreviewActive: Bool {
        guard let workspace = appState.activeWorkspace else { return false }
        return mainAreaController.isMarkdownPreviewActive(in: workspace)
    }

    func toggleMarkdownPreviewInActiveEditor() {
        guard let workspace = appState.activeWorkspace, !mainAreaController.isTerminalFirstResponder else { return }
        mainAreaController.toggleMarkdownPreview(in: workspace)
    }

    func toggleLineCommentInActiveEditor() {
        guard let workspace = appState.activeWorkspace, !mainAreaController.isTerminalFirstResponder else { return }
        mainAreaController.toggleLineComment(in: workspace)
    }

    func moveLinesInActiveEditor(_ direction: LineMoveDirection) {
        guard let workspace = appState.activeWorkspace, !mainAreaController.isTerminalFirstResponder else { return }
        mainAreaController.moveLines(direction, in: workspace)
    }

    func showFindBarInActiveEditor(replace: Bool) {
        guard let workspace = appState.activeWorkspace, !mainAreaController.isTerminalFirstResponder else { return }
        mainAreaController.showFindBar(replace: replace, in: workspace)
    }

    func findNextInActiveEditor() {
        guard let workspace = appState.activeWorkspace, !mainAreaController.isTerminalFirstResponder else { return }
        mainAreaController.findNextMatch(in: workspace)
    }

    func findPreviousInActiveEditor() {
        guard let workspace = appState.activeWorkspace, !mainAreaController.isTerminalFirstResponder else { return }
        mainAreaController.findPreviousMatch(in: workspace)
    }

    func showGoToLineInActiveEditor() {
        guard let workspace = appState.activeWorkspace, !mainAreaController.isTerminalFirstResponder else { return }
        mainAreaController.showGoToLineBar(in: workspace)
    }

    func addNextOccurrenceInActiveEditor() {
        guard let workspace = appState.activeWorkspace, !mainAreaController.isTerminalFirstResponder else { return }
        mainAreaController.addNextOccurrence(in: workspace)
    }

    func addCursorVerticallyInActiveEditor(_ direction: LineMoveDirection) {
        guard let workspace = appState.activeWorkspace, !mainAreaController.isTerminalFirstResponder else { return }
        mainAreaController.addCursorVertically(direction, in: workspace)
    }

    func foldAtCursorInActiveEditor() {
        guard let workspace = appState.activeWorkspace, !mainAreaController.isTerminalFirstResponder else { return }
        mainAreaController.foldAtCursor(in: workspace)
    }

    func unfoldAtCursorInActiveEditor() {
        guard let workspace = appState.activeWorkspace, !mainAreaController.isTerminalFirstResponder else { return }
        mainAreaController.unfoldAtCursor(in: workspace)
    }

    func foldAllInActiveEditor() {
        guard let workspace = appState.activeWorkspace, !mainAreaController.isTerminalFirstResponder else { return }
        mainAreaController.foldAll(in: workspace)
    }

    func unfoldAllInActiveEditor() {
        guard let workspace = appState.activeWorkspace, !mainAreaController.isTerminalFirstResponder else { return }
        mainAreaController.unfoldAll(in: workspace)
    }

    func formatActiveDocument() {
        guard let workspace = appState.activeWorkspace,
              let tabID = mainAreaController.activeEditorTabID(in: workspace),
              let tab = workspace.mainPaneRoot.tab(withID: tabID),
              let fileURL = tab.fileURL,
              let content = mainAreaController.currentText(for: tabID)
        else { return }

        guard !formattingTabIDs.contains(tabID) else { return }

        let wsID = workspace.id
        let rootURL = workspace.rootURL
        let config = configs[wsID] ?? globalConfig

        guard let formatter = config.formatter(for: fileURL, forSave: false) else {
            let ext = fileURL.pathExtension.isEmpty ? fileURL.lastPathComponent : ".\(fileURL.pathExtension)"
            showAlert(
                title: "No Formatter Configured",
                message: "No formatter is configured for \(ext). Add a [[formatters]] entry in ~/.config/phasm/config.toml or .phasm.toml."
            )
            return
        }

        formattingTabIDs.insert(tabID)
        Task { @MainActor [weak self] in
            defer {
                if let self {
                    self.formattingTabIDs.remove(tabID)
                    if self.pendingSaveTabIDs.remove(tabID) != nil,
                       let currentWSIndex = self.appState.workspaces.firstIndex(where: { $0.mainPaneRoot.tab(withID: tabID) != nil }),
                       let currentTab = self.appState.workspaces[currentWSIndex].mainPaneRoot.tab(withID: tabID),
                       let currentFileURL = currentTab.fileURL,
                       let latestText = self.mainAreaController.currentText(for: tabID) {
                        self.finishSavingTab(
                            content: latestText,
                            to: currentFileURL,
                            tabID: tabID,
                            workspaceIndex: currentWSIndex
                        )
                    }
                }
            }
            do {
                let formatted = try await CLIFormatterService.format(
                    text: content,
                    fileURL: fileURL,
                    workspaceRoot: rootURL,
                    formatter: formatter
                )
                guard let self else { return }
                guard self.mainAreaController.currentText(for: tabID) == content else { return }
                if formatted != content {
                    self.mainAreaController.replaceBufferTextPreservingCursor(
                        for: tabID,
                        text: formatted,
                        markDirty: true
                    )
                }
            } catch {
                self?.showAlert(
                    title: "Formatter Failed (\(formatter.name))",
                    message: error.localizedDescription,
                    style: .warning
                )
            }
        }
    }

    func sendSelectionToAgent() {
        guard let workspace = appState.activeWorkspace,
              let reference = mainAreaController.activeEditorSelectionReference(in: workspace) else {
            return
        }
        guard let targetTabID = workspace.preferredTerminalTabID() else {
            showAlert(
                title: "No Open Terminal",
                message: "Open a terminal in this workspace before sending an editor selection to an agent."
            )
            return
        }
        _ = pasteTextToTerminal(reference, tabID: targetTabID, in: workspace.id)
    }

    func sendCommitToAgent(
        shortHash: String,
        subject: String,
        fileURL: URL? = nil,
        line: Int? = nil
    ) {
        guard let workspace = appState.activeWorkspace else { return }
        let reference: String
        if let fileURL {
            reference = InlineReviewFormatter.formatCommitFileReference(
                fileURL: fileURL,
                workspaceRoot: workspace.rootURL,
                lineRange: line.map { $0...$0 },
                shortHash: shortHash,
                subject: subject
            )
        } else {
            reference = InlineReviewFormatter.formatCommitReference(
                shortHash: shortHash,
                subject: subject
            )
        }
        guard let targetTabID = workspace.preferredTerminalTabID() else {
            showAlert(
                title: "No Open Terminal",
                message: "Open a terminal in this workspace before sending commit context to an agent."
            )
            return
        }
        _ = pasteTextToTerminal(reference, tabID: targetTabID, in: workspace.id)
    }

    func loadGitHistory(for workspaceID: UUID, append: Bool) {
        guard let workspace = appState.workspaces.first(where: { $0.id == workspaceID }),
              gitStatuses[workspaceID] != nil
        else {
            return
        }

        var state = gitHistoryStates[workspaceID] ?? GitHistoryViewState()
        let skip = append ? state.commits.count : 0
        let fileFilterPath = state.fileFilterPath
        let pageSize = gitHistoryPageSize
        let rootURL = workspace.rootURL
        let service = gitService

        state.isLoading = true
        state.errorMessage = nil
        if !append {
            state.commits = []
            state.hasMore = false
        }
        gitHistoryStates[workspaceID] = state
        syncUI()

        let generation = (gitHistoryGenerations[workspaceID] ?? 0) &+ 1
        gitHistoryGenerations[workspaceID] = generation

        Task { [weak self] in
            let result: Result<[GitCommitSummary], Error> = await Task.detached(priority: .userInitiated) {
                do {
                    let commits = try await service.commitLog(
                        in: rootURL,
                        limit: pageSize,
                        skip: skip,
                        path: fileFilterPath
                    )
                    return .success(commits)
                } catch {
                    return .failure(error)
                }
            }.value

            guard let self,
                  self.gitHistoryGenerations[workspaceID] == generation,
                  self.appState.workspaces.contains(where: { $0.id == workspaceID })
            else {
                return
            }

            var updated = self.gitHistoryStates[workspaceID] ?? GitHistoryViewState()
            updated.isLoading = false
            switch result {
            case .success(let fetched):
                if append {
                    let existingHashes = Set(updated.commits.map(\.hash))
                    let unique = fetched.filter { !existingHashes.contains($0.hash) }
                    updated.commits.append(contentsOf: unique)
                } else {
                    updated.commits = fetched
                }
                updated.hasMore = fetched.count >= pageSize
                updated.errorMessage = nil
            case .failure(let error):
                updated.hasMore = false
                updated.errorMessage = "Unable to load history: \(error.localizedDescription)"
            }
            self.gitHistoryStates[workspaceID] = updated
            self.syncUI()
        }
    }

    private func toggleExpandHistoryCommit(_ commit: GitCommitSummary) {
        guard let workspace = appState.activeWorkspace else { return }
        let wsID = workspace.id
        var state = gitHistoryStates[wsID] ?? GitHistoryViewState()

        if state.expandedCommitHash == commit.hash {
            state.expandedCommitHash = nil
            gitHistoryStates[wsID] = state
            syncUI()
            return
        }

        state.expandedCommitHash = commit.hash
        if state.commitFilesByHash[commit.hash] != nil {
            gitHistoryStates[wsID] = state
            syncUI()
            return
        }

        state.loadingCommitFilesHash = commit.hash
        gitHistoryStates[wsID] = state
        syncUI()
        loadCommitFiles(for: commit.hash, in: wsID, rootURL: workspace.rootURL)
    }

    private func loadCommitFiles(for commitHash: String, in workspaceID: UUID, rootURL: URL) {
        let service = gitService
        let generation = (gitCommitFilesGenerations[workspaceID] ?? 0) &+ 1
        gitCommitFilesGenerations[workspaceID] = generation

        Task { [weak self] in
            let files: [GitCommitFileChange] = await Task.detached(priority: .userInitiated) {
                (try? await service.commitFiles(in: rootURL, hash: commitHash)) ?? []
            }.value

            guard let self,
                  self.gitCommitFilesGenerations[workspaceID] == generation,
                  self.appState.workspaces.contains(where: { $0.id == workspaceID })
            else {
                return
            }

            var updated = self.gitHistoryStates[workspaceID] ?? GitHistoryViewState()
            updated.commitFilesByHash[commitHash] = files
            if updated.loadingCommitFilesHash == commitHash {
                updated.loadingCommitFilesHash = nil
            }
            self.gitHistoryStates[workspaceID] = updated
            self.syncUI()
        }
    }

    private func openCommitFileDiff(commit: GitCommitSummary, file: GitCommitFileChange) {
        guard let wsID = appState.activeWorkspaceID else { return }
        var openedTab: MainTabItem?
        appState.updateWorkspace(id: wsID) { context in
            openedTab = context.openCommitDiff(
                commitHash: commit.hash,
                shortHash: commit.shortHash,
                subject: commit.subject,
                path: file.path
            )
        }
        syncUI()
        if let openedTab {
            loadDiff(for: openedTab, in: wsID)
        }
    }

    func showGitHistoryForFile(_ fileURL: URL) {
        guard let workspace = appState.activeWorkspace else { return }
        guard gitStatuses[workspace.id] != nil else {
            showAlert(title: "Not a Git Repository", message: "The active workspace is not a Git repository.")
            return
        }
        guard let relPath = PathUtilities.relativePath(for: fileURL, rootURL: workspace.rootURL), !relPath.isEmpty else {
            return
        }

        activeGitTab = .history
        appState.isSidebarVisible = true
        appState.visibleSections.insert(.git)
        appState.focusedSection = .git

        var state = gitHistoryStates[workspace.id] ?? GitHistoryViewState()
        state.fileFilterPath = relPath
        state.expandedCommitHash = nil
        gitHistoryStates[workspace.id] = state
        syncUI()
        loadGitHistory(for: workspace.id, append: false)
    }

    private func clearGitHistoryFileFilter() {
        guard let wsID = appState.activeWorkspaceID else { return }
        var state = gitHistoryStates[wsID] ?? GitHistoryViewState()
        guard state.fileFilterPath != nil else { return }
        state.fileFilterPath = nil
        state.expandedCommitHash = nil
        gitHistoryStates[wsID] = state
        loadGitHistory(for: wsID, append: false)
    }

    func showCommitFromBlame(commitHash: String, shortHash: String, subject: String, fileURL: URL) {
        guard let workspace = appState.activeWorkspace else { return }
        let wsID = workspace.id
        let rootURL = workspace.rootURL
        guard let relPath = PathUtilities.relativePath(for: fileURL, rootURL: rootURL), !relPath.isEmpty else {
            return
        }

        var openedTab: MainTabItem?
        appState.updateWorkspace(id: wsID) { context in
            openedTab = context.openCommitDiff(
                commitHash: commitHash,
                shortHash: shortHash,
                subject: subject,
                path: relPath
            )
        }

        activeGitTab = .history
        appState.isSidebarVisible = true
        appState.visibleSections.insert(.git)
        appState.focusedSection = .git

        var state = gitHistoryStates[wsID] ?? GitHistoryViewState()
        let wasFileFiltered = state.fileFilterPath != nil
        state.fileFilterPath = nil
        if wasFileFiltered {
            state.commits = []
            state.hasMore = false
            state.isLoading = true
        }
        state.expandedCommitHash = commitHash
        let needsFiles = state.commitFilesByHash[commitHash] == nil
        if needsFiles {
            state.loadingCommitFilesHash = commitHash
        }
        let alreadyInCommits = state.commits.contains(where: { $0.hash == commitHash })
        gitHistoryStates[wsID] = state
        syncUI()

        if let openedTab {
            loadDiff(for: openedTab, in: wsID)
        }
        if needsFiles {
            loadCommitFiles(for: commitHash, in: wsID, rootURL: rootURL)
        }

        if alreadyInCommits && !wasFileFiltered {
            leftController.revealCommitInHistory(hash: commitHash)
            return
        }

        let service = gitService
        let pageSize = gitHistoryPageSize
        let generation = (gitHistoryGenerations[wsID] ?? 0) &+ 1
        gitHistoryGenerations[wsID] = generation

        Task { [weak self] in
            let fetched: (commits: [GitCommitSummary], target: GitCommitSummary?) = await Task.detached(priority: .userInitiated) {
                let log = (try? await service.commitLog(in: rootURL, limit: pageSize, skip: 0)) ?? []
                let target = log.contains(where: { $0.hash == commitHash })
                    ? nil
                    : (try? await service.commitSummary(in: rootURL, hash: commitHash))
                return (log, target)
            }.value

            guard let self,
                  self.gitHistoryGenerations[wsID] == generation,
                  self.appState.workspaces.contains(where: { $0.id == wsID })
            else {
                return
            }

            var updated = self.gitHistoryStates[wsID] ?? GitHistoryViewState()
            var commits = fetched.commits
            if let target = fetched.target, !commits.contains(where: { $0.hash == target.hash }) {
                commits.insert(target, at: 0)
            }
            updated.commits = commits
            updated.hasMore = fetched.commits.count >= pageSize
            updated.isLoading = false
            updated.expandedCommitHash = commitHash
            self.gitHistoryStates[wsID] = updated
            self.syncUI()
            self.leftController.revealCommitInHistory(hash: commitHash)
        }
    }

    private func sendEditorSelectionToTerminal(editorTabID: UUID, targetTerminalTabID: UUID) {
        guard let workspace = appState.workspaces.first(where: { $0.mainPaneRoot.tab(withID: editorTabID) != nil }),
              let reference = mainAreaController.editorSelectionReference(for: editorTabID, in: workspace) else {
            return
        }
        _ = pasteTextToTerminal(reference, tabID: targetTerminalTabID, in: workspace.id)
    }

    private func sendReferenceToTerminal(_ reference: String, targetTabID: UUID) {
        guard let workspace = appState.workspaces.first(where: { $0.mainPaneRoot.tab(withID: targetTabID) != nil })
            ?? appState.activeWorkspace else {
            return
        }
        _ = pasteTextToTerminal(reference, tabID: targetTabID, in: workspace.id)
    }

    private func sendFileURLsToTerminal(_ urls: [URL], fromTabID tabID: UUID? = nil, targetTerminalTabID: UUID) {
        let workspace = tabID.flatMap { id in
            appState.workspaces.first(where: { $0.mainPaneRoot.tab(withID: id) != nil })
        } ?? appState.workspaces.first(where: { $0.mainPaneRoot.tab(withID: targetTerminalTabID) != nil })
          ?? appState.activeWorkspace
        guard let workspace,
              let reference = InlineReviewFormatter.formatFileReferences(
                  fileURLs: urls,
                  workspaceRoot: workspace.rootURL
              ) else {
            return
        }
        _ = pasteTextToTerminal(reference, tabID: targetTerminalTabID, in: workspace.id)
    }

    private func revealFileInProjectTree(_ fileURL: URL, fromEditorTabID editorTabID: UUID) {
        guard let workspace = appState.workspaces.first(where: { $0.mainPaneRoot.tab(withID: editorTabID) != nil })
            ?? appState.activeWorkspace else {
            return
        }
        var treeTabID: UUID?
        appState.selectWorkspace(id: workspace.id)
        appState.updateWorkspace(id: workspace.id) { context in
            let treeTab = context.openProjectTree()
            treeTabID = treeTab.id
        }
        syncUI()
        if let treeTabID {
            mainAreaController.revealFile(at: fileURL, inProjectTreeTab: treeTabID)
        }
    }

    private func sendReviewCommentsToTerminal(targetTabID: UUID?) {
        guard let workspace = appState.activeWorkspace,
              let prompt = InlineReviewFormatter.formatReviewPrompt(comments: workspace.reviewComments) else {
            return
        }
        guard let resolvedTabID = targetTabID ?? workspace.preferredTerminalTabID() else {
            showAlert(
                title: "No Open Terminal",
                message: "Open a terminal in this workspace before sending review comments to an agent."
            )
            return
        }
        if pasteTextToTerminal(prompt, tabID: resolvedTabID, in: workspace.id) {
            appState.updateWorkspace(id: workspace.id) { context in
                context.clearReviewComments()
            }
            syncUI()
        }
    }

    var canNavigateDiffChanges: Bool {
        guard let workspace = appState.activeWorkspace else { return false }
        return !mainAreaController.isTerminalFirstResponder && mainAreaController.isShowingDiff(in: workspace)
    }

    func nextDiffChange() {
        guard let workspace = appState.activeWorkspace, canNavigateDiffChanges else { return }
        mainAreaController.selectNextDiffHunk(in: workspace)
        syncUI()
    }

    func previousDiffChange() {
        guard let workspace = appState.activeWorkspace, canNavigateDiffChanges else { return }
        mainAreaController.selectPreviousDiffHunk(in: workspace)
        syncUI()
    }

    func newTerminalTabFromShortcut() {
        addTerminalSession()
    }

    func splitTerminalFromShortcut(axis: TerminalSplitAxis) {
        splitActiveTerminal(axis: axis)
    }

    var canTogglePromptEditor: Bool {
        guard let workspace = appState.activeWorkspace else { return false }
        return mainAreaController.canTogglePromptEditor(
            in: workspace,
            showAgentStatus: activeConfig.enableAgentControl
        )
    }

    func togglePromptEditor() {
        guard let workspace = appState.activeWorkspace else { return }
        mainAreaController.togglePromptEditor(
            in: workspace,
            showAgentStatus: activeConfig.enableAgentControl
        )
    }

    func openProjectTreeInActiveWorkspace() {
        if appState.activeWorkspace == nil {
            _ = openOrSelectWorkspace(FileManager.default.homeDirectoryForCurrentUser, openDefaultTreeIfEmpty: false)
        }
        appState.updateActiveWorkspace { context in
            _ = context.openProjectTree()
        }
        syncUI()
    }

    func toggleGitTab(_ tab: GitPanelTab) {
        if appState.isSidebarVisible && appState.visibleSections.contains(.git) && activeGitTab == tab {
            appState.toggleSidebar(section: .git)
            syncUI()
            return
        }
        selectGitTab(tab)
    }

    func selectGitTab(_ tab: GitPanelTab) {
        activeGitTab = tab
        appState.isSidebarVisible = true
        appState.visibleSections.insert(.git)
        appState.focusedSection = .git
        syncUI()
        refreshActiveGitState()
        if tab == .history, let wsID = appState.activeWorkspaceID {
            let state = gitHistoryStates[wsID] ?? GitHistoryViewState()
            if state.commits.isEmpty && !state.isLoading {
                loadGitHistory(for: wsID, append: false)
            }
        }
    }

    func toggleSidebar(section: SidebarSection?) {
        appState.toggleSidebar(section: section)
        syncUI()
        if appState.isSidebarVisible && appState.visibleSections.contains(.git) && (section == .git || section == nil) {
            refreshActiveGitState()
        }
        if isGitHistoryVisible && (section == .git || section == nil),
           let wsID = appState.activeWorkspaceID {
            let state = gitHistoryStates[wsID] ?? GitHistoryViewState()
            if state.commits.isEmpty && !state.isLoading {
                loadGitHistory(for: wsID, append: false)
            }
        }
    }

    var canCloseActiveMainGroup: Bool {
        guard let workspace = appState.activeWorkspace else { return false }
        return workspace.mainPaneRoot.allTabGroups.count > 1
    }

    func splitActiveMainGroup(axis: TerminalSplitAxis) {
        guard let workspace = appState.activeWorkspace else { return }
        appState.updateActiveWorkspace { context in
            _ = context.splitGroup(id: workspace.activeGroupID, axis: axis)
        }
        syncUI()
    }

    func closeActiveMainGroup() {
        guard let workspace = appState.activeWorkspace else { return }
        closeGroup(groupID: workspace.activeGroupID)
    }

    private func openOrSelectWorkspace(
        _ url: URL,
        openDefaultTreeIfEmpty: Bool,
        parentWorkspaceID: UUID? = nil
    ) -> WorkspaceContext {
        let normalized = url.standardizedFileURL
        let context = appState.addOrSelectWorkspace(
            rootURL: normalized,
            parentWorkspaceID: parentWorkspaceID
        )
        let immediateConfig = configs[context.id] ?? globalConfig
        configs[context.id] = immediateConfig
        appState.updateWorkspace(id: context.id) { ws in
            ws.tabLimit = immediateConfig.tabLimit
        }

        if context.id == appState.activeWorkspaceID {
            applyTheme(immediateConfig.theme)
        }

        if openDefaultTreeIfEmpty {
            let hasAnyTabs = context.mainPaneRoot.allTabGroups.contains { !$0.tabs.isEmpty }
            if !hasAnyTabs {
                appState.updateWorkspace(id: context.id) { ws in
                    _ = ws.openProjectTree()
                }
            }
        }

        startWatcherIfNeeded(for: context.id, rootURL: context.rootURL)
        refreshGitState(for: context.id)
        reloadWorkspaceConfigsAsync(for: [(context.id, context.rootURL)])
        onAgentControlConfigChanged?()
        return appState.workspaces.first(where: { $0.id == context.id }) ?? context
    }

    private func closeWorkspace(id workspaceID: UUID) {
        guard confirmCloseWorkspace(id: workspaceID) else { return }
        closeWorkspaceWithoutConfirmation(id: workspaceID)
    }

    private func closeWorkspaceWithoutConfirmation(id workspaceID: UUID) {
        pendingWatchedChangeTasks.removeValue(forKey: workspaceID)?.cancel()
        pendingWatchedChanges.removeValue(forKey: workspaceID)
        pendingWatchedGitMetadataChanges.remove(workspaceID)
        gitRefreshTasks.removeValue(forKey: workspaceID)?.cancel()
        pendingGitRefreshWorkspaces.remove(workspaceID)
        pendingGitRefreshIncludeWorktrees.remove(workspaceID)
        turnDiffBaselineTasks.removeValue(forKey: workspaceID)?.cancel()
        turnDiffCaptureTasks.removeValue(forKey: workspaceID)?.cancel()
        if let watcher = fileWatchers.removeValue(forKey: workspaceID) {
            watcher.stop()
        }
        if let workspace = appState.workspaces.first(where: { $0.id == workspaceID }) {
            for group in workspace.mainPaneRoot.allTabGroups {
                for tab in group.tabs {
                    diffCache.removeValue(forKey: tab.id)
                    diffLoadGenerations.removeValue(forKey: tab.id)
                    gitGutterGenerations.removeValue(forKey: tab.id)
                    pendingSaveTabIDs.remove(tab.id)
                }
            }
        }
        gitStatuses.removeValue(forKey: workspaceID)
        gitBranches.removeValue(forKey: workspaceID)
        gitRemoteBranches.removeValue(forKey: workspaceID)
        gitRecentBranches.removeValue(forKey: workspaceID)
        gitStashes.removeValue(forKey: workspaceID)
        turnDiffTrackers.removeValue(forKey: workspaceID)
        turnDiffBaselineGenerations.removeValue(forKey: workspaceID)
        turnDiffCaptureGenerations.removeValue(forKey: workspaceID)
        gitWorktrees.removeValue(forKey: workspaceID)
        gitHistoryStates.removeValue(forKey: workspaceID)
        gitHistoryGenerations.removeValue(forKey: workspaceID)
        gitCommitFilesGenerations.removeValue(forKey: workspaceID)
        busyGitRemoteWorkspaces.remove(workspaceID)
        gitRefreshGenerations.removeValue(forKey: workspaceID)
        configLoadGenerations.removeValue(forKey: workspaceID)
        configs.removeValue(forKey: workspaceID)
        appState.removeWorkspace(id: workspaceID)
        applyTheme(activeConfig.theme)
        onAgentControlConfigChanged?()
        syncUI()
    }

    private func openWorktreeWorkspaceID(for worktree: WorktreeRowSnapshot) -> UUID? {
        if let workspaceID = worktree.workspaceID,
           appState.workspaces.contains(where: { $0.id == workspaceID }) {
            return workspaceID
        }
        let resolvedPath = WorkspaceSidebarBuilder.canonicalPath(for: worktree.rootURL)
        return appState.workspaces.first(where: {
            $0.resolvedRootPath == resolvedPath
                || WorkspaceSidebarBuilder.canonicalPath(for: $0.rootURL) == resolvedPath
                || $0.rootURL.standardizedFileURL.path == worktree.rootURL.standardizedFileURL.path
        })?.id
    }

    @discardableResult
    private func openOrSelectWorktree(
        _ worktree: WorktreeRowSnapshot,
        openDefaultTreeIfEmpty: Bool = true
    ) -> WorkspaceContext? {
        if worktree.isPrunable || !FileManager.default.fileExists(atPath: worktree.rootPath) {
            showAlert(
                title: "Worktree Directory Missing",
                message: "The worktree at \"\(worktree.rootPath)\" no longer exists on disk. Right-click the parent workspace and choose \"Prune Stale Worktrees\" to clean it up.",
                style: .informational
            )
            return nil
        }

        if let existingID = openWorktreeWorkspaceID(for: worktree) {
            if let existing = appState.workspaces.first(where: { $0.id == existingID }),
               existing.parentWorkspaceID == worktree.parentWorkspaceID {
                selectWorkspace(id: existingID)
                return appState.workspaces.first(where: { $0.id == existingID })
            }
            gitWorktrees.removeValue(forKey: existingID)
        }

        let context = openOrSelectWorkspace(
            worktree.rootURL,
            openDefaultTreeIfEmpty: openDefaultTreeIfEmpty,
            parentWorkspaceID: worktree.parentWorkspaceID
        )
        syncUI()
        return context
    }

    private func selectWorktree(_ worktree: WorktreeRowSnapshot) {
        _ = openOrSelectWorktree(worktree, openDefaultTreeIfEmpty: true)
    }

    private func openTerminalInWorktree(_ worktree: WorktreeRowSnapshot) {
        guard openOrSelectWorktree(worktree, openDefaultTreeIfEmpty: false) != nil else { return }
        addTerminalSession(workingDirectory: worktree.rootURL)
    }

    private func launchAgentInWorktree(_ worktree: WorktreeRowSnapshot, agent: AgentPreset) {
        guard openOrSelectWorktree(worktree, openDefaultTreeIfEmpty: false) != nil else { return }
        launchAgent(agent)
    }

    private func promptNewWorktree(parentWorkspaceID: UUID) {
        guard let parent = appState.workspaces.first(where: { $0.id == parentWorkspaceID }) else { return }
        let parentBranchInfo = gitStatuses[parentWorkspaceID]?.branch
        let currentBranch = parentBranchInfo?.isDetached == true ? nil : parentBranchInfo?.head
        let availableBranches = gitBranches[parentWorkspaceID] ?? []
        let parentConfig = configs[parentWorkspaceID] ?? activeConfig
        let agents = parentConfig.agents

        guard let result = WorktreeCreationPanel.run(
            repoURL: parent.rootURL,
            currentBranch: currentBranch,
            availableBranches: availableBranches,
            agents: agents,
            favoriteAgentID: parentConfig.favoriteAgent,
            relativeTo: window
        ) else {
            return
        }

        let repoURL = parent.rootURL
        let service = gitService
        Task { [weak self] in
            let outcome: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    try await service.addWorktree(
                        in: repoURL,
                        path: result.worktreeURL,
                        branch: result.branchName,
                        baseBranch: result.baseBranch
                    )
                    return .success(())
                } catch {
                    return .failure(error)
                }
            }.value
            guard let self else { return }
            switch outcome {
            case .success:
                self.refreshGitState(for: parentWorkspaceID)
                let context = self.openOrSelectWorkspace(
                    result.worktreeURL,
                    openDefaultTreeIfEmpty: true,
                    parentWorkspaceID: parentWorkspaceID
                )
                if let agent = result.agent {
                    self.launchAgent(agent)
                } else {
                    self.addTerminalSession(workingDirectory: context.rootURL)
                }
                self.showGitSuccessToast(title: "Worktree Created", subtitle: result.branchName)
            case .failure(let error):
                self.refreshGitState(for: parentWorkspaceID)
                self.showAlert(
                    title: "Create Worktree Failed",
                    message: error.localizedDescription,
                    style: .warning
                )
            }
        }
    }

    private func mergeAndRemoveWorktree(_ worktree: WorktreeRowSnapshot) {
        guard let parent = appState.workspaces.first(where: { $0.id == worktree.parentWorkspaceID }) else { return }
        guard let branch = worktree.branch?.trimmingCharacters(in: .whitespacesAndNewlines),
              !branch.isEmpty
        else { return }

        let parentBranchInfo = gitStatuses[worktree.parentWorkspaceID]?.branch
        let parentBranch = (parentBranchInfo?.isDetached == true ? nil : parentBranchInfo?.head) ?? "current branch"
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Merge \"\(branch)\" into \"\(parentBranch)\" and remove worktree?"
        alert.informativeText = "This merges branch \"\(branch)\" into \"\(parentBranch)\", then removes the worktree at \(worktree.rootPath). If a merge conflict occurs, the merge is aborted and the worktree is kept intact."
        alert.addButton(withTitle: "Merge & Remove")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.hideAppIcon()
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let openID = openWorktreeWorkspaceID(for: worktree)
        if let openID, !confirmCloseWorkspace(id: openID) {
            return
        }

        let parentWorkspaceID = parent.id
        let parentRepoURL = parent.rootURL
        let worktreeURL = worktree.rootURL
        let service = gitService

        Task { [weak self] in
            let outcome: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    try await service.mergeAndRemoveWorktree(
                        in: parentRepoURL,
                        worktreeURL: worktreeURL,
                        branch: branch
                    )
                    return .success(())
                } catch {
                    return .failure(error)
                }
            }.value
            guard let self else { return }
            switch outcome {
            case .success:
                if let openID = self.openWorktreeWorkspaceID(for: worktree) {
                    self.closeWorkspaceWithoutConfirmation(id: openID)
                }
                if let ws = self.appState.workspaces.first(where: { $0.id == parentWorkspaceID }) {
                    self.mainAreaController.refreshProjectTrees(in: ws)
                    self.refreshOpenDiffTabs(in: ws)
                    self.reloadCleanOpenFiles(in: ws)
                }
                self.refreshGitState(for: parentWorkspaceID)
                self.showGitSuccessToast(title: "Merged & Removed Worktree", subtitle: branch)
            case .failure(let error):
                self.refreshGitState(for: parentWorkspaceID)
                self.showAlert(
                    title: "Merge & Remove Failed",
                    message: error.localizedDescription,
                    style: .warning
                )
            }
        }
    }

    private func removeWorktree(_ worktree: WorktreeRowSnapshot) {
        guard let parent = appState.workspaces.first(where: { $0.id == worktree.parentWorkspaceID }) else { return }
        let parentBranchInfo = gitStatuses[worktree.parentWorkspaceID]?.branch
        let model = WorktreeContextMenuModel(
            worktree: worktree,
            parentBranch: parentBranchInfo?.isDetached == true ? nil : parentBranchInfo?.head
        )
        let requiresForce = model.requiresForceRemovalConfirmation

        let alert = NSAlert()
        alert.alertStyle = .warning
        if requiresForce {
            alert.messageText = "Force remove worktree \"\(worktree.displayName)\"?"
            var reasons: [String] = []
            if worktree.dirtyCount > 0 {
                reasons.append("has \(worktree.dirtyCount) uncommitted change(s)")
            }
            if worktree.isLocked {
                reasons.append("is locked")
            }
            let detail = reasons.isEmpty ? "requires force removal" : reasons.joined(separator: " and ")
            alert.informativeText = "This worktree \(detail). Force removing it permanently discards any uncommitted changes at \(worktree.rootPath). The Git branch itself is not deleted."
            alert.addButton(withTitle: "Force Remove")
        } else {
            alert.messageText = "Remove worktree \"\(worktree.displayName)\"?"
            alert.informativeText = "This removes the worktree directory at \(worktree.rootPath). The Git branch itself is not deleted."
            alert.addButton(withTitle: "Remove")
        }
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.hideAppIcon()
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        if let openID = openWorktreeWorkspaceID(for: worktree) {
            guard confirmCloseWorkspace(id: openID) else { return }
            closeWorkspaceWithoutConfirmation(id: openID)
        }

        let parentWorkspaceID = parent.id
        let parentRepoURL = parent.rootURL
        let worktreeURL = worktree.rootURL
        let service = gitService

        Task { [weak self] in
            let outcome: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    try await service.removeWorktree(
                        in: parentRepoURL,
                        path: worktreeURL,
                        force: requiresForce
                    )
                    return .success(())
                } catch {
                    return .failure(error)
                }
            }.value
            guard let self else { return }
            switch outcome {
            case .success:
                self.refreshGitState(for: parentWorkspaceID)
                self.showGitSuccessToast(title: "Worktree Removed", subtitle: worktree.displayName)
            case .failure(let error):
                self.refreshGitState(for: parentWorkspaceID)
                self.showAlert(
                    title: "Remove Worktree Failed",
                    message: error.localizedDescription,
                    style: .warning
                )
            }
        }
    }

    private func pruneWorktrees(parentWorkspaceID: UUID) {
        guard let parent = appState.workspaces.first(where: { $0.id == parentWorkspaceID }) else { return }
        let repoURL = parent.rootURL
        let parentName = parent.name
        let service = gitService

        Task { [weak self] in
            let outcome: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    try await service.pruneWorktrees(in: repoURL)
                    return .success(())
                } catch {
                    return .failure(error)
                }
            }.value
            guard let self else { return }
            switch outcome {
            case .success:
                let staleChildIDs = self.appState.workspaces
                    .filter {
                        $0.parentWorkspaceID == parentWorkspaceID
                            && !FileManager.default.fileExists(atPath: $0.rootURL.path)
                    }
                    .map(\.id)
                for staleChildID in staleChildIDs {
                    self.closeWorkspaceWithoutConfirmation(id: staleChildID)
                }
                self.refreshGitState(for: parentWorkspaceID)
                self.showGitSuccessToast(title: "Pruned Stale Worktrees", subtitle: parentName)
            case .failure(let error):
                self.refreshGitState(for: parentWorkspaceID)
                self.showAlert(
                    title: "Prune Worktrees Failed",
                    message: error.localizedDescription,
                    style: .warning
                )
            }
        }
    }

    private func revealWorktreeInFinder(_ worktree: WorktreeRowSnapshot) {
        NSWorkspace.shared.activateFileViewerSelecting([worktree.rootURL])
    }

    private func selectWorkspace(id workspaceID: UUID) {
        appState.selectWorkspace(id: workspaceID)
        applyTheme(activeConfig.theme)
        syncUI()
        if isGitHistoryVisible {
            let state = gitHistoryStates[workspaceID] ?? GitHistoryViewState()
            if state.commits.isEmpty && !state.isLoading {
                loadGitHistory(for: workspaceID, append: false)
            }
        }
        refreshGitState(for: workspaceID)
    }

    var currentTheme: PhasmTheme {
        activeConfig.theme
    }

    var currentConfig: PhasmConfig {
        activeConfig
    }

    var availableThemePalettes: [PhasmColorPalette] {
        activeConfig.availableThemes()
    }

    func resolvePalette(for theme: PhasmTheme) -> PhasmColorPalette? {
        activeConfig.resolvePalette(for: theme)
    }

    var activeProjectConfigURL: URL? {
        guard let rootURL = appState.activeWorkspace?.rootURL else { return nil }
        let candidate = rootURL.appendingPathComponent(".phasm.toml")
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }

    func applyBroadcastSettingsUpdate(_ editable: PhasmConfigWriter.EditableSettings) {
        let clampedTabLimit = max(0, min(editable.tabLimit, 100))
        globalConfig.theme = editable.theme
        globalConfig.editorFontName = editable.editorFontName
        globalConfig.editorFontSize = editable.editorFontSize
        globalConfig.terminalFontName = editable.terminalFontName
        globalConfig.terminalFontSize = editable.terminalFontSize
        globalConfig.tabWidth = editable.tabWidth
        globalConfig.tabLimit = clampedTabLimit
        globalConfig.formatOnSave = editable.formatOnSave
        globalConfig.enableAgentControl = editable.enableAgentControl
        globalConfig.pinImportantNotifications = editable.pinImportantNotifications
        globalConfig.showPromptButton = editable.showPromptButton
        globalConfig.restoreTerminals = editable.restoreTerminals
        globalConfig.checkForUpdatesAutomatically = editable.checkForUpdatesAutomatically
        globalConfig.gitStagingMode = editable.gitStagingMode
        globalConfig.favoriteAgent = editable.favoriteAgent

        for index in appState.workspaces.indices {
            let wsID = appState.workspaces[index].id
            var wsConfig = configs[wsID] ?? globalConfig
            wsConfig.theme = editable.theme
            wsConfig.editorFontName = editable.editorFontName
            wsConfig.editorFontSize = editable.editorFontSize
            wsConfig.terminalFontName = editable.terminalFontName
            wsConfig.terminalFontSize = editable.terminalFontSize
            wsConfig.tabWidth = editable.tabWidth
            wsConfig.tabLimit = clampedTabLimit
            wsConfig.formatOnSave = editable.formatOnSave
            wsConfig.enableAgentControl = editable.enableAgentControl
            wsConfig.pinImportantNotifications = editable.pinImportantNotifications
            wsConfig.showPromptButton = editable.showPromptButton
            wsConfig.restoreTerminals = editable.restoreTerminals
            wsConfig.gitStagingMode = editable.gitStagingMode
            wsConfig.favoriteAgent = editable.favoriteAgent
            configs[wsID] = wsConfig
            appState.workspaces[index].tabLimit = clampedTabLimit
            mainAreaController.applyConfig(wsConfig, to: appState.workspaces[index])
        }

        notificationBus.setPinImportantNotifications(editable.pinImportantNotifications)
        syncUI()
    }

    func applyBroadcastAgentsUpdate(_ agents: [AgentPreset]) {
        globalConfig.agents = agents
        if agents.isEmpty {
            for workspace in appState.workspaces {
                configs[workspace.id]?.agents = []
            }
            syncUI()
            return
        }

        for workspace in appState.workspaces {
            configs[workspace.id]?.agents = agents
        }
        syncUI()
        reloadWorkspaceAgentsAsync(for: appState.workspaces.map { ($0.id, $0.rootURL) })
    }

    func applyBroadcastFavoriteAgentUpdate(_ favoriteAgent: String?) {
        globalConfig.favoriteAgent = favoriteAgent
        for workspaceID in Array(configs.keys) {
            configs[workspaceID]?.favoriteAgent = favoriteAgent
        }
        syncUI()
    }

    func applyBroadcastTheme(_ theme: PhasmTheme) {
        globalConfig.theme = theme
        for workspaceID in Array(configs.keys) {
            configs[workspaceID]?.theme = theme
        }
        syncUI()
    }

    func applyBroadcastCustomTheme(_ palette: PhasmColorPalette, globalThemes: [PhasmColorPalette]) {
        let theme = PhasmTheme(rawValue: palette.id) ?? .preset(palette.id.lowercased())
        globalConfig.theme = theme
        globalConfig.themes = globalThemes
        for workspace in appState.workspaces {
            var wsConfig = configs[workspace.id] ?? globalConfig
            wsConfig.theme = theme
            wsConfig.themes = globalThemes
            configs[workspace.id] = wsConfig
        }
        syncUI()
        reloadWorkspaceConfigsAsync(
            for: appState.workspaces.map { ($0.id, $0.rootURL) },
            overrideTheme: theme
        )
    }

    private func reloadWorkspaceConfigsAsync(
        for targets: [(id: UUID, rootURL: URL)],
        overrideTheme: PhasmTheme? = nil
    ) {
        guard !targets.isEmpty else { return }
        var requests: [(id: UUID, rootURL: URL, generation: UInt64)] = []
        requests.reserveCapacity(targets.count)
        for target in targets {
            let generation = (configLoadGenerations[target.id] ?? 0) &+ 1
            configLoadGenerations[target.id] = generation
            requests.append((target.id, target.rootURL, generation))
        }

        let pendingRequests = requests
        Task { [weak self] in
            let loadedConfigs = await Task.detached(priority: .userInitiated) {
                var loaded: [(id: UUID, generation: UInt64, config: PhasmConfig)] = []
                loaded.reserveCapacity(pendingRequests.count)
                for req in pendingRequests {
                    let wsConfig = PhasmConfigLoader.load(projectRoot: req.rootURL)
                    loaded.append((req.id, req.generation, wsConfig))
                }
                return loaded
            }.value
            guard let self else { return }
            var didUpdate = false
            var activeThemeChanged = false
            for item in loadedConfigs {
                guard self.configLoadGenerations[item.id] == item.generation,
                      let wsIndex = self.appState.workspaces.firstIndex(where: { $0.id == item.id })
                else { continue }
                var wsConfig = item.config
                if let overrideTheme {
                    wsConfig.theme = overrideTheme
                }
                let previousTheme = self.configs[item.id]?.theme
                self.configs[item.id] = wsConfig
                self.appState.workspaces[wsIndex].tabLimit = wsConfig.tabLimit
                self.mainAreaController.applyConfig(wsConfig, to: self.appState.workspaces[wsIndex])
                didUpdate = true
                if item.id == self.appState.activeWorkspaceID && previousTheme != wsConfig.theme {
                    activeThemeChanged = true
                }
            }
            if activeThemeChanged {
                self.applyTheme(self.activeConfig.theme)
            }
            if didUpdate {
                self.onAgentControlConfigChanged?()
                self.syncUI()
            }
        }
    }

    private func reloadWorkspaceAgentsAsync(for targets: [(id: UUID, rootURL: URL)]) {
        guard !targets.isEmpty else { return }
        var requests: [(id: UUID, rootURL: URL, generation: UInt64)] = []
        requests.reserveCapacity(targets.count)
        for target in targets {
            let generation = (configLoadGenerations[target.id] ?? 0) &+ 1
            configLoadGenerations[target.id] = generation
            requests.append((target.id, target.rootURL, generation))
        }

        let pendingRequests = requests
        Task { [weak self] in
            let loadedAgents = await Task.detached(priority: .userInitiated) {
                var loaded: [(id: UUID, generation: UInt64, agents: [AgentPreset])] = []
                loaded.reserveCapacity(pendingRequests.count)
                for req in pendingRequests {
                    let wsConfig = PhasmConfigLoader.load(projectRoot: req.rootURL)
                    loaded.append((req.id, req.generation, wsConfig.agents))
                }
                return loaded
            }.value
            guard let self else { return }
            var didUpdate = false
            for item in loadedAgents {
                guard self.configLoadGenerations[item.id] == item.generation,
                      self.appState.workspaces.contains(where: { $0.id == item.id })
                else { continue }
                self.configs[item.id]?.agents = item.agents
                didUpdate = true
            }
            if didUpdate {
                self.syncUI()
            }
        }
    }

    func refreshWindowTheme(theme: PhasmTheme, palette: PhasmColorPalette?) {
        window?.appearance = NSApp.appearance
        if let window {
            window.backgroundColor = PhasmColors.mainBackground.resolvedColor(for: window.effectiveAppearance)
        }
        mainAreaController.refreshTheme(theme: theme, palette: palette)
        refreshPhasmThemeHierarchy(in: window?.contentView)
        quickOpenController.refreshTheme()
        searchEverywhereController.refreshTheme()
        findInFilesController.refreshTheme()
        commandPaletteController.refreshTheme()
        notificationOverlay.refreshTheme()
    }

    func openProjectConfigFile() {
        guard let url = activeProjectConfigURL else { return }
        openFileInMainWindow(url)
    }

    func openFileInMainWindow(_ url: URL) {
        let standardized = url.standardizedFileURL
        if appState.activeWorkspace == nil {
            _ = openOrSelectWorkspace(standardized.deletingLastPathComponent(), openDefaultTreeIfEmpty: false)
        }
        window?.makeKeyAndOrderFront(nil)
        openFileAndFocusEditor(standardized)
    }

    private func openFileAndFocusEditor(_ url: URL) {
        appState.updateActiveWorkspace { context in
            context.openFile(url)
        }
        syncUI()
        if let tab = appState.activeWorkspace?.activeTab, case .file = tab.kind {
            mainAreaController.focusEditor(for: tab.id)
        }
    }

    private func openTabInWorkspace(tabID: UUID, targetWorkspaceID: UUID) {
        guard let sourceWSIndex = appState.workspaces.firstIndex(where: { $0.mainPaneRoot.tab(withID: tabID) != nil }),
              let sourceTab = appState.workspaces[sourceWSIndex].mainPaneRoot.tab(withID: tabID),
              let fileURL = sourceTab.fileURL else {
            return
        }

        switch sourceTab.kind {
        case .file, .diff:
            break
        case .compareFiles, .commitDiff, .turnDiff, .pushPreview, .projectTree, .terminal, .pluginView:
            return
        }

        var flushedScratchText: String?
        if case .file = sourceTab.kind,
           sourceTab.isDirty,
           ScratchFileStore.isScratchFile(fileURL),
           let liveText = mainAreaController.currentText(for: sourceTab.id) {
            try? writeTabContent(liveText, to: fileURL, tabID: sourceTab.id, workspaceIndex: sourceWSIndex)
            flushedScratchText = liveText
        }

        guard let openedTab = appState.openFile(fileURL, inWorkspace: targetWorkspaceID, selectWorkspace: true) else {
            return
        }
        applyTheme(activeConfig.theme)
        syncUI()
        if let flushedScratchText, !openedTab.isDirty, openedTab.id != sourceTab.id {
            mainAreaController.reloadBuffer(for: openedTab.id, content: flushedScratchText)
        }
        refreshGitState(for: targetWorkspaceID)
        mainAreaController.focusEditor(for: openedTab.id)
    }

    private func applyTheme(_ theme: PhasmTheme) {
        if let onRequestApplyTheme {
            onRequestApplyTheme(theme)
            return
        }
        let palette = activeConfig.resolvePalette(for: theme)
        PhasmAppDelegate.applyGlobalAppearance(
            theme: theme,
            palette: palette,
            terminalFontName: activeConfig.terminalFontName,
            terminalFontSize: activeConfig.terminalFontSize
        )
        refreshWindowTheme(theme: theme, palette: palette)
    }

    private func applyConfiguredSidebarWidth() {
        let splitView = splitViewController.splitView
        splitView.layoutSubtreeIfNeeded()
        guard splitView.bounds.width > 400 else { return }
        if appState.isSidebarVisible {
            let targetWidth = max(PhasmDesign.defaultSidebarWidth, CGFloat(appState.sidebarWidth))
            leftItem.maximumThickness = max(540, targetWidth)
            splitView.setPosition(targetWidth, ofDividerAt: 0)
        }
    }

    private func startWatchersAndRefreshWorkspaces() {
        for workspace in appState.workspaces {
            guard FileManager.default.fileExists(atPath: workspace.rootURL.path) else { continue }
            startWatcherIfNeeded(for: workspace.id, rootURL: workspace.rootURL)
            refreshGitState(for: workspace.id)
            refreshOpenDiffTabs(in: workspace)
        }
    }

    private func scheduleProjectSave() {
        guard hasFinishedInit else { return }
        pendingSaveWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.saveCurrentProjectNow(force: false)
        }
        pendingSaveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: item)
    }

    func invalidateProjectsCache() {
        refreshProjectsCacheAsync()
    }

    private func refreshProjectsCacheAsync() {
        let store = projectStore
        Task { @MainActor [weak self] in
            let loaded = await store.listProjectsAsync()
            guard let self else { return }
            self.cachedProjects = loaded
            self.syncUI()
        }
    }

    private func listProjectsCached() -> [PhasmProject] {
        if let cachedProjects {
            return cachedProjects
        }
        let loaded = projectStore.listProjects()
        cachedProjects = loaded
        return loaded
    }

    private func saveCurrentProjectNow(force: Bool) {
        pendingSaveWorkItem?.cancel()
        pendingSaveWorkItem = nil

        let snapshot = PhasmProject.snapshot(
            id: currentProject.id,
            name: currentProject.name,
            appState: appState,
            sectionHeightRatios: sectionHeightRatios,
            updatedAt: Date()
        )

        if !force && snapshot.hasSameLayout(as: currentProject) {
            return
        }

        currentProject = snapshot
        projectStore.saveProjectAsync(snapshot)
        if var projects = cachedProjects,
           let idx = projects.firstIndex(where: { $0.id == snapshot.id }) {
            projects[idx] = snapshot
            cachedProjects = projects
        } else {
            refreshProjectsCacheAsync()
        }
    }

    private func switchToProject(id: UUID) {
        guard id != currentProject.id else { return }
        saveCurrentProjectNow(force: true)
        guard let target = projectStore.loadProject(id: id) else { return }
        applyLoadedProject(target)
    }

    private func applyLoadedProject(_ project: PhasmProject) {
        for task in pendingWatchedChangeTasks.values {
            task.cancel()
        }
        pendingWatchedChangeTasks.removeAll()
        pendingWatchedChanges.removeAll()
        pendingWatchedGitMetadataChanges.removeAll()

        for task in gitRefreshTasks.values {
            task.cancel()
        }
        gitRefreshTasks.removeAll()
        pendingGitRefreshWorkspaces.removeAll()
        pendingGitRefreshIncludeWorktrees.removeAll()

        for task in turnDiffBaselineTasks.values {
            task.cancel()
        }
        turnDiffBaselineTasks.removeAll()
        for task in turnDiffCaptureTasks.values {
            task.cancel()
        }
        turnDiffCaptureTasks.removeAll()
        for watcher in fileWatchers.values {
            watcher.stop()
        }
        fileWatchers.removeAll()
        gitStatuses.removeAll()
        gitBranches.removeAll()
        gitRemoteBranches.removeAll()
        gitRecentBranches.removeAll()
        gitStashes.removeAll()
        turnDiffTrackers.removeAll()
        turnDiffBaselineGenerations.removeAll()
        turnDiffCaptureGenerations.removeAll()
        gitWorktrees.removeAll()
        gitHistoryStates.removeAll()
        gitHistoryGenerations.removeAll()
        gitCommitFilesGenerations.removeAll()
        busyGitRemoteWorkspaces.removeAll()
        gitRefreshGenerations.removeAll()
        diffLoadGenerations.removeAll()
        gitGutterGenerations.removeAll()
        configLoadGenerations.removeAll()
        configs.removeAll()
        diffCache.removeAll()
        pendingSaveTabIDs.removeAll()

        mainAreaController.tearDownAll()
        notificationOverlay.collapse(animated: false)
        notificationBus.clearAll()
        focusHistory.reset()
        cleanupTemporaryHookSettings()

        let restored = project.restoreAppState(restoreTerminals: globalConfig.restoreTerminals)
        currentProject = project
        appState = restored.appState
        sectionHeightRatios = restored.sectionHeightRatios
        for index in appState.workspaces.indices {
            let workspace = appState.workspaces[index]
            configs[workspace.id] = globalConfig
            appState.workspaces[index].tabLimit = globalConfig.tabLimit
        }
        prepareRestoredTerminals()

        applyTheme(activeConfig.theme)
        leftController.applySectionHeightRatios(sectionHeightRatios)
        applyConfiguredSidebarWidth()
        startWatchersAndRefreshWorkspaces()
        reloadWorkspaceConfigsAsync(for: appState.workspaces.map { ($0.id, $0.rootURL) })
        onAgentControlConfigChanged?()
        onProjectIdentityChanged?()
        syncUI()
        if isGitHistoryVisible,
           let wsID = appState.activeWorkspaceID {
            let state = gitHistoryStates[wsID] ?? GitHistoryViewState()
            if state.commits.isEmpty && !state.isLoading {
                loadGitHistory(for: wsID, append: false)
            }
        }
    }

    private func newProjectPrompt() {
        let alert = NSAlert()
        alert.messageText = "New Project"
        alert.informativeText = "Enter a name for the new project:"
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")

        let existingCount = listProjectsCached().count
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        input.stringValue = "Project \(existingCount + 1)"
        alert.accessoryView = input
        alert.window.initialFirstResponder = input
        alert.hideAppIcon()

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let trimmed = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let projectName = trimmed.isEmpty ? "Project \(existingCount + 1)" : trimmed

        saveCurrentProjectNow(force: true)

        let newState = AppWorkspaceState(
            workspaces: [],
            activeWorkspaceID: nil,
            isSidebarVisible: true,
            visibleSections: SidebarSection.defaultVisibleSections,
            focusedSection: .workspaces,
            sidebarWidth: appState.sidebarWidth
        )
        let newProject = PhasmProject.snapshot(
            name: projectName,
            appState: newState,
            sectionHeightRatios: sectionHeightRatios
        )
        projectStore.saveProjectAsync(newProject)
        if var projects = cachedProjects {
            projects.insert(newProject, at: 0)
            cachedProjects = projects
        }
        invalidateProjectsCache()
        onProjectsListChanged?()
        applyLoadedProject(newProject)
    }

    private func renameCurrentProjectPrompt() {
        let alert = NSAlert()
        alert.messageText = "Rename Project"
        alert.informativeText = "Enter a new name for \"\(currentProject.name)\":"
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        input.stringValue = currentProject.name
        alert.accessoryView = input
        alert.window.initialFirstResponder = input
        alert.hideAppIcon()

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let trimmed = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != currentProject.name else { return }

        currentProject.name = trimmed
        saveCurrentProjectNow(force: true)
        invalidateProjectsCache()
        onProjectsListChanged?()
        syncUI()
    }

    private func deleteCurrentProject() {
        let allProjects = listProjectsCached()
        guard allProjects.count > 1 else { return }

        let deletedID = currentProject.id
        try? projectStore.deleteProject(id: deletedID)
        cachedProjects?.removeAll { $0.id == deletedID }
        invalidateProjectsCache()
        onProjectsListChanged?()

        let remaining = listProjectsCached()
        guard let nextProject = remaining.first else { return }
        applyLoadedProject(nextProject)
    }

    private func startWatcherIfNeeded(for workspaceID: UUID, rootURL: URL) {
        guard FileWatcher.shouldWatchRoot(rootURL) else { return }
        guard fileWatchers[workspaceID] == nil else { return }
        let watcher = FileWatcher(
            rootURL: rootURL,
            debounceInterval: 0.15,
            onGitMetadataChange: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.handleGitMetadataChange(in: workspaceID)
                }
            },
            onChange: { [weak self] changedURLs in
                Task { @MainActor [weak self] in
                    self?.enqueueWatchedChanges(changedURLs, in: workspaceID)
                }
            }
        )
        watcher.start()
        fileWatchers[workspaceID] = watcher
    }

    private func handleGitMetadataChange(in workspaceID: UUID) {
        pendingWatchedGitMetadataChanges.insert(workspaceID)
        scheduleWatchedChangeFlush(for: workspaceID)
    }

    private func enqueueWatchedChanges(_ urls: [URL], in workspaceID: UUID) {
        guard !urls.isEmpty else { return }
        pendingWatchedChanges[workspaceID, default: []].append(contentsOf: urls)
        scheduleWatchedChangeFlush(for: workspaceID)
    }

    private func scheduleWatchedChangeFlush(for workspaceID: UUID) {
        guard pendingWatchedChangeTasks[workspaceID] == nil else { return }
        pendingWatchedChangeTasks[workspaceID] = Task { @MainActor [weak self] in
            await Task.yield()
            guard let self, !Task.isCancelled else { return }
            self.flushWatchedChanges(in: workspaceID)
        }
    }

    private func flushWatchedChanges(in workspaceID: UUID) {
        pendingWatchedChangeTasks.removeValue(forKey: workspaceID)
        let pendingURLs = pendingWatchedChanges.removeValue(forKey: workspaceID) ?? []
        let hasGitMetadataChange = pendingWatchedGitMetadataChanges.remove(workspaceID) != nil
        guard !pendingURLs.isEmpty || hasGitMetadataChange else {
            return
        }
        if !pendingURLs.isEmpty {
            var seen: Set<URL> = []
            var uniqueURLs: [URL] = []
            uniqueURLs.reserveCapacity(pendingURLs.count)
            for url in pendingURLs {
                let normalized = url.standardizedFileURL
                if seen.insert(normalized).inserted {
                    uniqueURLs.append(normalized)
                }
            }
            handleWatchedChanges(uniqueURLs, in: workspaceID, includeWorktrees: hasGitMetadataChange)
        } else if hasGitMetadataChange {
            refreshGitState(for: workspaceID, includeWorktrees: true)
            if let workspace = appState.workspaces.first(where: { $0.id == workspaceID }) {
                refreshOpenDiffTabs(in: workspace)
            }
        }
    }

    private func handleWatchedChanges(_ urls: [URL], in workspaceID: UUID, includeWorktrees: Bool) {
        var reloadTargets: [(tabID: UUID, url: URL)] = []
        appState.updateWorkspace(id: workspaceID) { context in
            for url in urls {
                let action = context.applyExternalFileChange(at: url)
                if case .autoReload(let tabID) = action {
                    reloadTargets.append((tabID, url))
                }
            }
        }
        if !reloadTargets.isEmpty {
            let targets = reloadTargets
            Task { [weak self] in
                let reloadPairs = await Task.detached(priority: .userInitiated) {
                    var loaded: [(tabID: UUID, content: String?)] = []
                    loaded.reserveCapacity(targets.count)
                    for target in targets {
                        if FileContentClassifier.classifyFile(at: target.url) == .text {
                            if let content = try? String(contentsOf: target.url, encoding: .utf8) {
                                loaded.append((target.tabID, content))
                            }
                        } else {
                            loaded.append((target.tabID, nil))
                        }
                    }
                    return loaded
                }.value
                guard let self,
                      let workspace = self.appState.workspaces.first(where: { $0.id == workspaceID })
                else { return }
                for pair in reloadPairs {
                    guard let tab = workspace.mainPaneRoot.tab(withID: pair.tabID),
                          !tab.isDirty
                    else { continue }
                    self.mainAreaController.reloadBuffer(for: pair.tabID, content: pair.content)
                }
            }
        }
        if workspaceID == appState.activeWorkspaceID {
            if let workspace = appState.workspaces.first(where: { $0.id == workspaceID }) {
                mainAreaController.refreshProjectTrees(in: workspace)
                refreshOpenDiffTabs(in: workspace)
            }
            syncUI()
        } else if includeWorktrees,
                  let workspace = appState.workspaces.first(where: { $0.id == workspaceID }) {
            refreshOpenDiffTabs(in: workspace)
        }
        refreshGitState(for: workspaceID, includeWorktrees: includeWorktrees)
    }

    private func setupLayout() {
        splitViewController.addSplitViewItem(leftItem)
        splitViewController.addSplitViewItem(mainItem)

        wireCallbacks()

        let root = RootContainerViewController(
            toolRail: toolRail,
            splitViewController: splitViewController,
            notificationOverlay: notificationOverlay
        )
        root.onDropURLs = { [weak self] urls in
            self?.openDroppedURLs(urls)
        }
        root.onFirstAppear = { [weak self] in
            self?.applyConfiguredSidebarWidth()
        }
        rootController = root
        window?.contentViewController = root
    }

    private func wireCallbacks() {
        toolRail.onNewTerminal = { [weak self] in
            self?.addTerminalSession()
        }
        toolRail.onLaunchAgent = { [weak self] preset in
            self?.launchAgent(preset)
        }
        toolRail.onNewFile = { [weak self] in
            self?.promptNewFile()
        }
        toolRail.onNewScratchFile = { [weak self] in
            self?.createAndOpenScratchFile()
        }
        toolRail.onOpenWorkspaceFolder = { [weak self] in
            self?.promptOpenProject()
        }
        toolRail.onProject = { [weak self] in
            self?.openProjectTreeInActiveWorkspace()
        }
        toolRail.onWorkspaces = { [weak self] in
            self?.toggleSidebar(section: .workspaces)
        }
        toolRail.onSelectGitTab = { [weak self] tab in
            self?.toggleGitTab(tab)
        }
        toolRail.onSearch = { [weak self] in
            self?.showFindInFiles()
        }
        toolRail.onOpenSettings = { [weak self] in
            self?.onRequestShowSettings?()
        }

        splitViewController.onSidebarWidthChanged = { [weak self] width in
            guard let self, self.hasFinishedInit, self.appState.isSidebarVisible else { return }
            guard abs(self.appState.sidebarWidth - width) >= 1 else { return }
            self.appState.sidebarWidth = width
            self.scheduleProjectSave()
        }

        leftController.onToggleSidebar = { [weak self] in
            self?.toggleSidebar(section: nil)
        }
        leftController.onFocusSection = { [weak self] section in
            guard let self, self.appState.focusedSection != section else { return }
            self.appState.focusedSection = section
            self.syncUI()
        }
        leftController.onSelectProject = { [weak self] projectID in
            self?.switchToProject(id: projectID)
        }
        leftController.onNewProject = { [weak self] in
            self?.newProjectPrompt()
        }
        leftController.onRenameProject = { [weak self] in
            self?.renameCurrentProjectPrompt()
        }
        leftController.onDeleteProject = { [weak self] in
            self?.deleteCurrentProject()
        }
        leftController.onOpenWorkspaceFolder = { [weak self] in
            self?.promptOpenProject()
        }
        leftController.onSectionRatiosChanged = { [weak self] ratios in
            guard let self else { return }
            self.sectionHeightRatios = ratios
            self.scheduleProjectSave()
        }
        leftController.onSelectWorkspace = { [weak self] workspaceID in
            self?.selectWorkspace(id: workspaceID)
        }
        leftController.onCloseWorkspace = { [weak self] workspaceID in
            self?.closeWorkspace(id: workspaceID)
        }
        leftController.onNewTerminalForWorkspace = { [weak self] workspaceID in
            guard let self else { return }
            if self.appState.activeWorkspaceID != workspaceID {
                self.selectWorkspace(id: workspaceID)
            }
            self.addTerminalSession()
        }
        leftController.onNewFileForWorkspace = { [weak self] workspaceID in
            guard let self else { return }
            if self.appState.activeWorkspaceID != workspaceID {
                self.selectWorkspace(id: workspaceID)
            }
            self.promptNewFile()
        }
        leftController.onLaunchAgentForWorkspace = { [weak self] workspaceID, agent in
            guard let self else { return }
            if self.appState.activeWorkspaceID != workspaceID {
                self.selectWorkspace(id: workspaceID)
            }
            self.launchAgent(agent)
        }
        leftController.onRevealWorkspaceInFinder = { [weak self] workspaceID in
            guard let self,
                  let workspace = self.appState.workspaces.first(where: { $0.id == workspaceID }) else { return }
            NSWorkspace.shared.activateFileViewerSelecting([workspace.rootURL])
        }
        leftController.onSelectWorktree = { [weak self] worktree in
            self?.selectWorktree(worktree)
        }
        leftController.onNewWorktree = { [weak self] parentWorkspaceID in
            self?.promptNewWorktree(parentWorkspaceID: parentWorkspaceID)
        }
        leftController.onPruneWorktrees = { [weak self] parentWorkspaceID in
            self?.pruneWorktrees(parentWorkspaceID: parentWorkspaceID)
        }
        leftController.onOpenWorktreeTerminal = { [weak self] worktree in
            self?.openTerminalInWorktree(worktree)
        }
        leftController.onLaunchWorktreeAgent = { [weak self] worktree, agent in
            self?.launchAgentInWorktree(worktree, agent: agent)
        }
        leftController.onMergeAndRemoveWorktree = { [weak self] worktree in
            self?.mergeAndRemoveWorktree(worktree)
        }
        leftController.onRemoveWorktree = { [weak self] worktree in
            self?.removeWorktree(worktree)
        }
        leftController.onRevealWorktreeInFinder = { [weak self] worktree in
            self?.revealWorktreeInFinder(worktree)
        }
        leftController.onFocusTerminalWork = { [weak self] workspaceID, tabID in
            self?.focusTerminalWork(workspaceID: workspaceID, tabID: tabID)
        }
        leftController.onCloseTerminalWork = { [weak self] workspaceID, tabID in
            self?.closeTerminalWork(workspaceID: workspaceID, tabID: tabID)
        }
        leftController.onOpenDiff = { [weak self] url, staged in
            guard let self, let wsID = self.appState.activeWorkspaceID else { return }
            var createdTab: MainTabItem?
            self.appState.updateActiveWorkspace { context in
                createdTab = context.openDiff(url, staged: staged)
            }
            self.syncUI()
            if let createdTab {
                self.loadDiff(for: createdTab, in: wsID)
            }
        }
        leftController.onOpenFile = { [weak self] url in
            self?.openFileAndFocusEditor(url)
        }
        leftController.openTerminalTargetsProvider = { [weak self] in
            guard let workspace = self?.appState.activeWorkspace else { return [] }
            return workspace.terminalTabs().map { (tabID: $0.id, title: $0.title) }
        }
        leftController.onSendFileToTerminal = { [weak self] fileURL, targetTerminalTabID in
            self?.sendFileURLsToTerminal([fileURL], targetTerminalTabID: targetTerminalTabID)
        }
        leftController.onStagePaths = { [weak self] paths in
            self?.runGitMutation(failureTitle: "Stage Failed") { repoURL, service in
                try await service.stage(in: repoURL, paths: paths)
            }
        }
        leftController.onUnstagePaths = { [weak self] paths in
            self?.runGitMutation(failureTitle: "Unstage Failed") { repoURL, service in
                try await service.unstage(in: repoURL, paths: paths)
            }
        }
        leftController.onDiscardEntries = { [weak self] entries in
            self?.runGitMutation(failureTitle: "Discard Failed") { repoURL, service in
                for entry in entries {
                    try await service.discard(in: repoURL, path: entry.path, isUntracked: entry.isUntracked)
                }
            }
        }
        leftController.onCommit = { [weak self] message, amend in
            self?.performCommit(message: message, amend: amend)
        }
        leftController.onCommitAndPush = { [weak self] message in
            self?.performCommitAndPush(message: message)
        }
        leftController.onSelectGitTab = { [weak self] tab in
            self?.selectGitTab(tab)
        }
        leftController.onSwitchBranch = { [weak self] branch in
            self?.runGitMutation(failureTitle: "Switch Branch Failed") { repoURL, service in
                try await service.switchBranch(in: repoURL, name: branch)
            }
        }
        leftController.onCheckoutRemoteBranch = { [weak self] remoteBranch in
            self?.runGitMutation(failureTitle: "Checkout Remote Branch Failed") { repoURL, service in
                try await service.checkoutRemoteBranch(in: repoURL, remoteBranch: remoteBranch)
            }
        }
        leftController.onNewBranch = { [weak self] in
            self?.promptNewBranch()
        }
        leftController.onNewBranchFrom = { [weak self] baseBranch in
            self?.promptNewBranch(from: baseBranch)
        }
        leftController.onCreateBranchWithName = { [weak self] name, baseBranch in
            self?.runGitMutation(failureTitle: "Create Branch Failed") { repoURL, service in
                try await service.createBranch(in: repoURL, name: name, from: baseBranch)
            }
        }
        leftController.onMergeBranch = { [weak self] branch in
            self?.runGitMutation(failureTitle: "Merge Branch Failed") { repoURL, service in
                try await service.mergeBranch(in: repoURL, name: branch)
            }
        }
        leftController.onUpdateBranch = { [weak self] branch in
            self?.runGitMutation(
                failureTitle: "Update Branch Failed",
                isRemote: true,
                successTitle: "Updated Branch",
                successSubtitle: branch
            ) { repoURL, service in
                try await service.updateBranch(in: repoURL, name: branch)
            }
        }
        leftController.onRenameBranch = { [weak self] branch in
            self?.promptRenameBranch(branch)
        }
        leftController.onDeleteBranch = { [weak self] branch in
            self?.runGitMutation(failureTitle: "Delete Branch Failed") { repoURL, service in
                try await service.deleteBranch(in: repoURL, name: branch)
            }
        }
        leftController.onFetch = { [weak self] in
            self?.gitFetch()
        }
        leftController.onPull = { [weak self] in
            self?.gitPull()
        }
        leftController.onPush = { [weak self] in
            self?.gitPush()
        }
        leftController.onForcePush = { [weak self] in
            self?.gitForcePush()
        }
        leftController.onStageAll = { [weak self] in
            self?.gitStageAll()
        }
        leftController.onUnstageAll = { [weak self] in
            self?.gitUnstageAll()
        }
        leftController.onStashChanges = { [weak self] in
            self?.promptStashChanges()
        }
        leftController.onPopStash = { [weak self] reference in
            self?.gitPopStash(reference: reference)
        }
        leftController.onApplyStash = { [weak self] reference in
            self?.gitApplyStash(reference: reference)
        }
        leftController.onDropStash = { [weak self] reference in
            self?.gitDropStash(reference: reference)
        }
        leftController.onOpenGitConsole = { [weak self] in
            self?.onOpenGitConsole?()
        }
        leftController.onLoadMoreHistory = { [weak self] in
            guard let self, let wsID = self.appState.activeWorkspaceID else { return }
            self.loadGitHistory(for: wsID, append: true)
        }
        leftController.onToggleExpandCommit = { [weak self] commit in
            self?.toggleExpandHistoryCommit(commit)
        }
        leftController.onOpenCommitFileDiff = { [weak self] commit, file in
            self?.openCommitFileDiff(commit: commit, file: file)
        }
        leftController.onOpenTurnDiffFile = { [weak self] snapshot, file in
            self?.openTurnDiffFile(snapshot: snapshot, file: file)
        }
        leftController.onSendCommitToAgent = { [weak self] commit in
            self?.sendCommitToAgent(shortHash: commit.shortHash, subject: commit.subject)
        }
        leftController.onClearHistoryFileFilter = { [weak self] in
            self?.clearGitHistoryFileFilter()
        }
        leftController.onShowFileHistory = { [weak self] fileURL in
            self?.showGitHistoryForFile(fileURL)
        }
        leftController.onFilterHistoryToFile = { [weak self] relativePath in
            guard let self, let rootURL = self.appState.activeWorkspace?.rootURL else { return }
            let fileURL = rootURL.appendingPathComponent(relativePath).standardizedFileURL
            self.showGitHistoryForFile(fileURL)
        }
        leftController.onCheckoutCommit = { [weak self] commit in
            self?.runGitMutation(failureTitle: "Checkout Commit Failed") { repoURL, service in
                try await service.checkoutCommit(in: repoURL, hash: commit.hash)
            }
        }
        leftController.onCherryPickCommit = { [weak self] commit in
            self?.runGitMutation(failureTitle: "Cherry-pick Failed") { repoURL, service in
                try await service.cherryPick(in: repoURL, hash: commit.hash)
            }
        }
        leftController.onRevertCommit = { [weak self] commit in
            self?.runGitMutation(failureTitle: "Revert Commit Failed") { repoURL, service in
                try await service.revertCommit(in: repoURL, hash: commit.hash)
            }
        }

        mainAreaController.onActivateGroup = { [weak self] groupID in
            guard let self else { return }
            guard self.appState.activeWorkspace?.activeGroupID != groupID else { return }
            self.appState.updateActiveWorkspace { $0.activeGroupID = groupID }
            self.syncUI()
        }
        mainAreaController.onSelectTab = { [weak self] groupID, tabID in
            guard let self, let wsID = self.appState.activeWorkspaceID else { return }
            self.appState.updateActiveWorkspace { context in
                _ = context.selectTab(id: tabID, inGroup: groupID)
            }
            self.clearTerminalBell(tabID: tabID, syncAfter: false)
            _ = self.appState.clearDoneAgentStatus(tabID: tabID)
            self.syncUI()
            if let tab = self.appState.activeWorkspace?.mainPaneRoot.tab(withID: tabID) {
                switch tab.kind {
                case .diff, .compareFiles, .commitDiff, .turnDiff:
                    self.loadDiff(for: tab, in: wsID)
                case .pushPreview:
                    if self.pushPreviewStates[tab.id] == nil {
                        self.loadPushPreview(for: tab.id, in: wsID)
                    }
                case .terminal:
                    self.mainAreaController.focusActiveTerminal(in: self.appState.activeWorkspace!)
                case .file, .projectTree, .pluginView:
                    break
                }
            }
        }
        mainAreaController.onCloseTab = { [weak self] groupID, tabID in
            self?.closeTab(groupID: groupID, tabID: tabID)
        }
        mainAreaController.onCloseOtherTabs = { [weak self] groupID, tabID in
            self?.closeOtherTabs(groupID: groupID, keepingTabID: tabID)
        }
        mainAreaController.onCloseAllTabs = { [weak self] groupID in
            self?.closeAllTabs(groupID: groupID)
        }
        mainAreaController.onCloseUnmodifiedTabs = { [weak self] groupID in
            self?.closeUnmodifiedTabs(groupID: groupID)
        }
        mainAreaController.onMoveTab = { [weak self] tabID, sourceGroupID, targetGroupID, targetIndex in
            guard let self else { return }
            self.appState.updateActiveWorkspace { context in
                _ = context.moveTab(id: tabID, from: sourceGroupID, to: targetGroupID, at: targetIndex)
            }
            self.syncUI()
        }
        mainAreaController.onSplitGroup = { [weak self] groupID, axis in
            self?.appState.updateActiveWorkspace { context in
                _ = context.splitGroup(id: groupID, axis: axis)
            }
            self?.syncUI()
        }
        mainAreaController.onCloseGroup = { [weak self] groupID in
            self?.closeGroup(groupID: groupID)
        }
        mainAreaController.onSplitAndMoveTab = { [weak self] groupID, tabID, axis in
            guard let self else { return }
            self.appState.updateActiveWorkspace { context in
                _ = context.splitAndMoveTab(id: tabID, fromGroup: groupID, axis: axis)
            }
            self.syncUI()
        }
        mainAreaController.onOpenTabInWorkspace = { [weak self] tabID, targetWorkspaceID in
            self?.openTabInWorkspace(tabID: tabID, targetWorkspaceID: targetWorkspaceID)
        }
        mainAreaController.onNewFile = { [weak self] in
            self?.promptNewFile()
        }
        mainAreaController.onNewScratchFile = { [weak self] in
            self?.createAndOpenScratchFile()
        }
        mainAreaController.onNewTerminal = { [weak self] in
            self?.addTerminalSession()
        }
        mainAreaController.onLaunchAgent = { [weak self] preset in
            self?.launchAgent(preset)
        }
        mainAreaController.onOpenWorkspaceFolder = { [weak self] in
            self?.promptOpenProject()
        }
        mainAreaController.onQuickOpen = { [weak self] in
            self?.showQuickOpen()
        }
        mainAreaController.onToggleSidebar = { [weak self] in
            self?.toggleSidebar(section: nil)
        }
        mainAreaController.onOpenFile = { [weak self] url in
            self?.openFileAndFocusEditor(url)
        }
        mainAreaController.onCompareFiles = { [weak self] leftURL, rightURL in
            self?.openCompareFiles(left: leftURL, right: rightURL)
        }
        mainAreaController.onOpenInTerminal = { [weak self] directoryURL in
            self?.addTerminalSession(workingDirectory: directoryURL)
        }
        mainAreaController.onWillMutateFileTreePaths = { [weak self] urls in
            self?.recordUserFileMutations(urls)
        }
        mainAreaController.onDidRenameFileTreeItem = { [weak self] oldURL, newURL in
            self?.handleFileTreeRenamedItem(from: oldURL, to: newURL)
        }
        mainAreaController.onDidDeleteFileTreeItems = { [weak self] urls in
            self?.handleFileTreeDeletedItems(at: urls)
        }
        mainAreaController.onMarkDirty = { [weak self] tabID, isDirty in
            self?.updateTabAcrossWorkspaces(tabID: tabID) { context in
                context.markTabDirty(id: tabID, isDirty: isDirty)
            }
            self?.syncUI()
        }
        mainAreaController.onSaveTab = { [weak self] tabID, content in
            self?.saveTab(id: tabID, content: content)
        }
        mainAreaController.onReloadExternalChange = { [weak self] tabID in
            self?.reloadExternalChange(tabID: tabID)
        }
        mainAreaController.onKeepLocalChanges = { [weak self] tabID in
            self?.updateTabAcrossWorkspaces(tabID: tabID) { context in
                context.clearExternalUpdate(id: tabID)
            }
            self?.syncUI()
        }
        mainAreaController.onEditorTabCreated = { [weak self] tabID in
            self?.refreshGitGutter(for: tabID)
        }
        mainAreaController.terminalTargetsProvider = { [weak self] editorTabID in
            guard let self,
                  let workspace = self.appState.workspaces.first(where: { $0.mainPaneRoot.tab(withID: editorTabID) != nil }) else {
                return []
            }
            return workspace.terminalTabs().map { (tabID: $0.id, title: $0.title) }
        }
        mainAreaController.onSendEditorSelectionToTerminal = { [weak self] editorTabID, targetTerminalTabID in
            self?.sendEditorSelectionToTerminal(editorTabID: editorTabID, targetTerminalTabID: targetTerminalTabID)
        }
        mainAreaController.onSendFileTreeURLsToTerminal = { [weak self] treeTabID, urls, targetTerminalTabID in
            self?.sendFileURLsToTerminal(urls, fromTabID: treeTabID, targetTerminalTabID: targetTerminalTabID)
        }
        mainAreaController.onRevealFileInProjectTree = { [weak self] editorTabID, fileURL in
            self?.revealFileInProjectTree(fileURL, fromEditorTabID: editorTabID)
        }
        mainAreaController.onOpenFileInBrowser = { [weak self] editorTabID, fileURL in
            self?.openHTMLFileInBrowser(tabID: editorTabID, fileURL: fileURL)
        }
        mainAreaController.editorPluginActionsProvider = { [weak self] editorTabID, fileURL in
            guard let self else { return [] }
            let config: PhasmConfig
            if let workspace = self.appState.workspaces.first(where: { $0.mainPaneRoot.tab(withID: editorTabID) != nil }),
               let wsConfig = self.configs[workspace.id] {
                config = wsConfig
            } else {
                config = self.activeConfig
            }
            return config.actions.filter { $0.matches(context: .editor, fileURL: fileURL) }
        }
        mainAreaController.onRunEditorPluginAction = { [weak self] editorTabID, action in
            self?.runEditorPluginAction(editorTabID: editorTabID, action: action)
        }
        mainAreaController.fileTreePluginActionsProvider = { [weak self] targetURL in
            guard let self else { return [] }
            return self.activeConfig.actions.filter { $0.matches(context: .fileTree, fileURL: targetURL) }
        }
        mainAreaController.onRunFileTreePluginAction = { [weak self] action, targetURL in
            self?.runFileTreePluginAction(action, targetURL: targetURL)
        }
        mainAreaController.onStageHunk = { [weak self] diff, hunkIndex in
            self?.applyHunk(diff: diff, hunkIndex: hunkIndex, cached: true, reverse: false)
        }
        mainAreaController.onUnstageHunk = { [weak self] diff, hunkIndex in
            self?.applyHunk(diff: diff, hunkIndex: hunkIndex, cached: true, reverse: true)
        }
        mainAreaController.onRevertHunk = { [weak self] diff, hunkIndex in
            self?.applyHunk(diff: diff, hunkIndex: hunkIndex, cached: false, reverse: true)
        }
        mainAreaController.onOpenFileAtLine = { [weak self] url, line in
            self?.appState.updateActiveWorkspace { context in
                context.openFile(url, line: line, column: 1)
            }
            self?.syncUI()
        }
        mainAreaController.onNavigateDiffFile = { [weak self] tabID, delta in
            self?.navigateDiffFile(tabID: tabID, delta: delta)
        }
        mainAreaController.onSwapCompareFiles = { [weak self] tabID in
            self?.swapCompareFiles(tabID: tabID)
        }
        mainAreaController.onAddReviewComment = { [weak self] comment in
            self?.appState.updateActiveWorkspace { context in
                context.addReviewComment(comment)
            }
            self?.syncUI()
        }
        mainAreaController.onUpdateReviewComment = { [weak self] commentID, body in
            self?.appState.updateActiveWorkspace { context in
                _ = context.updateReviewComment(id: commentID, body: body)
            }
            self?.syncUI()
        }
        mainAreaController.onDeleteReviewComment = { [weak self] commentID in
            self?.appState.updateActiveWorkspace { context in
                _ = context.removeReviewComment(id: commentID)
            }
            self?.syncUI()
        }
        mainAreaController.onClearReviewComments = { [weak self] in
            self?.appState.updateActiveWorkspace { context in
                context.clearReviewComments()
            }
            self?.syncUI()
        }
        mainAreaController.onSendReviewToTerminal = { [weak self] targetTabID in
            self?.sendReviewCommentsToTerminal(targetTabID: targetTabID)
        }
        mainAreaController.onSendReferenceToTerminal = { [weak self] reference, targetTabID in
            self?.sendReferenceToTerminal(reference, targetTabID: targetTabID)
        }
        mainAreaController.onSendCommitToAgent = { [weak self] commitContext, fileURL, line in
            self?.sendCommitToAgent(
                shortHash: commitContext.shortHash,
                subject: commitContext.subject,
                fileURL: fileURL,
                line: line
            )
        }
        mainAreaController.onShowFileHistory = { [weak self] fileURL in
            self?.showGitHistoryForFile(fileURL)
        }
        mainAreaController.onPushPreviewRefresh = { [weak self] tabID in
            guard let self, let info = self.workspaceInfo(forTabID: tabID) else { return }
            self.loadPushPreview(for: tabID, in: info.workspace.id)
        }
        mainAreaController.onPushPreviewPush = { [weak self] tabID in
            self?.performGitPush(forceWithLease: false, previewTabID: tabID)
        }
        mainAreaController.onPushPreviewForcePush = { [weak self] tabID in
            self?.performGitPush(forceWithLease: true, previewTabID: tabID)
        }
        mainAreaController.onPushPreviewSelectScope = { [weak self] tabID, selection in
            self?.selectPushPreviewScope(tabID: tabID, selection: selection)
        }
        mainAreaController.onPushPreviewSelectFile = { [weak self] tabID, path in
            self?.selectPushPreviewFile(tabID: tabID, path: path)
        }

        mainAreaController.onTerminalTitleChanged = { [weak self] tabID, title in
            self?.updateTerminalTitle(tabID: tabID, title: title)
        }
        mainAreaController.onTerminalDirectoryChanged = { [weak self] tabID, url in
            self?.updateTerminalDirectory(tabID: tabID, url: url)
        }
        mainAreaController.onTerminalBell = { [weak self] tabID in
            self?.markTerminalBell(tabID: tabID)
        }
        mainAreaController.onTerminalCommandFinished = { [weak self] tabID, exitCode, durationNanos in
            self?.updateTerminalCommandFinished(tabID: tabID, exitCode: exitCode, durationNanos: durationNanos)
        }
        mainAreaController.onTerminalProgressChanged = { [weak self] tabID, activity in
            self?.updateTerminalActivity(tabID: tabID, activity: activity)
        }
        mainAreaController.onTerminalProgramStatusReported = { [weak self] tabID, report in
            self?.handleProgramStatus(report, tabID: tabID)
        }
        mainAreaController.onTerminalResumeSession = { [weak self] discovered in
            self?.resumeDiscoveredAgentSession(discovered)
        }
        mainAreaController.onTerminalLeafFocused = { [weak self] tabID, leafID in
            guard let self else { return }
            self.appState.updateActiveWorkspace { context in
                if let group = context.mainPaneRoot.allTabGroups.first(where: { $0.tabs.contains(where: { $0.id == tabID }) }) {
                    context.activeGroupID = group.id
                    context.mainPaneRoot.selectTab(id: tabID, in: group.id)
                }
                context.recordFocusedTerminal(tabID: tabID)
            }
            if self.hasFinishedInit,
               !self.isReplayingFocusHistory,
               let workspaceID = self.appState.activeWorkspaceID {
                self.focusHistory.record(
                    FocusHistoryEntry(
                        workspaceID: workspaceID,
                        tabID: tabID,
                        terminalLeafID: leafID
                    )
                )
            }
            let clearedDone = self.appState.clearDoneAgentStatus(tabID: tabID)
            self.clearTerminalBell(tabID: tabID, syncAfter: !clearedDone)
            if clearedDone {
                self.syncUI()
            }
        }
        notificationBusToken = notificationBus.subscribe { [weak self] store in
            guard let self else { return }
            self.notificationOverlay.update(from: store)
        }
        notificationOverlay.update(from: notificationBus.store)

        mainAreaController.moreActionsStateProvider = { [weak self] in
            guard let self else {
                return MainHeaderMoreActionsState(
                    pinImportantNotifications: true,
                    hasNotifications: false,
                    hasAttentionTerminal: false,
                    canNavigateBack: false,
                    canNavigateForward: false
                )
            }
            let currentTabID = self.appState.activeWorkspace?.activeTab?.id
            let hasAttention = self.appState.nextAttentionTerminal(
                after: currentTabID,
                includeHookStatuses: self.isAgentControlEnabled
            ) != nil
            return MainHeaderMoreActionsState(
                pinImportantNotifications: self.notificationBus.pinImportantNotifications,
                hasNotifications: !self.notificationBus.isEmpty,
                hasAttentionTerminal: hasAttention,
                canNavigateBack: self.canNavigateFocusBack,
                canNavigateForward: self.canNavigateFocusForward,
                groupTabs: self.groupTabs
            )
        }
        mainAreaController.onToggleGroupTabs = { [weak self] in
            self?.toggleGroupTabs()
        }
        mainAreaController.onSortTabs = { [weak self] in
            self?.sortActiveWorkspaceTabs()
        }
        mainAreaController.onTogglePinImportantNotifications = { [weak self] in
            guard let self else { return }
            self.onRequestSetPinImportantNotifications?(!self.notificationBus.pinImportantNotifications)
        }
        mainAreaController.onClearAllNotifications = { [weak self] in
            self?.notificationOverlay.collapse(animated: false)
            self?.notificationBus.clearAll()
        }
        mainAreaController.onShowCommandPalette = { [weak self] in
            self?.showCommandPalette()
        }
        mainAreaController.onShowSearchEverywhere = { [weak self] in
            self?.showSearchEverywhere()
        }
        mainAreaController.onJumpToNextAttentionTerminal = { [weak self] in
            self?.jumpToNextAttentionTerminal()
        }
        mainAreaController.onNavigateBack = { [weak self] in
            self?.navigateFocusBack()
        }
        mainAreaController.onNavigateForward = { [weak self] in
            self?.navigateFocusForward()
        }
        notificationOverlay.onActivateNotification = { [weak self] notification in
            self?.handleNotificationActivation(notification)
        }
        notificationOverlay.onDismissNotification = { [weak self] id in
            self?.notificationBus.dismiss(id: id)
        }
        notificationOverlay.onClearAll = { [weak self] in
            self?.notificationBus.clearAll()
        }
        notificationOverlay.onExpandedChanged = { [weak self] isExpanded in
            self?.updateNotificationOutsideClickMonitor(isExpanded: isExpanded)
        }
        mainAreaController.onTerminalCloseLeaf = { [weak self] tabID, leafID, processAlive in
            self?.closeTerminalLeaf(tabID: tabID, leafID: leafID, requireConfirmation: processAlive)
        }
        mainAreaController.onTerminalOpenFileLink = { [weak self] url, line, column in
            self?.appState.updateActiveWorkspace { context in
                context.openFile(url, line: line, column: column)
            }
            self?.syncUI()
        }
        mainAreaController.onPluginOpenFile = { [weak self] url, line, column in
            self?.appState.updateActiveWorkspace { context in
                context.openFile(url, line: line, column: column)
            }
            self?.syncUI()
        }
        mainAreaController.onPluginPasteToTerminal = { [weak self] text, sendEnter in
            guard let self,
                  let workspace = self.appState.activeWorkspace,
                  let tabID = workspace.preferredTerminalTabID() else {
                return false
            }
            let payload = sendEnter ? text + "\n" : text
            return self.pasteTextToTerminal(payload, tabID: tabID, in: workspace.id)
        }

        quickOpenController.onSelectFile = { [weak self] url in
            self?.appState.updateActiveWorkspace { context in
                context.openFile(url)
            }
            self?.syncUI()
        }
        quickOpenController.onClose = { [weak self] in
            self?.quickOpenIndexTask?.cancel()
            self?.quickOpenIndexTask = nil
        }

        searchEverywhereController.onSelectFile = { [weak self] url in
            self?.appState.updateActiveWorkspace { context in
                context.openFile(url)
            }
            self?.syncUI()
        }
        searchEverywhereController.onSelectSymbol = { [weak self] symbol in
            self?.appState.updateActiveWorkspace { context in
                context.openFile(symbol.url, line: symbol.line, column: symbol.column)
            }
            self?.syncUI()
        }
        searchEverywhereController.onClose = { [weak self] in
            self?.searchEverywhereIndexTask?.cancel()
            self?.searchEverywhereIndexTask = nil
        }

        findInFilesController.onSelectMatch = { [weak self] match in
            self?.appState.updateActiveWorkspace { context in
                context.openFile(match.url, line: match.line, column: match.column)
            }
            self?.syncUI()
        }

        commandPaletteController.onSelectAction = { [weak self] action in
            self?.runPluginActionFromPalette(action)
        }
        commandPaletteController.onSelectPluginView = { [weak self] view in
            self?.openPluginView(view)
        }
        commandPaletteController.onSelectTheme = { [weak self] theme in
            self?.onRequestSelectTheme?(theme)
        }
        commandPaletteController.onOpenSettings = { [weak self] in
            self?.onRequestShowSettings?()
        }
        commandPaletteController.onNewWindow = { [weak self] in
            self?.onRequestNewWindow?()
        }
        commandPaletteController.onOpenGitConsole = { [weak self] in
            self?.onOpenGitConsole?()
        }
        commandPaletteController.onGitBlameLine = { [weak self] in
            self?.showGitBlameForActiveLine()
        }
        commandPaletteController.onGitHistoryForFile = { [weak self] in
            self?.showGitHistoryForActiveFile()
        }
        commandPaletteController.onNavigateBack = { [weak self] in
            self?.navigateFocusBack()
        }
        commandPaletteController.onNavigateForward = { [weak self] in
            self?.navigateFocusForward()
        }
        commandPaletteController.onOpenCookbook = { [weak self] pageID, anchor in
            self?.onOpenCookbook?(pageID, anchor)
        }
    }

    private func openHTMLFileInBrowser(tabID: UUID, fileURL: URL) {
        let openInBrowser: @MainActor @Sendable () -> Void = {
            if let probeURL = URL(string: "https://example.com"),
               let browserURL = NSWorkspace.shared.urlForApplication(toOpen: probeURL)
            {
                NSWorkspace.shared.open(
                    [fileURL],
                    withApplicationAt: browserURL,
                    configuration: NSWorkspace.OpenConfiguration()
                )
            } else {
                NSWorkspace.shared.open(fileURL)
            }
        }

        if let wsIndex = appState.workspaces.firstIndex(where: { $0.mainPaneRoot.tab(withID: tabID) != nil }),
           let tab = appState.workspaces[wsIndex].mainPaneRoot.tab(withID: tabID),
           tab.isDirty,
           let content = mainAreaController.currentText(for: tabID)
        {
            writeTabContentAsync(
                content,
                to: fileURL,
                tabID: tabID,
                workspaceIndex: wsIndex,
                onSuccess: { [weak self] in
                    self?.syncUI()
                    openInBrowser()
                },
                onError: { [weak self] error in
                    self?.showAlert(
                        title: "Unable to Save File",
                        message: error.localizedDescription,
                        style: .warning
                    )
                }
            )
            return
        }

        openInBrowser()
    }

    private func closeTab(groupID: UUID, tabID: UUID) {
        if let workspace = appState.activeWorkspace,
           let tab = workspace.mainPaneRoot.tab(withID: tabID) {
            switch tab.kind {
            case .terminal(let session):
                guard confirmCloseTerminal(session: session, closingPaneOnly: false) else {
                    return
                }
            case .file:
                if let fileURL = tab.fileURL, ScratchFileStore.isScratchFile(fileURL) {
                    let liveText = mainAreaController.currentText(for: tab.id)
                    if let liveText, !liveText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        if tab.isDirty,
                           let wsIndex = appState.workspaces.firstIndex(where: { $0.id == workspace.id })
                        {
                            writeTabContentAsync(liveText, to: fileURL, tabID: tab.id, workspaceIndex: wsIndex)
                        }
                    } else {
                        ScratchFileStore.deleteIfEmptyAsync(at: fileURL, content: liveText)
                    }
                } else if tab.isDirty, let fileURL = tab.fileURL {
                    guard confirmCloseDirtyFileTab(
                        workspaceID: workspace.id,
                        tabID: tab.id,
                        fileURL: fileURL,
                        title: tab.title
                    ) else {
                        return
                    }
                }
            case .diff, .compareFiles, .commitDiff, .turnDiff, .pushPreview, .projectTree, .pluginView:
                break
            }
        }
        diffCache.removeValue(forKey: tabID)
        diffLoadGenerations.removeValue(forKey: tabID)
        cleanupPushPreviewState(for: tabID)
        gitGutterGenerations.removeValue(forKey: tabID)
        pendingSaveTabIDs.remove(tabID)
        appState.updateActiveWorkspace { context in
            _ = context.closeTab(id: tabID, inGroup: groupID)
        }
        syncUI()
    }

    private func closeOtherTabs(groupID: UUID, keepingTabID: UUID) {
        guard let workspace = appState.activeWorkspace,
              let group = workspace.mainPaneRoot.group(for: groupID),
              group.tabs.contains(where: { $0.id == keepingTabID }) else {
            return
        }
        let targets = group.tabs.filter { $0.id != keepingTabID }
        closeTabs(inGroup: groupID, tabs: targets)
    }

    private func closeAllTabs(groupID: UUID) {
        guard let workspace = appState.activeWorkspace,
              let group = workspace.mainPaneRoot.group(for: groupID) else {
            return
        }
        closeTabs(inGroup: groupID, tabs: group.tabs)
    }

    private func closeGroup(groupID: UUID) {
        guard let workspace = appState.activeWorkspace,
              let group = workspace.mainPaneRoot.group(for: groupID) else {
            return
        }
        if !group.tabs.isEmpty {
            closeAllTabs(groupID: groupID)
            return
        }
        guard workspace.mainPaneRoot.allTabGroups.count > 1 else { return }
        appState.updateActiveWorkspace { context in
            _ = context.closeGroup(id: groupID)
        }
        syncUI()
    }

    private func closeUnmodifiedTabs(groupID: UUID) {
        guard let workspace = appState.activeWorkspace,
              let group = workspace.mainPaneRoot.group(for: groupID) else {
            return
        }
        let targets = group.tabs.filter(\.isUnmodifiedClosable)
        closeTabs(inGroup: groupID, tabs: targets)
    }

    private func closeTabs(inGroup groupID: UUID, tabs: [MainTabItem]) {
        guard !tabs.isEmpty, let workspace = appState.activeWorkspace else { return }

        var dirtyNonScratchTabs: [(workspaceID: UUID, tabID: UUID, fileURL: URL, title: String)] = []
        var terminalSessions: [TerminalSession] = []

        for tab in tabs {
            switch tab.kind {
            case .terminal(let session):
                terminalSessions.append(session)
            case .file:
                if let fileURL = tab.fileURL, !ScratchFileStore.isScratchFile(fileURL), tab.isDirty {
                    dirtyNonScratchTabs.append((workspace.id, tab.id, fileURL, tab.title))
                }
            case .diff, .compareFiles, .commitDiff, .turnDiff, .pushPreview, .projectTree, .pluginView:
                break
            }
        }

        if dirtyNonScratchTabs.count == 1, let single = dirtyNonScratchTabs.first {
            guard confirmCloseDirtyFileTab(
                workspaceID: single.workspaceID,
                tabID: single.tabID,
                fileURL: single.fileURL,
                title: single.title
            ) else {
                return
            }
        } else if dirtyNonScratchTabs.count > 1 {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "You have \(dirtyNonScratchTabs.count) unsaved files."
            alert.informativeText = "Do you want to save your changes before closing these tabs?"
            alert.addButton(withTitle: "Save All")
            alert.addButton(withTitle: "Don't Save")
            alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
            alert.hideAppIcon()

            switch alert.runModal() {
            case .alertFirstButtonReturn:
                let batch = dirtyNonScratchTabs.map { ($0.workspaceID, $0.tabID, $0.fileURL) }
                guard saveDirtyTabs(batch) else { return }
            case .alertSecondButtonReturn:
                break
            default:
                return
            }
        }

        if terminalSessions.count == 1, let single = terminalSessions.first {
            guard confirmCloseTerminal(session: single, closingPaneOnly: false) else {
                return
            }
        } else if terminalSessions.count > 1 {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Close \(terminalSessions.count) terminal tabs?"
            alert.informativeText = "Running processes in these terminals will be terminated."
            alert.addButton(withTitle: "Close")
            alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
            alert.hideAppIcon()
            guard alert.runModal() == .alertFirstButtonReturn else {
                return
            }
        }

        let wsIndex = appState.workspaces.firstIndex(where: { $0.id == workspace.id })
        for tab in tabs {
            if case .file = tab.kind, let fileURL = tab.fileURL, ScratchFileStore.isScratchFile(fileURL) {
                let liveText = mainAreaController.currentText(for: tab.id)
                if let liveText, !liveText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if tab.isDirty, let wsIndex {
                        writeTabContentAsync(liveText, to: fileURL, tabID: tab.id, workspaceIndex: wsIndex)
                    }
                } else {
                    ScratchFileStore.deleteIfEmptyAsync(at: fileURL, content: liveText)
                }
            }
            diffCache.removeValue(forKey: tab.id)
            diffLoadGenerations.removeValue(forKey: tab.id)
            cleanupPushPreviewState(for: tab.id)
            gitGutterGenerations.removeValue(forKey: tab.id)
            pendingSaveTabIDs.remove(tab.id)
        }

        let tabIDs = tabs.map(\.id)
        appState.updateActiveWorkspace { context in
            _ = context.closeTabs(ids: tabIDs, inGroup: groupID)
        }
        syncUI()
    }

    private func confirmCloseDirtyFileTab(
        workspaceID: UUID,
        tabID: UUID,
        fileURL: URL,
        title: String
    ) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Do you want to save the changes made to \"\(title)\"?"
        alert.informativeText = "Your changes will be lost if you don't save them."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Don't Save")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.hideAppIcon()

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return saveDirtyTabs([(workspaceID: workspaceID, tabID: tabID, fileURL: fileURL)])
        case .alertSecondButtonReturn:
            return true
        default:
            return false
        }
    }

    private func closeTerminalWork(workspaceID: UUID, tabID: UUID) {
        if let workspace = appState.workspaces.first(where: { $0.id == workspaceID }),
           let tab = workspace.mainPaneRoot.tab(withID: tabID),
           case .terminal(let session) = tab.kind,
           !confirmCloseTerminal(session: session, closingPaneOnly: false) {
            return
        }
        diffCache.removeValue(forKey: tabID)
        appState.updateWorkspace(id: workspaceID) { context in
            for group in context.mainPaneRoot.allTabGroups where group.tabs.contains(where: { $0.id == tabID }) {
                _ = context.closeTab(id: tabID, inGroup: group.id)
                break
            }
        }
        syncUI()
    }

    private func saveTab(id tabID: UUID, content: String) {
        guard let wsIndex = appState.workspaces.firstIndex(where: { $0.mainPaneRoot.tab(withID: tabID) != nil }),
              let tab = appState.workspaces[wsIndex].mainPaneRoot.tab(withID: tabID),
              let fileURL = tab.fileURL
        else { return }

        let wsID = appState.workspaces[wsIndex].id
        let rootURL = appState.workspaces[wsIndex].rootURL
        let config = configs[wsID] ?? globalConfig

        if formattingTabIDs.contains(tabID) {
            pendingSaveTabIDs.insert(tabID)
            return
        }

        if let formatter = config.formatter(for: fileURL, forSave: true) {
            formattingTabIDs.insert(tabID)
            Task { @MainActor [weak self] in
                defer {
                    self?.formattingTabIDs.remove(tabID)
                    self?.pendingSaveTabIDs.remove(tabID)
                }
                do {
                    let formatted = try await CLIFormatterService.format(
                        text: content,
                        fileURL: fileURL,
                        workspaceRoot: rootURL,
                        formatter: formatter
                    )
                    guard let self,
                          let currentWSIndex = self.appState.workspaces.firstIndex(where: { $0.mainPaneRoot.tab(withID: tabID) != nil })
                    else { return }

                    let currentBuffer = self.mainAreaController.currentText(for: tabID)
                    let textToWrite: String
                    if currentBuffer == content {
                        if formatted != content {
                            self.mainAreaController.replaceBufferTextPreservingCursor(
                                for: tabID,
                                text: formatted,
                                markDirty: false
                            )
                        }
                        textToWrite = formatted
                    } else {
                        textToWrite = currentBuffer ?? content
                    }

                    self.finishSavingTab(
                        content: textToWrite,
                        to: fileURL,
                        tabID: tabID,
                        workspaceIndex: currentWSIndex
                    )
                } catch {
                    guard let self else { return }
                    if let currentWSIndex = self.appState.workspaces.firstIndex(where: { $0.mainPaneRoot.tab(withID: tabID) != nil }) {
                        let textToWrite = self.mainAreaController.currentText(for: tabID) ?? content
                        self.finishSavingTab(
                            content: textToWrite,
                            to: fileURL,
                            tabID: tabID,
                            workspaceIndex: currentWSIndex
                        )
                    }
                    self.showAlert(
                        title: "Formatter Failed (\(formatter.name))",
                        message: error.localizedDescription,
                        style: .warning
                    )
                }
            }
            return
        }

        finishSavingTab(content: content, to: fileURL, tabID: tabID, workspaceIndex: wsIndex)
    }

    private func finishSavingTab(content: String, to fileURL: URL, tabID: UUID, workspaceIndex: Int) {
        let wsID = appState.workspaces[workspaceIndex].id
        writeTabContentAsync(
            content,
            to: fileURL,
            tabID: tabID,
            workspaceIndex: workspaceIndex,
            onSuccess: { [weak self] in
                guard let self else { return }
                self.syncUI()
                self.refreshGitState(for: wsID, includeWorktrees: false)
                if let workspace = self.appState.workspaces.first(where: { $0.id == wsID }) {
                    self.refreshOpenDiffTabs(in: workspace)
                }
            },
            onError: { [weak self] error in
                self?.showErrorAlert(error)
            }
        )
    }

    private func reloadExternalChange(tabID: UUID) {
        guard let wsIndex = appState.workspaces.firstIndex(where: { $0.mainPaneRoot.tab(withID: tabID) != nil }),
              let tab = appState.workspaces[wsIndex].mainPaneRoot.tab(withID: tabID),
              let fileURL = tab.fileURL
        else { return }

        let wsID = appState.workspaces[wsIndex].id
        Task { [weak self] in
            let loaded: (shouldReload: Bool, content: String?) = await Task.detached(priority: .userInitiated) {
                if FileContentClassifier.classifyFile(at: fileURL) == .text {
                    guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else {
                        return (false, nil)
                    }
                    return (true, text)
                } else {
                    return (true, nil)
                }
            }.value
            guard loaded.shouldReload,
                  let self,
                  let currentWSIndex = self.appState.workspaces.firstIndex(where: { $0.id == wsID }),
                  self.appState.workspaces[currentWSIndex].mainPaneRoot.tab(withID: tabID) != nil
            else { return }
            self.appState.workspaces[currentWSIndex].markTabDirty(id: tabID, isDirty: false)
            self.mainAreaController.reloadBuffer(for: tabID, content: loaded.content)
            self.refreshGitGutter(for: tabID)
            self.syncUI()
        }
    }

    private func applyHunk(diff: GitFileDiff, hunkIndex: Int, cached: Bool, reverse: Bool) {
        guard let patch = diff.buildPatch(for: hunkIndex) else { return }
        runGitMutation { repoURL, service in
            try await service.applyPatch(in: repoURL, patch: patch, cached: cached, reverse: reverse)
        }
    }

    var hasActiveGitRepository: Bool {
        guard let wsID = appState.activeWorkspaceID else { return false }
        return gitStatuses[wsID] != nil
    }

    var canRunGitRemoteOperation: Bool {
        guard let wsID = appState.activeWorkspaceID, gitStatuses[wsID] != nil else { return false }
        return !busyGitRemoteWorkspaces.contains(wsID)
    }

    var canStageAllGitChanges: Bool {
        guard let wsID = appState.activeWorkspaceID, let status = gitStatuses[wsID] else { return false }
        return status.entries.contains { $0.isUnstaged || $0.isUntracked }
    }

    var canUnstageAllGitChanges: Bool {
        guard let wsID = appState.activeWorkspaceID, let status = gitStatuses[wsID] else { return false }
        return !status.stagedEntries.isEmpty
    }

    var canStashGitChanges: Bool {
        guard let wsID = appState.activeWorkspaceID, let status = gitStatuses[wsID] else { return false }
        return !status.entries.isEmpty
    }

    var canPopGitStash: Bool {
        guard let wsID = appState.activeWorkspaceID, gitStatuses[wsID] != nil else { return false }
        return !(gitStashes[wsID]?.isEmpty ?? true)
    }

    func gitFetch() {
        runGitMutation(
            failureTitle: "Fetch Failed",
            isRemote: true,
            successTitle: "Fetched"
        ) { repoURL, service in
            try await service.fetch(in: repoURL)
        }
    }

    func gitPull() {
        runGitMutation(
            failureTitle: "Pull Failed",
            isRemote: true,
            successTitle: "Pulled"
        ) { repoURL, service in
            try await service.pull(in: repoURL)
        }
    }

    func gitPush() {
        guard let workspace = appState.activeWorkspace,
              gitStatuses[workspace.id] != nil
        else { return }
        var openedTab: MainTabItem?
        appState.updateActiveWorkspace { context in
            openedTab = context.openPushPreview()
        }
        guard let tab = openedTab else { return }
        loadPushPreview(for: tab.id, in: workspace.id)
    }

    func gitForcePush() {
        gitPush()
    }

    private func performGitPush(forceWithLease: Bool, previewTabID: UUID?) {
        let targetWorkspace: WorkspaceContext?
        if let previewTabID {
            targetWorkspace = workspaceInfo(forTabID: previewTabID)?.workspace
        } else {
            targetWorkspace = appState.activeWorkspace
        }
        guard let workspace = targetWorkspace,
              let status = gitStatuses[workspace.id],
              !busyGitRemoteWorkspaces.contains(workspace.id)
        else { return }

        if forceWithLease {
            let branchText = status.branch.head.map { "branch \"\($0)\"" } ?? "the current branch"
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Force push \(branchText)?"
            alert.informativeText = "Running git push --force-with-lease will rewrite remote history if no new upstream commits were pushed."
            let forceButton = alert.addButton(withTitle: "Force Push")
            forceButton.hasDestructiveAction = true
            alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
            alert.hideAppIcon()
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }

        let wsID = workspace.id
        let rootURL = workspace.rootURL
        let branchName = status.branch.head
        let service = gitService
        busyGitRemoteWorkspaces.insert(wsID)
        if let previewTabID {
            pushPreviewStates[previewTabID]?.isPushing = true
        }
        syncUI()

        Task { [weak self] in
            let pushError: Error? = await Task.detached(priority: .userInitiated) {
                do {
                    try await service.push(in: rootURL, forceWithLease: forceWithLease)
                    return nil
                } catch {
                    return error
                }
            }.value

            guard let self else { return }
            self.busyGitRemoteWorkspaces.remove(wsID)
            if let pushError {
                if let previewTabID {
                    self.pushPreviewStates[previewTabID]?.isPushing = false
                }
                self.syncUI()
                self.showGitErrorToast(
                    title: forceWithLease ? "Force Push Failed" : "Push Failed",
                    message: pushError.localizedDescription
                )
                return
            }

            if let previewTabID,
               let wsIndex = self.appState.workspaces.firstIndex(where: { $0.id == wsID }) {
                self.cleanupPushPreviewState(for: previewTabID)
                let owningGroupID = self.appState.workspaces[wsIndex].mainPaneRoot.allTabGroups
                    .first(where: { $0.tabs.contains(where: { $0.id == previewTabID }) })?.id
                _ = self.appState.workspaces[wsIndex].closeTab(id: previewTabID, inGroup: owningGroupID)
            }

            if let ws = self.appState.workspaces.first(where: { $0.id == wsID }) {
                self.mainAreaController.refreshProjectTrees(in: ws)
                self.refreshOpenDiffTabs(in: ws)
                self.reloadCleanOpenFiles(in: ws)
            }
            self.refreshGitState(for: wsID)
            self.syncUI()
            self.showGitSuccessToast(
                title: forceWithLease ? "Force Pushed" : "Pushed",
                subtitle: branchName
            )
        }
    }

    private func workspaceInfo(forTabID tabID: UUID) -> (workspace: WorkspaceContext, tab: MainTabItem)? {
        for workspace in appState.workspaces {
            if let tab = workspace.mainPaneRoot.tab(withID: tabID) {
                return (workspace, tab)
            }
        }
        return nil
    }

    private func cleanupPushPreviewState(for tabID: UUID) {
        pushPreviewStates.removeValue(forKey: tabID)
        pushPreviewLoadGenerations.removeValue(forKey: tabID)
        let prefix = "\(tabID.uuidString):"
        for key in pushPreviewCommitFilesGenerations.keys where key.hasPrefix(prefix) {
            pushPreviewCommitFilesGenerations.removeValue(forKey: key)
        }
        for key in pushPreviewDiffGenerations.keys where key.hasPrefix(prefix) {
            pushPreviewDiffGenerations.removeValue(forKey: key)
        }
    }

    private func loadPushPreview(for tabID: UUID, in workspaceID: UUID) {
        guard let workspace = appState.workspaces.first(where: { $0.id == workspaceID }) else { return }
        let generation = (pushPreviewLoadGenerations[tabID] ?? 0) &+ 1
        pushPreviewLoadGenerations[tabID] = generation

        var nextState = PushPreviewViewState()
        nextState.isLoading = true
        nextState.isPushing = pushPreviewStates[tabID]?.isPushing ?? false
        pushPreviewStates[tabID] = nextState
        syncUI()

        let rootURL = workspace.rootURL
        let service = gitService

        Task { [weak self] in
            let result: Result<GitPushPreview, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    return .success(try await service.pushPreview(in: rootURL))
                } catch {
                    return .failure(error)
                }
            }.value

            guard let self,
                  self.pushPreviewLoadGenerations[tabID] == generation,
                  self.appState.workspaces.first(where: { $0.id == workspaceID })?.mainPaneRoot.tab(withID: tabID) != nil
            else { return }

            switch result {
            case .success(let preview):
                var state = PushPreviewViewState()
                state.isLoading = false
                state.isPushing = self.busyGitRemoteWorkspaces.contains(workspaceID)
                state.preview = preview

                if preview.commits.count == 1, let onlyCommit = preview.commits.first {
                    state.selection = .commit(hash: onlyCommit.hash)
                    state.selectedFilePath = nil
                    self.pushPreviewStates[tabID] = state
                    self.syncUI()
                    self.loadPushPreviewCommitFiles(
                        tabID: tabID,
                        workspaceID: workspaceID,
                        commitHash: onlyCommit.hash
                    )
                } else {
                    state.selection = .allCommits
                    state.selectedFilePath = preview.aggregateFiles.first?.path
                    self.pushPreviewStates[tabID] = state
                    self.syncUI()
                    if let firstPath = preview.aggregateFiles.first?.path {
                        self.loadPushPreviewFileDiff(
                            tabID: tabID,
                            workspaceID: workspaceID,
                            selection: .allCommits,
                            path: firstPath,
                            baseRef: preview.baseRef
                        )
                    }
                }
            case .failure(let error):
                var state = PushPreviewViewState()
                state.isLoading = false
                state.isPushing = self.busyGitRemoteWorkspaces.contains(workspaceID)
                state.errorMessage = error.localizedDescription
                self.pushPreviewStates[tabID] = state
                self.syncUI()
            }
        }
    }

    private func selectPushPreviewScope(tabID: UUID, selection: PushPreviewSelection) {
        guard let info = workspaceInfo(forTabID: tabID),
              var state = pushPreviewStates[tabID],
              let preview = state.preview
        else { return }

        guard state.selection != selection else { return }
        state.selection = selection

        switch selection {
        case .allCommits:
            let firstPath = preview.aggregateFiles.first?.path
            state.selectedFilePath = firstPath
            pushPreviewStates[tabID] = state
            syncUI()
            if let firstPath, state.diffCache[selection.diffCacheKey(for: firstPath)] == nil {
                loadPushPreviewFileDiff(
                    tabID: tabID,
                    workspaceID: info.workspace.id,
                    selection: selection,
                    path: firstPath,
                    baseRef: preview.baseRef
                )
            }
        case .commit(let hash):
            if let cachedFiles = state.commitFilesByHash[hash] {
                let firstPath = cachedFiles.first?.path
                state.selectedFilePath = firstPath
                pushPreviewStates[tabID] = state
                syncUI()
                if let firstPath, state.diffCache[selection.diffCacheKey(for: firstPath)] == nil {
                    loadPushPreviewFileDiff(
                        tabID: tabID,
                        workspaceID: info.workspace.id,
                        selection: selection,
                        path: firstPath,
                        baseRef: preview.baseRef
                    )
                }
            } else {
                state.selectedFilePath = nil
                pushPreviewStates[tabID] = state
                syncUI()
                loadPushPreviewCommitFiles(
                    tabID: tabID,
                    workspaceID: info.workspace.id,
                    commitHash: hash
                )
            }
        }
    }

    private func selectPushPreviewFile(tabID: UUID, path: String) {
        guard let info = workspaceInfo(forTabID: tabID),
              var state = pushPreviewStates[tabID],
              let preview = state.preview
        else { return }

        state.selectedFilePath = path
        let selection = state.selection
        let cacheKey = selection.diffCacheKey(for: path)
        pushPreviewStates[tabID] = state
        syncUI()

        if state.diffCache[cacheKey] == nil {
            loadPushPreviewFileDiff(
                tabID: tabID,
                workspaceID: info.workspace.id,
                selection: selection,
                path: path,
                baseRef: preview.baseRef
            )
        }
    }

    private func loadPushPreviewCommitFiles(
        tabID: UUID,
        workspaceID: UUID,
        commitHash: String
    ) {
        guard let workspace = appState.workspaces.first(where: { $0.id == workspaceID }),
              var state = pushPreviewStates[tabID]
        else { return }

        let key = "\(tabID.uuidString):\(commitHash)"
        let generation = (pushPreviewCommitFilesGenerations[key] ?? 0) &+ 1
        pushPreviewCommitFilesGenerations[key] = generation
        state.loadingCommitFilesHashes.insert(commitHash)
        pushPreviewStates[tabID] = state
        syncUI()

        let rootURL = workspace.rootURL
        let service = gitService

        Task { [weak self] in
            let files: [GitCommitFileChange] = await Task.detached(priority: .userInitiated) {
                (try? await service.commitFiles(in: rootURL, hash: commitHash)) ?? []
            }.value

            guard let self,
                  self.pushPreviewCommitFilesGenerations[key] == generation,
                  var current = self.pushPreviewStates[tabID]
            else { return }

            current.loadingCommitFilesHashes.remove(commitHash)
            current.commitFilesByHash[commitHash] = files
            var pathToLoad: String?
            if current.selection == .commit(hash: commitHash), current.selectedFilePath == nil {
                pathToLoad = files.first?.path
                current.selectedFilePath = pathToLoad
            }
            let baseRef = current.preview?.baseRef
            self.pushPreviewStates[tabID] = current
            self.syncUI()

            if let pathToLoad {
                self.loadPushPreviewFileDiff(
                    tabID: tabID,
                    workspaceID: workspaceID,
                    selection: .commit(hash: commitHash),
                    path: pathToLoad,
                    baseRef: baseRef
                )
            }
        }
    }

    private func loadPushPreviewFileDiff(
        tabID: UUID,
        workspaceID: UUID,
        selection: PushPreviewSelection,
        path: String,
        baseRef: String?
    ) {
        guard let workspace = appState.workspaces.first(where: { $0.id == workspaceID }) else { return }
        let cacheKey = selection.diffCacheKey(for: path)
        let genKey = "\(tabID.uuidString):\(cacheKey)"
        let generation = (pushPreviewDiffGenerations[genKey] ?? 0) &+ 1
        pushPreviewDiffGenerations[genKey] = generation

        let rootURL = workspace.rootURL
        let service = gitService

        Task { [weak self] in
            let entry: CachedDiffEntry = await Task.detached(priority: .userInitiated) {
                do {
                    let rawDiff: String
                    switch selection {
                    case .allCommits:
                        rawDiff = try await service.rangeFileDiff(
                            in: rootURL,
                            baseRef: baseRef,
                            path: path
                        )
                    case .commit(let hash):
                        rawDiff = try await service.commitFileDiff(
                            in: rootURL,
                            hash: hash,
                            path: path
                        )
                    }
                    let parsed = GitDiffParser.parseSingle(rawDiff)
                    return CachedDiffEntry(diff: parsed)
                } catch {
                    return CachedDiffEntry(
                        diff: nil,
                        errorMessage: "Unable to load diff: \(error.localizedDescription)"
                    )
                }
            }.value

            guard let self,
                  self.pushPreviewDiffGenerations[genKey] == generation,
                  var current = self.pushPreviewStates[tabID]
            else { return }

            current.diffCache[cacheKey] = entry
            self.pushPreviewStates[tabID] = current
            self.syncUI()
        }
    }

    func gitStageAll() {
        runGitMutation(failureTitle: "Stage All Failed") { repoURL, service in
            try await service.stageAll(in: repoURL)
        }
    }

    func gitUnstageAll() {
        runGitMutation(failureTitle: "Unstage All Failed") { repoURL, service in
            try await service.unstageAll(in: repoURL)
        }
    }

    func promptNewBranch(from baseBranch: String? = nil) {
        guard let workspace = appState.activeWorkspace, gitStatuses[workspace.id] != nil else { return }
        let effectiveBase = baseBranch ?? gitStatuses[workspace.id]?.branch.head
        guard let name = PhasmNamePrompt.run(
            title: "New Branch",
            subtitle: effectiveBase.map { "From \($0)" },
            placeholder: "feature/my-branch",
            confirmTitle: "Create",
            relativeTo: window
        ) else { return }

        runGitMutation(failureTitle: "Create Branch Failed") { repoURL, service in
            try await service.createBranch(in: repoURL, name: name, from: baseBranch)
        }
    }

    func promptRenameBranch(_ oldName: String) {
        guard let workspace = appState.activeWorkspace, gitStatuses[workspace.id] != nil else { return }
        guard let newName = PhasmNamePrompt.run(
            title: "Rename Branch",
            subtitle: "Current: \(oldName)",
            placeholder: "new-branch-name",
            confirmTitle: "Rename",
            initialValue: oldName,
            relativeTo: window
        ) else { return }
        guard newName != oldName else { return }

        runGitMutation(failureTitle: "Rename Branch Failed") { repoURL, service in
            try await service.renameBranch(in: repoURL, from: oldName, to: newName)
        }
    }

    func promptStashChanges() {
        guard let workspace = appState.activeWorkspace,
              let status = gitStatuses[workspace.id],
              !status.entries.isEmpty
        else { return }

        guard let message = PhasmNamePrompt.run(
            title: "Stash Changes",
            subtitle: workspace.name,
            placeholder: "Optional stash message",
            confirmTitle: "Stash",
            allowEmpty: true,
            relativeTo: window
        ) else { return }

        runGitMutation(failureTitle: "Stash Failed") { repoURL, service in
            try await service.stashPush(
                in: repoURL,
                message: message.isEmpty ? nil : message,
                includeUntracked: true
            )
        }
    }

    func gitPopStash(reference: String?) {
        runGitMutation(failureTitle: "Pop Stash Failed") { repoURL, service in
            try await service.stashPop(in: repoURL, reference: reference)
        }
    }

    func gitApplyStash(reference: String) {
        runGitMutation(failureTitle: "Apply Stash Failed") { repoURL, service in
            try await service.stashApply(in: repoURL, reference: reference)
        }
    }

    func gitDropStash(reference: String) {
        runGitMutation(failureTitle: "Drop Stash Failed") { repoURL, service in
            try await service.stashDrop(in: repoURL, reference: reference)
        }
    }

    private func performCommit(message: String, amend: Bool = false) {
        guard let workspace = appState.activeWorkspace else { return }
        let wsID = workspace.id
        let rootURL = workspace.rootURL
        let service = gitService
        Task { [weak self] in
            do {
                try await service.commit(in: rootURL, message: message, amend: amend)
                await MainActor.run {
                    guard let self else { return }
                    self.leftController.clearCommitMessage()
                    self.refreshGitState(for: wsID)
                    if let ws = self.appState.workspaces.first(where: { $0.id == wsID }) {
                        self.refreshOpenDiffTabs(in: ws)
                    }
                }
            } catch {
                await MainActor.run {
                    self?.showGitErrorToast(
                        title: amend ? "Amend Failed" : "Commit Failed",
                        message: error.localizedDescription
                    )
                }
            }
        }
    }

    private func performCommitAndPush(message: String) {
        guard let workspace = appState.activeWorkspace else { return }
        let wsID = workspace.id
        guard !busyGitRemoteWorkspaces.contains(wsID) else { return }
        busyGitRemoteWorkspaces.insert(wsID)
        syncUI()

        let rootURL = workspace.rootURL
        let service = gitService
        Task { [weak self] in
            do {
                try await service.commit(in: rootURL, message: message, amend: false)
            } catch {
                await MainActor.run {
                    guard let self else { return }
                    self.busyGitRemoteWorkspaces.remove(wsID)
                    self.syncUI()
                    self.showGitErrorToast(
                        title: "Commit Failed",
                        message: error.localizedDescription
                    )
                }
                return
            }

            await MainActor.run {
                self?.leftController.clearCommitMessage()
            }

            do {
                try await service.push(in: rootURL)
                await MainActor.run {
                    guard let self else { return }
                    self.busyGitRemoteWorkspaces.remove(wsID)
                    if let ws = self.appState.workspaces.first(where: { $0.id == wsID }) {
                        self.mainAreaController.refreshProjectTrees(in: ws)
                        self.refreshOpenDiffTabs(in: ws)
                        self.reloadCleanOpenFiles(in: ws)
                    }
                    self.refreshGitState(for: wsID)
                    self.syncUI()
                    self.showGitSuccessToast(title: "Committed & Pushed")
                }
            } catch {
                await MainActor.run {
                    guard let self else { return }
                    self.busyGitRemoteWorkspaces.remove(wsID)
                    if let ws = self.appState.workspaces.first(where: { $0.id == wsID }) {
                        self.refreshOpenDiffTabs(in: ws)
                    }
                    self.refreshGitState(for: wsID)
                    self.syncUI()
                    self.showGitErrorToast(
                        title: "Push Failed",
                        message: error.localizedDescription
                    )
                }
            }
        }
    }

    private func runGitMutation(
        failureTitle: String = "Git Operation Failed",
        isRemote: Bool = false,
        successTitle: String? = nil,
        successSubtitle: String? = nil,
        _ operation: @escaping @Sendable (URL, GitService) async throws -> Void
    ) {
        guard let workspace = appState.activeWorkspace else { return }
        let wsID = workspace.id
        if isRemote {
            guard !busyGitRemoteWorkspaces.contains(wsID) else { return }
            busyGitRemoteWorkspaces.insert(wsID)
            syncUI()
        }
        let rootURL = workspace.rootURL
        let service = gitService
        Task { [weak self] in
            do {
                try await operation(rootURL, service)
                await MainActor.run {
                    guard let self else { return }
                    if isRemote {
                        self.busyGitRemoteWorkspaces.remove(wsID)
                    }
                    if let ws = self.appState.workspaces.first(where: { $0.id == wsID }) {
                        self.mainAreaController.refreshProjectTrees(in: ws)
                        self.refreshOpenDiffTabs(in: ws)
                        self.reloadCleanOpenFiles(in: ws)
                    }
                    self.refreshGitState(for: wsID)
                    if isRemote {
                        self.syncUI()
                    }
                    if let successTitle {
                        self.showGitSuccessToast(title: successTitle, subtitle: successSubtitle)
                    }
                }
            } catch {
                await MainActor.run {
                    guard let self else { return }
                    if isRemote {
                        self.busyGitRemoteWorkspaces.remove(wsID)
                    }
                    if let ws = self.appState.workspaces.first(where: { $0.id == wsID }) {
                        self.mainAreaController.refreshProjectTrees(in: ws)
                        self.refreshOpenDiffTabs(in: ws)
                        self.reloadCleanOpenFiles(in: ws)
                    }
                    self.refreshGitState(for: wsID)
                    self.syncUI()
                    self.showGitErrorToast(
                        title: failureTitle,
                        message: error.localizedDescription
                    )
                }
            }
        }
    }

    private func refreshActiveGitState() {
        guard let wsID = appState.activeWorkspaceID else { return }
        refreshGitState(for: wsID)
    }

    private func refreshGitState(for workspaceID: UUID, includeWorktrees: Bool = true) {
        guard let workspace = appState.workspaces.first(where: { $0.id == workspaceID }) else { return }

        let rootURL = workspace.rootURL
        let parentWorkspaceID = workspace.parentWorkspaceID
        let shouldDiscoverWorktrees = includeWorktrees && (parentWorkspaceID == nil)
        if !FileWatcher.shouldWatchRoot(rootURL),
           !FileManager.default.fileExists(atPath: rootURL.appendingPathComponent(".git").path) {
            gitRefreshTasks.removeValue(forKey: workspaceID)?.cancel()
            pendingGitRefreshWorkspaces.remove(workspaceID)
            pendingGitRefreshIncludeWorktrees.remove(workspaceID)
            turnDiffBaselineTasks.removeValue(forKey: workspaceID)?.cancel()
            turnDiffCaptureTasks.removeValue(forKey: workspaceID)?.cancel()
            gitStatuses.removeValue(forKey: workspaceID)
            gitBranches.removeValue(forKey: workspaceID)
            gitRemoteBranches.removeValue(forKey: workspaceID)
            gitRecentBranches.removeValue(forKey: workspaceID)
            gitStashes.removeValue(forKey: workspaceID)
            turnDiffTrackers.removeValue(forKey: workspaceID)
            turnDiffBaselineGenerations.removeValue(forKey: workspaceID)
            turnDiffCaptureGenerations.removeValue(forKey: workspaceID)
            gitWorktrees.removeValue(forKey: workspaceID)
            gitHistoryStates.removeValue(forKey: workspaceID)
            gitHistoryGenerations.removeValue(forKey: workspaceID)
            gitCommitFilesGenerations.removeValue(forKey: workspaceID)
            return
        }

        if gitRefreshTasks[workspaceID] != nil {
            pendingGitRefreshWorkspaces.insert(workspaceID)
            if includeWorktrees {
                pendingGitRefreshIncludeWorktrees.insert(workspaceID)
            }
            return
        }

        let generation = (gitRefreshGenerations[workspaceID] ?? 0) &+ 1
        gitRefreshGenerations[workspaceID] = generation
        let service = gitService

        gitRefreshTasks[workspaceID] = Task { [weak self] in
            defer {
                if let self, self.gitRefreshGenerations[workspaceID] == generation {
                    self.gitRefreshTasks.removeValue(forKey: workspaceID)
                    if self.pendingGitRefreshWorkspaces.remove(workspaceID) != nil {
                        let rerunWorktrees = self.pendingGitRefreshIncludeWorktrees.remove(workspaceID) != nil
                        self.refreshGitState(for: workspaceID, includeWorktrees: rerunWorktrees)
                    }
                }
            }

            do {
                async let statusTask = service.status(in: rootURL)
                async let branchesTask = service.branches(in: rootURL)
                async let remoteBranchesTask: [String] = (try? await service.remoteBranches(in: rootURL)) ?? []
                async let recentBranchesTask: [String] = (try? await service.recentBranches(in: rootURL)) ?? []
                async let stashesTask: [GitStashEntry] = (try? await service.stashList(in: rootURL)) ?? []
                async let worktreesTask: [WorkspaceWorktreeSummary]? = shouldDiscoverWorktrees
                    ? ((try? await service.discoverWorktreeSummaries(in: rootURL, maxConcurrency: 4)) ?? [])
                    : nil
                let (status, branches, remoteBranches, recentBranches, stashes, worktrees) = try await (
                    statusTask,
                    branchesTask,
                    remoteBranchesTask,
                    recentBranchesTask,
                    stashesTask,
                    worktreesTask
                )
                guard !Task.isCancelled else { return }
                guard let self,
                      self.gitRefreshGenerations[workspaceID] == generation
                else { return }
                self.gitStatuses[workspaceID] = status
                self.gitBranches[workspaceID] = branches
                self.gitRemoteBranches[workspaceID] = remoteBranches
                self.gitRecentBranches[workspaceID] = recentBranches
                self.gitStashes[workspaceID] = stashes
                if parentWorkspaceID != nil {
                    self.gitWorktrees.removeValue(forKey: workspaceID)
                } else if let worktrees {
                    self.gitWorktrees[workspaceID] = worktrees
                }
                if let parentID = parentWorkspaceID,
                   var summaries = self.gitWorktrees[parentID] {
                    let resolvedChild = rootURL.standardizedFileURL.resolvingSymlinksInPath().path
                    if let idx = summaries.firstIndex(where: {
                        $0.path.standardizedFileURL.resolvingSymlinksInPath().path == resolvedChild
                    }) {
                        let existing = summaries[idx]
                        summaries[idx] = WorkspaceWorktreeSummary(
                            path: existing.path,
                            branch: status.branch.isDetached ? nil : status.branch.head,
                            head: status.branch.oid ?? existing.head,
                            isDetached: status.branch.isDetached,
                            isLocked: existing.isLocked,
                            lockReason: existing.lockReason,
                            isPrunable: false,
                            prunableReason: nil,
                            dirtyCount: status.totalChangesCount,
                            ahead: status.branch.ahead,
                            behind: status.branch.behind
                        )
                        self.gitWorktrees[parentID] = summaries
                    }
                }
                if self.appState.activeWorkspaceID == workspaceID && self.isGitHistoryVisible {
                    if var historyState = self.gitHistoryStates[workspaceID] {
                        historyState.commitFilesByHash.removeAll()
                        historyState.expandedCommitHash = nil
                        historyState.loadingCommitFilesHash = nil
                        self.gitHistoryStates[workspaceID] = historyState
                    }
                    self.loadGitHistory(for: workspaceID, append: false)
                } else if var historyState = self.gitHistoryStates[workspaceID] {
                    historyState.commits = []
                    historyState.hasMore = false
                    historyState.isLoading = false
                    historyState.expandedCommitHash = nil
                    historyState.commitFilesByHash.removeAll()
                    historyState.loadingCommitFilesHash = nil
                    historyState.errorMessage = nil
                    self.gitHistoryStates[workspaceID] = historyState
                    self.gitHistoryGenerations[workspaceID] = (self.gitHistoryGenerations[workspaceID] ?? 0) &+ 1
                    self.gitCommitFilesGenerations[workspaceID] = (self.gitCommitFilesGenerations[workspaceID] ?? 0) &+ 1
                    self.syncUI()
                } else {
                    self.syncUI()
                }
                if let ws = self.appState.workspaces.first(where: { $0.id == workspaceID }) {
                    self.refreshOpenEditorGutters(in: ws)
                }
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                guard let self,
                      self.gitRefreshGenerations[workspaceID] == generation
                else { return }
                self.gitStatuses.removeValue(forKey: workspaceID)
                self.gitBranches.removeValue(forKey: workspaceID)
                self.gitRemoteBranches.removeValue(forKey: workspaceID)
                self.gitRecentBranches.removeValue(forKey: workspaceID)
                self.gitStashes.removeValue(forKey: workspaceID)
                self.gitWorktrees.removeValue(forKey: workspaceID)
                self.gitHistoryStates.removeValue(forKey: workspaceID)
                self.gitHistoryGenerations.removeValue(forKey: workspaceID)
                self.gitCommitFilesGenerations.removeValue(forKey: workspaceID)
                self.syncUI()
                if let ws = self.appState.workspaces.first(where: { $0.id == workspaceID }) {
                    self.clearOpenEditorGutters(in: ws)
                }
            }
        }
    }

    private func refreshOpenEditorGutters(in workspace: WorkspaceContext) {
        for group in workspace.mainPaneRoot.allTabGroups {
            for tab in group.tabs {
                if case .file = tab.kind {
                    refreshGitGutter(for: tab.id, in: workspace)
                }
            }
        }
    }

    private func clearOpenEditorGutters(in workspace: WorkspaceContext) {
        for group in workspace.mainPaneRoot.allTabGroups {
            for tab in group.tabs {
                if case .file = tab.kind {
                    mainAreaController.setGitGutterMarkers([:], for: tab.id)
                }
            }
        }
    }

    private func refreshGitGutter(for tabID: UUID) {
        guard let workspace = appState.workspaces.first(where: { $0.mainPaneRoot.tab(withID: tabID) != nil }) else {
            return
        }
        refreshGitGutter(for: tabID, in: workspace)
    }

    private func refreshGitGutter(for tabID: UUID, in workspace: WorkspaceContext) {
        guard let tab = workspace.mainPaneRoot.tab(withID: tabID),
              case .file = tab.kind,
              let fileURL = tab.fileURL,
              let relPath = PathUtilities.relativePath(for: fileURL, rootURL: workspace.rootURL)
        else {
            mainAreaController.setGitGutterMarkers([:], for: tabID)
            return
        }

        let rootURL = workspace.rootURL
        guard FileWatcher.shouldWatchRoot(rootURL)
            || FileManager.default.fileExists(atPath: rootURL.appendingPathComponent(".git").path)
        else {
            mainAreaController.setGitGutterMarkers([:], for: tabID)
            return
        }

        let service = gitService
        let generation = (gitGutterGenerations[tabID] ?? 0) &+ 1
        gitGutterGenerations[tabID] = generation
        Task { [weak self] in
            let markers: [Int: GitGutterLineKind] = await Task.detached(priority: .userInitiated) {
                let diffOutput = await service.diffAgainstHead(in: rootURL, path: relPath)
                if let diffOutput, let fileDiff = GitDiffParser.parseSingle(diffOutput) {
                    return GitGutterDiff.markers(from: fileDiff)
                } else {
                    return [:]
                }
            }.value
            guard let self,
                  self.gitGutterGenerations[tabID] == generation,
                  self.appState.workspaces.contains(where: { $0.mainPaneRoot.tab(withID: tabID) != nil })
            else { return }
            self.mainAreaController.setGitGutterMarkers(markers, for: tabID)
        }
    }

    private func refreshOpenDiffTabs(in workspace: WorkspaceContext) {
        for group in workspace.mainPaneRoot.allTabGroups {
            for tab in group.tabs {
                switch tab.kind {
                case .diff, .compareFiles:
                    loadDiff(for: tab, in: workspace.id)
                case .commitDiff, .turnDiff, .pushPreview, .file, .projectTree, .terminal, .pluginView:
                    break
                }
            }
        }
    }

    private func reloadCleanOpenFiles(in workspace: WorkspaceContext) {
        var targets: [(tabID: UUID, url: URL)] = []
        for group in workspace.mainPaneRoot.allTabGroups {
            for tab in group.tabs where !tab.isDirty {
                if case .file = tab.kind, let fileURL = tab.fileURL {
                    targets.append((tab.id, fileURL))
                }
            }
        }
        guard !targets.isEmpty else { return }
        let wsID = workspace.id
        let reloadTargets = targets
        Task { [weak self] in
            let reloadPairs = await Task.detached(priority: .userInitiated) {
                var loaded: [(tabID: UUID, content: String?)] = []
                loaded.reserveCapacity(reloadTargets.count)
                for target in reloadTargets {
                    if FileContentClassifier.classifyFile(at: target.url) == .text {
                        if let text = try? String(contentsOf: target.url, encoding: .utf8) {
                            loaded.append((target.tabID, text))
                        }
                    } else {
                        loaded.append((target.tabID, nil))
                    }
                }
                return loaded
            }.value
            guard let self,
                  let currentWorkspace = self.appState.workspaces.first(where: { $0.id == wsID })
            else { return }
            for pair in reloadPairs {
                guard let tab = currentWorkspace.mainPaneRoot.tab(withID: pair.tabID),
                      !tab.isDirty
                else { continue }
                self.mainAreaController.reloadBuffer(for: pair.tabID, content: pair.content)
            }
        }
    }

    private func openTurnDiffFile(snapshot: GitTurnSnapshot, file: GitTurnDiffFile) {
        guard let wsID = appState.activeWorkspaceID else { return }
        var openedTab: MainTabItem?
        appState.updateActiveWorkspace { context in
            openedTab = context.openTurnDiff(
                baselineTreeSHA: snapshot.baselineTreeSHA,
                afterTreeSHA: snapshot.afterTreeSHA,
                path: file.path
            )
        }
        syncUI()
        if let openedTab {
            loadDiff(for: openedTab, in: wsID)
        }
    }

    private func navigateDiffFile(tabID: UUID, delta: Int) {
        guard let wsIndex = appState.workspaces.firstIndex(where: { $0.mainPaneRoot.tab(withID: tabID) != nil }) else {
            return
        }
        let workspace = appState.workspaces[wsIndex]
        guard let tab = workspace.mainPaneRoot.tab(withID: tabID) else { return }

        switch tab.kind {
        case .diff(let staged):
            guard let fileURL = tab.fileURL,
                  let targetEntry = gitStatuses[workspace.id]?.adjacentDiffEntry(
                      for: fileURL,
                      rootURL: workspace.rootURL,
                      staged: staged,
                      delta: delta
                  )
            else { return }

            let targetURL = workspace.rootURL.appendingPathComponent(targetEntry.path).standardizedFileURL
            let targetResolvedPath = targetURL.resolvingSymlinksInPath().path

            if let group = workspace.mainPaneRoot.allTabGroups.first(where: { $0.tabs.contains(where: { $0.id == tabID }) }),
               let existing = group.tabs.first(where: {
                   $0.id != tabID
                       && $0.resolvedFilePath == targetResolvedPath
                       && $0.kind == .diff(staged: staged)
               }) {
                appState.workspaces[wsIndex].activeGroupID = group.id
                appState.workspaces[wsIndex].mainPaneRoot.selectTab(id: existing.id, in: group.id)
                syncUI()
                if diffCache[existing.id] == nil {
                    loadDiff(for: existing, in: workspace.id)
                }
                return
            }

            var updatedTab: MainTabItem?
            appState.workspaces[wsIndex].mainPaneRoot.updateTab(id: tabID) { item in
                item.fileURL = targetURL
                item.title = MainTabItem.defaultTitle(for: item.kind, fileURL: targetURL)
                updatedTab = item
            }
            diffCache.removeValue(forKey: tabID)
            syncUI()
            if let updatedTab {
                loadDiff(for: updatedTab, in: workspace.id)
            }

        case .turnDiff(let baselineTreeSHA, let afterTreeSHA, let path):
            guard let snapshot = turnDiffTrackers[workspace.id]?.lastNonEmptySnapshot,
                  snapshot.baselineTreeSHA == baselineTreeSHA,
                  snapshot.afterTreeSHA == afterTreeSHA,
                  let targetFile = snapshot.adjacentFile(for: path, delta: delta)
            else { return }

            let targetURL = workspace.rootURL.appendingPathComponent(targetFile.path).standardizedFileURL
            let targetKind: MainTabKind = .turnDiff(
                baselineTreeSHA: baselineTreeSHA,
                afterTreeSHA: afterTreeSHA,
                path: targetFile.path
            )

            if let group = workspace.mainPaneRoot.allTabGroups.first(where: { $0.tabs.contains(where: { $0.id == tabID }) }),
               let existing = group.tabs.first(where: {
                   $0.id != tabID && $0.kind == targetKind
               }) {
                appState.workspaces[wsIndex].activeGroupID = group.id
                appState.workspaces[wsIndex].mainPaneRoot.selectTab(id: existing.id, in: group.id)
                syncUI()
                if diffCache[existing.id] == nil {
                    loadDiff(for: existing, in: workspace.id)
                }
                return
            }

            var updatedTab: MainTabItem?
            appState.workspaces[wsIndex].mainPaneRoot.updateTab(id: tabID) { item in
                item.kind = targetKind
                item.fileURL = targetURL
                item.title = MainTabItem.defaultTitle(for: targetKind, fileURL: targetURL)
                updatedTab = item
            }
            diffCache.removeValue(forKey: tabID)
            syncUI()
            if let updatedTab {
                loadDiff(for: updatedTab, in: workspace.id)
            }

        case .compareFiles, .commitDiff, .pushPreview, .file, .projectTree, .terminal, .pluginView:
            return
        }
    }

    private func openCompareFiles(left: URL, right: URL) {
        guard let wsID = appState.activeWorkspaceID else { return }
        var createdTab: MainTabItem?
        appState.updateActiveWorkspace { context in
            createdTab = context.openCompareFiles(left: left, right: right)
        }
        syncUI()
        if let createdTab {
            loadDiff(for: createdTab, in: wsID)
        }
    }

    private func swapCompareFiles(tabID: UUID) {
        guard let wsIndex = appState.workspaces.firstIndex(where: { $0.mainPaneRoot.tab(withID: tabID) != nil }) else {
            return
        }
        let wsID = appState.workspaces[wsIndex].id
        guard let updatedTab = appState.workspaces[wsIndex].swapCompareFiles(tabID: tabID) else {
            return
        }
        diffCache.removeValue(forKey: tabID)
        syncUI()
        loadDiff(for: updatedTab, in: wsID)
    }

    private func loadDiff(for tab: MainTabItem, in workspaceID: UUID) {
        guard let workspace = appState.workspaces.first(where: { $0.id == workspaceID }) else {
            return
        }

        let service = gitService
        let tabID = tab.id
        let rootURL = workspace.rootURL

        switch tab.kind {
        case .diff(let staged):
            guard let fileURL = tab.fileURL,
                  let relPath = PathUtilities.relativePath(for: fileURL, rootURL: rootURL)
            else { return }

            let generation = (diffLoadGenerations[tabID] ?? 0) &+ 1
            diffLoadGenerations[tabID] = generation

            Task { [weak self] in
                let result: (diff: GitFileDiff?, resolvedStaged: Bool, isUntracked: Bool) = await Task.detached(priority: .userInitiated) {
                    do {
                        let primaryRaw = try await service.diff(in: rootURL, path: relPath, staged: staged)
                        if let parsed = GitDiffParser.parseSingle(primaryRaw) {
                            return (parsed, staged, false)
                        }

                        let oppositeStaged = !staged
                        let oppositeRaw = try await service.diff(in: rootURL, path: relPath, staged: oppositeStaged)
                        if let parsed = GitDiffParser.parseSingle(oppositeRaw) {
                            return (parsed, oppositeStaged, false)
                        }

                        if (try? await service.isUntracked(in: rootURL, path: relPath)) == true {
                            let untrackedRaw = try await service.untrackedDiff(in: rootURL, path: relPath)
                            if let parsed = GitDiffParser.parseSingle(untrackedRaw) {
                                return (parsed, false, true)
                            }
                        }

                        return (nil, staged, false)
                    } catch {
                        return (nil, staged, false)
                    }
                }.value
                guard let self,
                      self.diffLoadGenerations[tabID] == generation,
                      let wsIndex = self.appState.workspaces.firstIndex(where: { $0.id == workspaceID }),
                      self.appState.workspaces[wsIndex].mainPaneRoot.tab(withID: tabID) != nil
                else { return }
                if result.resolvedStaged != staged {
                    self.appState.workspaces[wsIndex].mainPaneRoot.updateTab(id: tabID) { item in
                        item.kind = .diff(staged: result.resolvedStaged)
                    }
                }
                self.diffCache[tabID] = CachedDiffEntry(diff: result.diff, isUntracked: result.isUntracked)
                self.syncUI()
            }

        case .compareFiles(let leftURL, let rightURL):
            let generation = (diffLoadGenerations[tabID] ?? 0) &+ 1
            diffLoadGenerations[tabID] = generation

            Task { [weak self] in
                let entry: CachedDiffEntry = await Task.detached(priority: .userInitiated) {
                    do {
                        let rawDiff = try await service.diffFiles(
                            left: leftURL,
                            right: rightURL,
                            in: rootURL
                        )
                        let parsed = GitDiffParser.parseSingle(rawDiff)
                        return CachedDiffEntry(diff: parsed)
                    } catch {
                        return CachedDiffEntry(
                            diff: nil,
                            errorMessage: "Unable to compare files: \(error.localizedDescription)"
                        )
                    }
                }.value
                guard let self,
                      self.diffLoadGenerations[tabID] == generation,
                      self.appState.workspaces.first(where: { $0.id == workspaceID })?.mainPaneRoot.tab(withID: tabID) != nil
                else { return }
                self.diffCache[tabID] = entry
                self.syncUI()
            }

        case .commitDiff(let commitHash, _, _, let path):
            let generation = (diffLoadGenerations[tabID] ?? 0) &+ 1
            diffLoadGenerations[tabID] = generation

            Task { [weak self] in
                let entry: CachedDiffEntry = await Task.detached(priority: .userInitiated) {
                    do {
                        let rawDiff = try await service.commitFileDiff(
                            in: rootURL,
                            hash: commitHash,
                            path: path
                        )
                        let parsed = GitDiffParser.parseSingle(rawDiff)
                        return CachedDiffEntry(diff: parsed)
                    } catch {
                        return CachedDiffEntry(
                            diff: nil,
                            errorMessage: "Unable to load commit diff: \(error.localizedDescription)"
                        )
                    }
                }.value
                guard let self,
                      self.diffLoadGenerations[tabID] == generation,
                      self.appState.workspaces.first(where: { $0.id == workspaceID })?.mainPaneRoot.tab(withID: tabID) != nil
                else { return }
                self.diffCache[tabID] = entry
                self.syncUI()
            }

        case .turnDiff(let baselineTreeSHA, let afterTreeSHA, let path):
            let generation = (diffLoadGenerations[tabID] ?? 0) &+ 1
            diffLoadGenerations[tabID] = generation
            let previousPath = turnDiffTrackers[workspaceID]?.lastNonEmptySnapshot?.files
                .first(where: { $0.path == path })?.previousPath

            Task { [weak self] in
                let entry: CachedDiffEntry = await Task.detached(priority: .userInitiated) {
                    do {
                        let rawDiff = try await service.treeFileDiff(
                            in: rootURL,
                            from: baselineTreeSHA,
                            to: afterTreeSHA,
                            path: path,
                            previousPath: previousPath
                        )
                        let parsed = GitDiffParser.parseSingle(rawDiff)
                        return CachedDiffEntry(diff: parsed)
                    } catch {
                        return CachedDiffEntry(
                            diff: nil,
                            errorMessage: "Unable to load turn diff: \(error.localizedDescription)"
                        )
                    }
                }.value
                guard let self,
                      self.diffLoadGenerations[tabID] == generation,
                      self.appState.workspaces.first(where: { $0.id == workspaceID })?.mainPaneRoot.tab(withID: tabID) != nil
                else { return }
                self.diffCache[tabID] = entry
                self.syncUI()
            }

        case .pushPreview, .file, .projectTree, .terminal, .pluginView:
            return
        }
    }

    private func recordUserFileMutations(_ urls: [URL]) {
        appState.updateActiveWorkspace { context in
            for url in urls {
                context.agentTracker.recordEditorSave(for: url)
            }
        }
    }

    private func handleFileTreeRenamedItem(from oldURL: URL, to newURL: URL) {
        guard let wsID = appState.activeWorkspaceID else { return }
        appState.updateActiveWorkspace { context in
            context.agentTracker.recordEditorSave(for: newURL)
            _ = context.handleRenamedItem(from: oldURL, to: newURL)
        }
        syncUI()
        if let workspace = appState.workspaces.first(where: { $0.id == wsID }) {
            mainAreaController.refreshProjectTrees(in: workspace)
            refreshOpenDiffTabs(in: workspace)
        }
        refreshGitState(for: wsID, includeWorktrees: false)
    }

    private func handleFileTreeDeletedItems(at urls: [URL]) {
        guard let wsID = appState.activeWorkspaceID else { return }
        var closedTabIDs: [UUID] = []
        appState.updateActiveWorkspace { context in
            closedTabIDs = context.handleDeletedItems(at: urls)
        }
        for tabID in closedTabIDs {
            diffCache.removeValue(forKey: tabID)
            diffLoadGenerations.removeValue(forKey: tabID)
            gitGutterGenerations.removeValue(forKey: tabID)
            pendingSaveTabIDs.remove(tabID)
        }
        syncUI()
        if let workspace = appState.workspaces.first(where: { $0.id == wsID }) {
            mainAreaController.refreshProjectTrees(in: workspace)
            refreshOpenDiffTabs(in: workspace)
        }
        refreshGitState(for: wsID, includeWorktrees: false)
    }

    private func addTerminalSession(workingDirectory: URL? = nil) {
        if appState.activeWorkspace == nil {
            _ = openOrSelectWorkspace(FileManager.default.homeDirectoryForCurrentUser, openDefaultTreeIfEmpty: false)
        }
        guard let workspace = appState.activeWorkspace else { return }
        let terminalCount = workspace.mainPaneRoot.allTabGroups
            .flatMap(\.tabs)
            .filter {
                if case .terminal = $0.kind { return true }
                return false
            }
            .count
        let session = TerminalSession(
            title: "zsh \(terminalCount + 1)",
            workingDirectory: workingDirectory ?? workspace.rootURL,
            foregroundProcess: "zsh",
            activity: .idle
        )
        var createdTabID: UUID?
        appState.updateActiveWorkspace { context in
            let tab = context.openTerminal(session)
            createdTabID = tab.id
        }
        syncUI()
        if let createdTabID {
            mainAreaController.requestTerminalFocus(tabID: createdTabID, leafID: session.id)
        }
    }

    private func launchAgent(_ preset: AgentPreset) {
        if appState.activeWorkspace == nil {
            _ = openOrSelectWorkspace(FileManager.default.homeDirectoryForCurrentUser, openDefaultTreeIfEmpty: false)
        }
        guard let workspace = appState.activeWorkspace else { return }
        let sessionID = UUID()
        let cleanCommand = PluginActionService.agentLaunchCommand(for: preset)
        var launchCommand = cleanCommand
        if isAgentControlEnabled,
           ClaudeHooksConfig.isClaudePreset(id: preset.id, command: preset.command),
           let phasmPath = PhasmAppDelegate.resolvePhasmCLIPath(),
           !ClaudeHooksInstaller.isInstalled(expectedExecutablePath: phasmPath),
           let settingsURL = writeClaudeHookSettings(sessionID: sessionID, phasmPath: phasmPath) {
            var envPreset = preset
            envPreset.command = ClaudeHooksConfig.commandWithSettings(preset.command, settingsFilePath: settingsURL.path)
            launchCommand = PluginActionService.agentLaunchCommand(for: envPreset)
        }
        let session = TerminalSession(
            id: sessionID,
            title: preset.name,
            workingDirectory: workspace.rootURL,
            foregroundProcess: preset.name,
            activity: .running,
            initialCommand: launchCommand,
            persistedInitialCommand: cleanCommand
        )
        var createdTabID: UUID?
        appState.updateActiveWorkspace { context in
            let tab = context.openTerminal(session)
            createdTabID = tab.id
        }
        syncUI()
        if let createdTabID {
            mainAreaController.requestTerminalFocus(tabID: createdTabID, leafID: session.id)
        }
    }

    private func resumeDiscoveredAgentSession(_ discovered: AgentDiscoveredSession) {
        if appState.activeWorkspace == nil {
            _ = openOrSelectWorkspace(FileManager.default.homeDirectoryForCurrentUser, openDefaultTreeIfEmpty: false)
        }
        guard let workspace = appState.activeWorkspace else { return }

        let matchedPreset = activeConfig.agentPreset(for: discovered.agentKind)
        let fallbackExecutable: String = {
            switch discovered.agentKind {
            case .claude: return "claude"
            case .codex: return "codex"
            case .agy: return "agy"
            case .opencode: return "opencode"
            }
        }()
        let displayName = matchedPreset?.name ?? {
            switch discovered.agentKind {
            case .claude: return "Claude Code"
            case .codex: return "Codex"
            case .agy: return "Antigravity"
            case .opencode: return "OpenCode"
            }
        }()

        let sessionID = UUID()
        let basePreset = matchedPreset ?? AgentPreset(name: displayName, command: fallbackExecutable)
        let cleanBaseCommand = PluginActionService.agentLaunchCommand(for: basePreset)
        var launchCommand = AgentSessionResume.resumeCommand(
            for: cleanBaseCommand,
            externalSessionID: discovered.id,
            agentKind: discovered.agentKind
        )

        if isAgentControlEnabled,
           discovered.agentKind == .claude,
           let phasmPath = PhasmAppDelegate.resolvePhasmCLIPath(),
           !ClaudeHooksInstaller.isInstalled(expectedExecutablePath: phasmPath),
           let settingsURL = writeClaudeHookSettings(sessionID: sessionID, phasmPath: phasmPath) {
            launchCommand = ClaudeHooksConfig.commandWithSettings(
                launchCommand,
                settingsFilePath: settingsURL.path
            )
        }

        let targetDirectory: URL = {
            if let rawDir = discovered.workingDirectory?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawDir.isEmpty {
                var isDir: ObjCBool = false
                let candidate = URL(fileURLWithPath: rawDir).standardizedFileURL
                if FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDir), isDir.boolValue {
                    return candidate
                }
            }
            return workspace.rootURL
        }()

        let session = TerminalSession(
            id: sessionID,
            title: displayName,
            workingDirectory: targetDirectory,
            foregroundProcess: displayName,
            activity: .running,
            initialCommand: launchCommand,
            persistedInitialCommand: cleanBaseCommand,
            externalSessionID: discovered.id,
            externalAgentKind: discovered.agentKind
        )
        var createdTabID: UUID?
        appState.updateActiveWorkspace { context in
            let tab = context.openTerminal(session)
            createdTabID = tab.id
        }
        syncUI()
        if let createdTabID {
            mainAreaController.requestTerminalFocus(tabID: createdTabID, leafID: session.id)
        }
    }

    func focusTerminalWork(workspaceID: UUID, tabID: UUID) {
        appState.focusTerminal(tabID: tabID, in: workspaceID)
        applyTheme(activeConfig.theme)
        clearTerminalBell(tabID: tabID, syncAfter: false)
        syncUI()
        if let workspace = appState.activeWorkspace {
            mainAreaController.focusActiveTerminal(in: workspace)
        }
    }

    @discardableResult
    private func pasteTextToTerminal(_ text: String, tabID: UUID, in workspaceID: UUID) -> Bool {
        focusTerminalWork(workspaceID: workspaceID, tabID: tabID)
        return mainAreaController.pasteText(text, intoTerminalTab: tabID)
    }

    private func splitActiveTerminal(axis: TerminalSplitAxis) {
        guard let workspace = appState.activeWorkspace,
              let pair = mainAreaController.activeTerminalTabAndLeaf(in: workspace)
        else {
            addTerminalSession()
            return
        }

        let cwd = mainAreaController.workingDirectory(forTab: pair.tabID, leafID: pair.leafID) ?? workspace.rootURL
        var newLeafID: UUID?
        appState.updateActiveWorkspace { context in
            newLeafID = context.splitTerminalLeaf(
                tabID: pair.tabID,
                targetLeafID: pair.leafID,
                axis: axis
            )
        }
        guard let newLeafID else { return }
        mainAreaController.setInitialWorkingDirectory(cwd, forTab: pair.tabID, leafID: newLeafID)
        syncUI()
        mainAreaController.requestTerminalFocus(tabID: pair.tabID, leafID: newLeafID)
    }

    private func closeTerminalLeaf(tabID: UUID, leafID: UUID, requireConfirmation: Bool = false) {
        guard let wsIndex = appState.workspaces.firstIndex(where: { $0.mainPaneRoot.tab(withID: tabID) != nil }) else {
            return
        }
        if requireConfirmation,
           let tab = appState.workspaces[wsIndex].mainPaneRoot.tab(withID: tabID),
           case .terminal(let session) = tab.kind {
            let isMultiPane = session.splitRoot.leafSessionIDs.count > 1
            guard confirmCloseTerminal(session: session, closingPaneOnly: isMultiPane) else {
                return
            }
        }
        let outcome = appState.workspaces[wsIndex].closeTerminalLeaf(tabID: tabID, leafID: leafID)
        switch outcome {
        case .closedLeaf(_, let nextFocusLeafID):
            syncUI()
            if appState.workspaces[wsIndex].id == appState.activeWorkspaceID {
                mainAreaController.requestTerminalFocus(tabID: tabID, leafID: nextFocusLeafID)
            }
        case .closedTab:
            diffCache.removeValue(forKey: tabID)
            syncUI()
            if appState.workspaces[wsIndex].id == appState.activeWorkspaceID,
               let ws = appState.activeWorkspace {
                mainAreaController.focusActiveTerminal(in: ws)
            }
        case .notFound:
            return
        }
    }

    private func confirmCloseTerminal(session: TerminalSession, closingPaneOnly: Bool) -> Bool {
        let copy = TerminalCloseConfirmation.make(session: session, closingPaneOnly: closingPaneOnly)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = copy.title
        alert.informativeText = copy.message
        alert.addButton(withTitle: copy.confirmButtonTitle)
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.hideAppIcon()
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func confirmCloseWorkspace(id workspaceID: UUID) -> Bool {
        guard let workspace = appState.workspaces.first(where: { $0.id == workspaceID }) else {
            return false
        }
        let dirtyTabs = dirtyFileTabs(in: workspaceID)
        let summary = workspace.closeSummary(dirtyFileCountOverride: dirtyTabs.count)
        let copy = WorkspaceCloseConfirmation.make(workspaceName: workspace.name, summary: summary)

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = copy.title
        alert.informativeText = copy.message

        if dirtyTabs.isEmpty {
            alert.addButton(withTitle: "Close")
            alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
            alert.hideAppIcon()
            return alert.runModal() == .alertFirstButtonReturn
        }

        alert.addButton(withTitle: "Save & Close")
        alert.addButton(withTitle: "Don't Save")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.hideAppIcon()

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return saveDirtyTabs(dirtyTabs)
        case .alertSecondButtonReturn:
            return true
        default:
            return false
        }
    }

    private func updateTabAcrossWorkspaces(tabID: UUID, _ operation: (inout WorkspaceContext) -> Void) {
        guard let wsIndex = appState.workspaces.firstIndex(where: { $0.mainPaneRoot.tab(withID: tabID) != nil }) else {
            return
        }
        operation(&appState.workspaces[wsIndex])
    }

    private func updateTerminalTitle(tabID: UUID, title: String) {
        var didChange = false
        updateTabAcrossWorkspaces(tabID: tabID) { context in
            didChange = context.updateTerminalSession(tabID: tabID) { session in
                if session.title != title {
                    session.title = title
                }
            }
        }
        if didChange {
            syncUI()
        }
    }

    private func updateTerminalDirectory(tabID: UUID, url: URL) {
        let normalized = url.standardizedFileURL
        var didChange = false
        updateTabAcrossWorkspaces(tabID: tabID) { context in
            didChange = context.updateTerminalSession(tabID: tabID) { session in
                if session.workingDirectory != normalized {
                    session.workingDirectory = normalized
                }
            }
        }
        if didChange {
            syncUI()
        }
    }

    private func markTerminalBell(tabID: UUID) {
        var didChange = false
        updateTabAcrossWorkspaces(tabID: tabID) { context in
            didChange = context.updateTerminalSession(tabID: tabID) { session in
                if session.activity != .bell {
                    session.activity = .bell
                }
            }
        }
        if didChange {
            syncUI()
        }
    }

    private func clearTerminalBell(tabID: UUID, syncAfter: Bool = true) {
        var didChange = false
        updateTabAcrossWorkspaces(tabID: tabID) { context in
            didChange = context.updateTerminalSession(tabID: tabID) { session in
                if session.activity == .bell {
                    session.activity = .idle
                }
            }
        }
        if didChange && syncAfter {
            syncUI()
        }
    }

    private func updateTerminalActivity(tabID: UUID, activity: TerminalActivityState) {
        var didChange = false
        updateTabAcrossWorkspaces(tabID: tabID) { context in
            _ = context.updateTerminalSession(tabID: tabID) { session in
                if session.activity != .bell, session.activity != activity {
                    session.activity = activity
                    didChange = true
                }
            }
        }
        if didChange {
            syncUI()
        }
    }

    private func updateTerminalCommandFinished(tabID: UUID, exitCode: Int?, durationNanos: UInt64) {
        updateTabAcrossWorkspaces(tabID: tabID) { context in
            _ = context.updateTerminalSession(tabID: tabID) { session in
                session.lastExitCode = exitCode
                session.lastCommandDurationNanos = durationNanos
                if session.activity != .bell {
                    session.activity = .idle
                }
                if session.persistedInitialCommand == nil {
                    session.agentState = AgentSessionState()
                    session.externalSessionID = nil
                    session.externalAgentKind = nil
                }
            }
        }
        syncUI()
    }

    private func syncWorkspaceTabGroupingPreferences() {
        for index in appState.workspaces.indices {
            let wsID = appState.workspaces[index].id
            let showAgentStatus = (configs[wsID] ?? activeConfig).enableAgentControl
            appState.workspaces[index].groupTabs = groupTabs
            appState.workspaces[index].showAgentStatus = showAgentStatus
            if groupTabs && !appState.workspaces[index].isSortedByCategory(showAgentStatus: showAgentStatus) {
                appState.workspaces[index].sortTabs(showAgentStatus: showAgentStatus)
            }
        }
    }

    private func toggleGroupTabs() {
        groupTabs.toggle()
        UserDefaults.standard.set(groupTabs, forKey: Self.groupTabsDefaultsKey)
        syncWorkspaceTabGroupingPreferences()
        syncUI()
    }

    private func sortActiveWorkspaceTabs() {
        syncWorkspaceTabGroupingPreferences()
        appState.updateActiveWorkspace { context in
            context.sortTabs()
        }
        syncUI()
    }

    private func syncUI() {
        syncWorkspaceTabGroupingPreferences()
        let activeWorkspace = appState.activeWorkspace
        window?.title = activeWorkspace.map { "Phasm — \($0.name)" } ?? "Phasm"

        leftItem.isCollapsed = !appState.isSidebarVisible

        let isProjectTreeActive: Bool = {
            guard let activeTab = activeWorkspace?.activeTab, case .projectTree = activeTab.kind else {
                return false
            }
            return true
        }()
        let activeGitStatus = activeWorkspace.flatMap { gitStatuses[$0.id] }
        let activeBranches = activeWorkspace.flatMap { gitBranches[$0.id] } ?? []
        let activeRemoteBranches = activeWorkspace.flatMap { gitRemoteBranches[$0.id] } ?? []
        let activeRecentBranches = activeWorkspace.flatMap { gitRecentBranches[$0.id] } ?? []
        let activeStashes = activeWorkspace.flatMap { gitStashes[$0.id] } ?? []
        let activeLastTurnSnapshot = activeWorkspace.flatMap { turnDiffTrackers[$0.id]?.lastNonEmptySnapshot }
        let activeHistory = activeWorkspace.flatMap { gitHistoryStates[$0.id] } ?? GitHistoryViewState()
        let isGitRemoteBusy = activeWorkspace.map { busyGitRemoteWorkspaces.contains($0.id) } ?? false
        let gitChangesCount = activeGitStatus?.entries.count ?? 0

        toolRail.update(
            isSidebarVisible: appState.isSidebarVisible,
            visibleSections: appState.visibleSections,
            focusedSection: appState.focusedSection,
            isProjectTreeActive: isProjectTreeActive,
            activeGitTab: activeGitTab,
            gitChangesCount: gitChangesCount,
            agents: activeConfig.agents,
            favoriteAgentID: activeConfig.favoriteAgent
        )

        let agentControlEnabled = isAgentControlEnabled
        leftController.update(
            appState: appState,
            projects: listProjectsCached(),
            activeProjectID: currentProject.id,
            activeProjectName: currentProject.name,
            gitStatus: activeGitStatus,
            branches: activeBranches,
            remoteBranches: activeRemoteBranches,
            recentBranches: activeRecentBranches,
            stashes: activeStashes,
            lastTurnSnapshot: activeLastTurnSnapshot,
            gitHistory: activeHistory,
            activeGitTab: activeGitTab,
            isGitRemoteBusy: isGitRemoteBusy,
            showAgentStatus: agentControlEnabled,
            gitStagingMode: activeConfig.gitStagingMode,
            worktreesByWorkspace: gitWorktrees,
            workspaceGitStatuses: gitStatuses,
            agents: activeConfig.agents,
            favoriteAgentID: activeConfig.favoriteAgent
        )

        let agentSourceLabels = AppNotificationStore.workspaceSourceLabels(
            for: appState.workspaces,
            gitStatuses: gitStatuses,
            worktreesByWorkspace: gitWorktrees
        )
        notificationBus.syncAgentNotifications(
            from: appState,
            includeHookStatuses: agentControlEnabled,
            workspaceSourceLabels: agentSourceLabels
        )
        mainAreaController.update(
            appState: appState,
            configs: configs,
            agents: activeConfig.agents,
            favoriteAgentID: activeConfig.favoriteAgent,
            gitStatuses: gitStatuses,
            diffCache: diffCache,
            pushPreviewStates: pushPreviewStates,
            lastTurnSnapshot: activeLastTurnSnapshot,
            groupTabs: groupTabs,
            showPromptButton: activeConfig.showPromptButton,
            terminalEnvProvider: { [weak self] workspace, session in
                self?.terminalControlEnvironment(for: workspace, session: session) ?? [:]
            },
            fileContentProvider: { _, _ in
                nil
            }
        )

        recordCurrentFocusIfNeeded()
        scheduleProjectSave()
    }

    private func handleNotificationActivation(_ notification: AppNotification) {
        notificationOverlay.collapse(animated: false)
        notificationBus.dismiss(id: notification.id)
        switch notification.action {
        case .focusTerminal(let workspaceID, let tabID):
            focusTerminalWork(workspaceID: workspaceID, tabID: tabID)
        case .openGitConsole:
            onOpenGitConsole?()
        case .none:
            break
        }
    }

    private func updateNotificationOutsideClickMonitor(isExpanded: Bool) {
        if !isExpanded {
            if let monitor = notificationOutsideClickMonitor {
                NSEvent.removeMonitor(monitor)
                notificationOutsideClickMonitor = nil
            }
            return
        }
        guard notificationOutsideClickMonitor == nil else { return }
        notificationOutsideClickMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] event in
            guard let self, self.notificationOverlay.isExpanded else { return event }
            guard let window = self.window, event.window === window else {
                self.notificationOverlay.collapse(animated: false)
                return event
            }
            let pointInWindow = event.locationInWindow
            if self.notificationOverlay.containsWindowPoint(pointInWindow) {
                return event
            }
            self.notificationOverlay.collapse(animated: true)
            return event
        }
    }

    private func gitNotificationSourceLabel() -> String {
        if let workspaceName = appState.activeWorkspace?.name, !workspaceName.isEmpty {
            return "Git · \(workspaceName)"
        }
        return "Git"
    }

    private func showGitSuccessToast(title: String, subtitle: String? = nil) {
        notificationBus.publish(
            AppNotification(
                title: title,
                body: subtitle,
                sourceLabel: gitNotificationSourceLabel(),
                source: .git,
                severity: .success,
                kind: .common,
                action: .none
            )
        )
    }

    private func showGitErrorToast(title: String, message: String) {
        notificationBus.publish(
            AppNotification(
                title: title,
                body: message,
                sourceLabel: gitNotificationSourceLabel(),
                source: .git,
                severity: .error,
                kind: .important,
                action: .openGitConsole
            )
        )
    }

    private func showAlert(
        title: String,
        message: String,
        style: NSAlert.Style = .informational
    ) {
        let alert = NSAlert()
        alert.alertStyle = style
        alert.messageText = title
        alert.informativeText = message
        alert.hideAppIcon()
        if let window {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    private func showErrorAlert(_ error: Error) {
        let alert = NSAlert(error: error)
        alert.hideAppIcon()
        if let window {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }
}

@MainActor
private final class PhasmSplitViewController: NSSplitViewController {
    var onSidebarWidthChanged: ((Double) -> Void)?

    override func loadView() {
        let customSplit = PhasmSplitView()
        customSplit.isVertical = true
        customSplit.dividerStyle = .thin
        self.splitView = customSplit
        super.loadView()
    }

    override func splitViewDidResizeSubviews(_ notification: Notification) {
        super.splitViewDidResizeSubviews(notification)
        guard splitViewItems.count >= 1, !splitViewItems[0].isCollapsed else { return }
        let width = splitViewItems[0].viewController.view.bounds.width
        if width >= 200 {
            onSidebarWidthChanged?(Double(width))
        }
    }
}

@MainActor
private final class RootContainerViewController: NSViewController {
    var onDropURLs: (([URL]) -> Void)?
    var onFirstAppear: (() -> Void)?

    private let toolRail: ToolRailView
    private let splitViewController: NSSplitViewController
    private let notificationOverlay: NotificationCenterOverlayView
    private var hasAppeared = false

    init(
        toolRail: ToolRailView,
        splitViewController: NSSplitViewController,
        notificationOverlay: NotificationCenterOverlayView
    ) {
        self.toolRail = toolRail
        self.splitViewController = splitViewController
        self.notificationOverlay = notificationOverlay
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let dropView = DropTargetView(frame: NSRect(x: 0, y: 0, width: 1360, height: 840))
        dropView.onDropURLs = { [weak self] urls in
            self?.onDropURLs?(urls)
        }
        view = dropView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        addChild(splitViewController)

        let splitView = splitViewController.view
        toolRail.translatesAutoresizingMaskIntoConstraints = false
        splitView.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(toolRail)
        view.addSubview(splitView)
        view.addSubview(notificationOverlay)

        NSLayoutConstraint.activate([
            toolRail.topAnchor.constraint(equalTo: view.topAnchor),
            toolRail.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            toolRail.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            splitView.topAnchor.constraint(equalTo: view.topAnchor),
            splitView.leadingAnchor.constraint(equalTo: toolRail.trailingAnchor),
            splitView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            splitView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            notificationOverlay.topAnchor.constraint(
                equalTo: view.topAnchor,
                constant: PhasmDesign.titlebarHeight + PhasmSpacing.s
            ),
            notificationOverlay.trailingAnchor.constraint(
                equalTo: view.trailingAnchor,
                constant: -PhasmSpacing.m
            ),
            notificationOverlay.bottomAnchor.constraint(
                lessThanOrEqualTo: view.bottomAnchor,
                constant: -PhasmSpacing.m
            ),
        ])
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        guard !hasAppeared else { return }
        hasAppeared = true
        DispatchQueue.main.async { [weak self] in
            self?.onFirstAppear?()
        }
    }
}

@MainActor
private final class DropTargetView: NSView {
    var onDropURLs: (([URL]) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        extractFileURLs(from: sender).isEmpty ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = extractFileURLs(from: sender)
        guard !urls.isEmpty else { return false }
        onDropURLs?(urls)
        return true
    }

    private func extractFileURLs(from info: NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL]) ?? []
    }
}
