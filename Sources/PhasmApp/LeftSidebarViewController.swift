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
    var onFocusSection: ((SidebarSection) -> Void)?

    var onSelectProject: ((UUID) -> Void)?
    var onNewProject: (() -> Void)?
    var onRenameProject: (() -> Void)?
    var onDeleteProject: (() -> Void)?
    var onOpenWorkspaceFolder: (() -> Void)?
    var onSectionRatiosChanged: (([SidebarSection: Double]) -> Void)?

    var onSelectWorkspace: ((UUID) -> Void)?
    var onCloseWorkspace: ((UUID) -> Void)?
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
    var onSendCommitToAgent: ((GitCommitSummary) -> Void)?
    var onClearHistoryFileFilter: (() -> Void)?
    var onShowFileHistory: ((URL) -> Void)?
    var onFilterHistoryToFile: ((String) -> Void)?
    var onCheckoutCommit: ((GitCommitSummary) -> Void)?
    var onCherryPickCommit: ((GitCommitSummary) -> Void)?
    var onRevertCommit: ((GitCommitSummary) -> Void)?

    private let headerBar = PhasmTitlebarDragView()
    private let projectTitleLabel = SidebarHeaderTitleLabel(labelText: "Phasm")
    private let openProjectButton = PhasmHoverButton(
        symbolName: "ellipsis",
        lucideName: "ellipsis-vertical",
        iconSize: 14,
        pointSize: 13,
        weight: .medium,
        cornerRadius: PhasmRadius.s,
        toolTip: "Project Menu"
    )
    private let topDivider = PhasmHairlineView(orientation: .horizontal)

    private let sectionsSplitView = PhasmSplitView()

    private let workspacesSectionView = SidebarSectionContainerView(
        title: "Workspaces",
        addSymbolName: "folder.badge.plus",
        addLucideName: "folder-plus",
        addToolTip: "Open Workspace Folder... (Cmd+O)"
    )
    private let workspacesScrollView = NSScrollView()
    private let workspacesTableView = NSTableView()

    private let terminalsSectionView = SidebarSectionContainerView(title: "Terminals")
    private let terminalsScrollView = NSScrollView()
    private let terminalsTableView = NSTableView()
    private let terminalsEmptyLabel = NSTextField(labelWithString: "No terminals running")

    private let gitPanelCallbacks = GitPanelCallbacks()
    private lazy var gitPanelView = GitPanelContainerView(callbacks: gitPanelCallbacks)
    private let gitSectionHostView = GitSectionHostView()

    private var projects: [PhasmProject] = []
    private var activeProjectID: UUID?
    private var activeProjectName: String = "Phasm"
    private var workspaces: [WorkspaceContext] = []
    private var workspaceSnapshots: [WorkspaceRowSnapshot] = []
    private var activeWorkspaceID: UUID?
    private var terminalWorks: [TerminalWorkItem] = []
    private var terminalRows: [TerminalSidebarRow] = []
    private var collapsedTerminalTabIDs: Set<UUID> = []
    private var showAgentStatus: Bool = false
    private var isReloadingTables = false
    private var suppressNextClickAction: (tableID: ObjectIdentifier, row: Int)?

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

    private let canonicalSectionOrder: [SidebarSection] = [.workspaces, .terminals, .git]
    private var visibleSections: Set<SidebarSection> = SidebarSection.defaultVisibleSections
    private var sectionHeightRatios: [SidebarSection: CGFloat] = [
        .workspaces: 0.27,
        .terminals: 0.27,
        .git: 0.46,
    ]
    private var visibleSectionWeights: [SidebarSection: CGFloat] = [
        .workspaces: 0.27,
        .terminals: 0.27,
        .git: 0.46,
    ]
    private var didApplyInitialSplitPositions = false
    private var isApplyingSplitLayout = false
    private var workspacesMinHeightConstraint: NSLayoutConstraint?
    private var terminalsMinHeightConstraint: NSLayoutConstraint?
    private var gitMinHeightConstraint: NSLayoutConstraint?

    override func loadView() {
        view = PhasmFrostedView(frame: .zero)

        setupHeaderBar()
        setupWorkspacesSection()
        setupTerminalsSection()
        setupGitSection()

        sectionsSplitView.isVertical = false
        sectionsSplitView.dividerStyle = .thin
        sectionsSplitView.delegate = self
        sectionsSplitView.translatesAutoresizingMaskIntoConstraints = false
        sectionsSplitView.addArrangedSubview(workspacesSectionView)
        sectionsSplitView.addArrangedSubview(terminalsSectionView)
        sectionsSplitView.addArrangedSubview(gitSectionHostView)

        view.addSubview(headerBar)
        view.addSubview(topDivider)
        view.addSubview(sectionsSplitView)

        let wsMin = workspacesSectionView.heightAnchor.constraint(greaterThanOrEqualToConstant: 56)
        wsMin.priority = NSLayoutConstraint.Priority(750)
        let termMin = terminalsSectionView.heightAnchor.constraint(greaterThanOrEqualToConstant: 56)
        termMin.priority = NSLayoutConstraint.Priority(750)
        let gitMin = gitSectionHostView.heightAnchor.constraint(greaterThanOrEqualToConstant: 140)
        gitMin.priority = NSLayoutConstraint.Priority(750)
        workspacesMinHeightConstraint = wsMin
        terminalsMinHeightConstraint = termMin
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
            termMin,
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
        gitHistory: GitHistoryViewState = GitHistoryViewState(),
        activeGitTab: GitPanelTab? = nil,
        isGitRemoteBusy: Bool = false,
        showAgentStatus: Bool = false,
        gitStagingMode: GitStagingMode? = nil
    ) {
        loadViewIfNeeded()

        if let gitStagingMode, self.gitStagingMode != gitStagingMode {
            self.gitStagingMode = gitStagingMode
        }

        self.projects = projects
        self.activeProjectID = activeProjectID
        self.activeProjectName = activeProjectName
        self.projectTitleLabel.stringValue = activeProjectName

        let previousWorkspaceSnapshots = workspaceSnapshots
        self.workspaces = appState.workspaces
        self.activeWorkspaceID = appState.activeWorkspaceID
        let activeWorkspaceRootURL = appState.activeWorkspace?.rootURL
        let newWorkspaceSnapshots = appState.workspaces.map {
            WorkspaceRowSnapshot(
                id: $0.id,
                name: $0.name,
                rootPath: $0.rootURL.path,
                isActive: $0.id == appState.activeWorkspaceID
            )
        }
        workspaceSnapshots = newWorkspaceSnapshots

        let previousTerminalRows = terminalRows
        let previousShowAgentStatus = self.showAgentStatus
        self.terminalWorks = appState.allTerminalWorks()
        self.showAgentStatus = showAgentStatus
        rebuildTerminalRows()

        applyVisibleSections(appState.visibleSections)

        workspacesSectionView.setFocused(appState.focusedSection == .workspaces)
        terminalsSectionView.setFocused(appState.focusedSection == .terminals)
        gitPanelView.setFocused(appState.focusedSection == .git)

        isReloadingTables = true
        if newWorkspaceSnapshots != previousWorkspaceSnapshots {
            workspacesTableView.reloadData()
        }
        if let activeID = activeWorkspaceID,
           let row = workspaces.firstIndex(where: { $0.id == activeID }) {
            if workspacesTableView.selectedRow != row {
                workspacesTableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            }
        } else if workspacesTableView.selectedRow != -1 {
            workspacesTableView.deselectAll(nil)
        }

        if terminalRows != previousTerminalRows || self.showAgentStatus != previousShowAgentStatus {
            terminalsTableView.reloadData()
        }
        terminalsEmptyLabel.isHidden = !terminalWorks.isEmpty
        if let activeTabID = appState.activeWorkspace?.activeTab?.id,
           let row = terminalRows.firstIndex(where: {
               if case .terminal(let item, _) = $0 {
                   return item.tabID == activeTabID && item.workspaceID == activeWorkspaceID
               }
               return false
           }) {
            if terminalsTableView.selectedRow != row {
                terminalsTableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            }
        } else if terminalsTableView.selectedRow != -1 {
            terminalsTableView.deselectAll(nil)
        }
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

    private func rebuildTerminalRows() {
        guard showAgentStatus else {
            terminalRows = terminalWorks.map { .terminal($0, isExpanded: false) }
            return
        }
        let validTabIDs = Set(terminalWorks.map(\.tabID))
        collapsedTerminalTabIDs.formIntersection(validTabIDs)

        var rows: [TerminalSidebarRow] = []
        for item in terminalWorks {
            let subagents = item.session.agentState.subagents
            let isExpanded = !subagents.isEmpty && !collapsedTerminalTabIDs.contains(item.tabID)
            rows.append(.terminal(item, isExpanded: isExpanded))
            if isExpanded {
                for subagent in subagents {
                    rows.append(.subagent(parentTabID: item.tabID, workspaceID: item.workspaceID, subagent: subagent))
                }
            }
        }
        terminalRows = rows
    }

    private func toggleTerminalSubagentsExpanded(tabID: UUID) {
        if collapsedTerminalTabIDs.contains(tabID) {
            collapsedTerminalTabIDs.remove(tabID)
        } else {
            collapsedTerminalTabIDs.insert(tabID)
        }
        rebuildTerminalRows()
        isReloadingTables = true
        terminalsTableView.reloadData()
        isReloadingTables = false
    }

    private func setupHeaderBar() {
        headerBar.backgroundColor = nil
        headerBar.translatesAutoresizingMaskIntoConstraints = false

        projectTitleLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        projectTitleLabel.textColor = PhasmColors.textPrimary
        projectTitleLabel.alignment = .center
        projectTitleLabel.lineBreakMode = .byTruncatingTail
        projectTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        projectTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        openProjectButton.target = self
        openProjectButton.action = #selector(openProjectButtonTapped)
        openProjectButton.setContentHuggingPriority(.required, for: .horizontal)
        openProjectButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        headerBar.addSubview(projectTitleLabel)
        headerBar.addSubview(openProjectButton)

        let centerX = projectTitleLabel.centerXAnchor.constraint(equalTo: headerBar.centerXAnchor)
        centerX.priority = .defaultHigh

        NSLayoutConstraint.activate([
            centerX,
            projectTitleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: headerBar.leadingAnchor, constant: 38),
            projectTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: openProjectButton.leadingAnchor, constant: -6),
            projectTitleLabel.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

            openProjectButton.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -10),
            openProjectButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            openProjectButton.widthAnchor.constraint(equalToConstant: 26),
            openProjectButton.heightAnchor.constraint(equalToConstant: 26),
        ])
    }

    private var visibleSectionOrder: [SidebarSection] {
        canonicalSectionOrder.filter { visibleSections.contains($0) }
    }

    private func minHeightConstraint(for section: SidebarSection) -> NSLayoutConstraint? {
        if section == .workspaces { return workspacesMinHeightConstraint }
        if section == .terminals { return terminalsMinHeightConstraint }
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
        if section == .terminals { return 56 }
        return 140
    }

    private func sectionView(for section: SidebarSection) -> NSView {
        if section == .workspaces { return workspacesSectionView }
        if section == .terminals { return terminalsSectionView }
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
            self?.onFocusSection?(.workspaces)
            self?.onOpenWorkspaceFolder?()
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

        let body = workspacesSectionView.contentView
        body.addSubview(workspacesScrollView)
        NSLayoutConstraint.activate([
            workspacesScrollView.topAnchor.constraint(equalTo: body.topAnchor),
            workspacesScrollView.leadingAnchor.constraint(equalTo: body.leadingAnchor),
            workspacesScrollView.trailingAnchor.constraint(equalTo: body.trailingAnchor),
            workspacesScrollView.bottomAnchor.constraint(equalTo: body.bottomAnchor),
        ])
    }

    private func setupTerminalsSection() {
        terminalsSectionView.onSectionClicked = { [weak self] in
            self?.onFocusSection?(.terminals)
        }
        terminalsSectionView.onRefreshTheme = { [weak self] in
            self?.terminalsEmptyLabel.textColor = PhasmColors.textTertiary
        }

        configureSidebarTable(
            terminalsTableView,
            scrollView: terminalsScrollView,
            columnID: "TerminalsColumn",
            rowHeight: 30,
            action: #selector(terminalsTableClicked)
        )

        terminalsEmptyLabel.font = .systemFont(ofSize: 11.5)
        terminalsEmptyLabel.textColor = PhasmColors.textTertiary
        terminalsEmptyLabel.alignment = .center
        terminalsEmptyLabel.translatesAutoresizingMaskIntoConstraints = false

        let body = terminalsSectionView.contentView
        body.addSubview(terminalsScrollView)
        body.addSubview(terminalsEmptyLabel)
        NSLayoutConstraint.activate([
            terminalsScrollView.topAnchor.constraint(equalTo: body.topAnchor),
            terminalsScrollView.leadingAnchor.constraint(equalTo: body.leadingAnchor),
            terminalsScrollView.trailingAnchor.constraint(equalTo: body.trailingAnchor),
            terminalsScrollView.bottomAnchor.constraint(equalTo: body.bottomAnchor),

            terminalsEmptyLabel.centerXAnchor.constraint(equalTo: body.centerXAnchor),
            terminalsEmptyLabel.centerYAnchor.constraint(equalTo: body.centerYAnchor),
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
        tableView.intercellSpacing = NSSize(width: 0, height: 1)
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

        let anchor = NSPoint(x: 0, y: openProjectButton.bounds.height + 4)
        menu.popUp(positioning: nil, at: anchor, in: openProjectButton)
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

    @objc private func workspacesTableClicked() {
        let row = workspacesTableView.clickedRow
        guard !consumeSuppressedClick(for: workspacesTableView, row: row) else { return }
        onFocusSection?(.workspaces)
        guard workspaces.indices.contains(row) else { return }
        onSelectWorkspace?(workspaces[row].id)
    }

    @objc private func terminalsTableClicked() {
        let row = terminalsTableView.clickedRow
        guard !consumeSuppressedClick(for: terminalsTableView, row: row) else { return }
        onFocusSection?(.terminals)
        guard terminalRows.indices.contains(row) else { return }
        switch terminalRows[row] {
        case .terminal(let item, _):
            onFocusTerminalWork?(item.workspaceID, item.tabID)
        case .subagent(let parentTabID, let workspaceID, _):
            onFocusTerminalWork?(workspaceID, parentTabID)
        }
    }
}

extension LeftSidebarViewController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        if tableView === workspacesTableView {
            return workspaces.count
        }
        return terminalRows.count
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if tableView === workspacesTableView {
            return 28
        }
        guard terminalRows.indices.contains(row) else { return 30 }
        switch terminalRows[row] {
        case .terminal(let item, _):
            if showAgentStatus,
               item.session.agentState.isActiveOrAnnotated,
               let subtitle = item.session.agentState.displaySubtitle,
               !subtitle.isEmpty {
                return 46
            }
            return 30
        case .subagent:
            return 24
        }
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        PhasmRoundedSelectionRowView()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if tableView === workspacesTableView {
            guard workspaces.indices.contains(row) else { return nil }
            let workspace = workspaces[row]
            let id = NSUserInterfaceItemIdentifier("WorkspaceRowCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? WorkspaceRowCellView)
                ?? WorkspaceRowCellView(identifier: id)
            cell.configure(
                workspace: workspace,
                isActive: workspace.id == activeWorkspaceID,
                onClose: { [weak self] in
                    self?.onCloseWorkspace?(workspace.id)
                }
            )
            return cell
        }

        guard terminalRows.indices.contains(row) else { return nil }
        switch terminalRows[row] {
        case .terminal(let item, let isExpanded):
            let id = NSUserInterfaceItemIdentifier("TerminalWorkRowCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? TerminalWorkRowCellView)
                ?? TerminalWorkRowCellView(identifier: id)
            cell.configure(
                item: item,
                showAgentStatus: showAgentStatus,
                isExpanded: isExpanded,
                onToggleExpand: { [weak self] in
                    self?.toggleTerminalSubagentsExpanded(tabID: item.tabID)
                },
                onClose: { [weak self] in
                    self?.onCloseTerminalWork?(item.workspaceID, item.tabID)
                }
            )
            return cell
        case .subagent(_, _, let subagent):
            let id = NSUserInterfaceItemIdentifier("TerminalSubagentRowCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? TerminalSubagentRowCellView)
                ?? TerminalSubagentRowCellView(identifier: id)
            cell.configure(subagent: subagent)
            return cell
        }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        true
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isReloadingTables, let tableView = notification.object as? NSTableView else { return }

        if tableView === workspacesTableView {
            let row = workspacesTableView.selectedRow
            guard workspaces.indices.contains(row) else { return }
            recordSelectionHandled(for: tableView, row: row)
            onFocusSection?(.workspaces)
            onSelectWorkspace?(workspaces[row].id)
            return
        }

        if tableView === terminalsTableView {
            let row = terminalsTableView.selectedRow
            guard terminalRows.indices.contains(row) else { return }
            recordSelectionHandled(for: tableView, row: row)
            onFocusSection?(.terminals)
            switch terminalRows[row] {
            case .terminal(let item, _):
                onFocusTerminalWork?(item.workspaceID, item.tabID)
            case .subagent(let parentTabID, let workspaceID, _):
                onFocusTerminalWork?(workspaceID, parentTabID)
            }
        }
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

private struct WorkspaceRowSnapshot: Equatable {
    let id: UUID
    let name: String
    let rootPath: String
    let isActive: Bool
}

private enum TerminalSidebarRow: Equatable {
    case terminal(TerminalWorkItem, isExpanded: Bool)
    case subagent(parentTabID: UUID, workspaceID: UUID, subagent: AgentSubagentState)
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
private final class SidebarHeaderTitleLabel: NSTextField, PhasmThemeRefreshable {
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

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        textColor = PhasmColors.textPrimary
    }

    func refreshTheme() {
        textColor = PhasmColors.textPrimary
    }
}

@MainActor
private final class SidebarSectionContainerView: NSView, PhasmThemeRefreshable {
    var onAddTapped: (() -> Void)?
    var onSectionClicked: (() -> Void)?
    var onPerformKeyEquivalent: ((NSEvent) -> Bool)?
    var onRefreshTheme: (() -> Void)?

    let contentView = NSView()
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

@MainActor
private final class WorkspaceRowCellView: NSView, PhasmThemeRefreshable {
    private let folderIcon = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let closeButton = PhasmHoverButton(
        symbolName: "xmark",
        lucideName: "x",
        iconSize: 11,
        pointSize: 9.5,
        weight: .medium,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Close Workspace"
    )
    private var isActiveRow = false
    private var onClose: (() -> Void)?

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        folderIcon.image = PhasmIcons.lucide("folder", size: 14, fallbackSymbol: "folder")
        folderIcon.imageScaling = .scaleProportionallyDown
        folderIcon.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = .systemFont(ofSize: 13, weight: .regular)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        closeButton.normalTintColor = PhasmColors.textTertiary

        addSubview(folderIcon)
        addSubview(nameLabel)
        addSubview(closeButton)

        NSLayoutConstraint.activate([
            folderIcon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            folderIcon.centerYAnchor.constraint(equalTo: centerYAnchor),
            folderIcon.widthAnchor.constraint(equalToConstant: 15),
            folderIcon.heightAnchor.constraint(equalToConstant: 15),

            nameLabel.leadingAnchor.constraint(equalTo: folderIcon.trailingAnchor, constant: 8),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -4),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            closeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 18),
            closeButton.heightAnchor.constraint(equalToConstant: 18),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(workspace: WorkspaceContext, isActive: Bool, onClose: @escaping () -> Void) {
        self.onClose = onClose
        self.isActiveRow = isActive
        nameLabel.stringValue = workspace.name
        nameLabel.font = .systemFont(ofSize: 13, weight: isActive ? .medium : .regular)
        toolTip = workspace.rootURL.path
        refreshTheme()
    }

    func refreshTheme() {
        let color = isActiveRow ? PhasmColors.textPrimary : PhasmColors.textSecondary
        nameLabel.textColor = color
        folderIcon.contentTintColor = color
        closeButton.normalTintColor = PhasmColors.textTertiary
    }

    @objc private func closeTapped() {
        onClose?()
    }
}

@MainActor
private final class TerminalWorkRowCellView: NSView, PhasmThemeRefreshable {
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
    private let closeButton = PhasmHoverButton(
        symbolName: "xmark",
        lucideName: "x",
        iconSize: 11,
        pointSize: 9.5,
        weight: .medium,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Close Terminal"
    )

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
    private var onToggleExpand: (() -> Void)?
    private var onClose: (() -> Void)?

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

        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        closeButton.normalTintColor = PhasmColors.textTertiary

        addSubview(expandButton)
        addSubview(iconView)
        addSubview(titleLabel)
        addSubview(subtitleLabel)
        addSubview(statusBadgeLabel)
        addSubview(taskLabel)
        addSubview(statusDot)
        addSubview(closeButton)

        let defaultLeading = iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14)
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
            expandButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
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

            statusDot.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -6),
            statusDot.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),
            statusDot.widthAnchor.constraint(equalToConstant: 6),
            statusDot.heightAnchor.constraint(equalToConstant: 6),

            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            closeButton.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 18),
            closeButton.heightAnchor.constraint(equalToConstant: 18),

            taskLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            taskLabel.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -6),
            taskLabel.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 4),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        item: TerminalWorkItem,
        showAgentStatus: Bool = false,
        isExpanded: Bool = false,
        onToggleExpand: (() -> Void)? = nil,
        onClose: @escaping () -> Void
    ) {
        self.onToggleExpand = onToggleExpand
        self.onClose = onClose

        let folder = item.session.workingDirectory.lastPathComponent
        let location = (folder.isEmpty || folder == item.workspaceName)
            ? item.workspaceName
            : "\(item.workspaceName)/\(folder)"

        let agentState = item.session.agentState
        let useAgentChrome = showAgentStatus && agentState.isActiveOrAnnotated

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

            let (dotColor, badgeText) = agentStatusAppearance(agentState.status)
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

                taskLabel.stringValue = "\(item.session.title) · \(location)"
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
        closeButton.normalTintColor = PhasmColors.textTertiary
    }

    func refreshTheme() {
        iconView.contentTintColor = PhasmColors.textSecondary
        titleLabel.textColor = lastTitleUsesStatusColor ? (lastStatusColor ?? PhasmColors.textPrimary) : PhasmColors.textPrimary
        subtitleLabel.textColor = PhasmColors.textSecondary
        taskLabel.textColor = PhasmColors.textSecondary
        if let lastDotColor {
            statusDot.layer?.backgroundColor = lastDotColor.resolvedCGColor(in: self)
        }
        expandButton.normalTintColor = PhasmColors.textTertiary
        closeButton.normalTintColor = PhasmColors.textTertiary
    }

    private func applyCompactOneLineLayout(title: String, location: String) {
        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 12.5, weight: .regular)
        titleLabel.textColor = PhasmColors.textPrimary
        titleLabel.toolTip = nil

        titleTrailingToBadgeConstraint?.isActive = false
        subtitleLeadingConstraint?.isActive = true
        subtitleTrailingConstraint?.isActive = true
        subtitleLabel.stringValue = location
        subtitleLabel.isHidden = false

        taskLabel.stringValue = ""
        taskLabel.isHidden = true

        topRowTopConstraint?.isActive = false
        topRowCenterYConstraint?.isActive = true
    }

    private func agentStatusAppearance(_ status: AgentSessionStatus) -> (NSColor, String?) {
        switch status {
        case .working:
            return (PhasmColors.runningGreen, "Working")
        case .needsInput:
            return (PhasmColors.bellAmber, "Needs Input")
        case .done:
            return (PhasmColors.accentBlue, "Done")
        case .error:
            return (PhasmColors.gitDeleted, "Error")
        case .idle:
            return (PhasmColors.textTertiary, nil)
        }
    }

    @objc private func expandTapped() {
        onToggleExpand?()
    }

    @objc private func closeTapped() {
        onClose?()
    }
}

@MainActor
private final class TerminalSubagentRowCellView: NSView {
    private let statusDot = NSView()
    private let nameLabel = NSTextField(labelWithString: "")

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

        addSubview(statusDot)
        addSubview(nameLabel)

        NSLayoutConstraint.activate([
            statusDot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 34),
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

    func configure(subagent: AgentSubagentState) {
        nameLabel.stringValue = subagent.name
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
