import AppKit
import GhosttyTerminal
import PhasmCore

struct MainHeaderMoreActionsState {
    let pinImportantNotifications: Bool
    let hasNotifications: Bool
    let hasAttentionTerminal: Bool
    let canNavigateBack: Bool
    let canNavigateForward: Bool
    let groupTabs: Bool

    init(
        pinImportantNotifications: Bool,
        hasNotifications: Bool,
        hasAttentionTerminal: Bool,
        canNavigateBack: Bool,
        canNavigateForward: Bool,
        groupTabs: Bool = true
    ) {
        self.pinImportantNotifications = pinImportantNotifications
        self.hasNotifications = hasNotifications
        self.hasAttentionTerminal = hasAttentionTerminal
        self.canNavigateBack = canNavigateBack
        self.canNavigateForward = canNavigateForward
        self.groupTabs = groupTabs
    }
}

@MainActor
final class MainAreaViewController: NSViewController {
    var onActivateGroup: ((UUID) -> Void)?
    var onSelectTab: ((UUID, UUID) -> Void)?
    var onCloseTab: ((UUID, UUID) -> Void)?
    var onCloseOtherTabs: ((UUID, UUID) -> Void)?
    var onCloseAllTabs: ((UUID) -> Void)?
    var onCloseUnmodifiedTabs: ((UUID) -> Void)?
    var onMoveTab: ((UUID, UUID, UUID, Int?) -> Void)?
    var onSplitGroup: ((UUID, TerminalSplitAxis) -> Void)?
    var onCloseGroup: ((UUID) -> Void)?
    var onSplitAndMoveTab: ((UUID, UUID, TerminalSplitAxis) -> Void)?
    var onOpenTabInWorkspace: ((UUID, UUID) -> Void)?
    var onShowFileHistory: ((URL) -> Void)?
    var onNewFile: (() -> Void)?
    var onNewScratchFile: (() -> Void)?
    var onNewTerminal: (() -> Void)?
    var onLaunchAgent: ((AgentPreset) -> Void)?
    var onOpenWorkspaceFolder: (() -> Void)?
    var onQuickOpen: (() -> Void)?
    var onToggleSidebar: (() -> Void)?
    var moreActionsStateProvider: (() -> MainHeaderMoreActionsState)?
    var onTogglePinImportantNotifications: (() -> Void)?
    var onClearAllNotifications: (() -> Void)?
    var onShowCommandPalette: (() -> Void)?
    var onShowSearchEverywhere: (() -> Void)?
    var onJumpToNextAttentionTerminal: (() -> Void)?
    var onNavigateBack: (() -> Void)?
    var onNavigateForward: (() -> Void)?
    var onToggleGroupTabs: (() -> Void)?
    var onSortTabs: (() -> Void)?

    var onOpenFile: ((URL) -> Void)?
    var onCompareFiles: ((URL, URL) -> Void)?
    var onOpenInTerminal: ((URL) -> Void)?
    var onWillMutateFileTreePaths: (([URL]) -> Void)?
    var onDidRenameFileTreeItem: ((URL, URL) -> Void)?
    var onDidDeleteFileTreeItems: (([URL]) -> Void)?
    var onMarkDirty: ((UUID, Bool) -> Void)?
    var onSaveTab: ((UUID, String) -> Void)?
    var onReloadExternalChange: ((UUID) -> Void)?
    var onKeepLocalChanges: ((UUID) -> Void)?
    var onEditorTabCreated: ((UUID) -> Void)?
    var terminalTargetsProvider: ((UUID) -> [(tabID: UUID, title: String)])?
    var onSendEditorSelectionToTerminal: ((UUID, UUID) -> Void)?
    var onSendFileTreeURLsToTerminal: ((UUID, [URL], UUID) -> Void)?
    var onRevealFileInProjectTree: ((UUID, URL) -> Void)?
    var onOpenFileInBrowser: ((UUID, URL) -> Void)?
    var editorPluginActionsProvider: ((UUID, URL?) -> [PluginAction])?
    var onRunEditorPluginAction: ((UUID, PluginAction) -> Void)?
    var fileTreePluginActionsProvider: ((URL?) -> [PluginAction])?
    var onRunFileTreePluginAction: ((PluginAction, URL?) -> Void)?

    var onStageHunk: ((GitFileDiff, Int) -> Void)?
    var onUnstageHunk: ((GitFileDiff, Int) -> Void)?
    var onRevertHunk: ((GitFileDiff, Int) -> Void)?
    var onOpenFileAtLine: ((URL, Int) -> Void)?
    var onNavigateDiffFile: ((UUID, Int) -> Void)?
    var onSwapCompareFiles: ((UUID) -> Void)?
    var onAddReviewComment: ((InlineReviewComment) -> Void)?
    var onUpdateReviewComment: ((UUID, String) -> Void)?
    var onDeleteReviewComment: ((UUID) -> Void)?
    var onClearReviewComments: (() -> Void)?
    var onSendReviewToTerminal: ((UUID?) -> Void)?
    var onSendReferenceToTerminal: ((String, UUID) -> Void)?
    var onSendCommitToAgent: ((DiffCommitContext, URL, Int?) -> Void)?

    var onPushPreviewRefresh: ((UUID) -> Void)?
    var onPushPreviewPush: ((UUID) -> Void)?
    var onPushPreviewForcePush: ((UUID) -> Void)?
    var onPushPreviewSelectScope: ((UUID, PushPreviewSelection) -> Void)?
    var onPushPreviewSelectFile: ((UUID, String) -> Void)?

    var onTerminalTitleChanged: ((UUID, String) -> Void)?
    var onTerminalDirectoryChanged: ((UUID, URL) -> Void)?
    var onTerminalBell: ((UUID) -> Void)?
    var onTerminalCommandFinished: ((UUID, Int?, UInt64) -> Void)?
    var onTerminalProgressChanged: ((UUID, TerminalActivityState) -> Void)?
    var onTerminalProgramStatusReported: ((UUID, ProgramStatusReport) -> Void)?
    var onTerminalLeafFocused: ((UUID, UUID) -> Void)?
    var onTerminalCloseLeaf: ((UUID, UUID, Bool) -> Void)?
    var onTerminalOpenFileLink: ((URL, Int?, Int?) -> Void)?
    var onTerminalResumeSession: ((AgentDiscoveredSession) -> Void)?
    var onPluginOpenFile: ((URL, Int?, Int?) -> Void)?
    var onPluginPasteToTerminal: ((String, Bool) -> Bool)?

    private let emptyStateContainer = NSView()
    private let emptyHeaderBar = PhasmTitlebarDragView()
    private let emptySidebarToggleButton = PhasmHoverButton(
        symbolName: "sidebar.left",
        lucideName: "panel-left",
        iconSize: 14,
        pointSize: 13,
        weight: .regular,
        cornerRadius: PhasmRadius.s,
        toolTip: "Toggle Sidebar (Cmd+Shift+F12)"
    )
    private let emptyMoreActionsButton = PhasmHoverButton(
        symbolName: "ellipsis",
        lucideName: "ellipsis-vertical",
        iconSize: 14,
        pointSize: 13,
        weight: .medium,
        cornerRadius: PhasmRadius.s,
        toolTip: "More Actions"
    )
    private let emptyHeaderSeparator = PhasmHairlineView(orientation: .horizontal)
    private let emptyStateView = MainEmptyStateView()

    private var groupControllers: [UUID: MainTabGroupViewController] = [:]
    private var editorControllers: [UUID: EditorDocumentViewController] = [:]
    private var diffViews: [UUID: DiffContentView] = [:]
    private var pushPreviewViews: [UUID: PushPreviewContentView] = [:]
    private var projectTreeControllers: [UUID: ProjectTreeViewController] = [:]
    private var terminalViews: [UUID: TerminalTabContentView] = [:]
    private var pluginViews: [UUID: PluginWebViewTabView] = [:]

    private var renderedWorkspaceID: UUID?
    private var renderedPaneStructure: PaneStructure?
    private var currentRootView: NSView?

    private indirect enum PaneStructure: Equatable {
        case tabs(UUID)
        case split(axis: TerminalSplitAxis, first: PaneStructure, second: PaneStructure)

        init(_ node: MainPaneNode) {
            switch node {
            case .tabs(let group):
                self = .tabs(group.id)
            case .split(let axis, _, let first, let second):
                self = .split(axis: axis, first: PaneStructure(first), second: PaneStructure(second))
            }
        }
    }

    override func loadView() {
        let root = MainBackgroundView()
        view = root

        emptyStateContainer.translatesAutoresizingMaskIntoConstraints = false
        emptyHeaderBar.translatesAutoresizingMaskIntoConstraints = false

        emptySidebarToggleButton.target = self
        emptySidebarToggleButton.action = #selector(emptySidebarToggleTapped)
        emptySidebarToggleButton.isHidden = true
        emptyHeaderBar.addSubview(emptySidebarToggleButton)

        emptyMoreActionsButton.target = self
        emptyMoreActionsButton.action = #selector(emptyMoreActionsTapped)
        emptyMoreActionsButton.setContentHuggingPriority(.required, for: .horizontal)
        emptyMoreActionsButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        emptyHeaderBar.addSubview(emptyMoreActionsButton)

        emptyStateView.onOpenFolder = { [weak self] in self?.onOpenWorkspaceFolder?() }
        emptyStateView.onNewTerminal = { [weak self] in self?.onNewTerminal?() }
        emptyStateView.onQuickOpen = { [weak self] in self?.onQuickOpen?() }

        emptyStateContainer.addSubview(emptyHeaderBar)
        emptyStateContainer.addSubview(emptyHeaderSeparator)
        emptyStateContainer.addSubview(emptyStateView)

        view.addSubview(emptyStateContainer)
        NSLayoutConstraint.activate([
            emptyStateContainer.topAnchor.constraint(equalTo: view.topAnchor),
            emptyStateContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            emptyStateContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            emptyStateContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            emptyHeaderBar.topAnchor.constraint(equalTo: emptyStateContainer.topAnchor),
            emptyHeaderBar.leadingAnchor.constraint(equalTo: emptyStateContainer.leadingAnchor),
            emptyHeaderBar.trailingAnchor.constraint(equalTo: emptyStateContainer.trailingAnchor),
            emptyHeaderBar.heightAnchor.constraint(equalToConstant: PhasmDesign.titlebarHeight),

            emptySidebarToggleButton.leadingAnchor.constraint(
                equalTo: emptyHeaderBar.leadingAnchor,
                constant: PhasmDesign.collapsedTabsLeadingInset
            ),
            emptySidebarToggleButton.centerYAnchor.constraint(equalTo: emptyHeaderBar.centerYAnchor),
            emptySidebarToggleButton.widthAnchor.constraint(equalToConstant: 26),
            emptySidebarToggleButton.heightAnchor.constraint(equalToConstant: 26),

            emptyMoreActionsButton.trailingAnchor.constraint(
                equalTo: emptyHeaderBar.trailingAnchor,
                constant: -PhasmSpacing.s
            ),
            emptyMoreActionsButton.centerYAnchor.constraint(equalTo: emptyHeaderBar.centerYAnchor),
            emptyMoreActionsButton.widthAnchor.constraint(equalToConstant: 26),
            emptyMoreActionsButton.heightAnchor.constraint(equalToConstant: 26),

            emptyHeaderSeparator.topAnchor.constraint(equalTo: emptyHeaderBar.bottomAnchor),
            emptyHeaderSeparator.leadingAnchor.constraint(equalTo: emptyStateContainer.leadingAnchor),
            emptyHeaderSeparator.trailingAnchor.constraint(equalTo: emptyStateContainer.trailingAnchor),

            emptyStateView.centerXAnchor.constraint(equalTo: emptyStateContainer.centerXAnchor),
            emptyStateView.centerYAnchor.constraint(equalTo: emptyStateContainer.centerYAnchor),
        ])
    }

    var isTerminalFirstResponder: Bool {
        guard isViewLoaded, let responder = view.window?.firstResponder as? NSView else {
            return false
        }
        return terminalViews.values.contains { responder.isDescendant(of: $0) }
    }

    func refreshTheme(theme: PhasmTheme, palette: PhasmColorPalette?) {
        for editor in editorControllers.values {
            editor.refreshTheme(theme: theme, palette: palette)
        }
        for diffView in diffViews.values where diffView.window == nil {
            refreshPhasmThemeHierarchy(in: diffView)
        }
        for pushPreviewView in pushPreviewViews.values where pushPreviewView.window == nil {
            refreshPhasmThemeHierarchy(in: pushPreviewView)
        }
        for treeController in projectTreeControllers.values where treeController.isViewLoaded && treeController.view.window == nil {
            refreshPhasmThemeHierarchy(in: treeController.view)
        }
        for terminalView in terminalViews.values where terminalView.window == nil {
            refreshPhasmThemeHierarchy(in: terminalView)
        }
        for pluginView in pluginViews.values where pluginView.window == nil {
            refreshPhasmThemeHierarchy(in: pluginView)
        }
        if isViewLoaded {
            refreshPhasmThemeHierarchy(in: view)
        }
    }

    func tearDownAll() {
        for (_, terminalView) in terminalViews {
            terminalView.tearDown()
            terminalView.removeFromSuperview()
        }
        terminalViews.removeAll()

        for (_, pluginView) in pluginViews {
            pluginView.tearDown()
            pluginView.removeFromSuperview()
        }
        pluginViews.removeAll()

        for (_, controller) in groupControllers {
            controller.view.removeFromSuperview()
            controller.removeFromParent()
        }
        groupControllers.removeAll()

        for (_, editor) in editorControllers {
            editor.view.removeFromSuperview()
            editor.removeFromParent()
        }
        editorControllers.removeAll()

        for (_, diffView) in diffViews {
            diffView.removeFromSuperview()
        }
        diffViews.removeAll()

        for (_, pushPreviewView) in pushPreviewViews {
            pushPreviewView.removeFromSuperview()
        }
        pushPreviewViews.removeAll()

        for (_, tree) in projectTreeControllers {
            tree.view.removeFromSuperview()
            tree.removeFromParent()
        }
        projectTreeControllers.removeAll()

        currentRootView?.removeFromSuperview()
        currentRootView = nil
        renderedWorkspaceID = nil
        renderedPaneStructure = nil
    }

