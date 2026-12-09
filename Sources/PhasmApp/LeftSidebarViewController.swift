import AppKit
import PhasmCore

struct GitHistoryViewState: Equatable {
    var commits: [GitCommitSummary] = []
    var isLoading: Bool = false
    var hasMore: Bool = false
    var fileFilterPath: String? = nil
    var expandedCommitHash: String? = nil
    var commitFilesByHash: [String: [GitCommitFileChange]] = [:]
    var loadingCommitFilesHash: String? = nil
    var errorMessage: String? = nil
}

@MainActor
final class LeftSidebarViewController: NSViewController {
    var onToggleSidebar: (() -> Void)?
    var onFocusSection: ((SidebarSection) -> Void)?

    var onSelectProject: ((UUID) -> Void)?
    var onNewProject: (() -> Void)?
    var onRenameProject: (() -> Void)?
    var onDeleteProject: (() -> Void)?
    var onOpenWorkspaceFolder: (() -> Void)?
    var onSectionRatiosChanged: (([SidebarSection: Double]) -> Void)?

    var onSelectWorkspace: ((UUID) -> Void)?
    var onCloseWorkspace: ((UUID) -> Void)?
    var onNewTerminalForWorkspace: ((UUID) -> Void)?
    var onNewFileForWorkspace: ((UUID) -> Void)?
    var onLaunchAgentForWorkspace: ((UUID, AgentPreset) -> Void)?
    var onRevealWorkspaceInFinder: ((UUID) -> Void)?
    var onSelectWorktree: ((WorktreeRowSnapshot) -> Void)?
    var onNewWorktree: ((UUID) -> Void)?
    var onPruneWorktrees: ((UUID) -> Void)?
    var onOpenWorktreeTerminal: ((WorktreeRowSnapshot) -> Void)?
    var onLaunchWorktreeAgent: ((WorktreeRowSnapshot, AgentPreset) -> Void)?
    var onMergeAndRemoveWorktree: ((WorktreeRowSnapshot) -> Void)?
    var onRemoveWorktree: ((WorktreeRowSnapshot) -> Void)?
    var onRevealWorktreeInFinder: ((WorktreeRowSnapshot) -> Void)?
    var onFocusTerminalWork: ((UUID, UUID) -> Void)?
    var onCloseTerminalWork: ((UUID, UUID) -> Void)?

    var onSelectGitTab: ((GitPanelTab) -> Void)?
    var onOpenDiff: ((URL, Bool) -> Void)?
    var onOpenFile: ((URL) -> Void)?
    var openTerminalTargetsProvider: (() -> [(tabID: UUID, title: String)])?
    var onSendFileToTerminal: ((URL, UUID) -> Void)?
    var onStagePaths: (([String]) -> Void)?
    var onUnstagePaths: (([String]) -> Void)?
    var onDiscardEntries: (([(path: String, isUntracked: Bool)]) -> Void)?
    var onCommit: ((String, Bool) -> Void)?
    var onCommitAndPush: ((String) -> Void)?
    var onSwitchBranch: ((String) -> Void)?
    var onCheckoutRemoteBranch: ((String) -> Void)?
    var onNewBranch: (() -> Void)?
    var onNewBranchFrom: ((String) -> Void)?
    var onCreateBranchWithName: ((String, String?) -> Void)?
    var onMergeBranch: ((String) -> Void)?
    var onUpdateBranch: ((String) -> Void)?
    var onRenameBranch: ((String) -> Void)?
    var onDeleteBranch: ((String) -> Void)?
    var onFetch: (() -> Void)?
    var onPull: (() -> Void)?
    var onPush: (() -> Void)?
    var onForcePush: (() -> Void)?
    var onStageAll: (() -> Void)?
    var onUnstageAll: (() -> Void)?
    var onStashChanges: (() -> Void)?
    var onPopStash: ((String?) -> Void)?
    var onApplyStash: ((String) -> Void)?
    var onDropStash: ((String) -> Void)?
    var onOpenGitConsole: (() -> Void)?
    var onLoadMoreHistory: (() -> Void)?
    var onToggleExpandCommit: ((GitCommitSummary) -> Void)?
    var onOpenCommitFileDiff: ((GitCommitSummary, GitCommitFileChange) -> Void)?
    var onOpenTurnDiffFile: ((GitTurnSnapshot, GitTurnDiffFile) -> Void)?
    var onSendCommitToAgent: ((GitCommitSummary) -> Void)?
    var onClearHistoryFileFilter: (() -> Void)?
    var onShowFileHistory: ((URL) -> Void)?
    var onFilterHistoryToFile: ((String) -> Void)?
    var onCheckoutCommit: ((GitCommitSummary) -> Void)?
    var onCherryPickCommit: ((GitCommitSummary) -> Void)?
    var onRevertCommit: ((GitCommitSummary) -> Void)?

    private let headerBar = PhasmTitlebarDragView()
    private let projectPickerButton = ProjectPickerHeaderButton(title: "Phasm")
    private let sidebarToggleButton = PhasmHoverButton(
        symbolName: "sidebar.left",
        lucideName: "panel-left",
        iconSize: 14,
        pointSize: 13,
        weight: .regular,
        cornerRadius: PhasmRadius.s,
        toolTip: "Toggle Sidebar (Cmd+Shift+F12)"
    )
    private let topDivider = PhasmHairlineView(orientation: .horizontal)

    private let sectionsSplitView = PhasmSplitView()

    private let workspacesSectionView = SidebarSectionContainerView(
        title: "Workspaces",
        addSymbolName: "ellipsis",
        addLucideName: "ellipsis",
        addToolTip: "Workspace Options"
    )
    private let workspacesScrollView = NSScrollView()
    private let workspacesTableView = NSTableView()
    private let workspacesContextMenu = NSMenu()

    private let gitPanelCallbacks = GitPanelCallbacks()
    private lazy var gitPanelView = GitPanelContainerView(callbacks: gitPanelCallbacks)
    private let gitSectionHostView = GitSectionHostView()

    private var projects: [PhasmProject] = []
    private var activeProjectID: UUID?
    private var activeProjectName: String = "Phasm"
    private var workspaces: [WorkspaceContext] = []
    private var activeWorkspaceID: UUID?
    private var activeTabID: UUID?
    private var terminalWorks: [TerminalWorkItem] = []
    private var worktreesByWorkspace: [UUID: [WorkspaceWorktreeSummary]] = [:]
    private var workspaceGitStatuses: [UUID: GitRepositoryStatus] = [:]
    private var availableAgents: [AgentPreset] = []
    private static let collapsedWorkspaceIDsDefaultsKey = "phasm.ui.collapsedWorkspaceIDs"
    private static let showNonAgentTerminalsDefaultsKey = "phasm.ui.showNonAgentTerminals"

