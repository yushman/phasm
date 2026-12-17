import Foundation

@MainActor
public final class WorkspaceLifecycleCoordinator {
    public struct Callbacks {
        public var applyTheme: ((PhasmTheme) -> Void)?
        public var startWatcherIfNeeded: ((UUID, URL) -> Void)?
        public var stopWatcher: ((UUID) -> Void)?
        public var stopAllWatchers: (() -> Void)?
        public var refreshGitState: ((UUID, Bool) -> Void)?
        public var refreshOpenDiffTabs: ((WorkspaceContext) -> Void)?
        public var refreshProjectTrees: ((WorkspaceContext) -> Void)?
        public var applyConfigToMainArea: ((PhasmConfig, WorkspaceContext) -> Void)?
        public var reloadBuffer: ((UUID, String?) -> Void)?
        public var onAgentControlConfigChanged: (() -> Void)?
        public var onProjectIdentityChanged: (() -> Void)?
        public var syncUI: (() -> Void)?
        public var cancelWorkspaceCoordinators: ((UUID) -> Void)?
        public var clearAllCoordinatorsForProjectSwitch: (() -> Void)?
        public var cleanupTabs: (([UUID]) -> Void)?
        public var tearDownUIForProjectSwitch: (() -> Void)?
        public var prepareRestoredTerminals: (() -> Void)?
        public var applySectionHeightRatios: (([SidebarSection: Double]) -> Void)?
        public var applyConfiguredSidebarWidth: (() -> Void)?
        public var startWatchersAndRefreshWorkspaces: (() -> Void)?
        public var onPostProjectLoad: ((UUID?) -> Void)?

        public init() {}
    }

    public var callbacks = Callbacks()

    public private(set) var configLoadGenerations: [UUID: UInt64] = [:]
    public private(set) var cachedProjects: [PhasmProject]?
    private var pendingSaveWorkItem: DispatchWorkItem?
    private let projectStore: PhasmProjectStore?
    private let configLoader: @Sendable (URL) -> PhasmConfig

    public init(
        projectStore: PhasmProjectStore? = nil,
        initialCachedProjects: [PhasmProject]? = nil,
        configLoader: @escaping @Sendable (URL) -> PhasmConfig = { rootURL in
            PhasmConfigLoader.load(projectRoot: rootURL)
        }
    ) {
        self.projectStore = projectStore
        self.cachedProjects = initialCachedProjects
        self.configLoader = configLoader
    }