    func update(
        appState: AppWorkspaceState,
        configs: [UUID: PhasmConfig],
        agents: [AgentPreset],
        favoriteAgentID: String? = nil,
        gitStatuses: [UUID: GitRepositoryStatus],
        diffCache: [UUID: CachedDiffEntry],
        pushPreviewStates: [UUID: PushPreviewViewState] = [:],
        lastTurnSnapshot: GitTurnSnapshot? = nil,
        groupTabs: Bool = true,
        showPromptButton: Bool = true,
        terminalEnvProvider: ((WorkspaceContext, TerminalSession) -> [String: String])? = nil,
        fileContentProvider: (WorkspaceContext, MainTabItem) -> String?
    ) {
        loadViewIfNeeded()

        let validGroupIDs = Set(appState.workspaces.flatMap { $0.mainPaneRoot.allTabGroups.map(\.id) })
        let validTabIDs = Set(appState.workspaces.flatMap { $0.mainPaneRoot.allTabGroups.flatMap { $0.tabs.map(\.id) } })

        for (groupID, controller) in groupControllers where !validGroupIDs.contains(groupID) {
            controller.view.removeFromSuperview()
            controller.removeFromParent()
            groupControllers.removeValue(forKey: groupID)
        }
        for (tabID, editor) in editorControllers where !validTabIDs.contains(tabID) {
            editor.view.removeFromSuperview()
            editor.removeFromParent()
            editorControllers.removeValue(forKey: tabID)
        }
        for (tabID, diffView) in diffViews where !validTabIDs.contains(tabID) {
            diffView.removeFromSuperview()
            diffViews.removeValue(forKey: tabID)
        }
        for (tabID, pushPreviewView) in pushPreviewViews where !validTabIDs.contains(tabID) {
            pushPreviewView.removeFromSuperview()
            pushPreviewViews.removeValue(forKey: tabID)
        }
        for (tabID, tree) in projectTreeControllers where !validTabIDs.contains(tabID) {
            tree.view.removeFromSuperview()
            tree.removeFromParent()
            projectTreeControllers.removeValue(forKey: tabID)
        }
        for (tabID, terminalView) in terminalViews where !validTabIDs.contains(tabID) {
            terminalView.tearDown()
            terminalView.removeFromSuperview()
            terminalViews.removeValue(forKey: tabID)
        }
        for (tabID, pluginView) in pluginViews where !validTabIDs.contains(tabID) {
            pluginView.tearDown()
            pluginView.removeFromSuperview()
            pluginViews.removeValue(forKey: tabID)
        }

        guard let workspace = appState.activeWorkspace else {
            currentRootView?.removeFromSuperview()
            currentRootView = nil
            renderedWorkspaceID = nil
            renderedPaneStructure = nil
            for terminalView in terminalViews.values {
                terminalView.setSurfaceActive(false)
            }
            emptySidebarToggleButton.isHidden = appState.isSidebarVisible
            emptyStateContainer.isHidden = false
            return
        }

        emptyStateContainer.isHidden = true

        let visibleActiveTerminalIDs: Set<UUID> = Set(
            workspace.mainPaneRoot.allTabGroups.compactMap { group in
                guard let tab = group.activeTab, case .terminal = tab.kind else { return nil }
                return tab.id
            }
        )
        for (tabID, terminalView) in terminalViews where !visibleActiveTerminalIDs.contains(tabID) {
            terminalView.setSurfaceActive(false)
        }

        let config = configs[workspace.id] ?? PhasmConfig()
        let gitStatus = gitStatuses[workspace.id]
        let groups = workspace.mainPaneRoot.allTabGroups
        let totalGroups = groups.count
        let topLeftGroupID = groups.first?.id
        let topRightGroupID = Self.topRightGroupID(in: workspace.mainPaneRoot)
        let touchedSet = workspace.agentTracker.agentTouchedPaths
        let otherWorkspaces = appState.workspaces
            .filter { $0.id != workspace.id }
            .map { (id: $0.id, name: $0.name) }

        for group in groups {
            let groupController = ensureGroupController(for: group.id)
            var contentViewsByTabID: [UUID: NSView] = [:]

            for tab in group.tabs {
                let isTabActiveInGroup = (tab.id == group.activeTabID)
                switch tab.kind {
                case .projectTree:
                    let treeController = ensureProjectTreeController(for: tab.id)
                    treeController.update(
                        rootURL: workspace.rootURL,
                        gitStatus: gitStatus,
                        agentTouchedPaths: touchedSet,
                        ignoredNames: Set(config.ignoredDirectories),
                        workspaceName: workspace.name,
                        branchName: gitStatus?.branch.head,
                        showWorkspacePill: !appState.isSidebarVisible
                    )
                    contentViewsByTabID[tab.id] = treeController.view

                case .file:
                    let editorController = ensureEditorController(for: tab, config: config)
                    editorController.applyConfig(config)
                    editorController.configure(
                        tab: tab,
                        workspaceName: workspace.name,
                        branchName: gitStatus?.branch.head,
                        showWorkspacePill: !appState.isSidebarVisible
                    ) {
                        fileContentProvider(workspace, tab)
                    }
                    contentViewsByTabID[tab.id] = editorController.view

                case .diff(let staged):
                    let diffView = ensureDiffView(for: tab.id)
                    let cached = diffCache[tab.id]
                    let fileURL = tab.fileURL ?? workspace.rootURL
                    let neighbors = gitStatus?.diffFileNeighbors(
                        for: fileURL,
                        rootURL: workspace.rootURL,
                        staged: staged
                    )
                    let terminalTargets = workspace.terminalTabs().map {
                        DiffTerminalTarget(tabID: $0.id, title: $0.title)
                    }
                    diffView.update(
                        tabID: tab.id,
                        workspaceRootURL: workspace.rootURL,
                        fileURL: fileURL,
                        fileName: fileURL.lastPathComponent,
                        diff: cached?.diff,
                        staged: staged,
                        isUntracked: cached?.isUntracked ?? false,
                        isLoaded: cached != nil,
                        errorMessage: cached?.errorMessage,
                        canSelectPreviousFile: neighbors?.previous != nil,
                        canSelectNextFile: neighbors?.next != nil,
                        fileReviewComments: workspace.reviewComments(for: fileURL),
                        totalWorkspaceReviewCommentCount: workspace.reviewComments.count,
                        availableTerminals: terminalTargets,
                        preferredTerminalTabID: workspace.preferredTerminalTabID()
                    )
                    contentViewsByTabID[tab.id] = diffView

                case .compareFiles(let leftURL, let rightURL):
                    let diffView = ensureDiffView(for: tab.id)
                    let cached = diffCache[tab.id]
                    let terminalTargets = workspace.terminalTabs().map {
                        DiffTerminalTarget(tabID: $0.id, title: $0.title)
                    }
                    diffView.update(
                        tabID: tab.id,
                        workspaceRootURL: workspace.rootURL,
                        fileURL: rightURL,
                        fileName: rightURL.lastPathComponent,
                        diff: cached?.diff,
                        staged: false,
                        isUntracked: false,
                        compareLeftURL: leftURL,
                        isLoaded: cached != nil,
                        errorMessage: cached?.errorMessage,
                        canSelectPreviousFile: false,
                        canSelectNextFile: false,
                        fileReviewComments: [],
                        totalWorkspaceReviewCommentCount: 0,
                        availableTerminals: terminalTargets,
                        preferredTerminalTabID: workspace.preferredTerminalTabID()
                    )
                    contentViewsByTabID[tab.id] = diffView

                case .commitDiff(let commitHash, let shortHash, let subject, let path):
                    let diffView = ensureDiffView(for: tab.id)
                    let cached = diffCache[tab.id]
                    let fileURL = tab.fileURL ?? workspace.rootURL.appendingPathComponent(path).standardizedFileURL
                    let terminalTargets = workspace.terminalTabs().map {
                        DiffTerminalTarget(tabID: $0.id, title: $0.title)
                    }
                    diffView.update(
                        tabID: tab.id,
                        workspaceRootURL: workspace.rootURL,
                        fileURL: fileURL,
                        fileName: fileURL.lastPathComponent,
                        diff: cached?.diff,
                        staged: false,
                        isUntracked: false,
                        commitContext: DiffCommitContext(
                            commitHash: commitHash,
                            shortHash: shortHash,
                            subject: subject
                        ),
                        isLoaded: cached != nil,
                        errorMessage: cached?.errorMessage,
                        canSelectPreviousFile: false,
                        canSelectNextFile: false,
                        fileReviewComments: [],
                        totalWorkspaceReviewCommentCount: 0,
                        availableTerminals: terminalTargets,
                        preferredTerminalTabID: workspace.preferredTerminalTabID()
                    )
                    contentViewsByTabID[tab.id] = diffView

                case .turnDiff(let baselineTreeSHA, let afterTreeSHA, let path):
                    let diffView = ensureDiffView(for: tab.id)
                    let cached = diffCache[tab.id]
                    let fileURL = tab.fileURL ?? workspace.rootURL.appendingPathComponent(path).standardizedFileURL
                    let matchingSnapshot: GitTurnSnapshot? = {
                        guard let snapshot = lastTurnSnapshot,
                              snapshot.baselineTreeSHA == baselineTreeSHA,
                              snapshot.afterTreeSHA == afterTreeSHA
                        else {
                            return nil
                        }
                        return snapshot
                    }()
                    let neighbors = matchingSnapshot?.neighbors(for: path)
                    let terminalTargets = workspace.terminalTabs().map {
                        DiffTerminalTarget(tabID: $0.id, title: $0.title)
                    }
                    diffView.update(
                        tabID: tab.id,
                        workspaceRootURL: workspace.rootURL,
                        fileURL: fileURL,
                        fileName: fileURL.lastPathComponent,
                        diff: cached?.diff,
                        staged: false,
                        isUntracked: false,
                        isReadOnlyOverride: true,
                        allowFileNavigationInReadOnly: true,
                        allowInlineReviewInReadOnly: true,
                        customHeaderTitle: "\(fileURL.lastPathComponent) — Last Turn",
                        customHeaderToolTip: "\(path) (\(String(baselineTreeSHA.prefix(7)))..\(String(afterTreeSHA.prefix(7))))",
                        isLoaded: cached != nil,
                        errorMessage: cached?.errorMessage,
                        canSelectPreviousFile: neighbors?.previous != nil,
                        canSelectNextFile: neighbors?.next != nil,
                        fileReviewComments: workspace.reviewComments(for: fileURL),
                        totalWorkspaceReviewCommentCount: workspace.reviewComments.count,
                        availableTerminals: terminalTargets,
                        preferredTerminalTabID: workspace.preferredTerminalTabID()
                    )
                    contentViewsByTabID[tab.id] = diffView

                case .pushPreview:
                    let previewView = ensurePushPreviewView(for: tab.id)
                    let previewState = pushPreviewStates[tab.id] ?? PushPreviewViewState()
                    let terminalTargets = workspace.terminalTabs().map {
                        DiffTerminalTarget(tabID: $0.id, title: $0.title)
                    }
                    previewView.update(
                        tabID: tab.id,
                        workspaceRootURL: workspace.rootURL,
                        state: previewState,
                        availableTerminals: terminalTargets,
                        preferredTerminalTabID: workspace.preferredTerminalTabID()
                    )
                    contentViewsByTabID[tab.id] = previewView

                case .terminal(let session):
                    let terminalView = ensureTerminalView(for: tab.id)
                    let envVars = terminalEnvProvider?(workspace, session) ?? [:]
                    let agentPreset = session.detectedAgentKind.flatMap { config.agentPreset(for: $0) }
                    terminalView.update(
                        session: session,
                        repositoryRoot: workspace.rootURL,
                        isActive: isTabActiveInGroup,
                        envVars: envVars,
                        showAgentStatus: config.enableAgentControl,
                        showPromptButton: showPromptButton,
                        agentPreset: agentPreset
                    )
                    contentViewsByTabID[tab.id] = terminalView

                case .pluginView(let pluginView):
                    let webViewTab = ensurePluginView(
                        for: tab.id,
                        pluginView: pluginView,
                        workspaceRoot: workspace.rootURL
                    )
                    webViewTab.update(workspaceRoot: workspace.rootURL)
                    contentViewsByTabID[tab.id] = webViewTab
                }
            }

            let showMoreActions = (group.id == topRightGroupID)
            groupController.update(
                group: group,
                workspaceRootURL: workspace.rootURL,
                isActiveGroup: group.id == workspace.activeGroupID,
                showActiveGroupBorder: totalGroups > 1,
                canCloseGroup: totalGroups > 1,
                needsTrafficLightsClearance: !appState.isSidebarVisible && group.id == topLeftGroupID,
                showMoreActions: showMoreActions,
                agentTouchedPaths: touchedSet,
                showAgentStatus: config.enableAgentControl,
                groupTabs: groupTabs,
                agents: agents,
                favoriteAgentID: favoriteAgentID,
                otherWorkspaces: otherWorkspaces,
                contentViewsByTabID: contentViewsByTabID
            )
        }

        let targetStructure = PaneStructure(workspace.mainPaneRoot)
        if renderedWorkspaceID != workspace.id || renderedPaneStructure != targetStructure {
            rebuildPaneHierarchy(for: workspace.mainPaneRoot)
            renderedWorkspaceID = workspace.id
            renderedPaneStructure = targetStructure
        }
    }

    func refreshProjectTrees(in workspace: WorkspaceContext) {
        for group in workspace.mainPaneRoot.allTabGroups {
            for tab in group.tabs {
                if case .projectTree = tab.kind {
                    projectTreeControllers[tab.id]?.refreshTree()
                }
            }
        }
    }

    func revealFile(at url: URL, inProjectTreeTab tabID: UUID) {
        projectTreeControllers[tabID]?.revealFile(at: url)
    }

    func applyConfig(_ config: PhasmConfig, to workspace: WorkspaceContext) {
        for group in workspace.mainPaneRoot.allTabGroups {
            for tab in group.tabs {
                if case .file = tab.kind {
                    editorControllers[tab.id]?.applyConfig(config)
                }
            }
        }
    }

    func reloadBuffer(for tabID: UUID, content: String?) {
        editorControllers[tabID]?.reloadContent(content)
    }

    func replaceBufferTextPreservingCursor(for tabID: UUID, text: String, markDirty: Bool) {
        editorControllers[tabID]?.replaceTextPreservingCursor(text, markDirty: markDirty)
    }

    func currentText(for tabID: UUID) -> String? {
        guard let editor = editorControllers[tabID], editor.isEditableTextDocument else { return nil }
        return editor.currentText()
    }

    func saveActiveDocument(in workspace: WorkspaceContext) {
        guard let activeTab = workspace.activeTab,
              case .file = activeTab.kind,
              let editor = editorControllers[activeTab.id],
              editor.isEditableTextDocument
        else { return }
        editor.saveDocument()
    }

    func focusEditor(for tabID: UUID) {
        editorControllers[tabID]?.focusEditor()
    }

    func activeEditorTabID(in workspace: WorkspaceContext) -> UUID? {
        if isViewLoaded, let responder = view.window?.firstResponder as? NSView {
            for (tabID, editor) in editorControllers where responder.isDescendant(of: editor.view) {
                if let tab = workspace.mainPaneRoot.tab(withID: tabID), case .file = tab.kind {
                    return tabID
                }
            }
        }
        guard let activeTab = workspace.activeTab, case .file = activeTab.kind else {
            return nil
        }
        return activeTab.id
    }

    func editorController(for tabID: UUID) -> EditorDocumentViewController? {
        editorControllers[tabID]
    }

    func canFormatActiveDocument(in workspace: WorkspaceContext) -> Bool {
        guard let tabID = activeEditorTabID(in: workspace) else { return false }
        return editorControllers[tabID]?.isEditableTextDocument == true
    }

    func canToggleMarkdownPreview(in workspace: WorkspaceContext) -> Bool {
        guard let tabID = activeEditorTabID(in: workspace) else { return false }
        return editorControllers[tabID]?.supportsDocumentPreview == true
    }

    func isMarkdownPreviewActive(in workspace: WorkspaceContext) -> Bool {
        guard let tabID = activeEditorTabID(in: workspace) else { return false }
        return editorControllers[tabID]?.isShowingMarkdownPreview == true
    }

    func toggleMarkdownPreview(in workspace: WorkspaceContext) {
        guard let tabID = activeEditorTabID(in: workspace) else { return }
        editorControllers[tabID]?.toggleMarkdownPreview()
    }

    func setGitGutterMarkers(_ markers: [Int: GitGutterLineKind], for tabID: UUID) {
        editorControllers[tabID]?.setGitGutterMarkers(markers)
    }

    func toggleLineComment(in workspace: WorkspaceContext) {
        guard let tabID = activeEditorTabID(in: workspace) else { return }
        editorControllers[tabID]?.toggleLineComment()
    }