    private var sidebarRows: [WorkspaceSidebarRow] = []
    private var collapsedTerminalTabIDs: Set<UUID> = []
    private var collapsedWorkspaceIDs: Set<UUID> = {
        let raw = UserDefaults.standard.stringArray(forKey: LeftSidebarViewController.collapsedWorkspaceIDsDefaultsKey) ?? []
        return Set(raw.compactMap(UUID.init(uuidString:)))
    }()
    private var showNonAgentTerminals: Bool = {
        if UserDefaults.standard.object(forKey: LeftSidebarViewController.showNonAgentTerminalsDefaultsKey) == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: LeftSidebarViewController.showNonAgentTerminalsDefaultsKey)
    }()
    private var showAgentStatus: Bool = false
    private var isReloadingTables = false
    private var suppressNextClickAction: (tableID: ObjectIdentifier, row: Int)?
    private var contextMenuWorkspaceID: UUID?
    private var contextMenuWorktree: WorktreeRowSnapshot?
    private var contextMenuTerminal: TerminalWorkItem?

    var gitStagingMode: GitStagingMode = .multiFile {
        didSet {
            guard oldValue != gitStagingMode else { return }
            if isViewLoaded {
                gitPanelView.setGitStagingMode(gitStagingMode)
            }
        }
    }

    func setGitStagingMode(_ mode: GitStagingMode) {
        gitStagingMode = mode
    }

    func setActiveGitTab(_ tab: GitPanelTab) {
        loadViewIfNeeded()
        gitPanelView.setActiveTab(tab)
    }

    private let canonicalSectionOrder: [SidebarSection] = [.workspaces, .git]
    private var visibleSections: Set<SidebarSection> = SidebarSection.defaultVisibleSections.intersection([.workspaces, .git])
    private var sectionHeightRatios: [SidebarSection: CGFloat] = [
        .workspaces: 0.45,
        .git: 0.55,
    ]
    private var visibleSectionWeights: [SidebarSection: CGFloat] = [
        .workspaces: 0.45,
        .git: 0.55,
    ]
    private var didApplyInitialSplitPositions = false
    private var isApplyingSplitLayout = false
    private var workspacesMinHeightConstraint: NSLayoutConstraint?
    private var gitMinHeightConstraint: NSLayoutConstraint?

    override func loadView() {
        view = PhasmFrostedView(frame: .zero)

        setupHeaderBar()
        setupWorkspacesSection()
        setupGitSection()

        sectionsSplitView.isVertical = false
        sectionsSplitView.dividerStyle = .thin
        sectionsSplitView.delegate = self
        sectionsSplitView.translatesAutoresizingMaskIntoConstraints = false
        sectionsSplitView.addArrangedSubview(workspacesSectionView)
        sectionsSplitView.addArrangedSubview(gitSectionHostView)

        view.addSubview(headerBar)
        view.addSubview(topDivider)
        view.addSubview(sectionsSplitView)

        let wsMin = workspacesSectionView.heightAnchor.constraint(greaterThanOrEqualToConstant: 56)
        wsMin.priority = NSLayoutConstraint.Priority(750)
        let gitMin = gitSectionHostView.heightAnchor.constraint(greaterThanOrEqualToConstant: 140)
        gitMin.priority = NSLayoutConstraint.Priority(750)
        workspacesMinHeightConstraint = wsMin
        gitMinHeightConstraint = gitMin

        NSLayoutConstraint.activate([
            headerBar.topAnchor.constraint(equalTo: view.topAnchor),
            headerBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            headerBar.heightAnchor.constraint(equalToConstant: PhasmDesign.titlebarHeight),

            topDivider.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            topDivider.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topDivider.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            sectionsSplitView.topAnchor.constraint(equalTo: topDivider.bottomAnchor),
            sectionsSplitView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            sectionsSplitView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            sectionsSplitView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            wsMin,
            gitMin,
        ])
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        guard !didApplyInitialSplitPositions else { return }
        let totalHeight = sectionsSplitView.bounds.height
        guard totalHeight > 220 else { return }
        didApplyInitialSplitPositions = true
        applySectionDividerPositions()
    }

    func update(
        appState: AppWorkspaceState,
        projects: [PhasmProject],
        activeProjectID: UUID?,
        activeProjectName: String,
        gitStatus: GitRepositoryStatus?,
        branches: [String],
        remoteBranches: [String] = [],
        recentBranches: [String] = [],
        stashes: [GitStashEntry] = [],
        lastTurnSnapshot: GitTurnSnapshot? = nil,
        gitHistory: GitHistoryViewState = GitHistoryViewState(),
        activeGitTab: GitPanelTab? = nil,
        isGitRemoteBusy: Bool = false,
        showAgentStatus: Bool = false,
        gitStagingMode: GitStagingMode? = nil,
        worktreesByWorkspace: [UUID: [WorkspaceWorktreeSummary]] = [:],
        workspaceGitStatuses: [UUID: GitRepositoryStatus] = [:],
        agents: [AgentPreset] = []
    ) {
        loadViewIfNeeded()

        if let gitStagingMode, self.gitStagingMode != gitStagingMode {
            self.gitStagingMode = gitStagingMode
        }

        self.projects = projects
        self.activeProjectID = activeProjectID
        self.activeProjectName = activeProjectName
        self.projectPickerButton.setTitle(activeProjectName)

        let previousSidebarRows = sidebarRows
        let previousShowAgentStatus = self.showAgentStatus
        let previousActiveWorkspaceID = self.activeWorkspaceID
        self.workspaces = appState.workspaces
        self.activeWorkspaceID = appState.activeWorkspaceID
        self.activeTabID = appState.activeWorkspace?.activeTab?.id
        let activeWorkspaceRootURL = appState.activeWorkspace?.rootURL
        self.terminalWorks = appState.allTerminalWorks()
        self.worktreesByWorkspace = worktreesByWorkspace
        self.workspaceGitStatuses = workspaceGitStatuses
        self.availableAgents = agents
        self.showAgentStatus = showAgentStatus
        rebuildSidebarRows()

        applyVisibleSections(appState.visibleSections)

        workspacesSectionView.setFocused(appState.focusedSection == .workspaces)
        gitPanelView.setFocused(appState.focusedSection == .git)

        isReloadingTables = true
        if sidebarRows != previousSidebarRows
            || self.showAgentStatus != previousShowAgentStatus
            || self.activeWorkspaceID != previousActiveWorkspaceID {
            workspacesTableView.reloadData()
        }
        syncWorkspacesTableSelection()
        isReloadingTables = false

        if let activeGitTab {
            gitPanelView.setActiveTab(activeGitTab)
        }
        gitPanelView.updateRepository(
            rootURL: activeWorkspaceRootURL,
            gitStatus: gitStatus,
            localBranches: branches,
            remoteBranches: remoteBranches,
            recentBranches: recentBranches,
            stashes: stashes,
            lastTurnSnapshot: lastTurnSnapshot,
            isRemoteBusy: isGitRemoteBusy
        )
        gitPanelView.updateHistory(gitHistory)
    }

    func revealCommitInHistory(hash: String) {
        loadViewIfNeeded()
        _ = gitPanelView.revealCommit(hash: hash)
    }

    func focusCommitInput() {
        loadViewIfNeeded()
        gitPanelView.focusCommitInput()
    }

    func submitCommitFromShortcut() {
        loadViewIfNeeded()
        gitPanelView.submitCommitFromShortcut()
    }

    func amendCommitFromMenu() {
        loadViewIfNeeded()
        gitPanelView.amendCommitFromMenu()
    }

    func clearCommitMessage() {
        loadViewIfNeeded()
        gitPanelView.clearCommitMessage()
    }

    func applySectionHeightRatios(_ ratios: [SidebarSection: Double]) {
        for section in canonicalSectionOrder {
            if let value = ratios[section], value.isFinite, value > 0 {
                sectionHeightRatios[section] = CGFloat(value)
            }
        }
        let order = visibleSectionOrder
        let sum = order.reduce(CGFloat(0)) { $0 + (sectionHeightRatios[$1] ?? 0.33) }
        visibleSectionWeights.removeAll()
        if sum > 0.01 {
            for section in order {
                visibleSectionWeights[section] = (sectionHeightRatios[section] ?? 0.33) / sum
            }
        } else if !order.isEmpty {
            let equal = 1.0 / CGFloat(order.count)
            for section in order {
                visibleSectionWeights[section] = equal
            }
        }
        if isViewLoaded && didApplyInitialSplitPositions {
            applySectionDividerPositions()
        }
    }

    // MARK: - Private Setup

    private func rebuildSidebarRows() {
        let validTabIDs = Set(terminalWorks.map(\.tabID))
        collapsedTerminalTabIDs.formIntersection(validTabIDs)
        sidebarRows = WorkspaceSidebarBuilder.buildRows(
            workspaces: workspaces,
            activeWorkspaceID: activeWorkspaceID,
            terminalWorks: terminalWorks,
            showAgentStatus: showAgentStatus,
            collapsedTerminalTabIDs: collapsedTerminalTabIDs,
            worktreesByWorkspace: worktreesByWorkspace,
            collapsedWorkspaceIDs: collapsedWorkspaceIDs,
            showNonAgentTerminals: showNonAgentTerminals
        )
    }

    private func reloadWorkspacesSidebar() {
        rebuildSidebarRows()
        isReloadingTables = true
        workspacesTableView.reloadData()
        syncWorkspacesTableSelection()
        isReloadingTables = false
    }

    private func persistCollapsedWorkspaceIDs() {
        let encoded = collapsedWorkspaceIDs.map(\.uuidString).sorted()
        UserDefaults.standard.set(encoded, forKey: Self.collapsedWorkspaceIDsDefaultsKey)
    }

    private func toggleWorkspaceCollapsed(_ workspaceID: UUID) {
        if collapsedWorkspaceIDs.contains(workspaceID) {
            collapsedWorkspaceIDs.remove(workspaceID)
        } else {
            collapsedWorkspaceIDs.insert(workspaceID)
        }
        persistCollapsedWorkspaceIDs()
        reloadWorkspacesSidebar()
    }

    private func expandAllWorkspaces() {
        collapsedWorkspaceIDs.removeAll()
        persistCollapsedWorkspaceIDs()
        reloadWorkspacesSidebar()
    }

    private func collapseAllWorkspaces() {
        let collapsibleIDs = sidebarRows.compactMap { row -> UUID? in
            if case .workspace(let snapshot) = row, snapshot.hasChildren {
                return snapshot.id
            }
            return nil
        }
        collapsedWorkspaceIDs.formUnion(collapsibleIDs)
        persistCollapsedWorkspaceIDs()
        reloadWorkspacesSidebar()
    }

    private func toggleShowNonAgentTerminals() {
        showNonAgentTerminals.toggle()
        UserDefaults.standard.set(showNonAgentTerminals, forKey: Self.showNonAgentTerminalsDefaultsKey)
        reloadWorkspacesSidebar()
    }

    private func syncWorkspacesTableSelection() {
        if let row = WorkspaceSidebarBuilder.selectedRowIndex(
            in: sidebarRows,
            activeWorkspaceID: activeWorkspaceID,
            activeTabID: activeTabID
        ) {
            if workspacesTableView.selectedRow != row {
                workspacesTableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            }
        } else if workspacesTableView.selectedRow != -1 {
            workspacesTableView.deselectAll(nil)
        }
    }

    private func toggleTerminalSubagentsExpanded(tabID: UUID) {
        if collapsedTerminalTabIDs.contains(tabID) {
            collapsedTerminalTabIDs.remove(tabID)
        } else {
            collapsedTerminalTabIDs.insert(tabID)
        }
        rebuildSidebarRows()
        isReloadingTables = true
        workspacesTableView.reloadData()
        syncWorkspacesTableSelection()
        isReloadingTables = false
    }

    private func setupHeaderBar() {
        headerBar.backgroundColor = nil
        headerBar.translatesAutoresizingMaskIntoConstraints = false

        projectPickerButton.onTap = { [weak self] in
            self?.openProjectButtonTapped()
        }

        sidebarToggleButton.target = self
        sidebarToggleButton.action = #selector(sidebarToggleButtonTapped)
        sidebarToggleButton.setContentHuggingPriority(.required, for: .horizontal)
        sidebarToggleButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        headerBar.addSubview(projectPickerButton)
        headerBar.addSubview(sidebarToggleButton)

        NSLayoutConstraint.activate([
            projectPickerButton.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 38),
            projectPickerButton.trailingAnchor.constraint(lessThanOrEqualTo: sidebarToggleButton.leadingAnchor, constant: -6),
            projectPickerButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            projectPickerButton.heightAnchor.constraint(equalToConstant: 26),

            sidebarToggleButton.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -10),
            sidebarToggleButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            sidebarToggleButton.widthAnchor.constraint(equalToConstant: 26),
            sidebarToggleButton.heightAnchor.constraint(equalToConstant: 26),
        ])
    }

    private var visibleSectionOrder: [SidebarSection] {
        canonicalSectionOrder.filter { visibleSections.contains($0) }
    }

    private func minHeightConstraint(for section: SidebarSection) -> NSLayoutConstraint? {
        if section == .workspaces { return workspacesMinHeightConstraint }
        return gitMinHeightConstraint
    }

    private func currentVisibleFractions(for order: [SidebarSection]) -> [SidebarSection: CGFloat] {
        guard !order.isEmpty else { return [:] }
        if didApplyInitialSplitPositions, sectionsSplitView.bounds.height > 120 {
            let heights = order.map { max(0, sectionView(for: $0).bounds.height) }
            let total = heights.reduce(0, +)
            if total > 40 {
                var result: [SidebarSection: CGFloat] = [:]
                for (section, height) in zip(order, heights) {
                    result[section] = height / total
                }
                return result
            }
        }

        let sum = order.reduce(CGFloat(0)) { $0 + (visibleSectionWeights[$1] ?? sectionHeightRatios[$1] ?? 0.33) }
        var result: [SidebarSection: CGFloat] = [:]
        if sum > 0.01 {
            for section in order {
                result[section] = (visibleSectionWeights[section] ?? sectionHeightRatios[section] ?? 0.33) / sum
            }
        } else {
            let equal = 1.0 / CGFloat(order.count)
            for section in order {
                result[section] = equal
            }
        }
        return result
    }

    private func applyVisibleSections(_ rawVisibleSections: Set<SidebarSection>) {
        let newVisibleSections = rawVisibleSections.intersection(Set(canonicalSectionOrder))
        let oldOrder = visibleSectionOrder
        let newOrder = canonicalSectionOrder.filter { newVisibleSections.contains($0) }
        let expectedViews = newOrder.map { sectionView(for: $0) }
        let subviewsMatch = sectionsSplitView.arrangedSubviews.count == expectedViews.count
            && zip(sectionsSplitView.arrangedSubviews, expectedViews).allSatisfy { $0 === $1 }

        guard visibleSections != newVisibleSections || !subviewsMatch else { return }

        if visibleSections != newVisibleSections {
            var nextWeights = currentVisibleFractions(for: oldOrder)

            let hiddenSections = oldOrder.filter { !newVisibleSections.contains($0) }
            for section in hiddenSections {
                let freed = nextWeights.removeValue(forKey: section) ?? 0
                if oldOrder.count >= 2, freed > 0.05 {
                    sectionHeightRatios[section] = min(max(freed, 0.12), 0.70)
                }
                let idx = canonicalSectionOrder.firstIndex(of: section) ?? 0
                let receiver = newOrder.last(where: { (canonicalSectionOrder.firstIndex(of: $0) ?? 0) < idx })
                    ?? newOrder.first
                if let receiver {
                    nextWeights[receiver, default: 0] += freed
                }
            }

            let shownSections = newOrder.filter { !oldOrder.contains($0) }
            for section in shownSections {
                let desired = min(max(sectionHeightRatios[section] ?? 0.27, 0.15), 0.55)
                if nextWeights.isEmpty {
                    nextWeights[section] = 1.0
                } else {
                    let idx = canonicalSectionOrder.firstIndex(of: section) ?? 0
                    let donor = nextWeights.keys
                        .filter { (canonicalSectionOrder.firstIndex(of: $0) ?? 0) < idx }
                        .max(by: { (canonicalSectionOrder.firstIndex(of: $0) ?? 0) < (canonicalSectionOrder.firstIndex(of: $1) ?? 0) })

                    if let donor, let donorWeight = nextWeights[donor], donorWeight - desired >= 0.15 {
                        nextWeights[donor] = donorWeight - desired
                        nextWeights[section] = desired
                    } else {
                        let scale = max(0.1, 1.0 - desired)
                        for key in Array(nextWeights.keys) {
                            nextWeights[key] = (nextWeights[key] ?? 0) * scale
                        }
                        nextWeights[section] = desired
                    }
                }
            }

            let weightSum = newOrder.reduce(CGFloat(0)) { $0 + (nextWeights[$1] ?? 0) }
            visibleSectionWeights.removeAll()
            if weightSum > 0.01 {
                for section in newOrder {
                    visibleSectionWeights[section] = (nextWeights[section] ?? 0) / weightSum
                }
            } else if !newOrder.isEmpty {
                let equal = 1.0 / CGFloat(newOrder.count)
                for section in newOrder {
                    visibleSectionWeights[section] = equal
                }
            }
        }

        visibleSections = newVisibleSections

        isApplyingSplitLayout = true
        for section in canonicalSectionOrder where !newVisibleSections.contains(section) {
            minHeightConstraint(for: section)?.isActive = false
            let v = sectionView(for: section)
            if sectionsSplitView.arrangedSubviews.contains(where: { $0 === v }) {
                sectionsSplitView.removeArrangedSubview(v)
            }
            if v.superview != nil {
                v.removeFromSuperview()
            }
        }

        for (index, section) in newOrder.enumerated() {
            let v = sectionView(for: section)
            v.isHidden = false
            let currentIndex = sectionsSplitView.arrangedSubviews.firstIndex(where: { $0 === v })
            if currentIndex != index {
                if currentIndex != nil {
                    sectionsSplitView.removeArrangedSubview(v)
                    v.removeFromSuperview()
                }
                sectionsSplitView.insertArrangedSubview(v, at: min(index, sectionsSplitView.arrangedSubviews.count))
            }
            minHeightConstraint(for: section)?.isActive = true
        }

        sectionsSplitView.adjustSubviews()
        isApplyingSplitLayout = false

        if didApplyInitialSplitPositions {
            applySectionDividerPositions()
        }
    }

    private func applySectionDividerPositions() {
        let totalHeight = sectionsSplitView.bounds.height
        guard totalHeight > 120 else { return }

        let visibleOrder = visibleSectionOrder
        guard visibleOrder.count >= 2 else { return }

        let dividerThickness = sectionsSplitView.dividerThickness
        let availableHeight = max(0, totalHeight - CGFloat(visibleOrder.count - 1) * dividerThickness)
        let targetHeights = computeSectionHeights(for: visibleOrder, availableHeight: availableHeight)

        isApplyingSplitLayout = true
        defer { isApplyingSplitLayout = false }

        var position: CGFloat = 0
        for index in 0..<(visibleOrder.count - 1) {
            position += targetHeights[visibleOrder[index]] ?? 0
            sectionsSplitView.setPosition(position, ofDividerAt: index)
            position += dividerThickness
        }
    }

    private func minHeight(for section: SidebarSection) -> CGFloat {
        if section == .workspaces { return 56 }
        return 140
    }

    private func sectionView(for section: SidebarSection) -> NSView {
        if section == .workspaces { return workspacesSectionView }
        return gitSectionHostView
    }

    private func computeSectionHeights(for visibleOrder: [SidebarSection], availableHeight: CGFloat) -> [SidebarSection: CGFloat] {
        guard !visibleOrder.isEmpty else { return [:] }
        if visibleOrder.count == 1 {
            return [visibleOrder[0]: availableHeight]
        }

        let ratioSum = visibleOrder.reduce(CGFloat(0)) { $0 + (visibleSectionWeights[$1] ?? sectionHeightRatios[$1] ?? 0.33) }
        let safeSum = ratioSum > 0.01 ? ratioSum : CGFloat(visibleOrder.count)

        let totalMin = visibleOrder.reduce(CGFloat(0)) { $0 + minHeight(for: $1) }
        var heights: [SidebarSection: CGFloat] = [:]

        if availableHeight <= totalMin {
            let safeMin = max(totalMin, 1)
            var used: CGFloat = 0
            for (idx, section) in visibleOrder.enumerated() {
                if idx == visibleOrder.count - 1 {
                    heights[section] = max(0, availableHeight - used)
                } else {
                    let h = floor(availableHeight * (minHeight(for: section) / safeMin))
                    heights[section] = h
                    used += h
                }
            }
            return heights
        }

        for section in visibleOrder {
            let weight = ratioSum > 0.01 ? (visibleSectionWeights[section] ?? sectionHeightRatios[section] ?? 0.33) : 1
            heights[section] = max(minHeight(for: section), floor(availableHeight * (weight / safeSum)))
        }

        var currentSum = visibleOrder.reduce(CGFloat(0)) { $0 + (heights[$1] ?? 0) }
        if currentSum > availableHeight {
            var excess = currentSum - availableHeight
            for section in visibleOrder {
                guard excess > 0 else { break }
                let minH = minHeight(for: section)
                let current = heights[section] ?? minH
                let reducible = max(0, current - minH)
                let delta = min(reducible, excess)
                heights[section] = current - delta
                excess -= delta
            }
            currentSum = visibleOrder.reduce(CGFloat(0)) { $0 + (heights[$1] ?? 0) }
        }

        if let last = visibleOrder.last, currentSum < availableHeight {
            heights[last] = (heights[last] ?? 0) + (availableHeight - currentSum)
        }
        return heights
    }

    private func setupWorkspacesSection() {
        workspacesSectionView.onAddTapped = { [weak self] in
            guard let self else { return }
            self.onFocusSection?(.workspaces)
            if let anchor = self.workspacesSectionView.actionButton {
                self.showWorkspacesOptionsMenu(anchoredTo: anchor)
            }
        }
        workspacesSectionView.onSectionClicked = { [weak self] in
            self?.onFocusSection?(.workspaces)
        }

        configureSidebarTable(
            workspacesTableView,
            scrollView: workspacesScrollView,
            columnID: "WorkspacesColumn",
            rowHeight: 28,
            action: #selector(workspacesTableClicked)
        )
        workspacesContextMenu.delegate = self
        workspacesContextMenu.autoenablesItems = false
        workspacesTableView.menu = workspacesContextMenu

        let body = workspacesSectionView.contentView
        body.addSubview(workspacesScrollView)
        NSLayoutConstraint.activate([
            workspacesScrollView.topAnchor.constraint(equalTo: body.topAnchor),
            workspacesScrollView.leadingAnchor.constraint(equalTo: body.leadingAnchor),
            workspacesScrollView.trailingAnchor.constraint(equalTo: body.trailingAnchor),
            workspacesScrollView.bottomAnchor.constraint(equalTo: body.bottomAnchor),
        ])
    }

    private func setupGitSection() {
        gitPanelCallbacks.onFocusGitSection = { [weak self] in
            self?.onFocusSection?(.git)
        }
        gitPanelCallbacks.onSelectTab = { [weak self] tab in
            self?.onSelectGitTab?(tab)
        }
        gitPanelCallbacks.onOpenDiff = { [weak self] url, staged in
            self?.onOpenDiff?(url, staged)
        }
        gitPanelCallbacks.onOpenFile = { [weak self] url in
            self?.onOpenFile?(url)
        }
        gitPanelCallbacks.openTerminalTargetsProvider = { [weak self] in
            self?.openTerminalTargetsProvider?() ?? []
        }
        gitPanelCallbacks.onSendFileToTerminal = { [weak self] url, tabID in
            self?.onSendFileToTerminal?(url, tabID)
        }
        gitPanelCallbacks.onStagePaths = { [weak self] paths in
            self?.onStagePaths?(paths)
        }
        gitPanelCallbacks.onUnstagePaths = { [weak self] paths in
            self?.onUnstagePaths?(paths)
        }
        gitPanelCallbacks.onDiscardEntries = { [weak self] entries in
            self?.onDiscardEntries?(entries)
        }
        gitPanelCallbacks.onCommit = { [weak self] message, amend in
            self?.onCommit?(message, amend)
        }
        gitPanelCallbacks.onCommitAndPush = { [weak self] message in
            self?.onCommitAndPush?(message)
        }
        gitPanelCallbacks.onSwitchBranch = { [weak self] branch in
            self?.onSwitchBranch?(branch)
        }
        gitPanelCallbacks.onCheckoutRemoteBranch = { [weak self] remoteBranch in
            self?.onCheckoutRemoteBranch?(remoteBranch)
        }
        gitPanelCallbacks.onNewBranch = { [weak self] in
            self?.onNewBranch?()
        }
        gitPanelCallbacks.onNewBranchFrom = { [weak self] baseBranch in
            self?.onNewBranchFrom?(baseBranch)
        }
        gitPanelCallbacks.onCreateBranchWithName = { [weak self] name, baseBranch in
            self?.onCreateBranchWithName?(name, baseBranch)
        }
        gitPanelCallbacks.onMergeBranch = { [weak self] branch in
            self?.onMergeBranch?(branch)
        }
        gitPanelCallbacks.onUpdateBranch = { [weak self] branch in
            self?.onUpdateBranch?(branch)
        }
        gitPanelCallbacks.onRenameBranch = { [weak self] branch in
            self?.onRenameBranch?(branch)
        }
        gitPanelCallbacks.onDeleteBranch = { [weak self] branch in
            self?.onDeleteBranch?(branch)
        }
        gitPanelCallbacks.onFetch = { [weak self] in
            self?.onFetch?()
        }
        gitPanelCallbacks.onPull = { [weak self] in
            self?.onPull?()
        }
        gitPanelCallbacks.onPush = { [weak self] in
            self?.onPush?()
        }
        gitPanelCallbacks.onForcePush = { [weak self] in
            self?.onForcePush?()
        }
        gitPanelCallbacks.onStageAll = { [weak self] in
            self?.onStageAll?()
        }
        gitPanelCallbacks.onUnstageAll = { [weak self] in
            self?.onUnstageAll?()
        }
        gitPanelCallbacks.onStashChanges = { [weak self] in
            self?.onStashChanges?()
        }
        gitPanelCallbacks.onPopStash = { [weak self] ref in
            self?.onPopStash?(ref)
        }
        gitPanelCallbacks.onApplyStash = { [weak self] ref in
            self?.onApplyStash?(ref)
        }
        gitPanelCallbacks.onDropStash = { [weak self] ref in
            self?.onDropStash?(ref)
        }
        gitPanelCallbacks.onOpenGitConsole = { [weak self] in
            self?.onOpenGitConsole?()
        }
        gitPanelCallbacks.onLoadMoreHistory = { [weak self] in
            self?.onLoadMoreHistory?()
        }
        gitPanelCallbacks.onToggleExpandCommit = { [weak self] commit in
            self?.onToggleExpandCommit?(commit)
        }
        gitPanelCallbacks.onOpenCommitFileDiff = { [weak self] commit, file in
            self?.onOpenCommitFileDiff?(commit, file)
        }
        gitPanelCallbacks.onOpenTurnDiffFile = { [weak self] snapshot, file in
            self?.onOpenTurnDiffFile?(snapshot, file)
        }
        gitPanelCallbacks.onSendCommitToAgent = { [weak self] commit in
            self?.onSendCommitToAgent?(commit)
        }
        gitPanelCallbacks.onClearHistoryFileFilter = { [weak self] in
            self?.onClearHistoryFileFilter?()
        }
        gitPanelCallbacks.onShowFileHistory = { [weak self] url in
            self?.onShowFileHistory?(url)
        }
        gitPanelCallbacks.onFilterHistoryToFile = { [weak self] path in
            self?.onFilterHistoryToFile?(path)
        }
        gitPanelCallbacks.onCheckoutCommit = { [weak self] commit in
            self?.onCheckoutCommit?(commit)
        }
        gitPanelCallbacks.onCherryPickCommit = { [weak self] commit in
            self?.onCherryPickCommit?(commit)
        }
        gitPanelCallbacks.onRevertCommit = { [weak self] commit in
            self?.onRevertCommit?(commit)
        }

        gitPanelView.setGitStagingMode(gitStagingMode)

        gitSectionHostView.onSectionClicked = { [weak self] in
            self?.onFocusSection?(.git)
        }
        gitSectionHostView.onPerformKeyEquivalent = { [weak self] event in
            self?.gitPanelView.handleKeyEquivalent(event) ?? false
        }
        gitSectionHostView.addSubview(gitPanelView)
        NSLayoutConstraint.activate([
            gitPanelView.topAnchor.constraint(equalTo: gitSectionHostView.topAnchor),
            gitPanelView.leadingAnchor.constraint(equalTo: gitSectionHostView.leadingAnchor),
            gitPanelView.trailingAnchor.constraint(equalTo: gitSectionHostView.trailingAnchor),
            gitPanelView.bottomAnchor.constraint(equalTo: gitSectionHostView.bottomAnchor),
        ])
    }

    private func configureSidebarTable(
        _ tableView: NSTableView,
        scrollView: NSScrollView,
        columnID: String,
        rowHeight: CGFloat,
        action: Selector
    ) {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(columnID))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = rowHeight
        tableView.backgroundColor = .clear
        tableView.intercellSpacing = NSSize(width: 0, height: 0)
        tableView.style = .plain
        tableView.selectionHighlightStyle = .regular
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = action

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    // MARK: - Actions

    @objc private func sidebarToggleButtonTapped() {
        onToggleSidebar?()
    }

    @objc private func openProjectButtonTapped() {
        let menu = NSMenu()
        menu.autoenablesItems = false

        var displayedProjects = Array(projects.prefix(10))
        if let activeProjectID,
           !displayedProjects.contains(where: { $0.id == activeProjectID }),
           let activeProject = projects.first(where: { $0.id == activeProjectID }) {
            displayedProjects[displayedProjects.count - 1] = activeProject
        }

        for project in displayedProjects {
            let item = NSMenuItem(
                title: project.name,
                action: #selector(projectMenuSelected(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = project.id
            item.state = (project.id == activeProjectID) ? .on : .off
            menu.addItem(item)
        }

        if !projects.isEmpty {
            menu.addItem(.separator())
        }

        let newProjectItem = NSMenuItem(
            title: "New Project...",
            action: #selector(newProjectMenuTapped),
            keyEquivalent: ""
        )
        newProjectItem.target = self
        menu.addItem(newProjectItem)

        let addWorkspaceItem = NSMenuItem(
            title: "Add Workspace Folder...",
            action: #selector(openWorkspaceTapped),
            keyEquivalent: ""
        )
        addWorkspaceItem.target = self
        menu.addItem(addWorkspaceItem)

        let renameItem = NSMenuItem(
            title: "Rename Project...",
            action: #selector(renameProjectMenuTapped),
            keyEquivalent: ""
        )
        renameItem.target = self
        menu.addItem(renameItem)

        let deleteItem = NSMenuItem(
            title: "Delete Project",
            action: #selector(deleteProjectMenuTapped),
            keyEquivalent: ""
        )
        deleteItem.target = self
        deleteItem.isEnabled = projects.count > 1
        menu.addItem(deleteItem)

        let anchor = NSPoint(x: 0, y: projectPickerButton.bounds.height + 4)
        menu.popUp(positioning: nil, at: anchor, in: projectPickerButton)
    }

    @objc private func projectMenuSelected(_ sender: NSMenuItem) {
        guard let projectID = sender.representedObject as? UUID else { return }
        onSelectProject?(projectID)
    }

    @objc private func newProjectMenuTapped() {
        onNewProject?()
    }

    @objc private func openWorkspaceTapped() {
        onOpenWorkspaceFolder?()
    }

    @objc private func renameProjectMenuTapped() {
        onRenameProject?()
    }

    @objc private func deleteProjectMenuTapped() {
        onDeleteProject?()
    }

    private func consumeSuppressedClick(for tableView: NSTableView, row: Int) -> Bool {
        guard let suppressed = suppressNextClickAction,
              suppressed.tableID == ObjectIdentifier(tableView),
              suppressed.row == row
        else {
            return false
        }
        suppressNextClickAction = nil
        return true
    }

    private func recordSelectionHandled(for tableView: NSTableView, row: Int) {
        let token = (tableID: ObjectIdentifier(tableView), row: row)
        suppressNextClickAction = token
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  let current = self.suppressNextClickAction,
                  current.tableID == token.tableID,
                  current.row == token.row
            else {
                return
            }
            self.suppressNextClickAction = nil
        }
    }

    private func dispatchSidebarRowSelection(at row: Int) {
        guard sidebarRows.indices.contains(row) else { return }
        switch sidebarRows[row] {
        case .workspace(let snapshot):
            onSelectWorkspace?(snapshot.id)
        case .worktree(let snapshot):
            onSelectWorktree?(snapshot)
        case .terminal(let item, _):
            onFocusTerminalWork?(item.workspaceID, item.tabID)
        case .subagent(let parentTabID, let workspaceID, _):
            onFocusTerminalWork?(workspaceID, parentTabID)
        }
    }

    @objc private func workspacesTableClicked() {
        let row = workspacesTableView.clickedRow
        guard !consumeSuppressedClick(for: workspacesTableView, row: row) else { return }
        onFocusSection?(.workspaces)
        dispatchSidebarRowSelection(at: row)
    }

    private func showWorkspacesOptionsMenu(anchoredTo anchorView: NSView) {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let openFolderItem = NSMenuItem(
            title: "Open Workspace Folder…",
            action: #selector(openWorkspaceTapped),
            keyEquivalent: "o"
        )
        openFolderItem.keyEquivalentModifierMask = [.command]
        openFolderItem.target = self
        menu.addItem(openFolderItem)

        menu.addItem(.separator())

        let workspaceSnapshots = sidebarRows.compactMap { row -> WorkspaceRowSnapshot? in
            if case .workspace(let snapshot) = row { return snapshot }
            return nil
        }
        let hasCollapsedWorkspace = workspaceSnapshots.contains { $0.hasChildren && $0.isCollapsed }
        let hasExpandedWorkspace = workspaceSnapshots.contains { $0.hasChildren && !$0.isCollapsed }

        let expandAllItem = NSMenuItem(
            title: "Expand All Workspaces",
            action: #selector(workspacesMenuExpandAllTapped),
            keyEquivalent: ""
        )
        expandAllItem.target = self
        expandAllItem.isEnabled = hasCollapsedWorkspace
        menu.addItem(expandAllItem)

        let collapseAllItem = NSMenuItem(
            title: "Collapse All Workspaces",
            action: #selector(workspacesMenuCollapseAllTapped),
            keyEquivalent: ""
        )
        collapseAllItem.target = self
        collapseAllItem.isEnabled = hasExpandedWorkspace
        menu.addItem(collapseAllItem)

        menu.addItem(.separator())

        let showNonAgentItem = NSMenuItem(
            title: "Show Non-Agent Terminals",
            action: #selector(workspacesMenuToggleShowNonAgentTerminalsTapped),
            keyEquivalent: ""
        )
        showNonAgentItem.target = self
        showNonAgentItem.state = showNonAgentTerminals ? .on : .off
        menu.addItem(showNonAgentItem)

        let anchor = NSPoint(x: 0, y: anchorView.bounds.height + 4)
        menu.popUp(positioning: nil, at: anchor, in: anchorView)
    }

    @objc private func workspacesMenuExpandAllTapped() {
        expandAllWorkspaces()
    }

    @objc private func workspacesMenuCollapseAllTapped() {
        collapseAllWorkspaces()
    }

    @objc private func workspacesMenuToggleShowNonAgentTerminalsTapped() {
        toggleShowNonAgentTerminals()
    }

    @objc private func contextMenuNewTerminalForWorkspace() {
        guard let workspaceID = contextMenuWorkspaceID else { return }
        onNewTerminalForWorkspace?(workspaceID)
    }

    @objc private func contextMenuNewFileForWorkspace() {
        guard let workspaceID = contextMenuWorkspaceID else { return }
        onNewFileForWorkspace?(workspaceID)
    }

    @objc private func contextMenuLaunchWorkspaceAgent(_ sender: NSMenuItem) {
        guard let workspaceID = contextMenuWorkspaceID,
              let agentID = sender.representedObject as? String,
              let agent = availableAgents.first(where: { $0.id == agentID })
        else { return }
        onLaunchAgentForWorkspace?(workspaceID, agent)
    }

    @objc private func contextMenuRevealWorkspaceInFinder() {
        guard let workspaceID = contextMenuWorkspaceID else { return }
        onRevealWorkspaceInFinder?(workspaceID)
    }

    @objc private func contextMenuCloseWorkspace() {
        guard let workspaceID = contextMenuWorkspaceID else { return }
        onCloseWorkspace?(workspaceID)
    }

    @objc private func contextMenuNewWorktree() {
        guard let workspaceID = contextMenuWorkspaceID else { return }
        onNewWorktree?(workspaceID)
    }

    @objc private func contextMenuPruneWorktrees() {
        guard let workspaceID = contextMenuWorkspaceID else { return }
        onPruneWorktrees?(workspaceID)
    }

    @objc private func contextMenuOpenWorktreeTerminal() {
        guard let worktree = contextMenuWorktree else { return }
        onOpenWorktreeTerminal?(worktree)
    }

    @objc private func contextMenuLaunchWorktreeAgent(_ sender: NSMenuItem) {
        guard let worktree = contextMenuWorktree,
              let agentID = sender.representedObject as? String,
              let agent = availableAgents.first(where: { $0.id == agentID })
        else { return }
        onLaunchWorktreeAgent?(worktree, agent)
    }

    @objc private func contextMenuMergeAndRemoveWorktree() {
        guard let worktree = contextMenuWorktree else { return }
        onMergeAndRemoveWorktree?(worktree)
    }

    @objc private func contextMenuRemoveWorktree() {
        guard let worktree = contextMenuWorktree else { return }
        onRemoveWorktree?(worktree)
    }

    @objc private func contextMenuRevealWorktreeInFinder() {
        guard let worktree = contextMenuWorktree else { return }
        onRevealWorktreeInFinder?(worktree)
    }

    @objc private func contextMenuToggleTerminalSubagents() {
        guard let item = contextMenuTerminal else { return }
        toggleTerminalSubagentsExpanded(tabID: item.tabID)
    }

    @objc private func contextMenuCloseTerminal() {
        guard let item = contextMenuTerminal else { return }
        onCloseTerminalWork?(item.workspaceID, item.tabID)
    }

    @objc private func contextMenuCloseOtherTerminals() {
        guard let item = contextMenuTerminal else { return }
        let otherTabIDs = terminalWorks
            .filter { $0.workspaceID == item.workspaceID && $0.tabID != item.tabID }
            .map(\.tabID)
        for tabID in otherTabIDs {
            onCloseTerminalWork?(item.workspaceID, tabID)
        }
    }

    private func populateWorkspaceContextMenu(_ menu: NSMenu, snapshot: WorkspaceRowSnapshot) {
        contextMenuWorkspaceID = snapshot.id
        let isGitRepo = workspaceGitStatuses[snapshot.id] != nil
            || !(worktreesByWorkspace[snapshot.id] ?? []).isEmpty

        let newTerminalItem = NSMenuItem(
            title: "New Terminal",
            action: #selector(contextMenuNewTerminalForWorkspace),
            keyEquivalent: ""
        )
        newTerminalItem.target = self
        menu.addItem(newTerminalItem)

        let newFileItem = NSMenuItem(
            title: "New File",
            action: #selector(contextMenuNewFileForWorkspace),
            keyEquivalent: ""
        )
        newFileItem.target = self
        menu.addItem(newFileItem)

        let launchAgentItem = NSMenuItem(title: "Launch Agent", action: nil, keyEquivalent: "")
        let agentSubmenu = NSMenu()
        agentSubmenu.autoenablesItems = false
        if availableAgents.isEmpty {
            let emptyItem = NSMenuItem(title: "No Configured Agents", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            agentSubmenu.addItem(emptyItem)
        } else {
            for agent in availableAgents {
                let item = NSMenuItem(
                    title: agent.name,
                    action: #selector(contextMenuLaunchWorkspaceAgent(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = agent.id
                agentSubmenu.addItem(item)
            }
        }
        launchAgentItem.submenu = agentSubmenu
        launchAgentItem.isEnabled = !availableAgents.isEmpty
        menu.addItem(launchAgentItem)

        menu.addItem(.separator())

        let newWorktreeItem = NSMenuItem(
            title: "New Worktree…",
            action: #selector(contextMenuNewWorktree),
            keyEquivalent: ""
        )
        newWorktreeItem.target = self
        newWorktreeItem.isEnabled = isGitRepo
        menu.addItem(newWorktreeItem)

        let pruneItem = NSMenuItem(
            title: "Prune Stale Worktrees",
            action: #selector(contextMenuPruneWorktrees),
            keyEquivalent: ""
        )
        pruneItem.target = self
        pruneItem.isEnabled = isGitRepo
        menu.addItem(pruneItem)

        menu.addItem(.separator())

        let revealItem = NSMenuItem(
            title: "Reveal in Finder",
            action: #selector(contextMenuRevealWorkspaceInFinder),
            keyEquivalent: ""
        )
        revealItem.target = self
        menu.addItem(revealItem)

        let closeItem = NSMenuItem(
            title: "Close Workspace",
            action: #selector(contextMenuCloseWorkspace),
            keyEquivalent: ""
        )
        closeItem.target = self
        menu.addItem(closeItem)
    }

    private func populateWorktreeContextMenu(_ menu: NSMenu, snapshot: WorktreeRowSnapshot) {
        contextMenuWorktree = snapshot
        let parentBranchInfo = workspaceGitStatuses[snapshot.parentWorkspaceID]?.branch
        let parentBranch = parentBranchInfo?.isDetached == true ? nil : parentBranchInfo?.head
        let model = WorktreeContextMenuModel(worktree: snapshot, parentBranch: parentBranch)

        let openTerminalItem = NSMenuItem(
            title: "Open Terminal",
            action: #selector(contextMenuOpenWorktreeTerminal),
            keyEquivalent: ""
        )
        openTerminalItem.target = self
        openTerminalItem.isEnabled = model.canOpenTerminal
        menu.addItem(openTerminalItem)

        let launchAgentItem = NSMenuItem(title: "Launch Agent", action: nil, keyEquivalent: "")
        let agentSubmenu = NSMenu()
        agentSubmenu.autoenablesItems = false
        if availableAgents.isEmpty {
            let emptyItem = NSMenuItem(title: "No Configured Agents", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            agentSubmenu.addItem(emptyItem)
        } else {
            for agent in availableAgents {
                let item = NSMenuItem(
                    title: agent.name,
                    action: #selector(contextMenuLaunchWorktreeAgent(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = agent.id
                item.isEnabled = model.canLaunchAgent
                agentSubmenu.addItem(item)
            }
        }
        launchAgentItem.submenu = agentSubmenu
        launchAgentItem.isEnabled = model.canLaunchAgent && !availableAgents.isEmpty
        menu.addItem(launchAgentItem)

        menu.addItem(.separator())

        let mergeItem = NSMenuItem(
            title: model.mergeMenuTitle,
            action: #selector(contextMenuMergeAndRemoveWorktree),
            keyEquivalent: ""
        )
        mergeItem.target = self
        mergeItem.isEnabled = model.canMergeAndRemove
        menu.addItem(mergeItem)

        let removeItem = NSMenuItem(
            title: "Remove Worktree",
            action: #selector(contextMenuRemoveWorktree),
            keyEquivalent: ""
        )
        removeItem.target = self
        removeItem.isEnabled = model.canRemove
        menu.addItem(removeItem)

        menu.addItem(.separator())

        let revealItem = NSMenuItem(
            title: "Reveal in Finder",
            action: #selector(contextMenuRevealWorktreeInFinder),
            keyEquivalent: ""
        )
        revealItem.target = self
        revealItem.isEnabled = model.canRevealInFinder
        menu.addItem(revealItem)
    }

    private func populateTerminalContextMenu(_ menu: NSMenu, item: TerminalWorkItem, isExpanded: Bool) {
        contextMenuTerminal = item

        let useAgentChrome = item.session.agentState.shouldShowStatusChrome(agentControlEnabled: showAgentStatus)
        if useAgentChrome && !item.session.agentState.subagents.isEmpty {
            let toggleSubagentsItem = NSMenuItem(
                title: isExpanded ? "Collapse Subagents" : "Expand Subagents",
                action: #selector(contextMenuToggleTerminalSubagents),
                keyEquivalent: ""
            )
            toggleSubagentsItem.target = self
            menu.addItem(toggleSubagentsItem)
            menu.addItem(.separator())
        }

        let closeItem = NSMenuItem(
            title: "Close Terminal",
            action: #selector(contextMenuCloseTerminal),
            keyEquivalent: ""
        )
        closeItem.target = self
        menu.addItem(closeItem)

        let otherTerminalsCount = terminalWorks.filter {
            $0.workspaceID == item.workspaceID && $0.tabID != item.tabID
        }.count
        let closeOthersItem = NSMenuItem(
            title: "Close Other Terminals",
            action: #selector(contextMenuCloseOtherTerminals),
            keyEquivalent: ""
        )
        closeOthersItem.target = self
        closeOthersItem.isEnabled = otherTerminalsCount > 0
        menu.addItem(closeOthersItem)
    }
}

extension LeftSidebarViewController: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === workspacesContextMenu else { return }
        menu.removeAllItems()
        contextMenuWorkspaceID = nil
        contextMenuWorktree = nil
        contextMenuTerminal = nil

        let row = workspacesTableView.clickedRow
        guard sidebarRows.indices.contains(row) else { return }

        switch sidebarRows[row] {
        case .workspace(let snapshot):
            populateWorkspaceContextMenu(menu, snapshot: snapshot)
        case .worktree(let snapshot):
            populateWorktreeContextMenu(menu, snapshot: snapshot)
        case .terminal(let item, let isExpanded):
            populateTerminalContextMenu(menu, item: item, isExpanded: isExpanded)
        case .subagent:
            break
        }
    }
}

extension LeftSidebarViewController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        sidebarRows.count
    }

    private func workspaceTopInset(at row: Int) -> CGFloat {
        guard row > 0, sidebarRows.indices.contains(row), case .workspace = sidebarRows[row] else {
            return 0
        }
        return WorkspaceTreeMetrics.interWorkspaceGap
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard sidebarRows.indices.contains(row) else { return 28 }
        switch sidebarRows[row] {
        case .workspace:
            return 30 + workspaceTopInset(at: row)
        case .worktree:
            return 26
        case .terminal(let item, _):
            if item.session.agentState.shouldShowStatusChrome(agentControlEnabled: showAgentStatus),
               let subtitle = item.session.agentState.displaySubtitle,
               !subtitle.isEmpty {
                return 46
            }
            return 30
        case .subagent:
            return 24
        }
    }

    private func isRowInActiveWorkspace(at row: Int) -> Bool {
        if WorkspaceSidebarBuilder.isInActiveWorkspace(
            at: row,
            in: sidebarRows,
            activeWorkspaceID: activeWorkspaceID
        ) {
            return true
        }
        guard sidebarRows.indices.contains(row),
              case .workspace(let snapshot) = sidebarRows[row],
              let activeWorkspaceID else {
            return false
        }
        return workspaces.first(where: { $0.id == activeWorkspaceID })?.parentWorkspaceID == snapshot.id
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        PhasmRoundedSelectionRowView(topInset: workspaceTopInset(at: row))
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard sidebarRows.indices.contains(row) else { return nil }
        let guideState = WorkspaceSidebarBuilder.treeGuideState(at: row, in: sidebarRows)
        let isInActiveWorkspace = isRowInActiveWorkspace(at: row)
        switch sidebarRows[row] {
        case .workspace(let snapshot):
            let id = NSUserInterfaceItemIdentifier("WorkspaceRowCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? WorkspaceRowCellView)
                ?? WorkspaceRowCellView(identifier: id)
            cell.configure(
                snapshot: snapshot,
                isActiveWorkspace: isInActiveWorkspace,
                topInset: workspaceTopInset(at: row),
                onToggleCollapse: { [weak self] in
                    self?.toggleWorkspaceCollapsed(snapshot.id)
                }
            )
            return cell
        case .worktree(let snapshot):
            let id = NSUserInterfaceItemIdentifier("WorktreeRowCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? WorktreeRowCellView)
                ?? WorktreeRowCellView(identifier: id)
            cell.configure(
                snapshot: snapshot,
                guideState: guideState,
                isInActiveWorkspace: isInActiveWorkspace
            )
            return cell
        case .terminal(let item, let isExpanded):
            let id = NSUserInterfaceItemIdentifier("TerminalWorkRowCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? TerminalWorkRowCellView)
                ?? TerminalWorkRowCellView(identifier: id)
            cell.configure(
                item: item,
                showAgentStatus: showAgentStatus,
                isExpanded: isExpanded,
                guideState: guideState,
                isNestedUnderWorktree: WorkspaceSidebarBuilder.isNestedUnderWorktree(at: row, in: sidebarRows),
                isInActiveWorkspace: isInActiveWorkspace,
                onToggleExpand: { [weak self] in
                    self?.toggleTerminalSubagentsExpanded(tabID: item.tabID)
                }
            )
            return cell
        case .subagent(_, _, let subagent):
            let id = NSUserInterfaceItemIdentifier("TerminalSubagentRowCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? TerminalSubagentRowCellView)
                ?? TerminalSubagentRowCellView(identifier: id)
            cell.configure(
                subagent: subagent,
                guideState: guideState,
                isNestedUnderWorktree: WorkspaceSidebarBuilder.isNestedUnderWorktree(at: row, in: sidebarRows),
                isInActiveWorkspace: isInActiveWorkspace
            )
            return cell
        }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        true
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isReloadingTables, let tableView = notification.object as? NSTableView else { return }
        guard tableView === workspacesTableView else { return }
        let row = workspacesTableView.selectedRow
        guard sidebarRows.indices.contains(row) else { return }
        recordSelectionHandled(for: tableView, row: row)
        onFocusSection?(.workspaces)
        dispatchSidebarRowSelection(at: row)
    }
}

extension LeftSidebarViewController: NSSplitViewDelegate {
    func splitView(_ splitView: NSSplitView, canCollapseSubview subview: NSView) -> Bool {
        false
    }

    func splitView(_ splitView: NSSplitView, shouldHideDividerAt dividerIndex: Int) -> Bool {
        false
    }

    func splitView(
        _ splitView: NSSplitView,
        constrainSplitPosition proposedPosition: CGFloat,
        ofSubviewAt dividerIndex: Int
    ) -> CGFloat {
        let totalHeight = splitView.bounds.height
        let d = splitView.dividerThickness
        let order = visibleSectionOrder
        guard totalHeight > 0, dividerIndex >= 0, dividerIndex < order.count - 1 else {
            return proposedPosition
        }

        let topOffset: CGFloat = dividerIndex == 0
            ? 0
            : (sectionView(for: order[dividerIndex - 1]).frame.maxY + d)
        let minPos = topOffset + minHeight(for: order[dividerIndex])

        let maxPos: CGFloat
        if dividerIndex == order.count - 2 {
            maxPos = totalHeight - d - minHeight(for: order[dividerIndex + 1])
        } else {
            let nextBottom = min(
                sectionView(for: order[dividerIndex + 1]).frame.maxY,
                totalHeight - d - minHeight(for: order[dividerIndex + 2])
            )
            maxPos = nextBottom - d - minHeight(for: order[dividerIndex + 1])
        }

        return min(max(proposedPosition, minPos), max(minPos, maxPos))
    }

    func splitView(_ splitView: NSSplitView, resizeSubviewsWithOldSize oldSize: NSSize) {
        let bounds = splitView.bounds
        let width = bounds.width
        let totalHeight = bounds.height
        guard width > 0, totalHeight > 0 else { return }

        isApplyingSplitLayout = true
        defer { isApplyingSplitLayout = false }

        let visibleOrder = visibleSectionOrder
        guard !visibleOrder.isEmpty else { return }

        if visibleOrder.count == 1 {
            sectionView(for: visibleOrder[0]).frame = bounds
            return
        }

        let d = splitView.dividerThickness
        let availableHeight = max(0, totalHeight - CGFloat(visibleOrder.count - 1) * d)
        let heights = computeSectionHeights(for: visibleOrder, availableHeight: availableHeight)

        var y: CGFloat = 0
        for section in visibleOrder {
            let v = sectionView(for: section)
            let h = heights[section] ?? 0
            v.frame = NSRect(x: 0, y: y, width: width, height: h)
            y += h + d
        }
    }

    func splitViewDidResizeSubviews(_ notification: Notification) {
        guard !isApplyingSplitLayout,
              didApplyInitialSplitPositions,
              sectionsSplitView.bounds.height > 120
        else {
            return
        }

        let order = visibleSectionOrder
        guard order.count >= 2 else { return }

        let pairs = order.map { ($0, sectionView(for: $0)) }
        let totalVisibleHeight = pairs.reduce(CGFloat(0)) { $0 + $1.1.bounds.height }
        guard totalVisibleHeight > 40 else { return }

        let budget = pairs.reduce(CGFloat(0)) { $0 + (sectionHeightRatios[$1.0] ?? 0.33) }
        let safeBudget = budget > 0.01 ? budget : 1.0
        for (section, sectionView) in pairs {
            let fraction = sectionView.bounds.height / totalVisibleHeight
            visibleSectionWeights[section] = fraction
            sectionHeightRatios[section] = safeBudget * fraction
        }

        var updated: [SidebarSection: Double] = [:]
        for (section, ratio) in sectionHeightRatios {
            updated[section] = Double(ratio)
        }
        onSectionRatiosChanged?(updated)
    }
}

@MainActor
private final class GitSectionHostView: NSView {
    var onSectionClicked: (() -> Void)?
    var onPerformKeyEquivalent: ((NSEvent) -> Bool)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseDown(with event: NSEvent) {
        onSectionClicked?()
        super.mouseDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let onPerformKeyEquivalent, onPerformKeyEquivalent(event) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
private final class ProjectPickerHeaderButton: NSControl, PhasmThemeRefreshable {
    var onTap: (() -> Void)?

    private let titleLabel = NSTextField(labelWithString: "")
    private let chevronView = NSImageView()
    private var isHovered = false
    private var hoverTrackingArea: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init(title: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.s
        translatesAutoresizingMaskIntoConstraints = false
        toolTip = "Switch Project"

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.usesSingleLineMode = true
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        chevronView.image = PhasmIcons.lucide("chevron-down", size: 12, fallbackSymbol: "chevron.down")
        chevronView.imageScaling = .scaleProportionallyDown
        chevronView.translatesAutoresizingMaskIntoConstraints = false
        chevronView.setContentHuggingPriority(.required, for: .horizontal)
        chevronView.setContentCompressionResistancePriority(.required, for: .horizontal)

        addSubview(titleLabel)
        addSubview(chevronView)

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            chevronView.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 4),
            chevronView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            chevronView.centerYAnchor.constraint(equalTo: centerYAnchor),
            chevronView.widthAnchor.constraint(equalToConstant: 12),
            chevronView.heightAnchor.constraint(equalToConstant: 12),
        ])

        refreshTheme()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setTitle(_ title: String) {
        if titleLabel.stringValue != title {
            titleLabel.stringValue = title
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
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

        if let window {
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            let inside = bounds.contains(point)
            if isHovered != inside {
                isHovered = inside
                refreshTheme()
            }
        } else if isHovered {
            isHovered = false
            refreshTheme()
        }
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        refreshTheme()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        refreshTheme()
    }

    override func mouseDown(with event: NSEvent) {
        onTap?()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTheme()
    }

    func refreshTheme() {
        titleLabel.textColor = PhasmColors.textPrimary
        chevronView.contentTintColor = isHovered ? PhasmColors.textPrimary : PhasmColors.textSecondary
        layer?.backgroundColor = isHovered
            ? PhasmColors.pillHover.resolvedCGColor(in: self)
            : NSColor.clear.cgColor
    }
}

@MainActor
private final class SidebarSectionContainerView: NSView, PhasmThemeRefreshable {
    var onAddTapped: (() -> Void)?
    var onSectionClicked: (() -> Void)?
    var onPerformKeyEquivalent: ((NSEvent) -> Bool)?
    var onRefreshTheme: (() -> Void)?

    let contentView = NSView()
    var actionButton: NSView? { addButton }
    private let headerView = NSView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let addButton: PhasmHoverButton?
    private var trailingAccessoryView: NSView?
    private var isFocused = false

    init(title: String, addSymbolName: String? = nil, addLucideName: String? = nil, addToolTip: String? = nil) {
        if addSymbolName != nil || addLucideName != nil {
            self.addButton = PhasmHoverButton(
                symbolName: addSymbolName,
                lucideName: addLucideName,
                iconSize: 13,
                pointSize: 12,
                weight: .regular,
                cornerRadius: PhasmRadius.xs,
                toolTip: addToolTip
            )
        } else {
            self.addButton = nil
        }

        super.init(frame: .zero)
        clipsToBounds = true

        headerView.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 12, weight: .medium)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        contentView.translatesAutoresizingMaskIntoConstraints = false

        headerView.addSubview(titleLabel)
        if let addButton {
            addButton.target = self
            addButton.action = #selector(addClicked)
            headerView.addSubview(addButton)
        }

        addSubview(headerView)
        addSubview(contentView)

        var constraints: [NSLayoutConstraint] = [
            headerView.topAnchor.constraint(equalTo: topAnchor),
            headerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerView.heightAnchor.constraint(equalToConstant: 28),

            titleLabel.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: PhasmSpacing.sm),
            titleLabel.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),

            contentView.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            contentView.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ]

        if let addButton {
            constraints.append(contentsOf: [
                addButton.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -PhasmSpacing.s),
                addButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
                addButton.widthAnchor.constraint(equalToConstant: 22),
                addButton.heightAnchor.constraint(equalToConstant: 22),
            ])
        }

        NSLayoutConstraint.activate(constraints)
        applyFocusAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseDown(with event: NSEvent) {
        onSectionClicked?()
        super.mouseDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let onPerformKeyEquivalent, onPerformKeyEquivalent(event) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    func setHeaderTrailingAccessory(_ accessoryView: NSView) {
        trailingAccessoryView?.removeFromSuperview()
        trailingAccessoryView = accessoryView
        accessoryView.translatesAutoresizingMaskIntoConstraints = false
        headerView.addSubview(accessoryView)

        let trailingConstraint: NSLayoutConstraint
        if let addButton {
            trailingConstraint = accessoryView.trailingAnchor.constraint(
                equalTo: addButton.leadingAnchor,
                constant: -PhasmSpacing.xs
            )
        } else {
            trailingConstraint = accessoryView.trailingAnchor.constraint(
                equalTo: headerView.trailingAnchor,
                constant: -PhasmSpacing.sm
            )
        }

        NSLayoutConstraint.activate([
            accessoryView.leadingAnchor.constraint(
                greaterThanOrEqualTo: titleLabel.trailingAnchor,
                constant: PhasmSpacing.xs
            ),
            trailingConstraint,
            accessoryView.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
        ])
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyFocusAppearance()
    }

    func setFocused(_ focused: Bool) {
        guard isFocused != focused else { return }
        isFocused = focused
        applyFocusAppearance()
    }

    func refreshTheme() {
        applyFocusAppearance()
        onRefreshTheme?()
    }

    private func applyFocusAppearance() {
        titleLabel.textColor = isFocused ? PhasmColors.textPrimary : PhasmColors.textSecondary
    }

    @objc private func addClicked() {
        onAddTapped?()
    }
}

private enum WorkspaceTreeMetrics {
    static let folderButtonLeading: CGFloat = 14
    static let folderButtonSize: CGFloat = 20
    static let guideLeading: CGFloat = floor(folderButtonLeading + (folderButtonSize / 2))
    static let level0GuideX: CGFloat = guideLeading
    static let depth1ContentLeading: CGFloat = 36
    static let level1GuideX: CGFloat = floor(depth1ContentLeading + 6.5)
    static let depth2ContentLeading: CGFloat = 54
    static let level2GuideX: CGFloat = floor(depth2ContentLeading + 6.5)
    static let depth3ContentLeading: CGFloat = 70
    static let guideXByLevel: [CGFloat] = [level0GuideX, level1GuideX, level2GuideX]
    static let interWorkspaceGap: CGFloat = 6
}

@MainActor
private final class SidebarTreeConnectorView: NSView, PhasmThemeRefreshable {
    private var guideState: SidebarTreeGuideState?
    private var branchEndX: CGFloat = 0
    private var fixedBranchY: CGFloat?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    func configure(guideState: SidebarTreeGuideState?, branchEndX: CGFloat, fixedBranchY: CGFloat? = nil) {
        self.guideState = guideState
        self.branchEndX = branchEndX
        self.fixedBranchY = fixedBranchY
        needsDisplay = true
    }

    func refreshTheme() {
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let guideState, guideState.depth > 0 else { return }
        let color = PhasmColors.panelBorder
        color.setStroke()

        let path = NSBezierPath()
        path.lineWidth = 1

        let height = bounds.height
        let midY = floor(fixedBranchY ?? (height * 0.5)) + 0.5

        for (level, shouldContinue) in guideState.ancestorContinuations.enumerated() where shouldContinue {
            guard WorkspaceTreeMetrics.guideXByLevel.indices.contains(level) else { continue }
            let x = WorkspaceTreeMetrics.guideXByLevel[level] + 0.5
            path.move(to: NSPoint(x: x, y: 0))
            path.line(to: NSPoint(x: x, y: height))
        }

        let ownLevel = guideState.depth - 1
        if WorkspaceTreeMetrics.guideXByLevel.indices.contains(ownLevel) {
            let x = WorkspaceTreeMetrics.guideXByLevel[ownLevel] + 0.5
            let stemBottom = guideState.isLastSibling ? midY : height
            path.move(to: NSPoint(x: x, y: 0))
            path.line(to: NSPoint(x: x, y: stemBottom))

            if branchEndX > x {
                path.move(to: NSPoint(x: x, y: midY))
                path.line(to: NSPoint(x: branchEndX, y: midY))
            }
        }

        path.stroke()
    }
}

@MainActor
private final class WorkspaceFolderToggleButton: NSButton {
    var isCollapsible = false {
        didSet {
            if !isCollapsible && isHovered {
                isHovered = false
            }
            applyAppearance()
        }
    }

    var normalTintColor: NSColor = PhasmColors.textSecondary {
        didSet { applyAppearance() }
    }

    private var isHovered = false
    private var hoverTrackingArea: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        title = ""
        isBordered = false
        bezelStyle = .regularSquare
        focusRingType = .none
        imagePosition = .imageOnly
        imageScaling = .scaleProportionallyDown
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.xs
        translatesAutoresizingMaskIntoConstraints = false
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isCollapsible else { return nil }
        return super.hitTest(point)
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

        if isCollapsible, let window {
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            let inside = bounds.contains(point)
            if isHovered != inside {
                isHovered = inside
                applyAppearance()
            }
        } else if isHovered {
            isHovered = false
            applyAppearance()
        }
    }

    override func mouseEntered(with event: NSEvent) {
        guard isCollapsible else { return }
        isHovered = true
        applyAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func applyAppearance() {
        contentTintColor = (isCollapsible && isHovered) ? PhasmColors.textPrimary : normalTintColor
        layer?.backgroundColor = (isCollapsible && isHovered)
            ? PhasmColors.pillHover.resolvedCGColor(in: self)
            : NSColor.clear.cgColor
    }
}

@MainActor
private final class WorkspaceRowCellView: NSView, PhasmThemeRefreshable {
    private let activeAccentBar = NSView()
    private let folderButton = WorkspaceFolderToggleButton()
    private let nameLabel = NSTextField(labelWithString: "")
    private var folderButtonCenterYConstraint: NSLayoutConstraint?
    private var isActiveRow = false
    private var hasChildren = false
    private var onToggleCollapse: (() -> Void)?

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        activeAccentBar.wantsLayer = true
        activeAccentBar.layer?.cornerRadius = 1
        activeAccentBar.translatesAutoresizingMaskIntoConstraints = false
        activeAccentBar.isHidden = true

        folderButton.image = PhasmIcons.lucide("folder", size: 14, fallbackSymbol: "folder")
        folderButton.target = self
        folderButton.action = #selector(folderTapped)

        nameLabel.font = .systemFont(ofSize: 14, weight: .regular)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        addSubview(activeAccentBar)
        addSubview(folderButton)
        addSubview(nameLabel)

        let centerYConstraint = folderButton.centerYAnchor.constraint(equalTo: centerYAnchor)
        folderButtonCenterYConstraint = centerYConstraint

        NSLayoutConstraint.activate([
            activeAccentBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            activeAccentBar.centerYAnchor.constraint(equalTo: folderButton.centerYAnchor),
            activeAccentBar.widthAnchor.constraint(equalToConstant: 2),
            activeAccentBar.heightAnchor.constraint(equalToConstant: 16),

            folderButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: WorkspaceTreeMetrics.folderButtonLeading),
            centerYConstraint,
            folderButton.widthAnchor.constraint(equalToConstant: WorkspaceTreeMetrics.folderButtonSize),
            folderButton.heightAnchor.constraint(equalToConstant: WorkspaceTreeMetrics.folderButtonSize),

            nameLabel.leadingAnchor.constraint(equalTo: folderButton.trailingAnchor, constant: 5),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            nameLabel.centerYAnchor.constraint(equalTo: folderButton.centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTheme()
    }

    func configure(
        snapshot: WorkspaceRowSnapshot,
        isActiveWorkspace: Bool,
        topInset: CGFloat = 0,
        onToggleCollapse: @escaping () -> Void
    ) {
        self.onToggleCollapse = onToggleCollapse
        self.isActiveRow = isActiveWorkspace
        self.hasChildren = snapshot.hasChildren
        folderButtonCenterYConstraint?.constant = topInset / 2

        let isOpenFolder = snapshot.hasChildren && !snapshot.isCollapsed
        let iconName = isOpenFolder ? "folder-open" : "folder"
        folderButton.image = PhasmIcons.lucide(iconName, size: 14, fallbackSymbol: "folder")
        folderButton.isCollapsible = snapshot.hasChildren
        folderButton.toolTip = snapshot.hasChildren
            ? (snapshot.isCollapsed ? "Expand Workspace" : "Collapse Workspace")
            : nil

        nameLabel.stringValue = snapshot.name
        nameLabel.font = .systemFont(ofSize: 14, weight: isActiveWorkspace ? .semibold : .regular)
        toolTip = snapshot.rootPath
        refreshTheme()
    }

    func refreshTheme() {
        nameLabel.textColor = isActiveRow ? PhasmColors.textPrimary : PhasmColors.textSecondary
        folderButton.normalTintColor = isActiveRow ? PhasmColors.textPrimary : PhasmColors.textTertiary
        activeAccentBar.isHidden = !isActiveRow
        activeAccentBar.layer?.backgroundColor = PhasmColors.accentBlue.resolvedCGColor(in: self)
        alphaValue = isActiveRow ? 1.0 : 0.78
    }

    @objc private func folderTapped() {
        guard hasChildren else { return }
        onToggleCollapse?()
    }
}

@MainActor
private final class WorktreeBadgePillView: NSView, PhasmThemeRefreshable {
    private let label = NSTextField(labelWithString: "")
    private var textColorProvider: () -> NSColor = { PhasmColors.textSecondary }
    private var backgroundColorProvider: () -> NSColor = { PhasmColors.rowHover }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.xs
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)

        label.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        label.lineBreakMode = .byClipping
        label.usesSingleLineMode = true
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)

        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 1.5),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1.5),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTheme()
    }

    func configure(
        text: String,
        textColor: @escaping () -> NSColor,
        backgroundColor: @escaping () -> NSColor
    ) {
        label.stringValue = text
        textColorProvider = textColor
        backgroundColorProvider = backgroundColor
        refreshTheme()
    }

    func refreshTheme() {
        label.textColor = textColorProvider()
        layer?.backgroundColor = backgroundColorProvider().resolvedCGColor(in: self)
    }
}