    public static func parseCLIURLs(
        arguments: [String] = CommandLine.arguments,
        currentDirectoryPath: String = FileManager.default.currentDirectoryPath,
        fileManager: FileManager = .default
    ) -> [URL] {
        let currentDirectoryURL = URL(fileURLWithPath: currentDirectoryPath, isDirectory: true)
        return arguments.dropFirst().compactMap { argument in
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

    @discardableResult
    public func openOrSelectWorkspace(
        _ url: URL,
        openDefaultTreeIfEmpty: Bool,
        parentWorkspaceID: UUID? = nil,
        appState: inout AppWorkspaceState,
        configs: inout [UUID: PhasmConfig],
        globalConfig: PhasmConfig,
        reloadConfigs: ([(id: UUID, rootURL: URL)]) -> Void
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
            callbacks.applyTheme?(immediateConfig.theme)
        }

        if openDefaultTreeIfEmpty {
            let hasAnyTabs = context.mainPaneRoot.allTabGroups.contains { !$0.tabs.isEmpty }
            if !hasAnyTabs {
                appState.updateWorkspace(id: context.id) { ws in
                    _ = ws.openProjectTree()
                }
            }
        }

        callbacks.startWatcherIfNeeded?(context.id, context.rootURL)
        callbacks.refreshGitState?(context.id, false)
        reloadConfigs([(context.id, context.rootURL)])
        callbacks.onAgentControlConfigChanged?()
        return appState.workspaces.first(where: { $0.id == context.id }) ?? context
    }

    public func closeWorkspaceWithoutConfirmation(
        id workspaceID: UUID,
        appState: inout AppWorkspaceState,
        configs: inout [UUID: PhasmConfig],
        globalConfig: PhasmConfig
    ) {
        callbacks.cancelWorkspaceCoordinators?(workspaceID)
        callbacks.stopWatcher?(workspaceID)

        if let workspace = appState.workspaces.first(where: { $0.id == workspaceID }) {
            let tabIDs = workspace.mainPaneRoot.allTabGroups.flatMap(\.tabs).map(\.id)
            callbacks.cleanupTabs?(tabIDs)
        }

        configLoadGenerations.removeValue(forKey: workspaceID)
        configs.removeValue(forKey: workspaceID)
        appState.removeWorkspace(id: workspaceID)

        let activeTheme: PhasmTheme
        if let activeID = appState.activeWorkspaceID {
            activeTheme = (configs[activeID] ?? globalConfig).theme
        } else {
            activeTheme = globalConfig.theme
        }
        callbacks.applyTheme?(activeTheme)
        callbacks.onAgentControlConfigChanged?()
        callbacks.syncUI?()
    }

    public func applyLoadedProject(
        _ project: PhasmProject,
        globalConfig: PhasmConfig,
        currentProject: inout PhasmProject,
        appState: inout AppWorkspaceState,
        configs: inout [UUID: PhasmConfig],
        sectionHeightRatios: inout [SidebarSection: Double],
        reloadConfigs: ([(id: UUID, rootURL: URL)]) -> Void
    ) {
        callbacks.clearAllCoordinatorsForProjectSwitch?()
        callbacks.stopAllWatchers?()
        configLoadGenerations.removeAll()
        configs.removeAll()
        callbacks.tearDownUIForProjectSwitch?()

        let restored = project.restoreAppState(restoreTerminals: globalConfig.restoreTerminals)
        currentProject = project
        appState = restored.appState
        sectionHeightRatios = restored.sectionHeightRatios
        for index in appState.workspaces.indices {
            let workspace = appState.workspaces[index]
            configs[workspace.id] = globalConfig
            appState.workspaces[index].tabLimit = globalConfig.tabLimit
        }
        callbacks.prepareRestoredTerminals?()

        let activeTheme: PhasmTheme
        if let activeID = appState.activeWorkspaceID {
            activeTheme = (configs[activeID] ?? globalConfig).theme
        } else {
            activeTheme = globalConfig.theme
        }
        callbacks.applyTheme?(activeTheme)
        callbacks.applySectionHeightRatios?(sectionHeightRatios)
        callbacks.applyConfiguredSidebarWidth?()
        callbacks.startWatchersAndRefreshWorkspaces?()
        reloadConfigs(appState.workspaces.map { ($0.id, $0.rootURL) })
        callbacks.onAgentControlConfigChanged?()
        callbacks.onProjectIdentityChanged?()
        callbacks.syncUI?()
        callbacks.onPostProjectLoad?(appState.activeWorkspaceID)
    }

    public func reloadWorkspaceConfigsAsync(
        for targets: [(id: UUID, rootURL: URL)],
        overrideTheme: PhasmTheme? = nil,
        applyLoaded: @escaping @MainActor (UUID, PhasmConfig) -> (activeThemeChanged: Bool, updated: Bool),
        activeThemeProvider: @escaping @MainActor () -> PhasmTheme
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
        let loader = configLoader
        Task { [weak self] in
            let loadedConfigs = await Task.detached(priority: .userInitiated) {
                var loaded: [(id: UUID, generation: UInt64, config: PhasmConfig)] = []
                loaded.reserveCapacity(pendingRequests.count)
                for req in pendingRequests {
                    let wsConfig = loader(req.rootURL)
                    loaded.append((req.id, req.generation, wsConfig))
                }
                return loaded
            }.value
            guard let self else { return }
            var didUpdate = false
            var activeThemeChanged = false
            for item in loadedConfigs {
                guard self.configLoadGenerations[item.id] == item.generation else { continue }
                var wsConfig = item.config
                if let overrideTheme {
                    wsConfig.theme = overrideTheme
                }
                let result = applyLoaded(item.id, wsConfig)
                if result.updated {
                    didUpdate = true
                }
                if result.activeThemeChanged {
                    activeThemeChanged = true
                }
            }
            if activeThemeChanged {
                self.callbacks.applyTheme?(activeThemeProvider())
            }
            if didUpdate {
                self.callbacks.onAgentControlConfigChanged?()
                self.callbacks.syncUI?()
            }
        }
    }

    public func reloadWorkspaceAgentsAsync(
        for targets: [(id: UUID, rootURL: URL)],
        applyAgents: @escaping @MainActor (UUID, [AgentPreset]) -> Bool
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
        let loader = configLoader
        Task { [weak self] in
            let loadedAgents = await Task.detached(priority: .userInitiated) {
                var loaded: [(id: UUID, generation: UInt64, agents: [AgentPreset])] = []
                loaded.reserveCapacity(pendingRequests.count)
                for req in pendingRequests {
                    let wsConfig = loader(req.rootURL)
                    loaded.append((req.id, req.generation, wsConfig.agents))
                }
                return loaded
            }.value
            guard let self else { return }
            var didUpdate = false
            for item in loadedAgents {
                guard self.configLoadGenerations[item.id] == item.generation else { continue }
                if applyAgents(item.id, item.agents) {
                    didUpdate = true
                }
            }
            if didUpdate {
                self.callbacks.syncUI?()
            }
        }
    }

    public func handleWatchedChanges(
        _ urls: [URL],
        in workspaceID: UUID,
        includeWorktrees: Bool,
        appState: inout AppWorkspaceState,
        workspaceProvider: @escaping @MainActor (UUID) -> WorkspaceContext?
    ) {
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
                guard let self, let workspace = workspaceProvider(workspaceID) else { return }
                for pair in reloadPairs {
                    guard let tab = workspace.mainPaneRoot.tab(withID: pair.tabID),
                          !tab.isDirty
                    else { continue }
                    self.callbacks.reloadBuffer?(pair.tabID, pair.content)
                }
            }
        }
        if workspaceID == appState.activeWorkspaceID {
            if let workspace = appState.workspaces.first(where: { $0.id == workspaceID }) {
                callbacks.refreshProjectTrees?(workspace)
                callbacks.refreshOpenDiffTabs?(workspace)
            }
            callbacks.syncUI?()
        } else if includeWorktrees,
                  let workspace = appState.workspaces.first(where: { $0.id == workspaceID }) {
            callbacks.refreshOpenDiffTabs?(workspace)
        }
        callbacks.refreshGitState?(workspaceID, includeWorktrees)
    }

    public func handleFileTreeRenamedItem(
        from oldURL: URL,
        to newURL: URL,
        appState: inout AppWorkspaceState
    ) {
        guard let wsID = appState.activeWorkspaceID else { return }
        appState.updateActiveWorkspace { context in
            context.agentTracker.recordEditorSave(for: newURL)
            _ = context.handleRenamedItem(from: oldURL, to: newURL)
        }
        callbacks.syncUI?()
        if let workspace = appState.workspaces.first(where: { $0.id == wsID }) {
            callbacks.refreshProjectTrees?(workspace)
            callbacks.refreshOpenDiffTabs?(workspace)
        }
        callbacks.refreshGitState?(wsID, false)
    }

    public func handleFileTreeDeletedItems(
        at urls: [URL],
        appState: inout AppWorkspaceState
    ) {
        guard let wsID = appState.activeWorkspaceID else { return }
        var closedTabIDs: [UUID] = []
        appState.updateActiveWorkspace { context in
            closedTabIDs = context.handleDeletedItems(at: urls)
        }
        callbacks.cleanupTabs?(closedTabIDs)
        callbacks.syncUI?()
        if let workspace = appState.workspaces.first(where: { $0.id == wsID }) {
            callbacks.refreshProjectTrees?(workspace)
            callbacks.refreshOpenDiffTabs?(workspace)
        }
        callbacks.refreshGitState?(wsID, false)
    }

    public func scheduleProjectSave(
        hasFinishedInit: Bool,
        delay: TimeInterval = 0.3,
        saveNow: @escaping @MainActor () -> Void
    ) {
        guard hasFinishedInit else { return }
        pendingSaveWorkItem?.cancel()
        let item = DispatchWorkItem {
            Task { @MainActor in
                saveNow()
            }
        }
        pendingSaveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    public func cancelPendingProjectSave() {
        pendingSaveWorkItem?.cancel()
        pendingSaveWorkItem = nil
    }

    public func invalidateProjectsCache() {
        refreshProjectsCacheAsync()
    }

    public func refreshProjectsCacheAsync() {
        guard let store = projectStore else { return }
        Task { @MainActor [weak self] in
            let loaded = await store.listProjectsAsync()
            guard let self else { return }
            self.cachedProjects = loaded
            self.callbacks.syncUI?()
        }
    }

    public func listProjectsCached() -> [PhasmProject] {
        if let cachedProjects {
            return cachedProjects
        }
        guard let store = projectStore else { return [] }
        let loaded = store.listProjects()
        cachedProjects = loaded
        return loaded
    }

    public func insertCachedProject(_ project: PhasmProject) {
        if var projects = cachedProjects {
            projects.insert(project, at: 0)
            cachedProjects = projects
        }
    }

    public func removeCachedProject(id: UUID) {
        cachedProjects?.removeAll { $0.id == id }
    }

    public func saveCurrentProjectNow(
        force: Bool,
        currentProject: inout PhasmProject,
        appState: AppWorkspaceState,
        sectionHeightRatios: [SidebarSection: Double]
    ) {
        cancelPendingProjectSave()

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
        projectStore?.saveProjectAsync(snapshot)
        if var projects = cachedProjects,
           let idx = projects.firstIndex(where: { $0.id == snapshot.id }) {
            projects[idx] = snapshot
            cachedProjects = projects
        } else {
            refreshProjectsCacheAsync()
        }
    }
}