    func moveLines(_ direction: LineMoveDirection, in workspace: WorkspaceContext) {
        guard let tabID = activeEditorTabID(in: workspace) else { return }
        editorControllers[tabID]?.moveLines(direction)
    }

    func isEditorFirstResponder(in workspace: WorkspaceContext) -> Bool {
        guard let tabID = activeEditorTabID(in: workspace) else { return false }
        return editorControllers[tabID]?.isEditorTextViewFirstResponder == true
    }

    func showFindBar(replace: Bool, in workspace: WorkspaceContext) {
        guard let tabID = activeEditorTabID(in: workspace) else { return }
        editorControllers[tabID]?.showFindBar(replace: replace)
    }

    func findNextMatch(in workspace: WorkspaceContext) {
        guard let tabID = activeEditorTabID(in: workspace) else { return }
        editorControllers[tabID]?.findNextMatch()
    }

    func findPreviousMatch(in workspace: WorkspaceContext) {
        guard let tabID = activeEditorTabID(in: workspace) else { return }
        editorControllers[tabID]?.findPreviousMatch()
    }

    func showGoToLineBar(in workspace: WorkspaceContext) {
        guard let tabID = activeEditorTabID(in: workspace) else { return }
        editorControllers[tabID]?.showGoToLineBar()
    }

    func addNextOccurrence(in workspace: WorkspaceContext) {
        guard let tabID = activeEditorTabID(in: workspace) else { return }
        editorControllers[tabID]?.addNextOccurrence()
    }

    func addCursorVertically(_ direction: LineMoveDirection, in workspace: WorkspaceContext) {
        guard let tabID = activeEditorTabID(in: workspace) else { return }
        editorControllers[tabID]?.addCursorVertically(direction)
    }

    func foldAtCursor(in workspace: WorkspaceContext) {
        guard let tabID = activeEditorTabID(in: workspace) else { return }
        editorControllers[tabID]?.foldAtCursor()
    }

    func unfoldAtCursor(in workspace: WorkspaceContext) {
        guard let tabID = activeEditorTabID(in: workspace) else { return }
        editorControllers[tabID]?.unfoldAtCursor()
    }

    func foldAll(in workspace: WorkspaceContext) {
        guard let tabID = activeEditorTabID(in: workspace) else { return }
        editorControllers[tabID]?.foldAll()
    }

    func unfoldAll(in workspace: WorkspaceContext) {
        guard let tabID = activeEditorTabID(in: workspace) else { return }
        editorControllers[tabID]?.unfoldAll()
    }

    func activeEditorSelectionReference(in workspace: WorkspaceContext) -> String? {
        if isViewLoaded, let responder = view.window?.firstResponder as? NSView {
            for (tabID, editor) in editorControllers where responder.isDescendant(of: editor.view) {
                if workspace.mainPaneRoot.tab(withID: tabID) != nil {
                    return editor.currentSelectionReference(workspaceRoot: workspace.rootURL)
                }
            }
        }
        guard let activeTab = workspace.activeTab, case .file = activeTab.kind else {
            return nil
        }
        return editorControllers[activeTab.id]?.currentSelectionReference(workspaceRoot: workspace.rootURL)
    }

    func editorSelectionReference(for tabID: UUID, in workspace: WorkspaceContext) -> String? {
        guard workspace.mainPaneRoot.tab(withID: tabID) != nil else { return nil }
        return editorControllers[tabID]?.currentSelectionReference(workspaceRoot: workspace.rootURL)
    }

    func activeEditorActionContext(in workspace: WorkspaceContext, socketPath: String?) -> PluginActionContextData? {
        if isViewLoaded, let responder = view.window?.firstResponder as? NSView {
            for (tabID, editor) in editorControllers where responder.isDescendant(of: editor.view) {
                if workspace.mainPaneRoot.tab(withID: tabID) != nil {
                    return editor.currentActionContext(workspaceRoot: workspace.rootURL, socketPath: socketPath)
                }
            }
        }
        guard let activeTab = workspace.activeTab, case .file = activeTab.kind else {
            return nil
        }
        return editorControllers[activeTab.id]?.currentActionContext(
            workspaceRoot: workspace.rootURL,
            socketPath: socketPath
        )
    }

    func editorActionContext(for tabID: UUID, in workspace: WorkspaceContext, socketPath: String?) -> PluginActionContextData? {
        guard workspace.mainPaneRoot.tab(withID: tabID) != nil else { return nil }
        return editorControllers[tabID]?.currentActionContext(
            workspaceRoot: workspace.rootURL,
            socketPath: socketPath
        )
    }

    func canSendEditorSelection(in workspace: WorkspaceContext) -> Bool {
        activeEditorSelectionReference(in: workspace) != nil
    }

    @discardableResult
    func pasteText(_ text: String, intoTerminalTab tabID: UUID) -> Bool {
        terminalViews[tabID]?.pasteText(text) ?? false
    }

    private static func isDiffKind(_ kind: MainTabKind) -> Bool {
        switch kind {
        case .diff, .compareFiles, .commitDiff, .turnDiff, .pushPreview:
            return true
        case .file, .projectTree, .terminal, .pluginView:
            return false
        }
    }

    func isShowingDiff(in workspace: WorkspaceContext) -> Bool {
        guard let activeTab = workspace.activeTab else { return false }
        return Self.isDiffKind(activeTab.kind)
    }

    func selectNextDiffHunk(in workspace: WorkspaceContext) {
        guard let activeTab = workspace.activeTab, Self.isDiffKind(activeTab.kind) else { return }
        if case .pushPreview = activeTab.kind {
            pushPreviewViews[activeTab.id]?.selectNextHunk()
        } else {
            diffViews[activeTab.id]?.selectNextHunk()
        }
    }

    func selectPreviousDiffHunk(in workspace: WorkspaceContext) {
        guard let activeTab = workspace.activeTab, Self.isDiffKind(activeTab.kind) else { return }
        if case .pushPreview = activeTab.kind {
            pushPreviewViews[activeTab.id]?.selectPreviousHunk()
        } else {
            diffViews[activeTab.id]?.selectPreviousHunk()
        }
    }

    func activeTerminalTabAndLeaf(in workspace: WorkspaceContext) -> (tabID: UUID, leafID: UUID)? {
        if let responder = view.window?.firstResponder as? NSView {
            for (tabID, terminalView) in terminalViews where responder.isDescendant(of: terminalView) {
                if workspace.mainPaneRoot.tab(withID: tabID) != nil,
                   let leafID = terminalView.activeLeafID {
                    return (tabID, leafID)
                }
            }
        }
        guard let activeTab = workspace.activeTab,
              case .terminal(let session) = activeTab.kind
        else {
            return nil
        }
        let leafID = terminalViews[activeTab.id]?.activeLeafID ?? session.splitRoot.leafSessionIDs.first ?? session.id
        return (activeTab.id, leafID)
    }

    func workingDirectory(forTab tabID: UUID, leafID: UUID) -> URL? {
        terminalViews[tabID]?.workingDirectory(forLeaf: leafID)
    }

    func setInitialWorkingDirectory(_ url: URL, forTab tabID: UUID, leafID: UUID) {
        ensureTerminalView(for: tabID).setInitialWorkingDirectory(url, forLeaf: leafID)
    }

    func requestTerminalFocus(tabID: UUID, leafID: UUID) {
        ensureTerminalView(for: tabID).requestFocus(leafID: leafID)
    }

    func activeLeafID(forTerminalTab tabID: UUID) -> UUID? {
        terminalViews[tabID]?.activeLeafID
    }

    func focusActiveTerminal(in workspace: WorkspaceContext) {
        guard let pair = activeTerminalTabAndLeaf(in: workspace) else { return }
        requestTerminalFocus(tabID: pair.tabID, leafID: pair.leafID)
    }

    private static func topRightGroupID(in node: MainPaneNode) -> UUID {
        switch node {
        case .tabs(let group):
            return group.id
        case .split(let axis, _, let first, let second):
            switch axis {
            case .vertical:
                return topRightGroupID(in: second)
            case .horizontal:
                return topRightGroupID(in: first)
            }
        }
    }

    func clearActiveTerminal(in workspace: WorkspaceContext) {
        guard let pair = activeTerminalTabAndLeaf(in: workspace) else { return }
        terminalViews[pair.tabID]?.clearActiveTerminal()
    }

    func canTogglePromptEditor(in workspace: WorkspaceContext, showAgentStatus: Bool) -> Bool {
        guard let pair = activeTerminalTabAndLeaf(in: workspace),
              let tab = workspace.mainPaneRoot.tab(withID: pair.tabID),
              case .terminal(let session) = tab.kind,
              session.isAgentSession(showAgentStatus: showAgentStatus),
              let terminalView = terminalViews[pair.tabID]
        else {
            return false
        }
        return terminalView.canTogglePromptEditor
    }

    func togglePromptEditor(in workspace: WorkspaceContext, showAgentStatus: Bool) {
        guard let pair = activeTerminalTabAndLeaf(in: workspace),
              let tab = workspace.mainPaneRoot.tab(withID: pair.tabID),
              case .terminal(let session) = tab.kind,
              session.isAgentSession(showAgentStatus: showAgentStatus),
              let terminalView = terminalViews[pair.tabID],
              terminalView.canTogglePromptEditor
        else {
            return
        }
        terminalView.togglePromptEditor()
    }