@MainActor
private final class WorktreeRowCellView: NSView, PhasmThemeRefreshable {
    private let treeGuide = SidebarTreeConnectorView()
    private let branchIcon = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let badgesStack = NSStackView()
    private let dirtyPill = WorktreeBadgePillView()
    private let aheadBehindPill = WorktreeBadgePillView()
    private let stalePill = WorktreeBadgePillView()

    private var isActiveRow = false
    private var isPrunableRow = false
    private var isInActiveWorkspaceBlock = true

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        branchIcon.image = PhasmIcons.lucide("git-branch", size: 12.5, fallbackSymbol: "arrow.triangle.branch")
        branchIcon.imageScaling = .scaleProportionallyDown
        branchIcon.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = .systemFont(ofSize: 12, weight: .regular)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.usesSingleLineMode = true
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        badgesStack.orientation = .horizontal
        badgesStack.alignment = .centerY
        badgesStack.spacing = 4
        badgesStack.translatesAutoresizingMaskIntoConstraints = false
        badgesStack.setContentHuggingPriority(.required, for: .horizontal)
        badgesStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        badgesStack.addArrangedSubview(dirtyPill)
        badgesStack.addArrangedSubview(aheadBehindPill)
        badgesStack.addArrangedSubview(stalePill)

        dirtyPill.isHidden = true
        aheadBehindPill.isHidden = true
        stalePill.isHidden = true