    private func rebuildPaneHierarchy(for rootNode: MainPaneNode) {
        currentRootView?.removeFromSuperview()

        let built = buildPaneView(from: rootNode)
        built.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(built)
        NSLayoutConstraint.activate([
            built.topAnchor.constraint(equalTo: view.topAnchor),
            built.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            built.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            built.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        currentRootView = built
    }

    private func buildPaneView(from node: MainPaneNode) -> NSView {
        switch node {
        case .tabs(let group):
            let controller = ensureGroupController(for: group.id)
            return controller.view

        case .split(let axis, let ratio, let first, let second):
            let splitView = MainPaneSplitView(axis: axis, initialRatio: ratio)
            splitView.addArrangedSubview(buildPaneView(from: first))
            splitView.addArrangedSubview(buildPaneView(from: second))
            return splitView
        }
    }

    private func ensureGroupController(for groupID: UUID) -> MainTabGroupViewController {
        if let existing = groupControllers[groupID] {
            return existing
        }
        let controller = MainTabGroupViewController(groupID: groupID)
        controller.onActivateGroup = { [weak self] id in
            self?.onActivateGroup?(id)
        }
        controller.onSelectTab = { [weak self] gID, tID in
            self?.onSelectTab?(gID, tID)
        }
        controller.onCloseTab = { [weak self] gID, tID in
            self?.onCloseTab?(gID, tID)
        }
        controller.onCloseOtherTabs = { [weak self] gID, tID in
            self?.onCloseOtherTabs?(gID, tID)
        }
        controller.onCloseAllTabs = { [weak self] gID in
            self?.onCloseAllTabs?(gID)
        }
        controller.onCloseUnmodifiedTabs = { [weak self] gID in
            self?.onCloseUnmodifiedTabs?(gID)
        }
        controller.onMoveTab = { [weak self] tabID, sourceGroupID, targetGroupID, targetIndex in
            self?.onMoveTab?(tabID, sourceGroupID, targetGroupID, targetIndex)
        }
        controller.onSplitGroup = { [weak self] gID, axis in
            self?.onSplitGroup?(gID, axis)
        }
        controller.onCloseGroup = { [weak self] gID in
            self?.onCloseGroup?(gID)
        }
        controller.onSplitAndMoveTab = { [weak self] gID, tID, axis in
            self?.onSplitAndMoveTab?(gID, tID, axis)
        }
        controller.onOpenTabInWorkspace = { [weak self] tabID, targetWorkspaceID in
            self?.onOpenTabInWorkspace?(tabID, targetWorkspaceID)
        }
        controller.onNewFile = { [weak self] in
            self?.onNewFile?()
        }
        controller.onNewScratchFile = { [weak self] in
            self?.onNewScratchFile?()
        }
        controller.onNewTerminal = { [weak self] in
            self?.onNewTerminal?()
        }
        controller.onMoreActionsClicked = { [weak self] anchorView in
            self?.showMoreActionsMenu(anchoredTo: anchorView)
        }
        controller.onLaunchAgent = { [weak self] preset in
            self?.onLaunchAgent?(preset)
        }
        controller.onOpenFolder = { [weak self] in
            self?.onOpenWorkspaceFolder?()
        }
        controller.onQuickOpen = { [weak self] in
            self?.onQuickOpen?()
        }
        controller.onShowFileHistory = { [weak self] url in
            self?.onShowFileHistory?(url)
        }
        controller.onToggleSidebar = { [weak self] in
            self?.onToggleSidebar?()
        }
        addChild(controller)
        groupControllers[groupID] = controller
        return controller
    }

    private func ensureProjectTreeController(for tabID: UUID) -> ProjectTreeViewController {
        if let existing = projectTreeControllers[tabID] {
            return existing
        }
        let controller = ProjectTreeViewController()
        controller.onOpenFile = { [weak self] url in
            self?.onOpenFile?(url)
        }
        controller.onCompareFiles = { [weak self] leftURL, rightURL in
            self?.onCompareFiles?(leftURL, rightURL)
        }
        controller.onOpenInTerminal = { [weak self] url in
            self?.onOpenInTerminal?(url)
        }
        controller.onWillMutatePaths = { [weak self] urls in
            self?.onWillMutateFileTreePaths?(urls)
        }
        controller.onDidRenameItem = { [weak self] oldURL, newURL in
            self?.onDidRenameFileTreeItem?(oldURL, newURL)
        }
        controller.onDidDeleteItems = { [weak self] urls in
            self?.onDidDeleteFileTreeItems?(urls)
        }
        controller.openTerminalTargetsProvider = { [weak self] in
            self?.terminalTargetsProvider?(tabID) ?? []
        }
        controller.onSendURLsToTerminal = { [weak self] urls, targetTerminalTabID in
            self?.onSendFileTreeURLsToTerminal?(tabID, urls, targetTerminalTabID)
        }
        controller.pluginActionsProvider = { [weak self] targetURL in
            self?.fileTreePluginActionsProvider?(targetURL) ?? []
        }
        controller.onRunPluginAction = { [weak self] action, targetURL in
            self?.onRunFileTreePluginAction?(action, targetURL)
        }
        addChild(controller)
        projectTreeControllers[tabID] = controller
        return controller
    }

    private func ensureEditorController(for tab: MainTabItem, config: PhasmConfig) -> EditorDocumentViewController {
        if let existing = editorControllers[tab.id] {
            return existing
        }
        let controller = EditorDocumentViewController(tabID: tab.id, fileURL: tab.fileURL)
        controller.applyConfig(config)
        controller.onMarkDirty = { [weak self] isDirty in
            self?.onMarkDirty?(tab.id, isDirty)
        }
        controller.onSave = { [weak self] content in
            self?.onSaveTab?(tab.id, content)
        }
        controller.onReloadExternalChange = { [weak self] in
            self?.onReloadExternalChange?(tab.id)
        }
        controller.onKeepLocalChanges = { [weak self] in
            self?.onKeepLocalChanges?(tab.id)
        }
        controller.openTerminalTargetsProvider = { [weak self] in
            self?.terminalTargetsProvider?(tab.id) ?? []
        }
        controller.onSendSelectionToTerminal = { [weak self] targetTerminalTabID in
            self?.onSendEditorSelectionToTerminal?(tab.id, targetTerminalTabID)
        }
        controller.onRevealInProjectTree = { [weak self] fileURL in
            self?.onRevealFileInProjectTree?(tab.id, fileURL)
        }
        controller.onOpenInBrowser = { [weak self] fileURL in
            self?.onOpenFileInBrowser?(tab.id, fileURL)
        }
        controller.pluginActionsProvider = { [weak self] fileURL in
            self?.editorPluginActionsProvider?(tab.id, fileURL) ?? []
        }
        controller.onRunPluginAction = { [weak self] action in
            self?.onRunEditorPluginAction?(tab.id, action)
        }
        addChild(controller)
        editorControllers[tab.id] = controller
        onEditorTabCreated?(tab.id)
        return controller
    }

    private func ensureDiffView(for tabID: UUID) -> DiffContentView {
        if let existing = diffViews[tabID] {
            return existing
        }
        let diffView = DiffContentView()
        diffView.onStageHunk = { [weak self] diff, index in
            self?.onStageHunk?(diff, index)
        }
        diffView.onUnstageHunk = { [weak self] diff, index in
            self?.onUnstageHunk?(diff, index)
        }
        diffView.onRevertHunk = { [weak self] diff, index in
            self?.onRevertHunk?(diff, index)
        }
        diffView.onOpenFileAtLine = { [weak self] url, line in
            self?.onOpenFileAtLine?(url, line)
        }
        diffView.onSelectPreviousFile = { [weak self] in
            self?.onNavigateDiffFile?(tabID, -1)
        }
        diffView.onSelectNextFile = { [weak self] in
            self?.onNavigateDiffFile?(tabID, 1)
        }
        diffView.onSwapCompareFiles = { [weak self] in
            self?.onSwapCompareFiles?(tabID)
        }
        diffView.onAddReviewComment = { [weak self] comment in
            self?.onAddReviewComment?(comment)
        }
        diffView.onUpdateReviewComment = { [weak self] id, body in
            self?.onUpdateReviewComment?(id, body)
        }
        diffView.onDeleteReviewComment = { [weak self] id in
            self?.onDeleteReviewComment?(id)
        }
        diffView.onClearReviewComments = { [weak self] in
            self?.onClearReviewComments?()
        }
        diffView.onSendReviewToTerminal = { [weak self] targetTabID in
            self?.onSendReviewToTerminal?(targetTabID)
        }
        diffView.onSendReferenceToTerminal = { [weak self] reference, targetTabID in
            self?.onSendReferenceToTerminal?(reference, targetTabID)
        }
        diffView.onSendCommitToAgent = { [weak self] commitContext, fileURL, line in
            self?.onSendCommitToAgent?(commitContext, fileURL, line)
        }
        diffViews[tabID] = diffView
        return diffView
    }

    private func ensurePushPreviewView(for tabID: UUID) -> PushPreviewContentView {
        if let existing = pushPreviewViews[tabID] {
            return existing
        }
        let previewView = PushPreviewContentView()
        previewView.onRefresh = { [weak self] in
            self?.onPushPreviewRefresh?(tabID)
        }
        previewView.onPush = { [weak self] in
            self?.onPushPreviewPush?(tabID)
        }
        previewView.onForcePush = { [weak self] in
            self?.onPushPreviewForcePush?(tabID)
        }
        previewView.onSelectScope = { [weak self] selection in
            self?.onPushPreviewSelectScope?(tabID, selection)
        }
        previewView.onSelectFile = { [weak self] path in
            self?.onPushPreviewSelectFile?(tabID, path)
        }
        previewView.onOpenFileAtLine = { [weak self] url, line in
            self?.onOpenFileAtLine?(url, line)
        }
        previewView.onSendReferenceToTerminal = { [weak self] reference, targetTabID in
            self?.onSendReferenceToTerminal?(reference, targetTabID)
        }
        pushPreviewViews[tabID] = previewView
        return previewView
    }

    private func ensureTerminalView(for tabID: UUID) -> TerminalTabContentView {
        if let existing = terminalViews[tabID] {
            return existing
        }
        let terminalView = TerminalTabContentView(tabID: tabID)
        terminalView.onTitleChanged = { [weak self] tID, title in
            self?.onTerminalTitleChanged?(tID, title)
        }
        terminalView.onDirectoryChanged = { [weak self] tID, url in
            self?.onTerminalDirectoryChanged?(tID, url)
        }
        terminalView.onBell = { [weak self] tID in
            self?.onTerminalBell?(tID)
        }
        terminalView.onCommandFinished = { [weak self] tID, exitCode, durationNanos in
            self?.onTerminalCommandFinished?(tID, exitCode, durationNanos)
        }
        terminalView.onProgressChanged = { [weak self] tID, activity in
            self?.onTerminalProgressChanged?(tID, activity)
        }
        terminalView.onProgramStatusReported = { [weak self] tID, report in
            self?.onTerminalProgramStatusReported?(tID, report)
        }
        terminalView.onLeafFocused = { [weak self] tID, leafID in
            self?.onTerminalLeafFocused?(tID, leafID)
        }
        terminalView.onCloseLeaf = { [weak self] tID, leafID, processAlive in
            self?.onTerminalCloseLeaf?(tID, leafID, processAlive)
        }
        terminalView.onOpenFileLink = { [weak self] url, line, column in
            self?.onTerminalOpenFileLink?(url, line, column)
        }
        terminalView.onResumeSession = { [weak self] session in
            self?.onTerminalResumeSession?(session)
        }
        terminalViews[tabID] = terminalView
        return terminalView
    }

    private func ensurePluginView(
        for tabID: UUID,
        pluginView: PluginView,
        workspaceRoot: URL?
    ) -> PluginWebViewTabView {
        if let existing = pluginViews[tabID] {
            return existing
        }
        let view = PluginWebViewTabView(
            tabID: tabID,
            pluginView: pluginView,
            workspaceRoot: workspaceRoot
        )
        view.onOpenFile = { [weak self] url, line, column in
            self?.onPluginOpenFile?(url, line, column)
        }
        view.onPasteToTerminal = { [weak self] text, sendEnter in
            self?.onPluginPasteToTerminal?(text, sendEnter) ?? false
        }
        pluginViews[tabID] = view
        return view
    }

    @objc private func emptySidebarToggleTapped() {
        onToggleSidebar?()
    }

    @objc private func emptyMoreActionsTapped() {
        showMoreActionsMenu(anchoredTo: emptyMoreActionsButton)
    }

    private func showMoreActionsMenu(anchoredTo anchorView: NSView) {
        let state = moreActionsStateProvider?() ?? MainHeaderMoreActionsState(
            pinImportantNotifications: true,
            hasNotifications: false,
            hasAttentionTerminal: false,
            canNavigateBack: false,
            canNavigateForward: false
        )

        let menu = NSMenu()
        menu.autoenablesItems = false

        let notificationsItem = NSMenuItem(
            title: "Pin Important Notifications",
            action: #selector(moreActionsToggleNotificationsTapped),
            keyEquivalent: ""
        )
        notificationsItem.target = self
        notificationsItem.state = state.pinImportantNotifications ? .on : .off
        menu.addItem(notificationsItem)

        let clearNotificationsItem = NSMenuItem(
            title: "Clear All Notifications",
            action: #selector(moreActionsClearNotificationsTapped),
            keyEquivalent: ""
        )
        clearNotificationsItem.target = self
        clearNotificationsItem.isEnabled = state.hasNotifications
        menu.addItem(clearNotificationsItem)

        menu.addItem(.separator())

        let commandPaletteItem = NSMenuItem(
            title: "Command Palette…",
            action: #selector(moreActionsCommandPaletteTapped),
            keyEquivalent: "p"
        )
        commandPaletteItem.keyEquivalentModifierMask = [.command, .shift]
        commandPaletteItem.target = self
        menu.addItem(commandPaletteItem)

        let searchEverywhereItem = NSMenuItem(
            title: "Search Everywhere…  (⇧⇧)",
            action: #selector(moreActionsSearchEverywhereTapped),
            keyEquivalent: ""
        )
        searchEverywhereItem.target = self
        menu.addItem(searchEverywhereItem)

        menu.addItem(.separator())

        let nextAttentionItem = NSMenuItem(
            title: "Next Attention Terminal",
            action: #selector(moreActionsNextAttentionTapped),
            keyEquivalent: "j"
        )
        nextAttentionItem.keyEquivalentModifierMask = [.command]
        nextAttentionItem.target = self
        nextAttentionItem.isEnabled = state.hasAttentionTerminal
        menu.addItem(nextAttentionItem)

        let navigateBackItem = NSMenuItem(
            title: "Navigate Back",
            action: #selector(moreActionsNavigateBackTapped),
            keyEquivalent: "["
        )
        navigateBackItem.keyEquivalentModifierMask = [.command]
        navigateBackItem.target = self
        navigateBackItem.isEnabled = state.canNavigateBack
        menu.addItem(navigateBackItem)

        let navigateForwardItem = NSMenuItem(
            title: "Navigate Forward",
            action: #selector(moreActionsNavigateForwardTapped),
            keyEquivalent: "]"
        )
        navigateForwardItem.keyEquivalentModifierMask = [.command]
        navigateForwardItem.target = self
        navigateForwardItem.isEnabled = state.canNavigateForward
        menu.addItem(navigateForwardItem)

        menu.addItem(.separator())

        let groupTabsItem = NSMenuItem(
            title: "Group Tabs",
            action: #selector(moreActionsToggleGroupTabsTapped),
            keyEquivalent: ""
        )
        groupTabsItem.target = self
        groupTabsItem.state = state.groupTabs ? .on : .off
        menu.addItem(groupTabsItem)

        let sortTabsItem = NSMenuItem(
            title: "Sort Tabs",
            action: #selector(moreActionsSortTabsTapped),
            keyEquivalent: ""
        )
        sortTabsItem.target = self
        menu.addItem(sortTabsItem)

        let anchor = NSPoint(x: 0, y: anchorView.bounds.height + 4)
        menu.popUp(positioning: nil, at: anchor, in: anchorView)
    }

    @objc private func moreActionsToggleGroupTabsTapped() {
        onToggleGroupTabs?()
    }

    @objc private func moreActionsSortTabsTapped() {
        onSortTabs?()
    }

    @objc private func moreActionsToggleNotificationsTapped() {
        onTogglePinImportantNotifications?()
    }

    @objc private func moreActionsClearNotificationsTapped() {
        onClearAllNotifications?()
    }

    @objc private func moreActionsCommandPaletteTapped() {
        onShowCommandPalette?()
    }

    @objc private func moreActionsSearchEverywhereTapped() {
        onShowSearchEverywhere?()
    }

    @objc private func moreActionsNextAttentionTapped() {
        onJumpToNextAttentionTerminal?()
    }

    @objc private func moreActionsNavigateBackTapped() {
        onNavigateBack?()
    }

    @objc private func moreActionsNavigateForwardTapped() {
        onNavigateForward?()
    }
}

extension NSPasteboard.PasteboardType {
    fileprivate static let phasmMainTabDrag = NSPasteboard.PasteboardType("com.phasm.mainTabDrag")
}

private struct MainTabDragPayload: Codable {
    let tabID: UUID
    let sourceGroupID: UUID
    let categoryRawValue: Int?
}

@MainActor
final class MainTabGroupViewController: NSViewController {
    var onActivateGroup: ((UUID) -> Void)?
    var onSelectTab: ((UUID, UUID) -> Void)?
    var onCloseTab: ((UUID, UUID) -> Void)?
    var onCloseOtherTabs: ((UUID, UUID) -> Void)?
    var onCloseAllTabs: ((UUID) -> Void)?
    var onCloseUnmodifiedTabs: ((UUID) -> Void)?
    var onMoveTab: ((UUID, UUID, UUID, Int?) -> Void)?
    var onSplitGroup: ((UUID, TerminalSplitAxis) -> Void)?
    var onCloseGroup: ((UUID) -> Void)?
    var onSplitAndMoveTab: ((UUID, UUID, TerminalSplitAxis) -> Void)?
    var onOpenTabInWorkspace: ((UUID, UUID) -> Void)?
    var onShowFileHistory: ((URL) -> Void)?
    var onNewFile: (() -> Void)?
    var onNewScratchFile: (() -> Void)?
    var onNewTerminal: (() -> Void)?
    var onLaunchAgent: ((AgentPreset) -> Void)?
    var onOpenFolder: (() -> Void)?
    var onQuickOpen: (() -> Void)?
    var onToggleSidebar: (() -> Void)?
    var onMoreActionsClicked: ((NSView) -> Void)?

    let groupID: UUID

    private let headerBar = TabHeaderDropView()
    private let sidebarToggleButton = PhasmHoverButton(
        symbolName: "sidebar.left",
        lucideName: "panel-left",
        iconSize: 14,
        pointSize: 13,
        weight: .regular,
        cornerRadius: PhasmRadius.s,
        toolTip: "Toggle Sidebar (Cmd+Shift+F12)"
    )
    private let tabsScrollView = TabBarScrollView()
    private let tabsDocView = NSView()
    private let tabsStack = NSStackView()
    private let dropIndicatorView = NSView()
    private let addTabButton = PhasmHoverButton(
        symbolName: "plus",
        lucideName: "plus",
        iconSize: 13.5,
        pointSize: 12.5,
        weight: .regular,
        cornerRadius: PhasmRadius.s,
        toolTip: "New Tab..."
    )
    private let splitRightButton = PhasmHoverButton(
        symbolName: "rectangle.split.2x1",
        lucideName: "columns-2",
        iconSize: 14,
        pointSize: 12.5,
        weight: .regular,
        cornerRadius: PhasmRadius.s,
        toolTip: "Split Right (Cmd+\\)"
    )
    private let splitDownButton = PhasmHoverButton(
        symbolName: "rectangle.split.1x2",
        lucideName: "rows-2",
        iconSize: 14,
        pointSize: 12.5,
        weight: .regular,
        cornerRadius: PhasmRadius.s,
        toolTip: "Split Down (Cmd+Shift+\\)"
    )
    private let moreActionsButton = PhasmHoverButton(
        symbolName: "ellipsis",
        lucideName: "ellipsis-vertical",
        iconSize: 14,
        pointSize: 13,
        weight: .medium,
        cornerRadius: PhasmRadius.s,
        toolTip: "More Actions"
    )
    private let closePaneButton = PhasmHoverButton(
        symbolName: "xmark",
        lucideName: "x",
        iconSize: 13,
        pointSize: 12,
        weight: .regular,
        cornerRadius: PhasmRadius.s,
        toolTip: "Close Split (Cmd+W)"
    )
    private let headerSeparator = PhasmHairlineView(orientation: .horizontal)
    private let contentContainer = NSView()
    private let emptyStateView = MainEmptyStateView()

    private var tabsLeadingExpandedConstraint: NSLayoutConstraint?
    private var tabsLeadingCollapsedConstraint: NSLayoutConstraint?
    private var tabsScrollPreferredWidthConstraint: NSLayoutConstraint?
    private var splitDownTrailingToHeaderConstraint: NSLayoutConstraint?
    private var splitDownTrailingToClosePaneConstraint: NSLayoutConstraint?
    private var splitDownTrailingToMoreActionsConstraint: NSLayoutConstraint?
    private var moreActionsTrailingToHeaderConstraint: NSLayoutConstraint?
    private var moreActionsTrailingToClosePaneConstraint: NSLayoutConstraint?

    private var hostedTabViews: [UUID: NSView] = [:]
    private var pillViewsByTabID: [UUID: MainTabPillView] = [:]
    private var separatorViews: [NSView] = []
    private var renderedPillStates: [TabPillState] = []
    private var renderedGroupTabs = false
    private var renderedCategories: [MainTabCategory] = []
    private var currentTabs: [MainTabItem] = []
    private var groupTabsEnabled = false
    private var currentShowAgentStatus = false
    private var workspaceRootURL: URL?
    private var resolvedFilePathCache: [URL: String] = [:]
    private var agents: [AgentPreset] = PhasmConfig.defaultAgents
    private var favoriteAgentID: String?
    private var otherWorkspaces: [(id: UUID, name: String)] = []
    private var isActiveGroupState = false
    private var showActiveGroupBorderState = false
    private var lastActiveTabID: UUID?

    private struct OpenTabInWorkspacePayload {
        let tabID: UUID
        let targetWorkspaceID: UUID
    }

    private struct TabPillState: Equatable {
        enum KindTag: Equatable {
            case projectTree
            case file(URL?)
            case diff(staged: Bool)
            case compareFiles
            case commitDiff
            case turnDiff
            case pushPreview
            case terminal(activity: TerminalActivityState, agentKind: AgentResumeKind?)
            case pluginView(icon: String?)
        }

        let tabID: UUID
        let title: String
        let isDirty: Bool
        let isActive: Bool
        let isAgentEdited: Bool
        let agentStatus: AgentSessionStatus?
        let toolTip: String?
        let kind: KindTag
    }

    init(groupID: UUID) {
        self.groupID = groupID
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let root = GroupContainerView()
        root.onMouseDown = { [weak self] in
            guard let self else { return }
            self.onActivateGroup?(self.groupID)
        }
        root.onAppearanceChanged = { [weak self] in
            self?.applyGroupAppearance()
        }
        root.wantsLayer = true
        view = root

        setupHeaderBar()

        contentContainer.translatesAutoresizingMaskIntoConstraints = false

        emptyStateView.onOpenFolder = { [weak self] in self?.onOpenFolder?() }
        emptyStateView.onNewTerminal = { [weak self] in self?.onNewTerminal?() }
        emptyStateView.onQuickOpen = { [weak self] in self?.onQuickOpen?() }

        view.addSubview(headerBar)
        view.addSubview(headerSeparator)
        view.addSubview(contentContainer)
        contentContainer.addSubview(emptyStateView)

        NSLayoutConstraint.activate([
            headerBar.topAnchor.constraint(equalTo: view.topAnchor),
            headerBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            headerBar.heightAnchor.constraint(equalToConstant: PhasmDesign.titlebarHeight),

            headerSeparator.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            headerSeparator.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerSeparator.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            contentContainer.topAnchor.constraint(equalTo: headerSeparator.bottomAnchor),
            contentContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            emptyStateView.centerXAnchor.constraint(equalTo: contentContainer.centerXAnchor),
            emptyStateView.centerYAnchor.constraint(equalTo: contentContainer.centerYAnchor),
        ])

        applyGroupAppearance()
    }

    func update(
        group: MainTabGroup,
        workspaceRootURL: URL?,
        isActiveGroup: Bool,
        showActiveGroupBorder: Bool,
        canCloseGroup: Bool,
        needsTrafficLightsClearance: Bool,
        showMoreActions: Bool,
        agentTouchedPaths: Set<String>,
        showAgentStatus: Bool,
        groupTabs: Bool = false,
        agents: [AgentPreset],
        favoriteAgentID: String? = nil,
        otherWorkspaces: [(id: UUID, name: String)],
        contentViewsByTabID: [UUID: NSView]
    ) {
        loadViewIfNeeded()

        self.currentTabs = group.tabs
        self.groupTabsEnabled = groupTabs
        self.currentShowAgentStatus = showAgentStatus
        self.workspaceRootURL = workspaceRootURL
        self.favoriteAgentID = favoriteAgentID
        self.agents = PhasmConfig.orderedAgents(
            agents.isEmpty ? PhasmConfig.defaultAgents : agents,
            favoriteID: favoriteAgentID
        )
        self.otherWorkspaces = otherWorkspaces
        isActiveGroupState = isActiveGroup
        showActiveGroupBorderState = showActiveGroupBorder
        applyGroupAppearance()

        sidebarToggleButton.isHidden = !needsTrafficLightsClearance
        tabsLeadingExpandedConstraint?.isActive = !needsTrafficLightsClearance
        tabsLeadingCollapsedConstraint?.isActive = needsTrafficLightsClearance

        moreActionsButton.isHidden = !showMoreActions

        let showClosePane = canCloseGroup && group.tabs.isEmpty
        closePaneButton.isHidden = !showClosePane

        splitDownTrailingToHeaderConstraint?.isActive = false
        splitDownTrailingToClosePaneConstraint?.isActive = false
        splitDownTrailingToMoreActionsConstraint?.isActive = false
        moreActionsTrailingToHeaderConstraint?.isActive = false
        moreActionsTrailingToClosePaneConstraint?.isActive = false

        if showClosePane {
            moreActionsTrailingToClosePaneConstraint?.isActive = true
        } else {
            moreActionsTrailingToHeaderConstraint?.isActive = true
        }

        if showMoreActions {
            splitDownTrailingToMoreActionsConstraint?.isActive = true
        } else if showClosePane {
            splitDownTrailingToClosePaneConstraint?.isActive = true
        } else {
            splitDownTrailingToHeaderConstraint?.isActive = true
        }

        rebuildTabs(
            tabs: group.tabs,
            activeTabID: group.activeTabID,
            agentTouchedPaths: agentTouchedPaths,
            showAgentStatus: showAgentStatus,
            groupTabs: groupTabs
        )

        let validTabIDs = Set(group.tabs.map(\.id))
        for (tabID, hosted) in hostedTabViews where !validTabIDs.contains(tabID) {
            hosted.removeFromSuperview()
            hostedTabViews.removeValue(forKey: tabID)
        }

        for tab in group.tabs {
            guard let targetView = contentViewsByTabID[tab.id] else { continue }
            if targetView.superview !== contentContainer {
                targetView.removeFromSuperview()
                targetView.translatesAutoresizingMaskIntoConstraints = false
                contentContainer.addSubview(targetView)
                NSLayoutConstraint.activate([
                    targetView.topAnchor.constraint(equalTo: contentContainer.topAnchor),
                    targetView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
                    targetView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
                    targetView.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
                ])
            }
            hostedTabViews[tab.id] = targetView
            targetView.isHidden = (tab.id != group.activeTabID)
        }

        emptyStateView.isHidden = group.activeTab != nil
    }

    private func applyGroupAppearance() {
        view.layer?.backgroundColor = PhasmColors.mainBackground.resolvedCGColor(in: view)
        headerBar.layer?.backgroundColor = PhasmColors.mainBackground.resolvedCGColor(in: headerBar)

        if showActiveGroupBorderState {
            view.layer?.borderWidth = 1
            let border = isActiveGroupState ? PhasmColors.focusBorder : PhasmColors.hairline
            view.layer?.borderColor = border.resolvedCGColor(in: view)
        } else {
            view.layer?.borderWidth = 0
            view.layer?.borderColor = nil
        }
    }

    private func setupHeaderBar() {
        headerBar.wantsLayer = true
        headerBar.translatesAutoresizingMaskIntoConstraints = false
        headerBar.onSingleClick = { [weak self] in
            guard let self else { return }
            self.onActivateGroup?(self.groupID)
        }
        headerBar.registerForDraggedTypes([.phasmMainTabDrag])
        headerBar.onDraggingEntered = { [weak self] info in
            self?.handleTabDragUpdated(info) ?? []
        }
        headerBar.onDraggingUpdated = { [weak self] info in
            self?.handleTabDragUpdated(info) ?? []
        }
        headerBar.onDraggingExited = { [weak self] in
            self?.hideDropIndicator()
        }
        headerBar.onDraggingEnded = { [weak self] in
            self?.hideDropIndicator()
        }
        headerBar.onPerformDragOperation = { [weak self] info in
            self?.handleTabDragPerform(info) ?? false
        }

        tabsScrollView.drawsBackground = false
        tabsScrollView.automaticallyAdjustsContentInsets = false
        tabsScrollView.contentInsets = NSEdgeInsets()
        tabsScrollView.hasHorizontalScroller = false
        tabsScrollView.hasVerticalScroller = false
        tabsScrollView.horizontalScrollElasticity = .allowed
        tabsScrollView.verticalScrollElasticity = .none
        tabsScrollView.translatesAutoresizingMaskIntoConstraints = false
        tabsScrollView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tabsScrollView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        tabsScrollView.contentView.postsBoundsChangedNotifications = true
        tabsScrollView.onScroll = { [weak self] in
            self?.refreshTabPillHoverStates()
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(tabBarClipViewBoundsDidChange(_:)),
            name: NSView.boundsDidChangeNotification,
            object: tabsScrollView.contentView
        )

        tabsStack.orientation = .horizontal
        tabsStack.alignment = .centerY
        tabsStack.spacing = PhasmSpacing.xs
        tabsStack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        tabsStack.translatesAutoresizingMaskIntoConstraints = false

        tabsDocView.translatesAutoresizingMaskIntoConstraints = false
        tabsDocView.addSubview(tabsStack)
        tabsScrollView.documentView = tabsDocView

        dropIndicatorView.wantsLayer = true
        dropIndicatorView.layer?.cornerRadius = 1
        dropIndicatorView.isHidden = true

        sidebarToggleButton.target = self
        sidebarToggleButton.action = #selector(sidebarToggleTapped)
        sidebarToggleButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        sidebarToggleButton.isHidden = true

        addTabButton.target = self
        addTabButton.action = #selector(addTabButtonTapped)
        addTabButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        splitRightButton.target = self
        splitRightButton.action = #selector(splitRightTapped)
        splitRightButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        splitDownButton.target = self
        splitDownButton.action = #selector(splitDownTapped)
        splitDownButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        moreActionsButton.target = self
        moreActionsButton.action = #selector(moreActionsTapped)
        moreActionsButton.setContentHuggingPriority(.required, for: .horizontal)
        moreActionsButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        moreActionsButton.isHidden = true

        closePaneButton.target = self
        closePaneButton.action = #selector(closePaneTapped)
        closePaneButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        closePaneButton.isHidden = true

        headerBar.addSubview(sidebarToggleButton)
        headerBar.addSubview(tabsScrollView)
        headerBar.addSubview(addTabButton)
        headerBar.addSubview(splitRightButton)
        headerBar.addSubview(splitDownButton)
        headerBar.addSubview(moreActionsButton)
        headerBar.addSubview(closePaneButton)
        headerBar.addSubview(dropIndicatorView)

        let expandedLeading = tabsScrollView.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: PhasmSpacing.sm)
        let collapsedLeading = tabsScrollView.leadingAnchor.constraint(equalTo: sidebarToggleButton.trailingAnchor, constant: PhasmSpacing.xs)
        tabsLeadingExpandedConstraint = expandedLeading
        tabsLeadingCollapsedConstraint = collapsedLeading

        let splitDownToHeader = splitDownButton.trailingAnchor.constraint(
            equalTo: headerBar.trailingAnchor,
            constant: -PhasmSpacing.s
        )
        let splitDownToClosePane = splitDownButton.trailingAnchor.constraint(
            equalTo: closePaneButton.leadingAnchor,
            constant: -2
        )
        let splitDownToMoreActions = splitDownButton.trailingAnchor.constraint(
            equalTo: moreActionsButton.leadingAnchor,
            constant: -PhasmSpacing.xs
        )
        splitDownTrailingToHeaderConstraint = splitDownToHeader
        splitDownTrailingToClosePaneConstraint = splitDownToClosePane
        splitDownTrailingToMoreActionsConstraint = splitDownToMoreActions

        let moreActionsToHeader = moreActionsButton.trailingAnchor.constraint(
            equalTo: headerBar.trailingAnchor,
            constant: -PhasmSpacing.s
        )
        let moreActionsToClosePane = moreActionsButton.trailingAnchor.constraint(
            equalTo: closePaneButton.leadingAnchor,
            constant: -2
        )
        moreActionsTrailingToHeaderConstraint = moreActionsToHeader
        moreActionsTrailingToClosePaneConstraint = moreActionsToClosePane

        let scrollPreferredWidth = tabsScrollView.widthAnchor.constraint(equalToConstant: 0)
        scrollPreferredWidth.priority = .defaultLow
        tabsScrollPreferredWidthConstraint = scrollPreferredWidth

        let clipView = tabsScrollView.contentView
        NSLayoutConstraint.activate([
            sidebarToggleButton.leadingAnchor.constraint(
                equalTo: headerBar.leadingAnchor,
                constant: PhasmDesign.collapsedTabsLeadingInset
            ),
            sidebarToggleButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            sidebarToggleButton.widthAnchor.constraint(equalToConstant: 26),
            sidebarToggleButton.heightAnchor.constraint(equalToConstant: 26),

            tabsDocView.topAnchor.constraint(equalTo: clipView.topAnchor),
            tabsDocView.bottomAnchor.constraint(equalTo: clipView.bottomAnchor),
            tabsDocView.leadingAnchor.constraint(equalTo: clipView.leadingAnchor),
            tabsDocView.heightAnchor.constraint(equalToConstant: PhasmDesign.titlebarHeight),

            tabsStack.topAnchor.constraint(equalTo: tabsDocView.topAnchor),
            tabsStack.bottomAnchor.constraint(equalTo: tabsDocView.bottomAnchor),
            tabsStack.leadingAnchor.constraint(equalTo: tabsDocView.leadingAnchor),
            tabsStack.trailingAnchor.constraint(equalTo: tabsDocView.trailingAnchor),

            expandedLeading,
            tabsScrollView.topAnchor.constraint(equalTo: headerBar.topAnchor),
            tabsScrollView.bottomAnchor.constraint(equalTo: headerBar.bottomAnchor),
            scrollPreferredWidth,

            addTabButton.leadingAnchor.constraint(equalTo: tabsScrollView.trailingAnchor, constant: PhasmSpacing.xs),
            addTabButton.trailingAnchor.constraint(lessThanOrEqualTo: splitRightButton.leadingAnchor, constant: -PhasmSpacing.s),
            addTabButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            addTabButton.widthAnchor.constraint(equalToConstant: 26),
            addTabButton.heightAnchor.constraint(equalToConstant: 26),

            splitRightButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            splitRightButton.widthAnchor.constraint(equalToConstant: 26),
            splitRightButton.heightAnchor.constraint(equalToConstant: 26),
            splitRightButton.trailingAnchor.constraint(equalTo: splitDownButton.leadingAnchor, constant: -2),

            splitDownButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            splitDownButton.widthAnchor.constraint(equalToConstant: 26),
            splitDownButton.heightAnchor.constraint(equalToConstant: 26),
            splitDownToHeader,

            moreActionsButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            moreActionsButton.widthAnchor.constraint(equalToConstant: 26),
            moreActionsButton.heightAnchor.constraint(equalToConstant: 26),
            moreActionsToHeader,

            closePaneButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            closePaneButton.widthAnchor.constraint(equalToConstant: 26),
            closePaneButton.heightAnchor.constraint(equalToConstant: 26),
            closePaneButton.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -PhasmSpacing.s),
        ])
    }

    private func rebuildTabs(
        tabs: [MainTabItem],
        activeTabID: UUID?,
        agentTouchedPaths: Set<String>,
        showAgentStatus: Bool,
        groupTabs: Bool
    ) {
        let activeTabChanged = (activeTabID != lastActiveTabID)
        lastActiveTabID = activeTabID

        let desiredCategories = tabs.map { $0.category(showAgentStatus: showAgentStatus) }
        let desiredStates: [TabPillState] = tabs.map { tab in
            let isAgentEdited: Bool
            let agentStatus: AgentSessionStatus?
            let tabToolTip: String?
            let kindTag: TabPillState.KindTag
            switch tab.kind {
            case .file:
                if !agentTouchedPaths.isEmpty, let url = tab.fileURL {
                    let standardized = url.standardizedFileURL
                    let resolvedPath: String
                    if let cached = resolvedFilePathCache[standardized] {
                        resolvedPath = cached
                    } else {
                        let computed = standardized.resolvingSymlinksInPath().path
                        resolvedFilePathCache[standardized] = computed
                        resolvedPath = computed
                    }
                    isAgentEdited = agentTouchedPaths.contains(resolvedPath)
                } else {
                    isAgentEdited = false
                }
                agentStatus = nil
                tabToolTip = nil
                kindTag = .file(tab.fileURL)
            case .terminal(let session):
                let showChrome = session.agentState.shouldShowStatusChrome(agentControlEnabled: showAgentStatus)
                isAgentEdited = false
                agentStatus = (showChrome && session.agentState.status != .idle) ? session.agentState.status : nil
                tabToolTip = (showChrome && session.agentState.statusBadgeText != nil)
                    ? session.agentState.tabTooltip(sessionTitle: tab.title)
                    : nil
                kindTag = .terminal(activity: session.activity, agentKind: session.detectedAgentKind)
            case .diff(let staged):
                isAgentEdited = false
                agentStatus = nil
                tabToolTip = nil
                kindTag = .diff(staged: staged)
            case .compareFiles:
                isAgentEdited = false
                agentStatus = nil
                tabToolTip = nil
                kindTag = .compareFiles
            case .commitDiff:
                isAgentEdited = false
                agentStatus = nil
                tabToolTip = nil
                kindTag = .commitDiff
            case .turnDiff:
                isAgentEdited = false
                agentStatus = nil
                tabToolTip = nil
                kindTag = .turnDiff
            case .pushPreview:
                isAgentEdited = false
                agentStatus = nil
                tabToolTip = nil
                kindTag = .pushPreview
            case .projectTree:
                isAgentEdited = false
                agentStatus = nil
                tabToolTip = nil
                kindTag = .projectTree
            case .pluginView(let pluginView):
                isAgentEdited = false
                agentStatus = nil
                tabToolTip = pluginView.pluginID
                kindTag = .pluginView(icon: pluginView.icon)
            }

            return TabPillState(
                tabID: tab.id,
                title: tab.title,
                isDirty: tab.isDirty,
                isActive: tab.id == activeTabID,
                isAgentEdited: isAgentEdited,
                agentStatus: agentStatus,
                toolTip: tabToolTip,
                kind: kindTag
            )
        }

        let groupingLayoutChanged = (groupTabs != renderedGroupTabs)
            || (groupTabs && desiredCategories != renderedCategories)

        if desiredStates == renderedPillStates && !groupingLayoutChanged {
            if activeTabChanged, let activeTabID {
                scrollActiveTabToVisible(activeTabID: activeTabID)
            }
            return
        }

        let savedScrollX = tabsScrollView.contentView.bounds.origin.x
        let validIDs = Set(tabs.map(\.id))
        for (tabID, pill) in pillViewsByTabID where !validIDs.contains(tabID) {
            tabsStack.removeArrangedSubview(pill)
            pill.removeFromSuperview()
            pillViewsByTabID.removeValue(forKey: tabID)
        }
        if resolvedFilePathCache.count > max(32, tabs.count * 2) {
            let activeFileURLs = Set(tabs.compactMap { $0.fileURL?.standardizedFileURL })
            resolvedFilePathCache = resolvedFilePathCache.filter { activeFileURLs.contains($0.key) }
        }

        let previousOrder = renderedPillStates.map(\.tabID)
        let desiredOrder = desiredStates.map(\.tabID)
        let orderChanged = previousOrder != desiredOrder || groupingLayoutChanged

        var orderedPills: [MainTabPillView] = []
        orderedPills.reserveCapacity(tabs.count)

        for (index, (tab, state)) in zip(tabs, desiredStates).enumerated() {
            let category = desiredCategories[index]
            let pill: MainTabPillView
            if let existing = pillViewsByTabID[tab.id] {
                existing.update(
                    tab: tab,
                    category: category,
                    isActive: state.isActive,
                    isAgentEdited: state.isAgentEdited,
                    agentStatus: state.agentStatus,
                    statusToolTip: state.toolTip
                )
                pill = existing
            } else {
                let created = MainTabPillView(
                    tab: tab,
                    groupID: groupID,
                    category: category,
                    isActive: state.isActive,
                    isAgentEdited: state.isAgentEdited,
                    agentStatus: state.agentStatus,
                    statusToolTip: state.toolTip,
                    onSelect: { [weak self] in
                        guard let self else { return }
                        self.onActivateGroup?(self.groupID)
                        self.onSelectTab?(self.groupID, tab.id)
                    },
                    onClose: { [weak self] in
                        guard let self else { return }
                        self.onCloseTab?(self.groupID, tab.id)
                    },
                    contextMenuProvider: { [weak self] in
                        self?.makeTabContextMenu(for: tab.id)
                    }
                )
                pillViewsByTabID[tab.id] = created
                pill = created
            }
            orderedPills.append(pill)
        }

        if orderChanged || orderedPills.contains(where: { $0.superview !== tabsStack }) {
            for separator in separatorViews {
                tabsStack.removeArrangedSubview(separator)
                separator.removeFromSuperview()
            }
            separatorViews.removeAll()

            for existingView in tabsStack.arrangedSubviews {
                tabsStack.removeArrangedSubview(existingView)
                existingView.removeFromSuperview()
            }

            for (index, pill) in orderedPills.enumerated() {
                if groupTabs && index > 0 && desiredCategories[index] != desiredCategories[index - 1] {
                    let separator = TabGroupSeparatorView()
                    separatorViews.append(separator)
                    tabsStack.addArrangedSubview(separator)
                }
                tabsStack.addArrangedSubview(pill)
            }
        }

        renderedPillStates = desiredStates
        renderedGroupTabs = groupTabs
        renderedCategories = desiredCategories

        let newWidth = tabsDocView.fittingSize.width
        let widthChanged = abs((tabsScrollPreferredWidthConstraint?.constant ?? 0) - newWidth) > 0.5
        if widthChanged {
            tabsScrollPreferredWidthConstraint?.constant = newWidth
        }
        if orderChanged || widthChanged || activeTabChanged {
            headerBar.layoutSubtreeIfNeeded()
        }

        let maxX = max(0, tabsDocView.frame.width - tabsScrollView.contentView.bounds.width)
        let clampedX = min(max(0, savedScrollX), maxX)
        if abs(clampedX - tabsScrollView.contentView.bounds.origin.x) > 0.5 {
            tabsScrollView.contentView.scroll(to: NSPoint(x: clampedX, y: 0))
            tabsScrollView.reflectScrolledClipView(tabsScrollView.contentView)
        }

        if activeTabChanged, let activeTabID {
            scrollActiveTabToVisible(activeTabID: activeTabID)
        }
    }