        addSubview(treeGuide)
        addSubview(branchIcon)
        addSubview(nameLabel)
        addSubview(badgesStack)

        NSLayoutConstraint.activate([
            treeGuide.leadingAnchor.constraint(equalTo: leadingAnchor),
            treeGuide.trailingAnchor.constraint(equalTo: trailingAnchor),
            treeGuide.topAnchor.constraint(equalTo: topAnchor),
            treeGuide.bottomAnchor.constraint(equalTo: bottomAnchor),

            branchIcon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: WorkspaceTreeMetrics.depth1ContentLeading),
            branchIcon.centerYAnchor.constraint(equalTo: centerYAnchor),
            branchIcon.widthAnchor.constraint(equalToConstant: 13),
            branchIcon.heightAnchor.constraint(equalToConstant: 13),

            nameLabel.leadingAnchor.constraint(equalTo: branchIcon.trailingAnchor, constant: 7),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: badgesStack.leadingAnchor, constant: -6),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            badgesStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            badgesStack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTheme()
    }

    func configure(
        snapshot: WorktreeRowSnapshot,
        guideState: SidebarTreeGuideState? = nil,
        isInActiveWorkspace: Bool = true
    ) {
        isActiveRow = snapshot.isActive
        isPrunableRow = snapshot.isPrunable
        isInActiveWorkspaceBlock = isInActiveWorkspace
        treeGuide.configure(
            guideState: guideState,
            branchEndX: WorkspaceTreeMetrics.depth1ContentLeading - 3
        )

        nameLabel.stringValue = snapshot.displayName
        nameLabel.font = .systemFont(ofSize: 12, weight: snapshot.isActive ? .medium : .regular)

        if snapshot.isPrunable {
            toolTip = "\(snapshot.rootPath) (stale — right-click parent to prune)"
        } else if snapshot.isLocked {
            toolTip = "\(snapshot.rootPath) (locked)"
        } else {
            toolTip = snapshot.rootPath
        }

        if snapshot.isPrunable {
            dirtyPill.isHidden = true
            aheadBehindPill.isHidden = true
            stalePill.configure(
                text: "stale",
                textColor: { PhasmColors.bellAmber },
                backgroundColor: { PhasmColors.bellAmber.withAlphaComponent(0.14) }
            )
            stalePill.isHidden = false
        } else {
            stalePill.isHidden = true

            if snapshot.dirtyCount > 0 {
                dirtyPill.configure(
                    text: "\(snapshot.dirtyCount)",
                    textColor: { PhasmColors.gitModified },
                    backgroundColor: { PhasmColors.gitModified.withAlphaComponent(0.14) }
                )
                dirtyPill.isHidden = false
            } else {
                dirtyPill.isHidden = true
            }

            var syncParts: [String] = []
            if snapshot.ahead > 0 {
                syncParts.append("↑\(snapshot.ahead)")
            }
            if snapshot.behind > 0 {
                syncParts.append("↓\(snapshot.behind)")
            }
            if !syncParts.isEmpty {
                aheadBehindPill.configure(
                    text: syncParts.joined(separator: " "),
                    textColor: { PhasmColors.textSecondary },
                    backgroundColor: { PhasmColors.rowHover }
                )
                aheadBehindPill.isHidden = false
            } else {
                aheadBehindPill.isHidden = true
            }
        }

        refreshTheme()
    }

    func refreshTheme() {
        treeGuide.refreshTheme()
        let color: NSColor
        if isPrunableRow {
            color = PhasmColors.textTertiary
        } else if isActiveRow {
            color = PhasmColors.textPrimary
        } else {
            color = PhasmColors.textSecondary
        }
        nameLabel.textColor = color
        branchIcon.contentTintColor = isActiveRow && !isPrunableRow ? PhasmColors.accentBlue : color
        dirtyPill.refreshTheme()
        aheadBehindPill.refreshTheme()
        stalePill.refreshTheme()
        alphaValue = isInActiveWorkspaceBlock ? 1.0 : 0.72
    }
}