    private func scrollActiveTabToVisible(activeTabID: UUID) {
        guard let pill = tabsStack.arrangedSubviews.compactMap({ $0 as? MainTabPillView }).first(where: { $0.tabID == activeTabID }) else {
            return
        }
        let pillFrame = tabsDocView.convert(pill.bounds, from: pill)
        let visibleRect = tabsScrollView.contentView.bounds
        let maxX = max(0, tabsDocView.frame.width - visibleRect.width)
        guard maxX > 0 else { return }

        let padding: CGFloat = 12
        var targetX = visibleRect.origin.x
        if pillFrame.minX - padding < visibleRect.minX {
            targetX = max(0, pillFrame.minX - padding)
        } else if pillFrame.maxX + padding > visibleRect.maxX {
            targetX = min(maxX, pillFrame.maxX + padding - visibleRect.width)
        }
        if abs(targetX - visibleRect.origin.x) > 0.5 {
            tabsScrollView.contentView.scroll(to: NSPoint(x: targetX, y: 0))
            tabsScrollView.reflectScrolledClipView(tabsScrollView.contentView)
        }
    }

    private func dragPayload(from info: NSDraggingInfo) -> MainTabDragPayload? {
        guard let data = info.draggingPasteboard.data(forType: .phasmMainTabDrag) else {
            return nil
        }
        return try? JSONDecoder().decode(MainTabDragPayload.self, from: data)
    }

    private func draggedCategory(for payload: MainTabDragPayload) -> MainTabCategory? {
        if let localTab = currentTabs.first(where: { $0.id == payload.tabID }) {
            return localTab.category(showAgentStatus: currentShowAgentStatus)
        }
        if let raw = payload.categoryRawValue {
            return MainTabCategory(rawValue: raw)
        }
        return nil
    }

    private func computeInsertionIndexAndIndicatorX(
        for windowLocation: NSPoint,
        payload: MainTabDragPayload?
    ) -> (index: Int, headerX: CGFloat) {
        let pills = tabsStack.arrangedSubviews.compactMap { $0 as? MainTabPillView }
        let stackPoint = tabsStack.convert(windowLocation, from: nil)

        var insertionIndex = pills.count
        for (index, pill) in pills.enumerated() where stackPoint.x < pill.frame.midX {
            insertionIndex = index
            break
        }

        var clampedCategoryBounds: ClosedRange<Int>?
        if groupTabsEnabled, let payload, let category = draggedCategory(for: payload) {
            let categories = currentTabs.map { $0.category(showAgentStatus: currentShowAgentStatus) }
            if let first = categories.firstIndex(of: category),
               let last = categories.lastIndex(of: category) {
                clampedCategoryBounds = first...last
                insertionIndex = min(max(insertionIndex, first), last + 1)
            } else if let lastLE = categories.lastIndex(where: { $0 <= category }) {
                insertionIndex = lastLE + 1
            } else {
                insertionIndex = 0
            }
        }

        let headerX: CGFloat
        if pills.isEmpty {
            headerX = tabsScrollView.frame.minX + 2
        } else if insertionIndex == 0 {
            let minX = headerBar.convert(NSPoint(x: pills[0].frame.minX, y: 0), from: tabsStack).x
            headerX = minX - 2
        } else if insertionIndex >= pills.count {
            let maxX = headerBar.convert(NSPoint(x: pills[pills.count - 1].frame.maxX, y: 0), from: tabsStack).x
            headerX = maxX + 2
        } else if let bounds = clampedCategoryBounds, insertionIndex == bounds.lowerBound {
            let nextMin = pills[insertionIndex].frame.minX
            headerX = headerBar.convert(NSPoint(x: nextMin - 2, y: 0), from: tabsStack).x
        } else if let bounds = clampedCategoryBounds, insertionIndex == bounds.upperBound + 1 {
            let prevMax = pills[insertionIndex - 1].frame.maxX
            headerX = headerBar.convert(NSPoint(x: prevMax + 2, y: 0), from: tabsStack).x
        } else {
            let prevMax = pills[insertionIndex - 1].frame.maxX
            let nextMin = pills[insertionIndex].frame.minX
            let mid = (prevMax + nextMin) * 0.5
            headerX = headerBar.convert(NSPoint(x: mid, y: 0), from: tabsStack).x
        }

        let minAllowed = tabsScrollView.frame.minX
        let maxAllowed = max(minAllowed, tabsScrollView.frame.maxX)
        return (insertionIndex, min(max(headerX, minAllowed), maxAllowed))
    }

    private func handleTabDragUpdated(_ info: NSDraggingInfo) -> NSDragOperation {
        guard let payload = dragPayload(from: info) else {
            hideDropIndicator()
            return []
        }

        autoScrollTabsIfNeeded(windowLocation: info.draggingLocation)

        let (_, headerX) = computeInsertionIndexAndIndicatorX(for: info.draggingLocation, payload: payload)
        let indicatorHeight = PhasmDesign.tabPillHeight
        let y = (headerBar.bounds.height - indicatorHeight) * 0.5
        dropIndicatorView.frame = NSRect(x: headerX - 1, y: y, width: 2, height: indicatorHeight)
        dropIndicatorView.layer?.backgroundColor = PhasmColors.focusBorder.resolvedCGColor(in: headerBar)
        dropIndicatorView.isHidden = false
        return .move
    }

    private func autoScrollTabsIfNeeded(windowLocation: NSPoint) {
        let maxX = max(0, tabsDocView.frame.width - tabsScrollView.contentView.bounds.width)
        guard maxX > 0 else { return }

        let scrollPoint = tabsScrollView.convert(windowLocation, from: nil)
        let edgeZone: CGFloat = 24
        let step: CGFloat = 10
        let currentX = tabsScrollView.contentView.bounds.origin.x
        var nextX = currentX
        if scrollPoint.x >= 0 && scrollPoint.x < edgeZone {
            nextX = max(0, currentX - step)
        } else if scrollPoint.x <= tabsScrollView.bounds.width && scrollPoint.x > tabsScrollView.bounds.width - edgeZone {
            nextX = min(maxX, currentX + step)
        }
        if abs(nextX - currentX) > 0.5 {
            tabsScrollView.contentView.scroll(to: NSPoint(x: nextX, y: 0))
            tabsScrollView.reflectScrolledClipView(tabsScrollView.contentView)
        }
    }

    private func hideDropIndicator() {
        dropIndicatorView.isHidden = true
    }

    private func handleTabDragPerform(_ info: NSDraggingInfo) -> Bool {
        hideDropIndicator()
        guard let payload = dragPayload(from: info) else { return false }
        let (insertionIndex, _) = computeInsertionIndexAndIndicatorX(for: info.draggingLocation, payload: payload)
        onMoveTab?(payload.tabID, payload.sourceGroupID, groupID, insertionIndex)
        return true
    }