@MainActor
private final class TerminalWorkRowCellView: NSView, PhasmThemeRefreshable {
    private let treeGuide = SidebarTreeConnectorView()
    private let expandButton = PhasmHoverButton(
        symbolName: "chevron.right",
        lucideName: "chevron-right",
        iconSize: 10,
        pointSize: 9,
        weight: .medium,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Toggle Subagents"
    )
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let statusBadgeLabel = NSTextField(labelWithString: "")
    private let taskLabel = NSTextField(labelWithString: "")
    private let statusDot = NSView()

    private var expandButtonLeadingConstraint: NSLayoutConstraint?
    private var iconLeadingDefaultConstraint: NSLayoutConstraint?
    private var iconLeadingWithExpandConstraint: NSLayoutConstraint?
    private var topRowCenterYConstraint: NSLayoutConstraint?
    private var topRowTopConstraint: NSLayoutConstraint?
    private var subtitleLeadingConstraint: NSLayoutConstraint?
    private var subtitleTrailingConstraint: NSLayoutConstraint?
    private var titleTrailingToBadgeConstraint: NSLayoutConstraint?

    private var lastTitleUsesStatusColor = false
    private var lastStatusColor: NSColor?
    private var lastDotColor: NSColor?
    private var isInActiveWorkspaceBlock = true
    private var onToggleExpand: (() -> Void)?

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        expandButton.target = self
        expandButton.action = #selector(expandTapped)
        expandButton.normalTintColor = PhasmColors.textTertiary
        expandButton.isHidden = true