    @objc private func addTabButtonTapped() {
        onActivateGroup?(groupID)
        let menu = NSMenu()

        let termItem = NSMenuItem(title: "New Terminal", action: #selector(newTerminalTapped), keyEquivalent: "t")
        termItem.target = self
        menu.addItem(termItem)

        let newFileItem = NSMenuItem(title: "New File...", action: #selector(newFileTapped), keyEquivalent: "n")
        newFileItem.target = self
        menu.addItem(newFileItem)

        let newScratchItem = NSMenuItem(title: "New Scratch File", action: #selector(newScratchFileTapped), keyEquivalent: "n")
        newScratchItem.keyEquivalentModifierMask = [.command, .shift]
        newScratchItem.target = self
        menu.addItem(newScratchItem)

        let agentRootItem = NSMenuItem(title: "Launch Agent", action: nil, keyEquivalent: "")
        let agentSubmenu = NSMenu(title: "Launch Agent")
        for (index, preset) in agents.enumerated() {
            let prefix = (preset.id == favoriteAgentID) ? "★ " : ""
            let item = NSMenuItem(
                title: "\(prefix)\(preset.name)  (\(preset.command))",
                action: #selector(launchAgentMenuTapped(_:)),
                keyEquivalent: ""
            )
            item.tag = index
            item.target = self
            agentSubmenu.addItem(item)
        }
        agentRootItem.submenu = agentSubmenu
        menu.addItem(agentRootItem)

        let anchor = NSPoint(x: 0, y: addTabButton.bounds.height + 4)
        menu.popUp(positioning: nil, at: anchor, in: addTabButton)
    }

    @objc private func newFileTapped() {
        onNewFile?()
    }

    @objc private func newScratchFileTapped() {
        onNewScratchFile?()
    }

    @objc private func newTerminalTapped() {
        onNewTerminal?()
    }

    @objc private func launchAgentMenuTapped(_ sender: NSMenuItem) {
        guard agents.indices.contains(sender.tag) else { return }
        onLaunchAgent?(agents[sender.tag])
    }

    @objc private func splitRightTapped() {
        onActivateGroup?(groupID)
        onSplitGroup?(groupID, .vertical)
    }

    @objc private func splitDownTapped() {
        onActivateGroup?(groupID)
        onSplitGroup?(groupID, .horizontal)
    }

    @objc private func closePaneTapped() {
        onCloseGroup?(groupID)
    }

    @objc private func sidebarToggleTapped() {
        onToggleSidebar?()
    }

    @objc private func moreActionsTapped() {
        onMoreActionsClicked?(moreActionsButton)
    }

    private func associatedFileURL(for tab: MainTabItem) -> URL? {
        switch tab.kind {
        case .file, .diff:
            return tab.fileURL
        case .compareFiles, .commitDiff, .turnDiff, .pushPreview, .projectTree, .terminal, .pluginView:
            return nil
        }
    }

    private func makeTabContextMenu(for tabID: UUID) -> NSMenu? {
        guard let tab = currentTabs.first(where: { $0.id == tabID }) else {
            return nil
        }

        let menu = NSMenu()
        menu.autoenablesItems = false

        let closeItem = NSMenuItem(title: "Close", action: #selector(contextCloseTabTapped(_:)), keyEquivalent: "")
        closeItem.target = self
        closeItem.representedObject = tab.id
        menu.addItem(closeItem)

        let closeOthersItem = NSMenuItem(
            title: "Close Other Tabs",
            action: #selector(contextCloseOtherTabsTapped(_:)),
            keyEquivalent: ""
        )
        closeOthersItem.target = self
        closeOthersItem.representedObject = tab.id
        closeOthersItem.isEnabled = currentTabs.count > 1
        menu.addItem(closeOthersItem)

        let closeAllItem = NSMenuItem(
            title: "Close All Tabs",
            action: #selector(contextCloseAllTabsTapped(_:)),
            keyEquivalent: ""
        )
        closeAllItem.target = self
        menu.addItem(closeAllItem)

        let closeUnmodifiedItem = NSMenuItem(
            title: "Close Unmodified Tabs",
            action: #selector(contextCloseUnmodifiedTabsTapped(_:)),
            keyEquivalent: ""
        )
        closeUnmodifiedItem.target = self
        closeUnmodifiedItem.isEnabled = currentTabs.contains(where: \.isUnmodifiedClosable)
        menu.addItem(closeUnmodifiedItem)

        if let fileURL = associatedFileURL(for: tab) {
            menu.addItem(.separator())

            let copyPathItem = NSMenuItem(
                title: "Copy Path",
                action: #selector(contextCopyPathTapped(_:)),
                keyEquivalent: ""
            )
            copyPathItem.target = self
            copyPathItem.representedObject = fileURL
            menu.addItem(copyPathItem)

            let copyRelativePathItem = NSMenuItem(
                title: "Copy Relative Path",
                action: #selector(contextCopyRelativePathTapped(_:)),
                keyEquivalent: ""
            )
            copyRelativePathItem.target = self
            copyRelativePathItem.representedObject = fileURL
            menu.addItem(copyRelativePathItem)

            let revealItem = NSMenuItem(
                title: "Reveal in Finder",
                action: #selector(contextRevealInFinderTapped(_:)),
                keyEquivalent: ""
            )
            revealItem.target = self
            revealItem.representedObject = fileURL
            menu.addItem(revealItem)

            let gitHistoryItem = NSMenuItem(
                title: "Git History for File",
                action: #selector(contextGitHistoryForFileTapped(_:)),
                keyEquivalent: ""
            )
            gitHistoryItem.target = self
            gitHistoryItem.representedObject = fileURL
            menu.addItem(gitHistoryItem)

            if !otherWorkspaces.isEmpty {
                let openInWorkspaceItem = NSMenuItem(
                    title: "Open in Workspace",
                    action: nil,
                    keyEquivalent: ""
                )
                let workspaceSubmenu = NSMenu(title: "Open in Workspace")
                workspaceSubmenu.autoenablesItems = false
                for target in otherWorkspaces {
                    let targetItem = NSMenuItem(
                        title: target.name,
                        action: #selector(contextOpenTabInWorkspaceTapped(_:)),
                        keyEquivalent: ""
                    )
                    targetItem.target = self
                    targetItem.representedObject = OpenTabInWorkspacePayload(
                        tabID: tab.id,
                        targetWorkspaceID: target.id
                    )
                    workspaceSubmenu.addItem(targetItem)
                }
                openInWorkspaceItem.submenu = workspaceSubmenu
                menu.addItem(openInWorkspaceItem)
            }
        }

        menu.addItem(.separator())

        let canSplitAndMove = currentTabs.count > 1

        let splitRightItem = NSMenuItem(
            title: "Split Right",
            action: #selector(contextSplitRightAndMoveTapped(_:)),
            keyEquivalent: ""
        )
        splitRightItem.target = self
        splitRightItem.representedObject = tab.id
        splitRightItem.image = NSImage(systemSymbolName: "rectangle.split.2x1", accessibilityDescription: nil)
        splitRightItem.isEnabled = canSplitAndMove
        menu.addItem(splitRightItem)

        let splitDownItem = NSMenuItem(
            title: "Split Down",
            action: #selector(contextSplitDownAndMoveTapped(_:)),
            keyEquivalent: ""
        )
        splitDownItem.target = self
        splitDownItem.representedObject = tab.id
        splitDownItem.image = NSImage(systemSymbolName: "rectangle.split.1x2", accessibilityDescription: nil)
        splitDownItem.isEnabled = canSplitAndMove
        menu.addItem(splitDownItem)

        return menu
    }

    @objc private func contextCloseTabTapped(_ sender: NSMenuItem) {
        guard let tabID = sender.representedObject as? UUID else { return }
        onCloseTab?(groupID, tabID)
    }

    @objc private func contextCloseOtherTabsTapped(_ sender: NSMenuItem) {
        guard let tabID = sender.representedObject as? UUID else { return }
        onCloseOtherTabs?(groupID, tabID)
    }

    @objc private func contextCloseAllTabsTapped(_ sender: NSMenuItem) {
        onCloseAllTabs?(groupID)
    }

    @objc private func contextCloseUnmodifiedTabsTapped(_ sender: NSMenuItem) {
        onCloseUnmodifiedTabs?(groupID)
    }

    @objc private func contextCopyPathTapped(_ sender: NSMenuItem) {
        guard let fileURL = sender.representedObject as? URL else { return }
        let formatted = FileTreeOperations.formatCopyPath(fileURL, style: .absolutePath, rootURL: workspaceRootURL)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(formatted, forType: .string)
    }

    @objc private func contextCopyRelativePathTapped(_ sender: NSMenuItem) {
        guard let fileURL = sender.representedObject as? URL else { return }
        let formatted = FileTreeOperations.formatCopyPath(fileURL, style: .relativePath, rootURL: workspaceRootURL)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(formatted, forType: .string)
    }

    @objc private func contextRevealInFinderTapped(_ sender: NSMenuItem) {
        guard let fileURL = sender.representedObject as? URL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([fileURL.standardizedFileURL])
    }

    @objc private func contextGitHistoryForFileTapped(_ sender: NSMenuItem) {
        guard let fileURL = sender.representedObject as? URL else { return }
        onShowFileHistory?(fileURL)
    }

    @objc private func contextOpenTabInWorkspaceTapped(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? OpenTabInWorkspacePayload else { return }
        onOpenTabInWorkspace?(payload.tabID, payload.targetWorkspaceID)
    }

    @objc private func contextSplitRightAndMoveTapped(_ sender: NSMenuItem) {
        guard let tabID = sender.representedObject as? UUID else { return }
        onSplitAndMoveTab?(groupID, tabID, .vertical)
    }

    @objc private func contextSplitDownAndMoveTapped(_ sender: NSMenuItem) {
        guard let tabID = sender.representedObject as? UUID else { return }
        onSplitAndMoveTab?(groupID, tabID, .horizontal)
    }

    @objc private func tabBarClipViewBoundsDidChange(_ notification: Notification) {
        refreshTabPillHoverStates()
    }

    private func refreshTabPillHoverStates() {
        let windowMouseLocation = view.window?.mouseLocationOutsideOfEventStream
        for pill in pillViewsByTabID.values {
            pill.refreshHover(windowMouseLocation: windowMouseLocation)
        }
    }
}

@MainActor
private final class TabHeaderDropView: PhasmTitlebarDragView {
    var onDraggingEntered: ((NSDraggingInfo) -> NSDragOperation)?
    var onDraggingUpdated: ((NSDraggingInfo) -> NSDragOperation)?
    var onDraggingExited: (() -> Void)?
    var onDraggingEnded: (() -> Void)?
    var onPerformDragOperation: ((NSDraggingInfo) -> Bool)?

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        onDraggingEntered?(sender) ?? []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        onDraggingUpdated?(sender) ?? []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDraggingExited?()
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        onDraggingEnded?()
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onPerformDragOperation?(sender) ?? false
    }
}

@MainActor
private final class TabBarScrollView: NSScrollView {
    var onScroll: (() -> Void)?

    override var mouseDownCanMoveWindow: Bool { false }

    private var isOverflowingHorizontally: Bool {
        guard let documentView else { return false }
        return documentView.frame.width > contentView.bounds.width + 1
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        var cursor: NSView? = hit
        while let current = cursor {
            if current is MainTabPillView {
                return hit
            }
            if current === self {
                if isOverflowingHorizontally {
                    return hit
                }
                if let documentView {
                    let localInDoc = documentView.convert(point, from: superview)
                    if documentView.bounds.contains(localInDoc) {
                        return hit
                    }
                }
                return nil
            }
            cursor = current.superview
        }
        return nil
    }

    override func scrollWheel(with event: NSEvent) {
        guard let documentView else {
            super.scrollWheel(with: event)
            return
        }
        let maxX = max(0, documentView.frame.width - contentView.bounds.width)
        guard maxX > 0 else {
            super.scrollWheel(with: event)
            return
        }

        let deltaX = event.scrollingDeltaX
        let deltaY = event.scrollingDeltaY
        let rawDelta = abs(deltaY) > abs(deltaX) ? deltaY : deltaX
        guard rawDelta != 0 else { return }

        let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1.0 : 20.0
        let currentX = contentView.bounds.origin.x
        let nextX = min(max(0, currentX - rawDelta * scale), maxX)
        contentView.scroll(to: NSPoint(x: nextX, y: contentView.bounds.origin.y))
        reflectScrolledClipView(contentView)
        onScroll?()
    }
}

@MainActor
private final class NonHitTestableImageView: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@MainActor
private final class NonHitTestableLabel: NSTextField {
    convenience init(labelText: String) {
        self.init(frame: .zero)
        stringValue = labelText
        isBezeled = false
        isBordered = false
        drawsBackground = false
        isEditable = false
        isSelectable = false
        usesSingleLineMode = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

@MainActor
private final class TabGroupSeparatorView: NSView, PhasmThemeRefreshable {
    private let line = NSView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)

        line.wantsLayer = true
        line.translatesAutoresizingMaskIntoConstraints = false
        addSubview(line)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 7),
            heightAnchor.constraint(equalToConstant: PhasmDesign.tabPillHeight),
            line.centerXAnchor.constraint(equalTo: centerXAnchor),
            line.centerYAnchor.constraint(equalTo: centerYAnchor),
            line.widthAnchor.constraint(equalToConstant: 1),
            line.heightAnchor.constraint(equalToConstant: 14),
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
        line.layer?.backgroundColor = PhasmColors.panelBorder.resolvedCGColor(in: self)
    }
}

@MainActor
private final class MainTabPillView: NSControl, NSDraggingSource, PhasmThemeRefreshable {
    let tabID: UUID
    private let groupID: UUID
    private var tab: MainTabItem
    private var tabCategory: MainTabCategory
    private var isActive: Bool
    private var isAgentEdited: Bool
    private var agentStatus: AgentSessionStatus?
    private var statusToolTip: String?
    private var isHovered = false
    private var hoverTrackingArea: NSTrackingArea?
    private var mouseDownLocation: NSPoint?
    private var didStartDrag = false
    private let titleLabel = NonHitTestableLabel(labelText: "")
    private let kindIcon = NonHitTestableImageView()
    private let agentStatusView = AgentStatusIconView()
    private let statusDot = NSView()
    private let closeButton = PhasmHoverButton(
        symbolName: "xmark",
        lucideName: "x",
        iconSize: 10.5,
        pointSize: 9.5,
        weight: .medium,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Close Tab (Cmd+W)"
    )
    private var closeLeadingToTitleConstraint: NSLayoutConstraint?
    private var closeLeadingToDotConstraint: NSLayoutConstraint?
    private var closeLeadingToAgentStatusConstraint: NSLayoutConstraint?
    private var dotLeadingToTitleConstraint: NSLayoutConstraint?
    private var dotCenterYConstraint: NSLayoutConstraint?
    private var statusDotWidthConstraint: NSLayoutConstraint?
    private var statusDotHeightConstraint: NSLayoutConstraint?
    private var agentStatusLeadingToTitleConstraint: NSLayoutConstraint?
    private var agentStatusCenterYConstraint: NSLayoutConstraint?
    private let onSelect: () -> Void
    private let onClose: () -> Void
    private let contextMenuProvider: () -> NSMenu?

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init(
        tab: MainTabItem,
        groupID: UUID,
        category: MainTabCategory,
        isActive: Bool,
        isAgentEdited: Bool,
        agentStatus: AgentSessionStatus? = nil,
        statusToolTip: String? = nil,
        onSelect: @escaping () -> Void,
        onClose: @escaping () -> Void,
        contextMenuProvider: @escaping () -> NSMenu?
    ) {
        self.tabID = tab.id
        self.groupID = groupID
        self.tab = tab
        self.tabCategory = category
        self.isActive = isActive
        self.isAgentEdited = isAgentEdited
        self.agentStatus = agentStatus
        self.statusToolTip = statusToolTip
        self.onSelect = onSelect
        self.onClose = onClose
        self.contextMenuProvider = contextMenuProvider
        super.init(frame: .zero)

        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.s
        translatesAutoresizingMaskIntoConstraints = false

        kindIcon.imageScaling = .scaleProportionallyDown
        kindIcon.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 3
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        statusDot.isHidden = true

        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        closeButton.normalTintColor = PhasmColors.textTertiary
        closeButton.hoverBackgroundColor = PhasmColors.pillHover

        addSubview(kindIcon)
        addSubview(titleLabel)
        addSubview(agentStatusView)
        addSubview(statusDot)
        addSubview(closeButton)

        let closeToTitle = closeButton.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 6)
        let closeToDot = closeButton.leadingAnchor.constraint(equalTo: statusDot.trailingAnchor, constant: 6)
        let closeToAgentStatus = closeButton.leadingAnchor.constraint(equalTo: agentStatusView.trailingAnchor, constant: 6)
        let dotLeading = statusDot.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 6)
        let dotCenterY = statusDot.centerYAnchor.constraint(equalTo: centerYAnchor)
        let dotWidth = statusDot.widthAnchor.constraint(equalToConstant: 4.5)
        let dotHeight = statusDot.heightAnchor.constraint(equalToConstant: 4.5)
        let agentStatusLeading = agentStatusView.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 6)
        let agentStatusCenterY = agentStatusView.centerYAnchor.constraint(equalTo: centerYAnchor)
        closeLeadingToTitleConstraint = closeToTitle
        closeLeadingToDotConstraint = closeToDot
        closeLeadingToAgentStatusConstraint = closeToAgentStatus
        dotLeadingToTitleConstraint = dotLeading
        dotCenterYConstraint = dotCenterY
        statusDotWidthConstraint = dotWidth
        statusDotHeightConstraint = dotHeight
        agentStatusLeadingToTitleConstraint = agentStatusLeading
        agentStatusCenterYConstraint = agentStatusCenterY

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: PhasmDesign.tabPillHeight),
            widthAnchor.constraint(lessThanOrEqualToConstant: 180),
            kindIcon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: PhasmSpacing.s),
            kindIcon.centerYAnchor.constraint(equalTo: centerYAnchor),
            kindIcon.widthAnchor.constraint(equalToConstant: 13),
            kindIcon.heightAnchor.constraint(equalToConstant: 13),

            titleLabel.leadingAnchor.constraint(equalTo: kindIcon.trailingAnchor, constant: 6),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            agentStatusView.widthAnchor.constraint(equalToConstant: 13),
            agentStatusView.heightAnchor.constraint(equalToConstant: 13),

            dotWidth,
            dotHeight,

            closeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            closeButton.widthAnchor.constraint(equalToConstant: 18),
            closeButton.heightAnchor.constraint(equalToConstant: 18),
        ])

        applyState()
    }

    func update(
        tab: MainTabItem,
        category: MainTabCategory,
        isActive: Bool,
        isAgentEdited: Bool,
        agentStatus: AgentSessionStatus? = nil,
        statusToolTip: String? = nil
    ) {
        self.tab = tab
        self.tabCategory = category
        self.isActive = isActive
        self.isAgentEdited = isAgentEdited
        self.agentStatus = agentStatus
        self.statusToolTip = statusToolTip
        applyState()
    }

    func refreshTheme() {
        applyState()
    }

    private func applyState() {
        updateKindIcon()

        let dirtyPrefix = tab.isDirty ? "● " : ""
        let newTitle = "\(dirtyPrefix)\(tab.title)"
        if titleLabel.stringValue != newTitle {
            titleLabel.stringValue = newTitle
        }
        titleLabel.font = .systemFont(ofSize: 12.5, weight: isActive ? .medium : .regular)
        titleLabel.textColor = isActive ? PhasmColors.textPrimary : PhasmColors.textSecondary

        let activeAgentStatus = agentStatus.flatMap { $0 == .idle ? nil : $0 }
        let showAgentEditedDot = (activeAgentStatus == nil) && isAgentEdited && !tab.isDirty

        closeLeadingToTitleConstraint?.isActive = false
        closeLeadingToDotConstraint?.isActive = false
        closeLeadingToAgentStatusConstraint?.isActive = false
        dotLeadingToTitleConstraint?.isActive = false
        dotCenterYConstraint?.isActive = false
        agentStatusLeadingToTitleConstraint?.isActive = false
        agentStatusCenterYConstraint?.isActive = false

        if let activeAgentStatus {
            agentStatusView.configure(status: activeAgentStatus, toolTip: statusToolTip)
            statusDot.isHidden = true
            agentStatusLeadingToTitleConstraint?.isActive = true
            agentStatusCenterYConstraint?.isActive = true
            closeLeadingToAgentStatusConstraint?.isActive = true
        } else if showAgentEditedDot {
            agentStatusView.configure(status: .idle, toolTip: nil)
            statusDot.isHidden = false
            statusDotWidthConstraint?.constant = 4.5
            statusDotHeightConstraint?.constant = 4.5
            statusDot.layer?.cornerRadius = 2.25
            dotLeadingToTitleConstraint?.isActive = true
            dotCenterYConstraint?.isActive = true
            closeLeadingToDotConstraint?.isActive = true
        } else {
            agentStatusView.configure(status: .idle, toolTip: nil)
            statusDot.isHidden = true
            closeLeadingToTitleConstraint?.isActive = true
        }

        toolTip = statusToolTip ?? tab.fileURL?.path ?? tab.title

        closeButton.normalTintColor = PhasmColors.textTertiary
        closeButton.hoverBackgroundColor = PhasmColors.pillHover

        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        if !closeButton.isHidden && closeButton.frame.insetBy(dx: -4, dy: -4).contains(local) {
            return closeButton
        }
        return self
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
        refreshHover(windowMouseLocation: window?.mouseLocationOutsideOfEventStream)
    }

    func refreshHover(windowMouseLocation: NSPoint?) {
        let inside: Bool
        if let windowMouseLocation {
            let local = convert(windowMouseLocation, from: nil)
            inside = bounds.contains(local) && visibleRect.contains(local)
        } else {
            inside = false
        }
        if isHovered != inside {
            isHovered = inside
            applyBackground()
        }
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        applyBackground()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyBackground()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        contextMenuProvider()
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownLocation = convert(event.locationInWindow, from: nil)
        didStartDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didStartDrag, let start = mouseDownLocation else { return }
        let current = convert(event.locationInWindow, from: nil)
        guard hypot(current.x - start.x, current.y - start.y) > 4 else { return }

        didStartDrag = true
        let payload = MainTabDragPayload(
            tabID: tab.id,
            sourceGroupID: groupID,
            categoryRawValue: tabCategory.rawValue
        )
        guard let data = try? JSONEncoder().encode(payload) else { return }

        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setData(data, forType: .phasmMainTabDrag)

        let draggingItem = NSDraggingItem(pasteboardWriter: pasteboardItem)
        let snapshot = makeDragSnapshotImage()
        draggingItem.setDraggingFrame(bounds, contents: snapshot)

        alphaValue = 0.4
        beginDraggingSession(with: [draggingItem], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        let shouldSelect = !didStartDrag && mouseDownLocation != nil
        mouseDownLocation = nil
        didStartDrag = false
        if shouldSelect {
            onSelect()
        }
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }

    func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        alphaValue = 1.0
        mouseDownLocation = nil
        didStartDrag = false
    }

    private func makeDragSnapshotImage() -> NSImage? {
        guard bounds.width > 0, bounds.height > 0,
              let rep = bitmapImageRepForCachingDisplay(in: bounds) else {
            return nil
        }
        cacheDisplay(in: bounds, to: rep)
        let image = NSImage(size: bounds.size)
        image.addRepresentation(rep)
        return image
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateKindIcon()
        applyAppearance()
    }

    private func updateKindIcon() {
        let isDark = PhasmIcons.isDark(for: self)
        switch tab.kind {
        case .projectTree:
            kindIcon.image = PhasmIcons.catppuccin("_folder", isDark: isDark, size: 14)
                ?? PhasmIcons.lucide("folder", size: 13, fallbackSymbol: "folder.fill")
            kindIcon.contentTintColor = nil
        case .file:
            if let url = tab.fileURL {
                kindIcon.image = PhasmIcons.fileIcon(for: url, isDirectory: false, isDark: isDark, size: 14)
            } else {
                kindIcon.image = PhasmIcons.catppuccin("_file", isDark: isDark, size: 14)
            }
            kindIcon.contentTintColor = nil
        case .diff:
            kindIcon.image = PhasmIcons.lucide("git-branch", size: 13, fallbackSymbol: "arrow.triangle.branch")
            kindIcon.contentTintColor = PhasmColors.gitModified
        case .compareFiles:
            kindIcon.image = PhasmIcons.lucide("arrow-left-right", size: 13, fallbackSymbol: "arrow.left.arrow.right")
            kindIcon.contentTintColor = PhasmColors.accentBlue
        case .commitDiff:
            kindIcon.image = PhasmIcons.lucide("git-commit-horizontal", size: 13, fallbackSymbol: "point.topleft.down.curvedto.point.bottomright.up")
            kindIcon.contentTintColor = PhasmColors.accentBlue
        case .turnDiff:
            kindIcon.image = PhasmIcons.lucide("git-compare", size: 13, fallbackSymbol: "arrow.triangle.branch")
            kindIcon.contentTintColor = PhasmColors.gitModified
        case .pushPreview:
            kindIcon.image = PhasmIcons.lucide("upload", size: 13, fallbackSymbol: "arrow.up.circle")
            kindIcon.contentTintColor = PhasmColors.accentBlue
        case .terminal(let session):
            kindIcon.image = PhasmIcons.terminalIcon(for: session, size: 13)
            if let kind = session.detectedAgentKind {
                kindIcon.contentTintColor = PhasmColors.agentBrandColor(for: kind)
            } else if let agentStatus, agentStatus != .idle {
                kindIcon.contentTintColor = PhasmColors.agentStatusColor(for: agentStatus)
            } else {
                switch session.activity {
                case .running:
                    kindIcon.contentTintColor = PhasmColors.runningGreen
                case .bell:
                    kindIcon.contentTintColor = PhasmColors.bellAmber
                case .idle:
                    kindIcon.contentTintColor = isActive ? PhasmColors.textPrimary : PhasmColors.textSecondary
                }
            }
        case .pluginView(let pluginView):
            let symbolName = pluginView.icon ?? "puzzlepiece.extension"
            let config = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .regular)
            let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: pluginView.name)?
                .withSymbolConfiguration(config)
                ?? NSImage(systemSymbolName: "puzzlepiece.extension", accessibilityDescription: pluginView.name)?
                .withSymbolConfiguration(config)
            kindIcon.image = image
            kindIcon.contentTintColor = isActive ? PhasmColors.accentBlue : PhasmColors.textSecondary
        }
    }

    private func applyAppearance() {
        agentStatusView.refreshTheme()
        if isAgentEdited && !tab.isDirty && (agentStatus == nil || agentStatus == .idle) {
            statusDot.layer?.backgroundColor = PhasmColors.bellAmber.resolvedCGColor(in: self)
        } else {
            statusDot.layer?.backgroundColor = nil
        }
        applyBackground()
    }

    private func applyBackground() {
        let bg: NSColor
        if isActive {
            bg = PhasmColors.tabActive
        } else if isHovered {
            bg = PhasmColors.tabHover
        } else {
            bg = .clear
        }
        layer?.backgroundColor = bg.resolvedCGColor(in: self)
    }

    @objc private func closeTapped() {
        onClose()
    }
}