        iconView.image = PhasmIcons.lucide("terminal", size: 13, fallbackSymbol: "terminal")
        iconView.imageScaling = .scaleProportionallyDown
        iconView.contentTintColor = PhasmColors.textSecondary
        iconView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 12.5, weight: .regular)
        titleLabel.textColor = PhasmColors.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.usesSingleLineMode = true
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        subtitleLabel.font = .systemFont(ofSize: 11, weight: .regular)
        subtitleLabel.textColor = PhasmColors.textSecondary
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.usesSingleLineMode = true
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        statusBadgeLabel.font = .systemFont(ofSize: 10, weight: .medium)
        statusBadgeLabel.lineBreakMode = .byClipping
        statusBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        statusBadgeLabel.setContentHuggingPriority(.required, for: .horizontal)
        statusBadgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        statusBadgeLabel.isHidden = true

        taskLabel.font = .systemFont(ofSize: 11, weight: .regular)
        taskLabel.textColor = PhasmColors.textSecondary
        taskLabel.lineBreakMode = .byTruncatingTail
        taskLabel.usesSingleLineMode = true
        taskLabel.translatesAutoresizingMaskIntoConstraints = false
        taskLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        taskLabel.isHidden = true

        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 3
        statusDot.translatesAutoresizingMaskIntoConstraints = false

        addSubview(treeGuide)
        addSubview(expandButton)
        addSubview(iconView)
        addSubview(titleLabel)
        addSubview(subtitleLabel)
        addSubview(statusBadgeLabel)
        addSubview(taskLabel)
        addSubview(statusDot)

        let expandLeading = expandButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: WorkspaceTreeMetrics.depth1ContentLeading - 3)
        expandButtonLeadingConstraint = expandLeading

        let defaultLeading = iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: WorkspaceTreeMetrics.depth1ContentLeading)
        let expandedLeading = iconView.leadingAnchor.constraint(equalTo: expandButton.trailingAnchor, constant: 2)
        iconLeadingDefaultConstraint = defaultLeading
        iconLeadingWithExpandConstraint = expandedLeading

        let centerY = iconView.centerYAnchor.constraint(equalTo: centerYAnchor)
        let topAnchorConstraint = iconView.topAnchor.constraint(equalTo: topAnchor, constant: 8)
        topRowCenterYConstraint = centerY
        topRowTopConstraint = topAnchorConstraint

        let subLeading = subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 6)
        let subTrailing = subtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: statusBadgeLabel.leadingAnchor, constant: -6)
        let titleTrailing = titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: statusBadgeLabel.leadingAnchor, constant: -6)
        subtitleLeadingConstraint = subLeading
        subtitleTrailingConstraint = subTrailing
        titleTrailingToBadgeConstraint = titleTrailing

        NSLayoutConstraint.activate([
            treeGuide.leadingAnchor.constraint(equalTo: leadingAnchor),
            treeGuide.trailingAnchor.constraint(equalTo: trailingAnchor),
            treeGuide.topAnchor.constraint(equalTo: topAnchor),
            treeGuide.bottomAnchor.constraint(equalTo: bottomAnchor),

            expandLeading,
            expandButton.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),
            expandButton.widthAnchor.constraint(equalToConstant: 16),
            expandButton.heightAnchor.constraint(equalToConstant: 16),

            defaultLeading,
            centerY,
            iconView.widthAnchor.constraint(equalToConstant: 14),
            iconView.heightAnchor.constraint(equalToConstant: 14),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
            titleLabel.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),

            subLeading,
            subTrailing,
            subtitleLabel.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),

            statusBadgeLabel.trailingAnchor.constraint(equalTo: statusDot.leadingAnchor, constant: -5),
            statusBadgeLabel.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),

            statusDot.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            statusDot.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),
            statusDot.widthAnchor.constraint(equalToConstant: 6),
            statusDot.heightAnchor.constraint(equalToConstant: 6),

            taskLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            taskLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            taskLabel.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 4),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTheme()
    }

    func configure(
        item: TerminalWorkItem,
        showAgentStatus: Bool = false,
        isExpanded: Bool = false,
        guideState: SidebarTreeGuideState? = nil,
        isNestedUnderWorktree: Bool = false,
        isInActiveWorkspace: Bool = true,
        onToggleExpand: (() -> Void)? = nil
    ) {
        self.onToggleExpand = onToggleExpand
        self.isInActiveWorkspaceBlock = isInActiveWorkspace
        let contentLeading = isNestedUnderWorktree
            ? WorkspaceTreeMetrics.depth2ContentLeading
            : WorkspaceTreeMetrics.depth1ContentLeading
        expandButtonLeadingConstraint?.constant = contentLeading - 3
        iconLeadingDefaultConstraint?.constant = contentLeading

        let agentState = item.session.agentState
        let useAgentChrome = agentState.shouldShowStatusChrome(agentControlEnabled: showAgentStatus)
        let hasTwoLineSubtitle = useAgentChrome && !(agentState.displaySubtitle?.isEmpty ?? true)
        treeGuide.configure(
            guideState: guideState,
            branchEndX: contentLeading - 3,
            fixedBranchY: hasTwoLineSubtitle ? 15 : nil
        )
        iconView.image = PhasmIcons.terminalIcon(for: item.session, size: 13)

        let location = WorkspaceSidebarBuilder.terminalLocationDetail(for: item)

        if useAgentChrome {
            let hasSubagents = !agentState.subagents.isEmpty
            expandButton.isHidden = !hasSubagents
            iconLeadingDefaultConstraint?.isActive = !hasSubagents
            iconLeadingWithExpandConstraint?.isActive = hasSubagents
            if hasSubagents {
                let iconName = isExpanded ? "chevron-down" : "chevron-right"
                let fallback = isExpanded ? "chevron.down" : "chevron.right"
                expandButton.image = PhasmIcons.lucide(iconName, size: 10, fallbackSymbol: fallback)
            }

            let dotColor = agentStatusColor(agentState.status)
            let badgeText = agentState.statusBadgeText
            lastDotColor = dotColor
            lastStatusColor = dotColor
            statusDot.layer?.backgroundColor = dotColor.resolvedCGColor(in: self)
            if let badgeText {
                statusBadgeLabel.stringValue = badgeText
                statusBadgeLabel.textColor = dotColor
                statusBadgeLabel.isHidden = false
            } else {
                statusBadgeLabel.stringValue = ""
                statusBadgeLabel.isHidden = true
            }

            if let subtitle = agentState.displaySubtitle, !subtitle.isEmpty {
                titleLabel.stringValue = subtitle
                titleLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
                let useStatusColor = (agentState.status == .needsInput || agentState.status == .error)
                lastTitleUsesStatusColor = useStatusColor
                titleLabel.textColor = useStatusColor ? dotColor : PhasmColors.textPrimary
                titleLabel.toolTip = subtitle

                subtitleLabel.stringValue = ""
                subtitleLabel.isHidden = true
                subtitleLeadingConstraint?.isActive = false
                subtitleTrailingConstraint?.isActive = false
                titleTrailingToBadgeConstraint?.isActive = true

                if let location {
                    taskLabel.stringValue = "\(item.session.title) · \(location)"
                } else {
                    taskLabel.stringValue = item.session.title
                }
                taskLabel.textColor = PhasmColors.textSecondary
                taskLabel.isHidden = false

                topRowCenterYConstraint?.isActive = false
                topRowTopConstraint?.isActive = true
            } else {
                lastTitleUsesStatusColor = false
                applyCompactOneLineLayout(title: item.session.title, location: location)
            }
        } else {
            lastTitleUsesStatusColor = false
            lastStatusColor = nil
            expandButton.isHidden = true
            iconLeadingWithExpandConstraint?.isActive = false
            iconLeadingDefaultConstraint?.isActive = true
            statusBadgeLabel.stringValue = ""
            statusBadgeLabel.isHidden = true
            applyCompactOneLineLayout(title: item.session.title, location: location)

            let dotColor: NSColor
            switch item.session.activity {
            case .running:
                dotColor = PhasmColors.runningGreen
            case .bell:
                dotColor = PhasmColors.bellAmber
            case .idle:
                dotColor = PhasmColors.textTertiary
            }
            lastDotColor = dotColor
            statusDot.layer?.backgroundColor = dotColor.resolvedCGColor(in: self)
        }
        iconView.contentTintColor = PhasmColors.textSecondary
        subtitleLabel.textColor = PhasmColors.textSecondary
        expandButton.normalTintColor = PhasmColors.textTertiary
        refreshTheme()
    }

    func refreshTheme() {
        treeGuide.refreshTheme()
        iconView.contentTintColor = PhasmColors.textSecondary
        titleLabel.textColor = lastTitleUsesStatusColor ? (lastStatusColor ?? PhasmColors.textPrimary) : PhasmColors.textPrimary
        subtitleLabel.textColor = PhasmColors.textSecondary
        taskLabel.textColor = PhasmColors.textSecondary
        if let lastStatusColor {
            statusBadgeLabel.textColor = lastStatusColor
        }
        if let lastDotColor {
            statusDot.layer?.backgroundColor = lastDotColor.resolvedCGColor(in: self)
        }
        expandButton.normalTintColor = PhasmColors.textTertiary
        alphaValue = isInActiveWorkspaceBlock ? 1.0 : 0.72
    }

    private func applyCompactOneLineLayout(title: String, location: String?) {
        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 12.5, weight: .regular)
        titleLabel.textColor = PhasmColors.textPrimary
        titleLabel.toolTip = nil

        if let location {
            titleTrailingToBadgeConstraint?.isActive = false
            subtitleLeadingConstraint?.isActive = true
            subtitleTrailingConstraint?.isActive = true
            subtitleLabel.stringValue = location
            subtitleLabel.isHidden = false
        } else {
            subtitleLeadingConstraint?.isActive = false
            subtitleTrailingConstraint?.isActive = false
            titleTrailingToBadgeConstraint?.isActive = true
            subtitleLabel.stringValue = ""
            subtitleLabel.isHidden = true
        }

        taskLabel.stringValue = ""
        taskLabel.isHidden = true

        topRowTopConstraint?.isActive = false
        topRowCenterYConstraint?.isActive = true
    }

    private func agentStatusColor(_ status: AgentSessionStatus) -> NSColor {
        switch status {
        case .working:
            return PhasmColors.runningGreen
        case .needsInput:
            return PhasmColors.bellAmber
        case .done:
            return PhasmColors.accentBlue
        case .error:
            return PhasmColors.gitDeleted
        case .idle:
            return PhasmColors.textTertiary
        }
    }

    @objc private func expandTapped() {
        onToggleExpand?()
    }
}