@MainActor
private final class MainEmptyStateView: NSView, PhasmThemeRefreshable {
    var onOpenFolder: (() -> Void)?
    var onNewTerminal: (() -> Void)?
    var onQuickOpen: (() -> Void)?

    private let symbolView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "Phasm")
    private let badgeLabel = NSTextField(labelWithString: "AIDE")
    private let openFolderButton = PhasmPillButton(
        title: "Open Folder",
        symbolName: "folder",
        lucideName: "folder",
        iconSize: 13,
        symbolPointSize: 12,
        fontSize: 12,
        cornerRadius: PhasmRadius.m,
        horizontalPadding: 12,
        verticalPadding: 6,
        toolTip: "Open Workspace Folder (Cmd+O)"
    )
    private let newTerminalButton = PhasmPillButton(
        title: "New Terminal",
        symbolName: "terminal",
        lucideName: "terminal",
        iconSize: 13,
        symbolPointSize: 12,
        fontSize: 12,
        cornerRadius: PhasmRadius.m,
        horizontalPadding: 12,
        verticalPadding: 6,
        toolTip: "New Terminal (Cmd+T)"
    )
    private let quickOpenButton = PhasmPillButton(
        title: "Quick Open",
        symbolName: "magnifyingglass",
        lucideName: "search",
        iconSize: 13,
        symbolPointSize: 12,
        fontSize: 12,
        cornerRadius: PhasmRadius.m,
        horizontalPadding: 12,
        verticalPadding: 6,
        toolTip: "Quick Open (Cmd+Shift+O)"
    )

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false

        symbolView.image = PhasmIcons.lucide("sparkles", size: 32, fallbackSymbol: "terminal")
        symbolView.imageScaling = .scaleProportionallyDown
        symbolView.contentTintColor = PhasmColors.textTertiary
        symbolView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 20, weight: .semibold)
        titleLabel.textColor = PhasmColors.textPrimary
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        badgeLabel.font = .systemFont(ofSize: 11, weight: .medium)
        badgeLabel.textColor = PhasmColors.textSecondary
        badgeLabel.alignment = .center
        badgeLabel.wantsLayer = true
        badgeLabel.layer?.cornerRadius = PhasmRadius.s
        badgeLabel.layer?.borderWidth = 1
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false

        let titleRow = NSStackView(views: [titleLabel, badgeLabel])
        titleRow.orientation = .horizontal
        titleRow.alignment = .centerY
        titleRow.spacing = PhasmSpacing.s
        titleRow.translatesAutoresizingMaskIntoConstraints = false

        openFolderButton.target = self
        openFolderButton.action = #selector(openFolderTapped)
        newTerminalButton.target = self
        newTerminalButton.action = #selector(newTerminalTapped)
        quickOpenButton.target = self
        quickOpenButton.action = #selector(quickOpenTapped)

        let actionsRow = NSStackView(views: [openFolderButton, newTerminalButton, quickOpenButton])
        actionsRow.orientation = .horizontal
        actionsRow.alignment = .centerY
        actionsRow.spacing = PhasmSpacing.s
        actionsRow.translatesAutoresizingMaskIntoConstraints = false

        addSubview(symbolView)
        addSubview(titleRow)
        addSubview(actionsRow)

        NSLayoutConstraint.activate([
            symbolView.topAnchor.constraint(equalTo: topAnchor),
            symbolView.centerXAnchor.constraint(equalTo: centerXAnchor),
            symbolView.widthAnchor.constraint(equalToConstant: 36),
            symbolView.heightAnchor.constraint(equalToConstant: 36),

            titleRow.topAnchor.constraint(equalTo: symbolView.bottomAnchor, constant: PhasmSpacing.sm),
            titleRow.centerXAnchor.constraint(equalTo: centerXAnchor),

            badgeLabel.widthAnchor.constraint(equalToConstant: 44),
            badgeLabel.heightAnchor.constraint(equalToConstant: 20),

            actionsRow.topAnchor.constraint(equalTo: titleRow.bottomAnchor, constant: PhasmSpacing.m),
            actionsRow.leadingAnchor.constraint(equalTo: leadingAnchor),
            actionsRow.trailingAnchor.constraint(equalTo: trailingAnchor),
            actionsRow.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func applyAppearance() {
        symbolView.contentTintColor = PhasmColors.textTertiary
        titleLabel.textColor = PhasmColors.textPrimary
        badgeLabel.textColor = PhasmColors.textSecondary
        badgeLabel.layer?.backgroundColor = PhasmColors.pillFill.resolvedCGColor(in: self)
        badgeLabel.layer?.borderColor = PhasmColors.pillBorder.resolvedCGColor(in: self)
    }

    @objc private func openFolderTapped() {
        onOpenFolder?()
    }

    @objc private func newTerminalTapped() {
        onNewTerminal?()
    }

    @objc private func quickOpenTapped() {
        onQuickOpen?()
    }
}

@MainActor
private final class MainBackgroundView: NSView, PhasmThemeRefreshable {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func applyAppearance() {
        layer?.backgroundColor = PhasmColors.mainBackground.resolvedCGColor(in: self)
    }
}

@MainActor
private final class MainPaneSplitView: PhasmSplitView {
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

@MainActor
private final class GroupContainerView: NSView, PhasmThemeRefreshable {
    var onMouseDown: (() -> Void)?
    var onAppearanceChanged: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        onMouseDown?()
        super.mouseDown(with: event)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChanged?()
    }

    func refreshTheme() {
        onAppearanceChanged?()
    }
}