@MainActor
private final class TerminalSubagentRowCellView: NSView, PhasmThemeRefreshable {
    private let treeGuide = SidebarTreeConnectorView()
    private let statusDot = NSView()
    private let nameLabel = NSTextField(labelWithString: "")
    private var statusDotLeadingConstraint: NSLayoutConstraint?
    private var lastSubagent: AgentSubagentState?
    private var isInActiveWorkspaceBlock = true

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 2.5
        statusDot.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = .systemFont(ofSize: 11, weight: .regular)
        nameLabel.textColor = PhasmColors.textSecondary
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.usesSingleLineMode = true
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        addSubview(treeGuide)
        addSubview(statusDot)
        addSubview(nameLabel)

        let dotLeading = statusDot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: WorkspaceTreeMetrics.depth2ContentLeading)
        statusDotLeadingConstraint = dotLeading

        NSLayoutConstraint.activate([
            treeGuide.leadingAnchor.constraint(equalTo: leadingAnchor),
            treeGuide.trailingAnchor.constraint(equalTo: trailingAnchor),
            treeGuide.topAnchor.constraint(equalTo: topAnchor),
            treeGuide.bottomAnchor.constraint(equalTo: bottomAnchor),

            dotLeading,
            statusDot.centerYAnchor.constraint(equalTo: centerYAnchor),
            statusDot.widthAnchor.constraint(equalToConstant: 5),
            statusDot.heightAnchor.constraint(equalToConstant: 5),

            nameLabel.leadingAnchor.constraint(equalTo: statusDot.trailingAnchor, constant: 6),
            nameLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTheme()
    }

    func configure(
        subagent: AgentSubagentState,
        guideState: SidebarTreeGuideState? = nil,
        isNestedUnderWorktree: Bool = false,
        isInActiveWorkspace: Bool = true
    ) {
        lastSubagent = subagent
        isInActiveWorkspaceBlock = isInActiveWorkspace
        let dotLeading = isNestedUnderWorktree
            ? WorkspaceTreeMetrics.depth3ContentLeading
            : WorkspaceTreeMetrics.depth2ContentLeading
        statusDotLeadingConstraint?.constant = dotLeading
        treeGuide.configure(
            guideState: guideState,
            branchEndX: dotLeading - 3
        )
        nameLabel.stringValue = subagent.name
        refreshTheme()
    }

    func refreshTheme() {
        treeGuide.refreshTheme()
        alphaValue = isInActiveWorkspaceBlock ? 1.0 : 0.72
        guard let subagent = lastSubagent else { return }
        switch subagent.status {
        case .working:
            statusDot.layer?.backgroundColor = PhasmColors.runningGreen.resolvedCGColor(in: self)
            nameLabel.textColor = PhasmColors.textPrimary
        case .needsInput:
            statusDot.layer?.backgroundColor = PhasmColors.bellAmber.resolvedCGColor(in: self)
            nameLabel.textColor = PhasmColors.bellAmber
        case .error:
            statusDot.layer?.backgroundColor = PhasmColors.gitDeleted.resolvedCGColor(in: self)
            nameLabel.textColor = PhasmColors.gitDeleted
        case .done, .idle:
            statusDot.layer?.backgroundColor = PhasmColors.textTertiary.resolvedCGColor(in: self)
            nameLabel.textColor = PhasmColors.textSecondary
        }
    }
}
