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
    var onNewBranch: (() -> Void)?
    var onNewBranchFrom: ((String) -> Void)?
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

    private let gitSectionView = SidebarSectionContainerView(title: "Git Changes")
    private let gitHeaderAccessoryView = NSView()
    private let branchButton = SidebarBranchButton()
    private let gitMoreButton = PhasmHoverButton(
        symbolName: "ellipsis.circle",
        lucideName: "ellipsis",
        iconSize: 12,
        pointSize: 11.5,
        weight: .medium,
        cornerRadius: PhasmRadius.xs,
        toolTip: "More Git Actions"
    )
    private let gitFilterRowView = NSView()
    private let gitFilterContainer = SidebarInputContainerView()
    private let gitFilterIconView = NSImageView()
    private let gitFilterField = NSTextField()
    private let gitFilterClearButton = PhasmHoverButton(
        symbolName: "xmark.circle.fill",
        lucideName: "x",
        iconSize: 10,
        pointSize: 9.5,
        weight: .medium,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Clear Filter"
    )
    private let gitViewModeButton = PhasmHoverButton(
        symbolName: "list.bullet.indent",
        lucideName: "folder-tree",
        iconSize: 12,
        pointSize: 11.5,
        weight: .medium,
        cornerRadius: PhasmRadius.xs,
        toolTip: "View: Tree (click for Flat)"
    )
    private let commitDivider = PhasmHairlineView(orientation: .horizontal)
    private let commitFieldContainer = SidebarInputContainerView()
    private let commitField = NSTextField()
    private let commitSplitButton = SidebarSplitCommitButton()
    private let gitEmptyLabel = NSTextField(wrappingLabelWithString: "No Git repository")
    private let gitScrollView = NSScrollView()
    private let gitTableView = GitChangesTableView()
    private let gitContextMenu = NSMenu()

    private let gitHistorySectionView = SidebarSectionContainerView(title: "Git History")
    private let gitHistoryFilterContainer = SidebarInputContainerView()
    private let gitHistoryFilterIconView = NSImageView()
    private let gitHistoryFilterField = NSTextField()
    private let gitHistoryFilterClearButton = PhasmHoverButton(
        symbolName: "xmark.circle.fill",
        lucideName: "x",
        iconSize: 10,
        pointSize: 9.5,
        weight: .medium,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Clear Filter"
    )
    private let historyFileFilterBar = NSView()
    private let historyFileFilterLabel = NSTextField(labelWithString: "")
    private let historyFileFilterClearButton = PhasmHoverButton(
        symbolName: "xmark.circle.fill",
        lucideName: "x",
        iconSize: 10,
        pointSize: 9.5,
        weight: .medium,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Clear File History Filter"
    )
    private var historyFileFilterTopConstraint: NSLayoutConstraint?
    private var historyFileFilterHeightConstraint: NSLayoutConstraint?
    private let gitHistoryEmptyLabel = NSTextField(wrappingLabelWithString: "No Git repository")
    private let gitHistoryScrollView = NSScrollView()
    private let gitHistoryTableView = NSTableView()
    private let gitHistoryContextMenu = NSMenu()

    private var projects: [PhasmProject] = []
    private var activeProjectID: UUID?
    private var activeProjectName: String = "Phasm"
    private var workspaces: [WorkspaceContext] = []
    private var workspaceSnapshots: [WorkspaceRowSnapshot] = []
    private var activeWorkspaceID: UUID?
    private var activeWorkspaceRootURL: URL?
    private var lastGitRepoRootURL: URL?
    private var terminalWorks: [TerminalWorkItem] = []
    private var terminalRows: [TerminalSidebarRow] = []
    private var collapsedTerminalTabIDs: Set<UUID> = []
    private var showAgentStatus: Bool = false
    private var gitRows: [GitSidebarRow] = []
    private var gitHistoryRows: [GitHistorySidebarRow] = []
    private var lastGitRowsInput: GitRowsInput?
    private var gitRowsBuildGeneration: UInt64 = 0
    private var gitRowsBuildTask: Task<Void, Never>?
    private var currentGitStatus: GitRepositoryStatus?
    private var gitStashes: [GitStashEntry] = []
    private var gitHistoryState = GitHistoryViewState()
    private var isGitRemoteBusy = false
    private var gitFilterQuery: String = ""
    private var gitHistoryFilterQuery: String = ""
    var gitStagingMode: GitStagingMode = .multiFile {
        didSet {
            guard oldValue != gitStagingMode else { return }
            if isViewLoaded {
                gitTableView.allowsMultipleSelection = (gitStagingMode == .multiFile)
            }
            if currentGitStatus != nil {
                rebuildGitRowsAndReload()
            }
        }
    }

    func setGitStagingMode(_ mode: GitStagingMode) {
        gitStagingMode = mode
    }

    private var isGitTreeMode: Bool = true
    private var collapsedGitDirectoryKeys: Set<String> = []
    private var availableBranches: [String] = []
    private var selectedBranchName: String = ""
    private var isReloadingTables = false
    private var suppressNextClickAction: (tableID: ObjectIdentifier, row: Int)?

    private let canonicalSectionOrder: [SidebarSection] = [.workspaces, .terminals, .git, .gitHistory]
    private var visibleSections: Set<SidebarSection> = SidebarSection.defaultVisibleSections
    private var sectionHeightRatios: [SidebarSection: CGFloat] = [
        .workspaces: 0.27,
        .terminals: 0.27,
        .git: 0.46,
        .gitHistory: 0.30,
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
    private var gitHistoryMinHeightConstraint: NSLayoutConstraint?

    override func loadView() {
        view = PhasmFrostedView(frame: .zero)

        setupHeaderBar()
        setupWorkspacesSection()
        setupTerminalsSection()
        setupGitSection()
        setupGitHistorySection()

        sectionsSplitView.isVertical = false
        sectionsSplitView.dividerStyle = .thin
        sectionsSplitView.delegate = self
        sectionsSplitView.translatesAutoresizingMaskIntoConstraints = false
        sectionsSplitView.addArrangedSubview(workspacesSectionView)
        sectionsSplitView.addArrangedSubview(terminalsSectionView)
        sectionsSplitView.addArrangedSubview(gitSectionView)

        view.addSubview(headerBar)
        view.addSubview(topDivider)
        view.addSubview(sectionsSplitView)

        let wsMin = workspacesSectionView.heightAnchor.constraint(greaterThanOrEqualToConstant: 56)
        wsMin.priority = NSLayoutConstraint.Priority(750)
        let termMin = terminalsSectionView.heightAnchor.constraint(greaterThanOrEqualToConstant: 56)
        termMin.priority = NSLayoutConstraint.Priority(750)
        let gitMin = gitSectionView.heightAnchor.constraint(greaterThanOrEqualToConstant: 140)
        gitMin.priority = NSLayoutConstraint.Priority(750)
        let gitHistoryMin = gitHistorySectionView.heightAnchor.constraint(greaterThanOrEqualToConstant: 120)
        gitHistoryMin.priority = NSLayoutConstraint.Priority(750)
        workspacesMinHeightConstraint = wsMin
        terminalsMinHeightConstraint = termMin
        gitMinHeightConstraint = gitMin
        gitHistoryMinHeightConstraint = gitHistoryMin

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
        stashes: [GitStashEntry] = [],
        gitHistory: GitHistoryViewState = GitHistoryViewState(),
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
        self.activeWorkspaceRootURL = appState.activeWorkspace?.rootURL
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
        gitSectionView.setFocused(appState.focusedSection == .git)
        gitHistorySectionView.setFocused(appState.focusedSection == .gitHistory)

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

        updateGitUI(
            rootURL: activeWorkspaceRootURL,
            gitStatus: gitStatus,
            branches: branches,
            stashes: stashes,
            gitHistory: gitHistory,
            isRemoteBusy: isGitRemoteBusy
        )
    }

    func revealCommitInHistory(hash: String) {
        loadViewIfNeeded()
        guard let row = gitHistoryRows.firstIndex(where: {
            if case .commit(let commit, _) = $0 {
                return commit.hash == hash
            }
            return false
        }) else {
            return
        }
        isReloadingTables = true
        gitHistoryTableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        gitHistoryTableView.scrollRowToVisible(row)
        isReloadingTables = false
    }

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

    func focusCommitInput() {
        loadViewIfNeeded()
        view.window?.makeFirstResponder(commitField)
    }

    func submitCommitFromShortcut() {
        guard let gitStatus = currentGitStatus, !gitStatus.stagedEntries.isEmpty else {
            NSSound.beep()
            return
        }
        let message = commitField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if message.isEmpty {
            focusCommitInput()
            return
        }
        onCommit?(message, false)
    }

    func amendCommitFromMenu() {
        loadViewIfNeeded()
        let hasStaged = !(currentGitStatus?.stagedEntries.isEmpty ?? true)
        let message = commitField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if hasStaged || !message.isEmpty {
            onCommit?(message, true)
        } else {
            focusCommitInput()
        }
    }

    func clearCommitMessage() {
        commitField.stringValue = ""
        updateCommitControls()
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
        switch section {
        case .workspaces: return workspacesMinHeightConstraint
        case .terminals: return terminalsMinHeightConstraint
        case .git: return gitMinHeightConstraint
        case .gitHistory: return gitHistoryMinHeightConstraint
        }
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

    private func applyVisibleSections(_ newVisibleSections: Set<SidebarSection>) {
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
        switch section {
        case .workspaces: return 56
        case .terminals: return 56
        case .git: return 140
        case .gitHistory: return 120
        }
    }

    private func sectionView(for section: SidebarSection) -> NSView {
        switch section {
        case .workspaces: return workspacesSectionView
        case .terminals: return terminalsSectionView
        case .git: return gitSectionView
        case .gitHistory: return gitHistorySectionView
        }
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
        gitSectionView.onSectionClicked = { [weak self] in
            self?.onFocusSection?(.git)
        }
        gitSectionView.onPerformKeyEquivalent = { [weak self] event in
            self?.handleGitSectionKeyEquivalent(event) ?? false
        }
        gitSectionView.onRefreshTheme = { [weak self] in
            guard let self else { return }
            self.branchButton.refreshTheme()
            self.gitMoreButton.refreshTheme()
            self.gitFilterContainer.refreshTheme()
            self.gitFilterField.textColor = PhasmColors.textPrimary
            self.gitFilterIconView.contentTintColor = PhasmColors.textTertiary
            self.gitFilterClearButton.normalTintColor = PhasmColors.textTertiary
            self.gitViewModeButton.refreshTheme()
            self.commitDivider.refreshTheme()
            self.commitFieldContainer.refreshTheme()
            self.commitField.textColor = PhasmColors.textPrimary
            self.commitSplitButton.refreshTheme()
            self.gitEmptyLabel.textColor = PhasmColors.textTertiary
        }

        branchButton.target = self
        branchButton.action = #selector(branchButtonTapped)
        branchButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        gitMoreButton.target = self
        gitMoreButton.action = #selector(gitMoreButtonTapped)
        gitMoreButton.setContentHuggingPriority(.required, for: .horizontal)
        gitMoreButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        gitHeaderAccessoryView.translatesAutoresizingMaskIntoConstraints = false
        gitHeaderAccessoryView.addSubview(branchButton)
        gitHeaderAccessoryView.addSubview(gitMoreButton)
        NSLayoutConstraint.activate([
            branchButton.leadingAnchor.constraint(equalTo: gitHeaderAccessoryView.leadingAnchor),
            branchButton.centerYAnchor.constraint(equalTo: gitHeaderAccessoryView.centerYAnchor),
            branchButton.heightAnchor.constraint(equalToConstant: 22),

            gitMoreButton.leadingAnchor.constraint(equalTo: branchButton.trailingAnchor, constant: 4),
            gitMoreButton.trailingAnchor.constraint(equalTo: gitHeaderAccessoryView.trailingAnchor),
            gitMoreButton.centerYAnchor.constraint(equalTo: gitHeaderAccessoryView.centerYAnchor),
            gitMoreButton.widthAnchor.constraint(equalToConstant: 22),
            gitMoreButton.heightAnchor.constraint(equalToConstant: 22),
            gitHeaderAccessoryView.heightAnchor.constraint(equalToConstant: 22),
        ])
        gitSectionView.setHeaderTrailingAccessory(gitHeaderAccessoryView)

        gitFilterRowView.translatesAutoresizingMaskIntoConstraints = false

        gitFilterIconView.image = PhasmIcons.lucide("search", size: 11, fallbackSymbol: "magnifyingglass")
        gitFilterIconView.imageScaling = .scaleProportionallyDown
        gitFilterIconView.contentTintColor = PhasmColors.textTertiary
        gitFilterIconView.translatesAutoresizingMaskIntoConstraints = false

        gitFilterField.placeholderString = "Filter files..."
        gitFilterField.font = .systemFont(ofSize: 11.5)
        gitFilterField.textColor = PhasmColors.textPrimary
        gitFilterField.focusRingType = .none
        gitFilterField.isBezeled = false
        gitFilterField.drawsBackground = false
        gitFilterField.usesSingleLineMode = true
        gitFilterField.delegate = self
        gitFilterField.translatesAutoresizingMaskIntoConstraints = false
        gitFilterField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        gitFilterClearButton.target = self
        gitFilterClearButton.action = #selector(gitFilterClearTapped)
        gitFilterClearButton.normalTintColor = PhasmColors.textTertiary
        gitFilterClearButton.isHidden = true
        gitFilterClearButton.setContentHuggingPriority(.required, for: .horizontal)
        gitFilterClearButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        gitFilterContainer.addSubview(gitFilterIconView)
        gitFilterContainer.addSubview(gitFilterField)
        gitFilterContainer.addSubview(gitFilterClearButton)

        gitViewModeButton.target = self
        gitViewModeButton.action = #selector(gitViewModeTapped)
        gitViewModeButton.setContentHuggingPriority(.required, for: .horizontal)
        gitViewModeButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        updateGitViewModeButton()

        commitField.placeholderString = "Commit message (Cmd+K)"
        commitField.font = .systemFont(ofSize: 12)
        commitField.textColor = PhasmColors.textPrimary
        commitField.focusRingType = .none
        commitField.isBezeled = false
        commitField.drawsBackground = false
        commitField.usesSingleLineMode = true
        commitField.delegate = self
        commitField.translatesAutoresizingMaskIntoConstraints = false
        commitField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        commitFieldContainer.addSubview(commitField)

        commitSplitButton.onPrimaryClick = { [weak self] in
            self?.commitPrimaryTapped()
        }
        commitSplitButton.onMenuClick = { [weak self] anchorView in
            self?.showCommitMenu(anchoredTo: anchorView)
        }
        commitSplitButton.setContentHuggingPriority(.required, for: .horizontal)
        commitSplitButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        configureSidebarTable(
            gitTableView,
            scrollView: gitScrollView,
            columnID: "GitColumn",
            rowHeight: 24,
            action: #selector(gitTableClicked)
        )
        gitTableView.allowsMultipleSelection = (gitStagingMode == .multiFile)
        gitTableView.onSpaceKey = { [weak self] in
            self?.toggleStagingForSelectedGitRows()
        }
        gitContextMenu.autoenablesItems = false
        gitContextMenu.delegate = self
        gitTableView.menu = gitContextMenu

        gitEmptyLabel.font = .systemFont(ofSize: 11.5)
        gitEmptyLabel.textColor = PhasmColors.textTertiary
        gitEmptyLabel.alignment = .center
        gitEmptyLabel.translatesAutoresizingMaskIntoConstraints = false
        gitEmptyLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        gitFilterRowView.addSubview(gitFilterContainer)
        gitFilterRowView.addSubview(gitViewModeButton)

        let body = gitSectionView.contentView
        body.addSubview(gitFilterRowView)
        body.addSubview(gitScrollView)
        body.addSubview(commitDivider)
        body.addSubview(commitFieldContainer)
        body.addSubview(commitSplitButton)
        body.addSubview(gitEmptyLabel)

        NSLayoutConstraint.activate([
            gitFilterRowView.topAnchor.constraint(equalTo: body.topAnchor, constant: 4),
            gitFilterRowView.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: PhasmSpacing.sm),
            gitFilterRowView.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -PhasmSpacing.sm),
            gitFilterRowView.heightAnchor.constraint(equalToConstant: 24),

            gitFilterContainer.centerYAnchor.constraint(equalTo: gitFilterRowView.centerYAnchor),
            gitFilterContainer.leadingAnchor.constraint(equalTo: gitFilterRowView.leadingAnchor),
            gitFilterContainer.trailingAnchor.constraint(equalTo: gitViewModeButton.leadingAnchor, constant: -4),
            gitFilterContainer.heightAnchor.constraint(equalToConstant: 24),

            gitFilterIconView.leadingAnchor.constraint(equalTo: gitFilterContainer.leadingAnchor, constant: 6),
            gitFilterIconView.centerYAnchor.constraint(equalTo: gitFilterContainer.centerYAnchor),
            gitFilterIconView.widthAnchor.constraint(equalToConstant: 11),
            gitFilterIconView.heightAnchor.constraint(equalToConstant: 11),

            gitFilterField.leadingAnchor.constraint(equalTo: gitFilterIconView.trailingAnchor, constant: 4),
            gitFilterField.trailingAnchor.constraint(equalTo: gitFilterClearButton.leadingAnchor, constant: -2),
            gitFilterField.centerYAnchor.constraint(equalTo: gitFilterContainer.centerYAnchor),

            gitFilterClearButton.trailingAnchor.constraint(equalTo: gitFilterContainer.trailingAnchor, constant: -3),
            gitFilterClearButton.centerYAnchor.constraint(equalTo: gitFilterContainer.centerYAnchor),
            gitFilterClearButton.widthAnchor.constraint(equalToConstant: 16),
            gitFilterClearButton.heightAnchor.constraint(equalToConstant: 16),

            gitViewModeButton.centerYAnchor.constraint(equalTo: gitFilterRowView.centerYAnchor),
            gitViewModeButton.trailingAnchor.constraint(equalTo: gitFilterRowView.trailingAnchor),
            gitViewModeButton.widthAnchor.constraint(equalToConstant: 22),
            gitViewModeButton.heightAnchor.constraint(equalToConstant: 22),

            gitScrollView.topAnchor.constraint(equalTo: gitFilterRowView.bottomAnchor, constant: 4),
            gitScrollView.leadingAnchor.constraint(equalTo: body.leadingAnchor),
            gitScrollView.trailingAnchor.constraint(equalTo: body.trailingAnchor),
            gitScrollView.bottomAnchor.constraint(equalTo: commitDivider.topAnchor),

            commitDivider.leadingAnchor.constraint(equalTo: body.leadingAnchor),
            commitDivider.trailingAnchor.constraint(equalTo: body.trailingAnchor),
            commitDivider.bottomAnchor.constraint(equalTo: commitFieldContainer.topAnchor, constant: -6),

            commitFieldContainer.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: PhasmSpacing.sm),
            commitFieldContainer.trailingAnchor.constraint(equalTo: commitSplitButton.leadingAnchor, constant: -6),
            commitFieldContainer.bottomAnchor.constraint(equalTo: body.bottomAnchor, constant: -6),
            commitFieldContainer.heightAnchor.constraint(equalToConstant: 26),

            commitField.leadingAnchor.constraint(equalTo: commitFieldContainer.leadingAnchor, constant: PhasmSpacing.s),
            commitField.trailingAnchor.constraint(equalTo: commitFieldContainer.trailingAnchor, constant: -PhasmSpacing.s),
            commitField.centerYAnchor.constraint(equalTo: commitFieldContainer.centerYAnchor),

            commitSplitButton.centerYAnchor.constraint(equalTo: commitFieldContainer.centerYAnchor),
            commitSplitButton.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -PhasmSpacing.sm),
            commitSplitButton.heightAnchor.constraint(equalToConstant: 26),

            gitEmptyLabel.centerYAnchor.constraint(equalTo: body.centerYAnchor),
            gitEmptyLabel.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: 14),
            gitEmptyLabel.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -14),
        ])
    }

    private func setupGitHistorySection() {
        gitHistorySectionView.onSectionClicked = { [weak self] in
            self?.onFocusSection?(.gitHistory)
        }
        gitHistorySectionView.onPerformKeyEquivalent = { [weak self] event in
            self?.handleGitHistorySectionKeyEquivalent(event) ?? false
        }
        gitHistorySectionView.onRefreshTheme = { [weak self] in
            guard let self else { return }
            self.gitHistoryFilterContainer.refreshTheme()
            self.gitHistoryFilterField.textColor = PhasmColors.textPrimary
            self.gitHistoryFilterIconView.contentTintColor = PhasmColors.textTertiary
            self.gitHistoryFilterClearButton.normalTintColor = PhasmColors.textTertiary
            self.historyFileFilterLabel.textColor = PhasmColors.accentBlue
            self.historyFileFilterClearButton.normalTintColor = PhasmColors.textTertiary
            self.gitHistoryEmptyLabel.textColor = PhasmColors.textTertiary
        }

        gitHistoryFilterIconView.image = PhasmIcons.lucide("search", size: 11, fallbackSymbol: "magnifyingglass")
        gitHistoryFilterIconView.imageScaling = .scaleProportionallyDown
        gitHistoryFilterIconView.contentTintColor = PhasmColors.textTertiary
        gitHistoryFilterIconView.translatesAutoresizingMaskIntoConstraints = false

        gitHistoryFilterField.placeholderString = "Filter commits (message, author, sha)..."
        gitHistoryFilterField.font = .systemFont(ofSize: 11.5)
        gitHistoryFilterField.textColor = PhasmColors.textPrimary
        gitHistoryFilterField.focusRingType = .none
        gitHistoryFilterField.isBezeled = false
        gitHistoryFilterField.drawsBackground = false
        gitHistoryFilterField.usesSingleLineMode = true
        gitHistoryFilterField.delegate = self
        gitHistoryFilterField.translatesAutoresizingMaskIntoConstraints = false
        gitHistoryFilterField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        gitHistoryFilterClearButton.target = self
        gitHistoryFilterClearButton.action = #selector(gitHistoryFilterClearTapped)
        gitHistoryFilterClearButton.normalTintColor = PhasmColors.textTertiary
        gitHistoryFilterClearButton.isHidden = true
        gitHistoryFilterClearButton.setContentHuggingPriority(.required, for: .horizontal)
        gitHistoryFilterClearButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        gitHistoryFilterContainer.addSubview(gitHistoryFilterIconView)
        gitHistoryFilterContainer.addSubview(gitHistoryFilterField)
        gitHistoryFilterContainer.addSubview(gitHistoryFilterClearButton)

        historyFileFilterBar.translatesAutoresizingMaskIntoConstraints = false
        historyFileFilterBar.isHidden = true
        historyFileFilterLabel.font = .systemFont(ofSize: 11, weight: .medium)
        historyFileFilterLabel.textColor = PhasmColors.accentBlue
        historyFileFilterLabel.lineBreakMode = .byTruncatingMiddle
        historyFileFilterLabel.translatesAutoresizingMaskIntoConstraints = false
        historyFileFilterLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        historyFileFilterClearButton.target = self
        historyFileFilterClearButton.action = #selector(historyFileFilterClearTapped)
        historyFileFilterClearButton.normalTintColor = PhasmColors.textTertiary
        historyFileFilterClearButton.setContentHuggingPriority(.required, for: .horizontal)
        historyFileFilterClearButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        historyFileFilterBar.addSubview(historyFileFilterLabel)
        historyFileFilterBar.addSubview(historyFileFilterClearButton)

        configureSidebarTable(
            gitHistoryTableView,
            scrollView: gitHistoryScrollView,
            columnID: "GitHistoryColumn",
            rowHeight: 44,
            action: #selector(gitHistoryTableClicked)
        )
        gitHistoryContextMenu.autoenablesItems = false
        gitHistoryContextMenu.delegate = self
        gitHistoryTableView.menu = gitHistoryContextMenu

        gitHistoryEmptyLabel.font = .systemFont(ofSize: 11.5)
        gitHistoryEmptyLabel.textColor = PhasmColors.textTertiary
        gitHistoryEmptyLabel.alignment = .center
        gitHistoryEmptyLabel.translatesAutoresizingMaskIntoConstraints = false
        gitHistoryEmptyLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let body = gitHistorySectionView.contentView
        body.addSubview(gitHistoryFilterContainer)
        body.addSubview(historyFileFilterBar)
        body.addSubview(gitHistoryScrollView)
        body.addSubview(gitHistoryEmptyLabel)

        let historyFilterTop = historyFileFilterBar.topAnchor.constraint(
            equalTo: gitHistoryFilterContainer.bottomAnchor,
            constant: 0
        )
        let historyFilterHeight = historyFileFilterBar.heightAnchor.constraint(equalToConstant: 0)
        historyFileFilterTopConstraint = historyFilterTop
        historyFileFilterHeightConstraint = historyFilterHeight

        NSLayoutConstraint.activate([
            gitHistoryFilterContainer.topAnchor.constraint(equalTo: body.topAnchor, constant: 4),
            gitHistoryFilterContainer.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: PhasmSpacing.sm),
            gitHistoryFilterContainer.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -PhasmSpacing.sm),
            gitHistoryFilterContainer.heightAnchor.constraint(equalToConstant: 24),

            gitHistoryFilterIconView.leadingAnchor.constraint(equalTo: gitHistoryFilterContainer.leadingAnchor, constant: 6),
            gitHistoryFilterIconView.centerYAnchor.constraint(equalTo: gitHistoryFilterContainer.centerYAnchor),
            gitHistoryFilterIconView.widthAnchor.constraint(equalToConstant: 11),
            gitHistoryFilterIconView.heightAnchor.constraint(equalToConstant: 11),

            gitHistoryFilterField.leadingAnchor.constraint(equalTo: gitHistoryFilterIconView.trailingAnchor, constant: 4),
            gitHistoryFilterField.trailingAnchor.constraint(equalTo: gitHistoryFilterClearButton.leadingAnchor, constant: -2),
            gitHistoryFilterField.centerYAnchor.constraint(equalTo: gitHistoryFilterContainer.centerYAnchor),

            gitHistoryFilterClearButton.trailingAnchor.constraint(equalTo: gitHistoryFilterContainer.trailingAnchor, constant: -3),
            gitHistoryFilterClearButton.centerYAnchor.constraint(equalTo: gitHistoryFilterContainer.centerYAnchor),
            gitHistoryFilterClearButton.widthAnchor.constraint(equalToConstant: 16),
            gitHistoryFilterClearButton.heightAnchor.constraint(equalToConstant: 16),

            historyFilterTop,
            historyFileFilterBar.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: PhasmSpacing.sm),
            historyFileFilterBar.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -PhasmSpacing.sm),
            historyFilterHeight,

            historyFileFilterLabel.leadingAnchor.constraint(equalTo: historyFileFilterBar.leadingAnchor, constant: 2),
            historyFileFilterLabel.trailingAnchor.constraint(lessThanOrEqualTo: historyFileFilterClearButton.leadingAnchor, constant: -4),
            historyFileFilterLabel.centerYAnchor.constraint(equalTo: historyFileFilterBar.centerYAnchor),

            historyFileFilterClearButton.trailingAnchor.constraint(equalTo: historyFileFilterBar.trailingAnchor),
            historyFileFilterClearButton.centerYAnchor.constraint(equalTo: historyFileFilterBar.centerYAnchor),
            historyFileFilterClearButton.widthAnchor.constraint(equalToConstant: 16),
            historyFileFilterClearButton.heightAnchor.constraint(equalToConstant: 16),

            gitHistoryScrollView.topAnchor.constraint(equalTo: historyFileFilterBar.bottomAnchor, constant: 4),
            gitHistoryScrollView.leadingAnchor.constraint(equalTo: body.leadingAnchor),
            gitHistoryScrollView.trailingAnchor.constraint(equalTo: body.trailingAnchor),
            gitHistoryScrollView.bottomAnchor.constraint(equalTo: body.bottomAnchor),

            gitHistoryEmptyLabel.centerYAnchor.constraint(equalTo: body.centerYAnchor),
            gitHistoryEmptyLabel.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: 14),
            gitHistoryEmptyLabel.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -14),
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

    private func updateGitUI(
        rootURL: URL?,
        gitStatus: GitRepositoryStatus?,
        branches: [String],
        stashes: [GitStashEntry],
        gitHistory: GitHistoryViewState,
        isRemoteBusy: Bool
    ) {
        let hasRepo = rootURL != nil && gitStatus != nil
        if rootURL?.standardizedFileURL != lastGitRepoRootURL {
            lastGitRepoRootURL = rootURL?.standardizedFileURL
            collapsedGitDirectoryKeys.removeAll()
        }
        currentGitStatus = gitStatus
        gitStashes = hasRepo ? stashes : []
        gitHistoryState = hasRepo ? gitHistory : GitHistoryViewState()
        isGitRemoteBusy = isRemoteBusy

        gitHeaderAccessoryView.isHidden = !hasRepo
        gitFilterRowView.isHidden = !hasRepo
        gitScrollView.isHidden = !hasRepo
        commitDivider.isHidden = !hasRepo
        commitFieldContainer.isHidden = !hasRepo
        commitSplitButton.isHidden = !hasRepo
        gitEmptyLabel.isHidden = hasRepo

        gitHistoryFilterContainer.isHidden = !hasRepo
        gitHistoryScrollView.isHidden = !hasRepo
        gitHistoryEmptyLabel.isHidden = hasRepo
        updateHistoryFileFilterBar(hasRepo: hasRepo)

        guard let gitStatus else {
            availableBranches = []
            selectedBranchName = ""
            gitRowsBuildTask?.cancel()
            gitRowsBuildTask = nil
            gitRowsBuildGeneration &+= 1
            lastGitRowsInput = nil
            if !gitRows.isEmpty {
                gitRows = []
                isReloadingTables = true
                gitTableView.reloadData()
                isReloadingTables = false
            }
            if !gitHistoryRows.isEmpty {
                gitHistoryRows = []
                isReloadingTables = true
                gitHistoryTableView.reloadData()
                isReloadingTables = false
            }
            return
        }

        let currentBranch = gitStatus.branch.head ?? "(detached)"
        let ahead = gitStatus.branch.ahead
        let behind = gitStatus.branch.behind
        selectedBranchName = currentBranch
        if branches.isEmpty {
            availableBranches = [currentBranch]
        } else if branches.contains(currentBranch) {
            availableBranches = branches
        } else {
            availableBranches = [currentBranch] + branches
        }
        branchButton.setBranchName(currentBranch, ahead: ahead, behind: behind)

        updateCommitControls()
        rebuildGitRowsAndReload()
        rebuildGitHistoryRowsAndReload()
    }

    private func updateHistoryFileFilterBar(hasRepo: Bool) {
        if hasRepo, let filePath = gitHistoryState.fileFilterPath, !filePath.isEmpty {
            historyFileFilterBar.isHidden = false
            historyFileFilterLabel.stringValue = "File: \(URL(fileURLWithPath: filePath).lastPathComponent)"
            historyFileFilterLabel.toolTip = filePath
            historyFileFilterTopConstraint?.constant = 4
            historyFileFilterHeightConstraint?.constant = 20
        } else {
            historyFileFilterBar.isHidden = true
            historyFileFilterTopConstraint?.constant = 0
            historyFileFilterHeightConstraint?.constant = 0
        }
    }

    private func handleGitSectionKeyEquivalent(_ event: NSEvent) -> Bool {
        guard !gitSectionView.isHidden,
              activeWorkspaceRootURL != nil,
              currentGitStatus != nil,
              let firstResponderView = view.window?.firstResponder as? NSView,
              firstResponderView.isDescendant(of: gitSectionView) else {
            return false
        }

        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if modifiers == .command, chars == "f" {
            onFocusSection?(.git)
            view.window?.makeFirstResponder(gitFilterField)
            return true
        }
        if modifiers == .command,
           (event.keyCode == 36 || event.keyCode == 76),
           (firstResponderView === commitField || firstResponderView.isDescendant(of: commitField)) {
            commitPrimaryTapped()
            return true
        }
        return false
    }

    private func handleGitHistorySectionKeyEquivalent(_ event: NSEvent) -> Bool {
        guard !gitHistorySectionView.isHidden,
              activeWorkspaceRootURL != nil,
              currentGitStatus != nil,
              let firstResponderView = view.window?.firstResponder as? NSView,
              firstResponderView.isDescendant(of: gitHistorySectionView) else {
            return false
        }

        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if modifiers == .command, chars == "f" {
            onFocusSection?(.gitHistory)
            view.window?.makeFirstResponder(gitHistoryFilterField)
            return true
        }
        return false
    }

    @objc private func historyFileFilterClearTapped() {
        onFocusSection?(.gitHistory)
        onClearHistoryFileFilter?()
    }

    private func rebuildGitRowsAndReload() {
        guard let gitStatus = currentGitStatus else { return }

        let input = GitRowsInput(
            entries: gitStatus.entries,
            stashes: gitStashes,
            filterQuery: gitFilterQuery.trimmingCharacters(in: .whitespacesAndNewlines),
            isTreeMode: isGitTreeMode,
            collapsedDirectoryKeys: collapsedGitDirectoryKeys,
            stagingMode: gitStagingMode
        )
        guard input != lastGitRowsInput else { return }
        lastGitRowsInput = input

        gitRowsBuildTask?.cancel()
        gitRowsBuildTask = nil
        gitRowsBuildGeneration &+= 1
        let generation = gitRowsBuildGeneration

        if input.entries.count <= 200 {
            applyBuiltGitRows(Self.buildGitRows(for: input))
            return
        }

        gitRowsBuildTask = Task { [weak self] in
            let rows = await Task.detached(priority: .userInitiated) {
                Self.buildGitRows(for: input)
            }.value
            guard let self, !Task.isCancelled, self.gitRowsBuildGeneration == generation else { return }
            self.gitRowsBuildTask = nil
            self.applyBuiltGitRows(rows)
        }
    }

    private func rebuildGitHistoryRowsAndReload() {
        guard currentGitStatus != nil else { return }
        let rows = Self.buildHistoryRows(
            state: gitHistoryState,
            filterQuery: gitHistoryFilterQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        if gitHistoryRows != rows {
            gitHistoryRows = rows
            isReloadingTables = true
            gitHistoryTableView.reloadData()
            isReloadingTables = false
        }
    }

    private func applyBuiltGitRows(_ rows: [GitSidebarRow]) {
        let rowsChanged = gitRows != rows
        gitRows = rows
        if rowsChanged {
            isReloadingTables = true
            gitTableView.reloadData()
            isReloadingTables = false
        }
    }

    nonisolated private static func buildGitRows(for input: GitRowsInput) -> [GitSidebarRow] {
        var rows: [GitSidebarRow] = []
        let isFiltering = !input.filterQuery.isEmpty

        switch input.stagingMode {
        case .multiFile:
            let allUnified = GitFileTreeBuilder.unifiedEntries(
                from: GitRepositoryStatus(branch: GitBranchStatus(), entries: input.entries)
            )
            let filtered = GitFileTreeBuilder.filter(allUnified, query: input.filterQuery)

            if allUnified.isEmpty {
                rows.append(.header("Working tree clean"))
            } else if filtered.isEmpty {
                rows.append(.header("No matching files"))
            } else {
                let stagedCount = allUnified.filter(\.hasStagedChanges).count
                let title = isFiltering
                    ? "Changes (\(filtered.count)/\(allUnified.count))"
                    : "Changes (\(stagedCount)/\(allUnified.count))"
                let headerCheckState = GitFileTreeBuilder.aggregatedCheckState(for: filtered)
                rows.append(
                    .changesHeader(
                        title: title,
                        checkState: headerCheckState,
                        paths: filtered.map(\.path),
                        isFiltered: isFiltering
                    )
                )
                appendGitFileRows(
                    from: filtered,
                    isTreeMode: input.isTreeMode,
                    collapsedDirectoryKeys: input.collapsedDirectoryKeys,
                    into: &rows
                )
            }

        case .singleFile:
            let allStaged = input.entries.filter(\.isStaged)
            let allChanges = input.entries.filter { $0.isUnstaged || $0.isUntracked }
            let filteredStaged = GitFileTreeBuilder.filter(allStaged, query: input.filterQuery)
            let filteredChanges = GitFileTreeBuilder.filter(allChanges, query: input.filterQuery)

            if allStaged.isEmpty && allChanges.isEmpty {
                rows.append(.header("Working tree clean"))
            } else if filteredStaged.isEmpty && filteredChanges.isEmpty {
                rows.append(.header("No matching files"))
            } else {
                if !filteredStaged.isEmpty {
                    let stagedTitle = isFiltering
                        ? "Staged (\(filteredStaged.count)/\(allStaged.count))"
                        : "Staged (\(allStaged.count))"
                    rows.append(.header(stagedTitle))
                    appendClassicGitFileRows(
                        from: filteredStaged,
                        staged: true,
                        sectionKey: "staged",
                        isTreeMode: input.isTreeMode,
                        collapsedDirectoryKeys: input.collapsedDirectoryKeys,
                        into: &rows
                    )
                }
                if !filteredChanges.isEmpty {
                    let changesTitle = isFiltering
                        ? "Changes (\(filteredChanges.count)/\(allChanges.count))"
                        : "Changes (\(allChanges.count))"
                    rows.append(.header(changesTitle))
                    appendClassicGitFileRows(
                        from: filteredChanges,
                        staged: false,
                        sectionKey: "changes",
                        isTreeMode: input.isTreeMode,
                        collapsedDirectoryKeys: input.collapsedDirectoryKeys,
                        into: &rows
                    )
                }
            }
        }

        if !input.stashes.isEmpty {
            rows.append(.header("Stashes (\(input.stashes.count))"))
            rows.append(contentsOf: input.stashes.map { .stash($0) })
        }
        return rows
    }

    nonisolated private static func buildHistoryRows(
        state: GitHistoryViewState,
        filterQuery: String
    ) -> [GitHistorySidebarRow] {
        var rows: [GitHistorySidebarRow] = []
        if let error = state.errorMessage, !error.isEmpty {
            rows.append(.header(error))
            return rows
        }
        if state.commits.isEmpty {
            if state.isLoading {
                rows.append(.header("Loading history..."))
            } else {
                rows.append(.header("No commits"))
            }
            return rows
        }

        let filtered: [GitCommitSummary]
        if filterQuery.isEmpty {
            filtered = state.commits
        } else {
            filtered = state.commits.filter { commit in
                if commit.subject.localizedCaseInsensitiveContains(filterQuery)
                    || commit.authorName.localizedCaseInsensitiveContains(filterQuery)
                    || commit.authorEmail.localizedCaseInsensitiveContains(filterQuery)
                    || commit.shortHash.localizedCaseInsensitiveContains(filterQuery)
                    || commit.hash.localizedCaseInsensitiveContains(filterQuery)
                    || commit.refs.contains(where: { $0.localizedCaseInsensitiveContains(filterQuery) }) {
                    return true
                }
                if let files = state.commitFilesByHash[commit.hash],
                   files.contains(where: { $0.path.localizedCaseInsensitiveContains(filterQuery) }) {
                    return true
                }
                return false
            }
        }

        if filtered.isEmpty {
            rows.append(.header("No matching commits"))
        } else {
            for commit in filtered {
                let isExpanded = state.expandedCommitHash == commit.hash
                rows.append(.commit(commit, isExpanded: isExpanded))
                if isExpanded {
                    if state.loadingCommitFilesHash == commit.hash && state.commitFilesByHash[commit.hash] == nil {
                        rows.append(.commitLoading(commitHash: commit.hash))
                    } else if let files = state.commitFilesByHash[commit.hash] {
                        if files.isEmpty {
                            rows.append(.header("No changed files"))
                        } else {
                            for file in files {
                                rows.append(.commitFile(commit: commit, file: file))
                            }
                        }
                    }
                }
            }
        }

        if state.hasMore {
            rows.append(.loadMoreCommits(isLoading: state.isLoading))
        }
        return rows
    }

    nonisolated private static func appendGitFileRows(
        from entries: [GitUnifiedChangeEntry],
        isTreeMode: Bool,
        collapsedDirectoryKeys: Set<String>,
        into rows: inout [GitSidebarRow]
    ) {
        if isTreeMode {
            let treeRows = GitFileTreeBuilder.buildUnifiedRows(
                from: entries,
                collapsedDirectoryKeys: collapsedDirectoryKeys
            )
            for treeRow in treeRows {
                switch treeRow {
                case .directory(
                    let key,
                    let displayName,
                    let fullPath,
                    let depth,
                    let fileCount,
                    let checkState,
                    let filePaths,
                    let isCollapsed
                ):
                    rows.append(
                        .directory(
                            key: key,
                            displayName: displayName,
                            fullPath: fullPath,
                            depth: depth,
                            fileCount: fileCount,
                            checkState: checkState,
                            filePaths: filePaths,
                            isCollapsed: isCollapsed
                        )
                    )
                case .file(let entry, let displayName, let depth):
                    rows.append(.entry(entry, displayName: displayName, depth: depth))
                }
            }
        } else {
            rows.append(contentsOf: entries.map { .entry($0, displayName: $0.path, depth: 0) })
        }
    }

    nonisolated private static func appendClassicGitFileRows(
        from entries: [GitStatusEntry],
        staged: Bool,
        sectionKey: String,
        isTreeMode: Bool,
        collapsedDirectoryKeys: Set<String>,
        into rows: inout [GitSidebarRow]
    ) {
        if isTreeMode {
            let treeRows = GitFileTreeBuilder.buildRows(
                from: entries,
                sectionKey: sectionKey,
                collapsedDirectoryKeys: collapsedDirectoryKeys
            )
            for treeRow in treeRows {
                switch treeRow {
                case .directory(
                    let key,
                    let displayName,
                    let fullPath,
                    let depth,
                    let fileCount,
                    let isCollapsed
                ):
                    rows.append(
                        .directory(
                            key: key,
                            displayName: displayName,
                            fullPath: fullPath,
                            depth: depth,
                            fileCount: fileCount,
                            checkState: nil,
                            filePaths: [],
                            isCollapsed: isCollapsed
                        )
                    )
                case .file(let entry, let displayName, let depth):
                    rows.append(.classicEntry(entry, staged: staged, displayName: displayName, depth: depth))
                }
            }
        } else {
            rows.append(contentsOf: entries.map { .classicEntry($0, staged: staged, displayName: $0.path, depth: 0) })
        }
    }

    private func updateGitViewModeButton() {
        let lucideName = isGitTreeMode ? "folder-tree" : "list"
        let symbolName = isGitTreeMode ? "list.bullet.indent" : "list.bullet"
        gitViewModeButton.image = PhasmIcons.lucide(lucideName, size: 12, fallbackSymbol: symbolName)
        gitViewModeButton.toolTip = isGitTreeMode ? "View: Tree (click for Flat)" : "View: Flat (click for Tree)"
    }

    @objc private func gitFilterClearTapped() {
        onFocusSection?(.git)
        gitFilterField.stringValue = ""
        gitFilterQuery = ""
        gitFilterClearButton.isHidden = true
        rebuildGitRowsAndReload()
    }

    @objc private func gitHistoryFilterClearTapped() {
        onFocusSection?(.gitHistory)
        gitHistoryFilterField.stringValue = ""
        gitHistoryFilterQuery = ""
        gitHistoryFilterClearButton.isHidden = true
        rebuildGitHistoryRowsAndReload()
    }

    @objc private func gitViewModeTapped() {
        onFocusSection?(.git)
        isGitTreeMode.toggle()
        updateGitViewModeButton()
        rebuildGitRowsAndReload()
    }

    private func toggleGitDirectoryCollapsed(key: String) {
        if collapsedGitDirectoryKeys.contains(key) {
            collapsedGitDirectoryKeys.remove(key)
        } else {
            collapsedGitDirectoryKeys.insert(key)
        }
        rebuildGitRowsAndReload()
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

    @objc private func gitTableClicked() {
        let row = gitTableView.clickedRow
        guard !consumeSuppressedClick(for: gitTableView, row: row) else { return }
        onFocusSection?(.git)
        guard gitRows.indices.contains(row) else { return }
        switch gitRows[row] {
        case .directory(let key, _, _, _, _, _, _, _):
            toggleGitDirectoryCollapsed(key: key)
        case .entry(let entry, _, _):
            guard gitTableView.selectedRowIndexes.count <= 1 else { return }
            guard let rootURL = activeWorkspaceRootURL else { return }
            let fileURL = rootURL.appendingPathComponent(entry.path).standardizedFileURL
            onOpenDiff?(fileURL, entry.preferredDiffStaged)
        case .classicEntry(let entry, let staged, _, _):
            guard let rootURL = activeWorkspaceRootURL else { return }
            let fileURL = rootURL.appendingPathComponent(entry.path).standardizedFileURL
            onOpenDiff?(fileURL, staged)
        case .header, .changesHeader, .stash:
            break
        }
    }

    private func toggleStagingForSelectedGitRows() {
        onFocusSection?(.git)
        var selectedUnified: [GitUnifiedChangeEntry] = []
        var selectedClassic: [(entry: GitStatusEntry, staged: Bool)] = []
        for row in gitTableView.selectedRowIndexes where gitRows.indices.contains(row) {
            switch gitRows[row] {
            case .entry(let entry, _, _):
                selectedUnified.append(entry)
            case .classicEntry(let entry, let staged, _, _):
                selectedClassic.append((entry, staged))
            case .header, .changesHeader, .directory, .stash:
                break
            }
        }
        if !selectedUnified.isEmpty {
            let paths = selectedUnified.map(\.path)
            let state = GitFileTreeBuilder.aggregatedCheckState(for: selectedUnified)
            if state == .checked {
                onUnstagePaths?(paths)
            } else {
                onStagePaths?(paths)
            }
        } else if let first = selectedClassic.first {
            if first.staged {
                onUnstagePaths?([first.entry.path])
            } else {
                onStagePaths?([first.entry.path])
            }
        }
    }

    @objc private func gitHistoryTableClicked() {
        let row = gitHistoryTableView.clickedRow
        guard !consumeSuppressedClick(for: gitHistoryTableView, row: row) else { return }
        onFocusSection?(.gitHistory)
        guard gitHistoryRows.indices.contains(row) else { return }
        switch gitHistoryRows[row] {
        case .commit(let commit, _):
            onToggleExpandCommit?(commit)
        case .commitFile(let commit, let file):
            onOpenCommitFileDiff?(commit, file)
        case .loadMoreCommits(let isLoading):
            if !isLoading {
                onLoadMoreHistory?()
            }
        case .header, .commitLoading:
            break
        }
    }

    private func updateCommitControls() {
        let hasStaged = !(currentGitStatus?.stagedEntries.isEmpty ?? true)
        let hasMessage = !commitField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        commitSplitButton.isPrimaryEnabled = hasStaged && hasMessage
    }

    private func commitPrimaryTapped() {
        onFocusSection?(.git)
        guard let gitStatus = currentGitStatus, !gitStatus.stagedEntries.isEmpty else { return }
        let message = commitField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return }
        onCommit?(message, false)
    }

    private func showCommitMenu(anchoredTo anchorView: NSView) {
        onFocusSection?(.git)
        let menu = NSMenu()
        menu.autoenablesItems = false

        let hasStaged = !(currentGitStatus?.stagedEntries.isEmpty ?? true)
        let trimmedMessage = commitField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasMessage = !trimmedMessage.isEmpty

        let commitItem = NSMenuItem(title: "Commit", action: #selector(commitMenuCommitTapped), keyEquivalent: "")
        commitItem.target = self
        commitItem.isEnabled = hasStaged && hasMessage
        menu.addItem(commitItem)

        let amendItem = NSMenuItem(title: "Amend Last Commit", action: #selector(commitMenuAmendTapped), keyEquivalent: "")
        amendItem.target = self
        amendItem.isEnabled = hasStaged || hasMessage
        menu.addItem(amendItem)

        let commitAndPushItem = NSMenuItem(
            title: "Commit & Push",
            action: #selector(commitMenuCommitAndPushTapped),
            keyEquivalent: ""
        )
        commitAndPushItem.target = self
        commitAndPushItem.isEnabled = hasStaged && hasMessage && !isGitRemoteBusy
        menu.addItem(commitAndPushItem)

        let anchor = NSPoint(x: 0, y: anchorView.bounds.height + 4)
        menu.popUp(positioning: nil, at: anchor, in: anchorView)
    }

    @objc private func commitMenuCommitTapped() {
        commitPrimaryTapped()
    }

    @objc private func commitMenuAmendTapped() {
        onFocusSection?(.git)
        let hasStaged = !(currentGitStatus?.stagedEntries.isEmpty ?? true)
        let message = commitField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard hasStaged || !message.isEmpty else { return }
        onCommit?(message, true)
    }

    @objc private func commitMenuCommitAndPushTapped() {
        onFocusSection?(.git)
        guard let gitStatus = currentGitStatus, !gitStatus.stagedEntries.isEmpty, !isGitRemoteBusy else { return }
        let message = commitField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return }
        onCommitAndPush?(message)
    }

    @objc private func branchButtonTapped() {
        onFocusSection?(.git)
        let menu = NSMenu()
        menu.autoenablesItems = false
        for branch in availableBranches {
            let item = NSMenuItem(title: branch, action: nil, keyEquivalent: "")
            let isCurrent = (branch == selectedBranchName)
            if isCurrent {
                item.state = .on
            }
            if branch == "(detached)" {
                item.isEnabled = false
            } else {
                let submenu = NSMenu(title: branch)
                submenu.autoenablesItems = false

                let checkoutItem = NSMenuItem(
                    title: "Checkout",
                    action: #selector(branchMenuItemTapped(_:)),
                    keyEquivalent: ""
                )
                checkoutItem.target = self
                checkoutItem.representedObject = branch
                checkoutItem.isEnabled = !isCurrent
                submenu.addItem(checkoutItem)

                let newFromItem = NSMenuItem(
                    title: "New Branch from '\(branch)'...",
                    action: #selector(branchNewFromMenuItemTapped(_:)),
                    keyEquivalent: ""
                )
                newFromItem.target = self
                newFromItem.representedObject = branch
                submenu.addItem(newFromItem)

                let updateItem = NSMenuItem(
                    title: "Update",
                    action: #selector(branchUpdateMenuItemTapped(_:)),
                    keyEquivalent: ""
                )
                updateItem.target = self
                updateItem.representedObject = branch
                updateItem.isEnabled = !isGitRemoteBusy
                submenu.addItem(updateItem)

                submenu.addItem(.separator())

                let renameItem = NSMenuItem(
                    title: "Rename...",
                    action: #selector(branchRenameMenuItemTapped(_:)),
                    keyEquivalent: ""
                )
                renameItem.target = self
                renameItem.representedObject = branch
                submenu.addItem(renameItem)

                let deleteItem = NSMenuItem(
                    title: "Delete...",
                    action: #selector(branchDeleteMenuItemTapped(_:)),
                    keyEquivalent: ""
                )
                deleteItem.target = self
                deleteItem.representedObject = branch
                deleteItem.isEnabled = !isCurrent
                submenu.addItem(deleteItem)

                item.submenu = submenu
            }
            menu.addItem(item)
        }
        if !availableBranches.isEmpty {
            menu.addItem(.separator())
        }
        let newBranchItem = NSMenuItem(
            title: "New Branch...",
            action: #selector(newBranchMenuItemTapped),
            keyEquivalent: ""
        )
        newBranchItem.target = self
        menu.addItem(newBranchItem)

        let anchor = NSPoint(x: 0, y: branchButton.bounds.height + 4)
        menu.popUp(positioning: nil, at: anchor, in: branchButton)
    }

    @objc private func branchMenuItemTapped(_ sender: NSMenuItem) {
        guard let branch = sender.representedObject as? String else { return }
        onSwitchBranch?(branch)
    }

    @objc private func branchNewFromMenuItemTapped(_ sender: NSMenuItem) {
        guard let branch = sender.representedObject as? String else { return }
        onNewBranchFrom?(branch)
    }

    @objc private func branchUpdateMenuItemTapped(_ sender: NSMenuItem) {
        guard let branch = sender.representedObject as? String else { return }
        onUpdateBranch?(branch)
    }

    @objc private func branchRenameMenuItemTapped(_ sender: NSMenuItem) {
        guard let branch = sender.representedObject as? String else { return }
        onRenameBranch?(branch)
    }

    @objc private func branchDeleteMenuItemTapped(_ sender: NSMenuItem) {
        guard let branch = sender.representedObject as? String else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Delete branch \"\(branch)\"?"
        alert.informativeText = "This runs `git branch -d` and will refuse to delete unmerged branches."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.hideAppIcon()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        onDeleteBranch?(branch)
    }

    @objc private func newBranchMenuItemTapped() {
        onNewBranch?()
    }

    @objc private func pullButtonTapped() {
        onFocusSection?(.git)
        onPull?()
    }

    @objc private func pushButtonTapped() {
        onFocusSection?(.git)
        onPush?()
    }

    @objc private func gitMoreButtonTapped() {
        onFocusSection?(.git)
        let menu = NSMenu()
        menu.autoenablesItems = false

        let ahead = currentGitStatus?.branch.ahead ?? 0
        let behind = currentGitStatus?.branch.behind ?? 0
        let hasUnstagedOrUntracked = currentGitStatus?.entries.contains { $0.isUnstaged || $0.isUntracked } ?? false
        let hasStaged = !(currentGitStatus?.stagedEntries.isEmpty ?? true)
        let hasAnyChanges = !(currentGitStatus?.entries.isEmpty ?? true)

        let pullTitle = behind > 0 ? "Pull (↓\(behind))" : "Pull"
        let pullItem = NSMenuItem(title: pullTitle, action: #selector(pullButtonTapped), keyEquivalent: "")
        pullItem.target = self
        pullItem.isEnabled = !isGitRemoteBusy
        menu.addItem(pullItem)

        let pushTitle = ahead > 0 ? "Push (↑\(ahead))" : "Push"
        let pushItem = NSMenuItem(title: pushTitle, action: #selector(pushButtonTapped), keyEquivalent: "")
        pushItem.target = self
        pushItem.isEnabled = !isGitRemoteBusy
        menu.addItem(pushItem)

        let fetchItem = NSMenuItem(title: "Fetch", action: #selector(gitFetchMenuTapped), keyEquivalent: "")
        fetchItem.target = self
        fetchItem.isEnabled = !isGitRemoteBusy
        menu.addItem(fetchItem)

        let forcePushItem = NSMenuItem(title: "Force Push...", action: #selector(gitForcePushMenuTapped), keyEquivalent: "")
        forcePushItem.target = self
        forcePushItem.isEnabled = !isGitRemoteBusy
        menu.addItem(forcePushItem)

        menu.addItem(.separator())

        let stageAllItem = NSMenuItem(title: "Stage All", action: #selector(gitStageAllMenuTapped), keyEquivalent: "")
        stageAllItem.target = self
        stageAllItem.isEnabled = hasUnstagedOrUntracked
        menu.addItem(stageAllItem)

        let unstageAllItem = NSMenuItem(title: "Unstage All", action: #selector(gitUnstageAllMenuTapped), keyEquivalent: "")
        unstageAllItem.target = self
        unstageAllItem.isEnabled = hasStaged
        menu.addItem(unstageAllItem)

        menu.addItem(.separator())

        let stashItem = NSMenuItem(title: "Stash Changes...", action: #selector(gitStashChangesMenuTapped), keyEquivalent: "")
        stashItem.target = self
        stashItem.isEnabled = hasAnyChanges
        menu.addItem(stashItem)

        let popStashItem = NSMenuItem(title: "Pop Latest Stash", action: #selector(gitPopLatestStashMenuTapped), keyEquivalent: "")
        popStashItem.target = self
        popStashItem.isEnabled = !gitStashes.isEmpty
        menu.addItem(popStashItem)

        menu.addItem(.separator())

        let consoleItem = NSMenuItem(title: "Git Console...", action: #selector(gitConsoleMenuTapped), keyEquivalent: "")
        consoleItem.target = self
        consoleItem.isEnabled = true
        menu.addItem(consoleItem)

        let anchor = NSPoint(x: 0, y: gitMoreButton.bounds.height + 4)
        menu.popUp(positioning: nil, at: anchor, in: gitMoreButton)
    }

    @objc private func gitConsoleMenuTapped() {
        onOpenGitConsole?()
    }

    @objc private func gitFetchMenuTapped() {
        onFetch?()
    }

    @objc private func gitForcePushMenuTapped() {
        onForcePush?()
    }

    @objc private func gitStageAllMenuTapped() {
        onStageAll?()
    }

    @objc private func gitUnstageAllMenuTapped() {
        onUnstageAll?()
    }

    @objc private func gitStashChangesMenuTapped() {
        onStashChanges?()
    }

    @objc private func gitPopLatestStashMenuTapped() {
        onPopStash?(nil)
    }

    @objc private func contextOpenDiffTapped(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? GitEntryContextPayload else { return }
        onOpenDiff?(payload.fileURL, payload.staged)
    }

    @objc private func contextOpenFileTapped(_ sender: NSMenuItem) {
        guard let fileURL = sender.representedObject as? URL else { return }
        onOpenFile?(fileURL)
    }

    @objc private func contextSendToTerminalTapped(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? GitSendToTerminalPayload else { return }
        onSendFileToTerminal?(payload.fileURL, payload.targetTerminalTabID)
    }

    @objc private func contextStagePathsTapped(_ sender: NSMenuItem) {
        guard let paths = sender.representedObject as? [String], !paths.isEmpty else { return }
        onStagePaths?(paths)
    }

    @objc private func contextUnstagePathsTapped(_ sender: NSMenuItem) {
        guard let paths = sender.representedObject as? [String], !paths.isEmpty else { return }
        onUnstagePaths?(paths)
    }

    @objc private func contextDiscardEntriesTapped(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? GitDiscardEntriesPayload, !payload.entries.isEmpty else {
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        if payload.entries.count == 1, let entry = payload.entries.first {
            alert.messageText = "Discard changes to \"\(entry.path)\"?"
            alert.informativeText = entry.isUntracked
                ? "This untracked file will be permanently deleted from disk."
                : "Your uncommitted changes to this file will be permanently lost."
        } else {
            let hasUntracked = payload.entries.contains(where: \.isUntracked)
            alert.messageText = "Discard changes to \(payload.entries.count) files?"
            alert.informativeText = hasUntracked
                ? "Uncommitted changes will be lost and untracked files will be permanently deleted from disk."
                : "Your uncommitted changes to these \(payload.entries.count) files will be permanently lost."
        }
        alert.addButton(withTitle: "Discard")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.hideAppIcon()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        onDiscardEntries?(payload.entries.map { ($0.path, $0.isUntracked) })
    }

    @objc private func contextPopStashTapped(_ sender: NSMenuItem) {
        guard let stash = sender.representedObject as? GitStashEntry else { return }
        onPopStash?(stash.reference)
    }

    @objc private func contextApplyStashTapped(_ sender: NSMenuItem) {
        guard let stash = sender.representedObject as? GitStashEntry else { return }
        onApplyStash?(stash.reference)
    }

    @objc private func contextDropStashTapped(_ sender: NSMenuItem) {
        guard let stash = sender.representedObject as? GitStashEntry else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Drop \(stash.reference)?"
        alert.informativeText = "This will permanently delete stash \"\(stash.message)\"."
        alert.addButton(withTitle: "Drop")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.hideAppIcon()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        onDropStash?(stash.reference)
    }

    @objc private func contextShowFileHistoryTapped(_ sender: NSMenuItem) {
        guard let fileURL = sender.representedObject as? URL else { return }
        onShowFileHistory?(fileURL)
    }

    @objc private func contextSendCommitToAgentTapped(_ sender: NSMenuItem) {
        guard let commit = sender.representedObject as? GitCommitSummary else { return }
        onSendCommitToAgent?(commit)
    }

    @objc private func contextCopyCommitHashTapped(_ sender: NSMenuItem) {
        guard let hash = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(hash, forType: .string)
    }

    @objc private func contextOpenCommitFileDiffTapped(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? GitCommitFileContextPayload else { return }
        onOpenCommitFileDiff?(payload.commit, payload.file)
    }
}

extension LeftSidebarViewController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        if tableView === workspacesTableView {
            return workspaces.count
        }
        if tableView === terminalsTableView {
            return terminalRows.count
        }
        if tableView === gitHistoryTableView {
            return gitHistoryRows.count
        }
        return gitRows.count
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if tableView === workspacesTableView {
            return 28
        }
        if tableView === terminalsTableView {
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
        if tableView === gitHistoryTableView, gitHistoryRows.indices.contains(row) {
            switch gitHistoryRows[row] {
            case .commit:
                return 44
            case .loadMoreCommits:
                return 28
            case .header, .commitLoading, .commitFile:
                return 24
            }
        }
        return 24
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        if tableView === gitTableView,
           gitRows.indices.contains(row) {
            switch gitRows[row] {
            case .header, .changesHeader, .directory:
                let rowView = NSTableRowView()
                rowView.selectionHighlightStyle = .none
                return rowView
            case .entry, .classicEntry, .stash:
                break
            }
        }
        if tableView === gitHistoryTableView,
           gitHistoryRows.indices.contains(row) {
            switch gitHistoryRows[row] {
            case .header, .commitLoading, .loadMoreCommits:
                let rowView = NSTableRowView()
                rowView.selectionHighlightStyle = .none
                return rowView
            case .commit, .commitFile:
                break
            }
        }
        return PhasmRoundedSelectionRowView()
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

        if tableView === terminalsTableView {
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

        if tableView === gitHistoryTableView {
            guard gitHistoryRows.indices.contains(row) else { return nil }
            switch gitHistoryRows[row] {
            case .header(let title):
                let id = NSUserInterfaceItemIdentifier("GitHistoryHeaderCell")
                let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView)
                    ?? makeGitHeaderCell(identifier: id)
                cell.textField?.stringValue = title
                return cell
            case .commit(let commit, let isExpanded):
                let id = NSUserInterfaceItemIdentifier("GitCommitCell")
                let cell = (tableView.makeView(withIdentifier: id, owner: self) as? GitCommitCellView)
                    ?? GitCommitCellView(identifier: id)
                cell.configure(commit: commit, isExpanded: isExpanded)
                return cell
            case .commitLoading:
                let id = NSUserInterfaceItemIdentifier("GitHistoryHeaderCell")
                let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView)
                    ?? makeGitHeaderCell(identifier: id)
                cell.textField?.stringValue = "    Loading files..."
                return cell
            case .commitFile(_, let file):
                let id = NSUserInterfaceItemIdentifier("GitCommitFileCell")
                let cell = (tableView.makeView(withIdentifier: id, owner: self) as? GitCommitFileCellView)
                    ?? GitCommitFileCellView(identifier: id)
                cell.configure(file: file)
                return cell
            case .loadMoreCommits(let isLoading):
                let id = NSUserInterfaceItemIdentifier("GitLoadMoreCell")
                let cell = (tableView.makeView(withIdentifier: id, owner: self) as? GitLoadMoreCellView)
                    ?? GitLoadMoreCellView(identifier: id)
                cell.configure(isLoading: isLoading)
                return cell
            }
        }

        guard gitRows.indices.contains(row) else { return nil }
        switch gitRows[row] {
        case .header(let title):
            let id = NSUserInterfaceItemIdentifier("GitHeaderCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView)
                ?? makeGitHeaderCell(identifier: id)
            cell.textField?.stringValue = title
            return cell
        case .changesHeader(let title, let checkState, let paths, let isFiltered):
            let id = NSUserInterfaceItemIdentifier("GitChangesHeaderCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? SidebarGitChangesHeaderCellView)
                ?? SidebarGitChangesHeaderCellView(identifier: id)
            cell.configure(title: title, checkState: checkState) { [weak self] in
                guard let self else { return }
                self.onFocusSection?(.git)
                if checkState == .checked {
                    if isFiltered {
                        self.onUnstagePaths?(paths)
                    } else {
                        self.onUnstageAll?()
                    }
                } else {
                    if isFiltered {
                        self.onStagePaths?(paths)
                    } else {
                        self.onStageAll?()
                    }
                }
            }
            return cell
        case .directory(_, let displayName, let fullPath, let depth, let fileCount, let checkState, let filePaths, let isCollapsed):
            let id = NSUserInterfaceItemIdentifier("GitDirectoryCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? GitDirectoryCellView)
                ?? GitDirectoryCellView(identifier: id)
            cell.configure(
                displayName: displayName,
                fullPath: fullPath,
                depth: depth,
                fileCount: fileCount,
                checkState: checkState,
                isCollapsed: isCollapsed
            ) { [weak self] in
                guard let self, let checkState else { return }
                self.onFocusSection?(.git)
                if checkState == .checked {
                    self.onUnstagePaths?(filePaths)
                } else {
                    self.onStagePaths?(filePaths)
                }
            }
            return cell
        case .entry(let entry, let displayName, let depth):
            let id = NSUserInterfaceItemIdentifier("GitEntryCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? GitEntryCellView)
                ?? GitEntryCellView(identifier: id)
            cell.configure(
                entry: entry,
                displayName: displayName,
                depth: depth,
                isTreeMode: isGitTreeMode
            ) { [weak self] in
                guard let self else { return }
                self.onFocusSection?(.git)
                if entry.checkState == .checked {
                    self.onUnstagePaths?([entry.path])
                } else {
                    self.onStagePaths?([entry.path])
                }
            }
            return cell
        case .classicEntry(let entry, let staged, let displayName, let depth):
            let id = NSUserInterfaceItemIdentifier("GitClassicEntryCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? GitClassicEntryCellView)
                ?? GitClassicEntryCellView(identifier: id)
            cell.configure(
                entry: entry,
                staged: staged,
                displayName: displayName,
                depth: depth,
                isTreeMode: isGitTreeMode
            ) { [weak self] in
                guard let self else { return }
                self.onFocusSection?(.git)
                if staged {
                    self.onUnstagePaths?([entry.path])
                } else {
                    self.onStagePaths?([entry.path])
                }
            }
            return cell
        case .stash(let stash):
            let id = NSUserInterfaceItemIdentifier("GitStashCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? GitStashCellView)
                ?? GitStashCellView(identifier: id)
            cell.configure(stash: stash) { [weak self] in
                self?.onPopStash?(stash.reference)
            }
            return cell
        }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if tableView === gitTableView {
            guard gitRows.indices.contains(row) else { return false }
            switch gitRows[row] {
            case .header, .changesHeader, .directory:
                return false
            case .entry, .classicEntry, .stash:
                return true
            }
        }
        if tableView === gitHistoryTableView {
            guard gitHistoryRows.indices.contains(row) else { return false }
            switch gitHistoryRows[row] {
            case .header, .commitLoading, .loadMoreCommits:
                return false
            case .commit, .commitFile:
                return true
            }
        }
        return true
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
            return
        }

        if tableView === gitTableView {
            guard gitTableView.selectedRowIndexes.count == 1 else {
                onFocusSection?(.git)
                return
            }
            let row = gitTableView.selectedRow
            guard gitRows.indices.contains(row) else { return }
            switch gitRows[row] {
            case .entry(let entry, _, _):
                guard let rootURL = activeWorkspaceRootURL else { return }
                recordSelectionHandled(for: tableView, row: row)
                onFocusSection?(.git)
                let fileURL = rootURL.appendingPathComponent(entry.path).standardizedFileURL
                onOpenDiff?(fileURL, entry.preferredDiffStaged)
            case .classicEntry(let entry, let staged, _, _):
                guard let rootURL = activeWorkspaceRootURL else { return }
                recordSelectionHandled(for: tableView, row: row)
                onFocusSection?(.git)
                let fileURL = rootURL.appendingPathComponent(entry.path).standardizedFileURL
                onOpenDiff?(fileURL, staged)
            case .header, .changesHeader, .directory, .stash:
                return
            }
            return
        }

        if tableView === gitHistoryTableView {
            let row = gitHistoryTableView.selectedRow
            guard gitHistoryRows.indices.contains(row) else { return }
            switch gitHistoryRows[row] {
            case .commit(let commit, _):
                recordSelectionHandled(for: tableView, row: row)
                onFocusSection?(.gitHistory)
                onToggleExpandCommit?(commit)
            case .commitFile(let commit, let file):
                recordSelectionHandled(for: tableView, row: row)
                onFocusSection?(.gitHistory)
                onOpenCommitFileDiff?(commit, file)
            case .header, .commitLoading, .loadMoreCommits:
                return
            }
        }
    }

    private func makeGitHeaderCell(identifier: NSUserInterfaceItemIdentifier) -> NSTableCellView {
        SidebarGitHeaderCellView(identifier: identifier)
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

private struct GitRowsInput: Equatable, Sendable {
    let entries: [GitStatusEntry]
    let stashes: [GitStashEntry]
    let filterQuery: String
    let isTreeMode: Bool
    let collapsedDirectoryKeys: Set<String>
    let stagingMode: GitStagingMode
}

private enum GitSidebarRow: Equatable, Sendable {
    case header(String)
    case changesHeader(title: String, checkState: GitCheckState, paths: [String], isFiltered: Bool)
    case directory(
        key: String,
        displayName: String,
        fullPath: String,
        depth: Int,
        fileCount: Int,
        checkState: GitCheckState?,
        filePaths: [String],
        isCollapsed: Bool
    )
    case entry(GitUnifiedChangeEntry, displayName: String, depth: Int)
    case classicEntry(GitStatusEntry, staged: Bool, displayName: String, depth: Int)
    case stash(GitStashEntry)
}

private enum GitHistorySidebarRow: Equatable, Sendable {
    case header(String)
    case commit(GitCommitSummary, isExpanded: Bool)
    case commitLoading(commitHash: String)
    case commitFile(commit: GitCommitSummary, file: GitCommitFileChange)
    case loadMoreCommits(isLoading: Bool)
}

private final class GitCommitFileContextPayload: NSObject {
    let commit: GitCommitSummary
    let file: GitCommitFileChange

    init(commit: GitCommitSummary, file: GitCommitFileChange) {
        self.commit = commit
        self.file = file
    }
}

private final class GitEntryContextPayload: NSObject {
    let fileURL: URL
    let staged: Bool

    init(fileURL: URL, staged: Bool) {
        self.fileURL = fileURL
        self.staged = staged
    }
}

private final class GitDiscardEntriesPayload: NSObject {
    let entries: [(path: String, isUntracked: Bool)]

    init(entries: [(path: String, isUntracked: Bool)]) {
        self.entries = entries
    }
}

private final class GitSendToTerminalPayload: NSObject {
    let fileURL: URL
    let targetTerminalTabID: UUID

    init(fileURL: URL, targetTerminalTabID: UUID) {
        self.fileURL = fileURL
        self.targetTerminalTabID = targetTerminalTabID
    }
}

extension LeftSidebarViewController: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === gitContextMenu {
            populateGitChangesContextMenu(menu)
        } else if menu === gitHistoryContextMenu {
            populateGitHistoryContextMenu(menu)
        }
    }

    private func populateGitChangesContextMenu(_ menu: NSMenu) {
        menu.removeAllItems()

        let row = gitTableView.clickedRow
        guard gitRows.indices.contains(row) else { return }

        switch gitRows[row] {
        case .header, .changesHeader, .directory:
            return
        case .entry(let clickedEntry, _, _):
            guard let rootURL = activeWorkspaceRootURL else { return }

            let targetEntries: [GitUnifiedChangeEntry]
            if gitTableView.selectedRowIndexes.contains(row) {
                var selected: [GitUnifiedChangeEntry] = []
                for idx in gitTableView.selectedRowIndexes where gitRows.indices.contains(idx) {
                    if case .entry(let entry, _, _) = gitRows[idx] {
                        selected.append(entry)
                    }
                }
                targetEntries = selected.isEmpty ? [clickedEntry] : selected
            } else {
                targetEntries = [clickedEntry]
            }

            if targetEntries.count > 1 {
                let stageablePaths = targetEntries.filter { $0.checkState != .checked }.map(\.path)
                let unstageablePaths = targetEntries.filter(\.hasStagedChanges).map(\.path)
                let discardableEntries = targetEntries.filter(\.hasUnstagedChanges)

                let stageItem = NSMenuItem(
                    title: "Stage Selected (\(targetEntries.count))",
                    action: #selector(contextStagePathsTapped(_:)),
                    keyEquivalent: ""
                )
                stageItem.target = self
                stageItem.representedObject = stageablePaths
                stageItem.isEnabled = !stageablePaths.isEmpty
                menu.addItem(stageItem)

                let unstageItem = NSMenuItem(
                    title: "Unstage Selected (\(targetEntries.count))",
                    action: #selector(contextUnstagePathsTapped(_:)),
                    keyEquivalent: ""
                )
                unstageItem.target = self
                unstageItem.representedObject = unstageablePaths
                unstageItem.isEnabled = !unstageablePaths.isEmpty
                menu.addItem(unstageItem)

                if !discardableEntries.isEmpty {
                    menu.addItem(.separator())
                    let discardItem = NSMenuItem(
                        title: "Discard Selected (\(discardableEntries.count))...",
                        action: #selector(contextDiscardEntriesTapped(_:)),
                        keyEquivalent: ""
                    )
                    discardItem.target = self
                    discardItem.representedObject = GitDiscardEntriesPayload(
                        entries: discardableEntries.map { ($0.path, $0.isUntracked) }
                    )
                    menu.addItem(discardItem)
                }
                return
            }

            let entry = targetEntries[0]
            let fileURL = rootURL.appendingPathComponent(entry.path).standardizedFileURL
            let payload = GitEntryContextPayload(fileURL: fileURL, staged: entry.preferredDiffStaged)

            let openDiffItem = NSMenuItem(
                title: "Open Diff",
                action: #selector(contextOpenDiffTapped(_:)),
                keyEquivalent: ""
            )
            openDiffItem.target = self
            openDiffItem.representedObject = payload
            menu.addItem(openDiffItem)

            let openFileItem = NSMenuItem(
                title: "Open File",
                action: #selector(contextOpenFileTapped(_:)),
                keyEquivalent: ""
            )
            openFileItem.target = self
            openFileItem.representedObject = fileURL
            openFileItem.isEnabled = FileManager.default.fileExists(atPath: fileURL.path)
            menu.addItem(openFileItem)

            let historyItem = NSMenuItem(
                title: "Git History for File",
                action: #selector(contextShowFileHistoryTapped(_:)),
                keyEquivalent: ""
            )
            historyItem.target = self
            historyItem.representedObject = fileURL
            historyItem.isEnabled = !entry.isUntracked
            menu.addItem(historyItem)

            menu.addItem(makeSendToTerminalMenuItem(for: fileURL))

            menu.addItem(.separator())

            if entry.checkState != .checked {
                let stageItem = NSMenuItem(
                    title: "Stage",
                    action: #selector(contextStagePathsTapped(_:)),
                    keyEquivalent: ""
                )
                stageItem.target = self
                stageItem.representedObject = [entry.path]
                menu.addItem(stageItem)
            }

            if entry.hasStagedChanges {
                let unstageItem = NSMenuItem(
                    title: "Unstage",
                    action: #selector(contextUnstagePathsTapped(_:)),
                    keyEquivalent: ""
                )
                unstageItem.target = self
                unstageItem.representedObject = [entry.path]
                menu.addItem(unstageItem)
            }

            if entry.hasUnstagedChanges {
                let discardItem = NSMenuItem(
                    title: "Discard Changes...",
                    action: #selector(contextDiscardEntriesTapped(_:)),
                    keyEquivalent: ""
                )
                discardItem.target = self
                discardItem.representedObject = GitDiscardEntriesPayload(entries: [(entry.path, entry.isUntracked)])
                menu.addItem(discardItem)
            }
        case .classicEntry(let entry, let staged, _, _):
            guard let rootURL = activeWorkspaceRootURL else { return }
            let fileURL = rootURL.appendingPathComponent(entry.path).standardizedFileURL
            let payload = GitEntryContextPayload(fileURL: fileURL, staged: staged)

            let openDiffItem = NSMenuItem(
                title: "Open Diff",
                action: #selector(contextOpenDiffTapped(_:)),
                keyEquivalent: ""
            )
            openDiffItem.target = self
            openDiffItem.representedObject = payload
            menu.addItem(openDiffItem)

            let openFileItem = NSMenuItem(
                title: "Open File",
                action: #selector(contextOpenFileTapped(_:)),
                keyEquivalent: ""
            )
            openFileItem.target = self
            openFileItem.representedObject = fileURL
            openFileItem.isEnabled = FileManager.default.fileExists(atPath: fileURL.path)
            menu.addItem(openFileItem)

            let historyItem = NSMenuItem(
                title: "Git History for File",
                action: #selector(contextShowFileHistoryTapped(_:)),
                keyEquivalent: ""
            )
            historyItem.target = self
            historyItem.representedObject = fileURL
            historyItem.isEnabled = !entry.isUntracked
            menu.addItem(historyItem)

            menu.addItem(makeSendToTerminalMenuItem(for: fileURL))

            menu.addItem(.separator())

            if staged {
                let unstageItem = NSMenuItem(
                    title: "Unstage",
                    action: #selector(contextUnstagePathsTapped(_:)),
                    keyEquivalent: ""
                )
                unstageItem.target = self
                unstageItem.representedObject = [entry.path]
                menu.addItem(unstageItem)
            } else {
                let stageItem = NSMenuItem(
                    title: "Stage",
                    action: #selector(contextStagePathsTapped(_:)),
                    keyEquivalent: ""
                )
                stageItem.target = self
                stageItem.representedObject = [entry.path]
                menu.addItem(stageItem)

                let discardItem = NSMenuItem(
                    title: "Discard Changes...",
                    action: #selector(contextDiscardEntriesTapped(_:)),
                    keyEquivalent: ""
                )
                discardItem.target = self
                discardItem.representedObject = GitDiscardEntriesPayload(entries: [(entry.path, entry.isUntracked)])
                menu.addItem(discardItem)
            }
        case .stash(let stash):
            let popItem = NSMenuItem(
                title: "Pop Stash",
                action: #selector(contextPopStashTapped(_:)),
                keyEquivalent: ""
            )
            popItem.target = self
            popItem.representedObject = stash
            menu.addItem(popItem)

            let applyItem = NSMenuItem(
                title: "Apply Stash",
                action: #selector(contextApplyStashTapped(_:)),
                keyEquivalent: ""
            )
            applyItem.target = self
            applyItem.representedObject = stash
            menu.addItem(applyItem)

            menu.addItem(.separator())

            let dropItem = NSMenuItem(
                title: "Drop Stash...",
                action: #selector(contextDropStashTapped(_:)),
                keyEquivalent: ""
            )
            dropItem.target = self
            dropItem.representedObject = stash
            menu.addItem(dropItem)
        }
    }

    private func populateGitHistoryContextMenu(_ menu: NSMenu) {
        menu.removeAllItems()

        let row = gitHistoryTableView.clickedRow
        guard gitHistoryRows.indices.contains(row) else { return }

        switch gitHistoryRows[row] {
        case .header, .commitLoading, .loadMoreCommits:
            return
        case .commit(let commit, _):
            let sendItem = NSMenuItem(
                title: "Send Commit to Agent",
                action: #selector(contextSendCommitToAgentTapped(_:)),
                keyEquivalent: ""
            )
            sendItem.target = self
            sendItem.representedObject = commit
            menu.addItem(sendItem)

            menu.addItem(.separator())

            let copyShortItem = NSMenuItem(
                title: "Copy Short SHA (\(commit.shortHash))",
                action: #selector(contextCopyCommitHashTapped(_:)),
                keyEquivalent: ""
            )
            copyShortItem.target = self
            copyShortItem.representedObject = commit.shortHash
            menu.addItem(copyShortItem)

            let copyFullItem = NSMenuItem(
                title: "Copy Full SHA",
                action: #selector(contextCopyCommitHashTapped(_:)),
                keyEquivalent: ""
            )
            copyFullItem.target = self
            copyFullItem.representedObject = commit.hash
            menu.addItem(copyFullItem)
        case .commitFile(let commit, let file):
            let openDiffItem = NSMenuItem(
                title: "Open Diff",
                action: #selector(contextOpenCommitFileDiffTapped(_:)),
                keyEquivalent: ""
            )
            openDiffItem.target = self
            openDiffItem.representedObject = GitCommitFileContextPayload(commit: commit, file: file)
            menu.addItem(openDiffItem)

            if let rootURL = activeWorkspaceRootURL {
                let fileURL = rootURL.appendingPathComponent(file.path).standardizedFileURL
                let openFileItem = NSMenuItem(
                    title: "Open Current File",
                    action: #selector(contextOpenFileTapped(_:)),
                    keyEquivalent: ""
                )
                openFileItem.target = self
                openFileItem.representedObject = fileURL
                openFileItem.isEnabled = FileManager.default.fileExists(atPath: fileURL.path)
                menu.addItem(openFileItem)

                let historyItem = NSMenuItem(
                    title: "Git History for File",
                    action: #selector(contextShowFileHistoryTapped(_:)),
                    keyEquivalent: ""
                )
                historyItem.target = self
                historyItem.representedObject = fileURL
                menu.addItem(historyItem)
            }

            menu.addItem(.separator())

            let sendItem = NSMenuItem(
                title: "Send Commit to Agent",
                action: #selector(contextSendCommitToAgentTapped(_:)),
                keyEquivalent: ""
            )
            sendItem.target = self
            sendItem.representedObject = commit
            menu.addItem(sendItem)
        }
    }

    private func makeSendToTerminalMenuItem(for fileURL: URL) -> NSMenuItem {
        let sendItem = NSMenuItem(title: "Send to Terminal", action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: "Send to Terminal")
        submenu.autoenablesItems = false

        let targets = openTerminalTargetsProvider?() ?? []
        if targets.isEmpty {
            let emptyItem = NSMenuItem(title: "No Open Terminals", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            submenu.addItem(emptyItem)
        } else {
            for target in targets {
                let item = NSMenuItem(
                    title: target.title,
                    action: #selector(contextSendToTerminalTapped(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = GitSendToTerminalPayload(
                    fileURL: fileURL,
                    targetTerminalTabID: target.tabID
                )
                submenu.addItem(item)
            }
        }

        sendItem.submenu = submenu
        return sendItem
    }
}

extension LeftSidebarViewController: NSTextFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        if field === gitFilterField {
            let query = gitFilterField.stringValue
            gitFilterQuery = query
            gitFilterClearButton.isHidden = query.isEmpty
            rebuildGitRowsAndReload()
        } else if field === gitHistoryFilterField {
            let query = gitHistoryFilterField.stringValue
            gitHistoryFilterQuery = query
            gitHistoryFilterClearButton.isHidden = query.isEmpty
            rebuildGitHistoryRowsAndReload()
        } else if field === commitField {
            updateCommitControls()
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard commandSelector == #selector(NSResponder.cancelOperation(_:)) else {
            return false
        }
        if control === gitFilterField {
            if !gitFilterQuery.isEmpty {
                gitFilterClearTapped()
            } else {
                view.window?.makeFirstResponder(gitTableView)
            }
            return true
        }
        if control === gitHistoryFilterField {
            if !gitHistoryFilterQuery.isEmpty {
                gitHistoryFilterClearTapped()
            } else {
                view.window?.makeFirstResponder(gitHistoryTableView)
            }
            return true
        }
        return false
    }
}

@MainActor
private final class GitChangesTableView: NSTableView {
    var onSpaceKey: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.keyCode == 49, modifiers.isEmpty, selectedRowIndexes.count > 0 {
            onSpaceKey?()
            return
        }
        super.keyDown(with: event)
    }
}

@MainActor
private final class PhasmCheckboxButton: NSView, PhasmThemeRefreshable {
    var checkState: GitCheckState = .unchecked {
        didSet {
            if oldValue != checkState {
                needsDisplay = true
            }
        }
    }
    var onToggle: (() -> Void)?

    private var isHovered = false
    private var isPressed = false
    private var trackingAreaRef: NSTrackingArea?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area

        if let window {
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            let hovered = bounds.contains(point)
            if hovered != isHovered {
                isHovered = hovered
                needsDisplay = true
            }
        }
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        needsDisplay = true

        guard let window else { return }
        while true {
            guard let nextEvent = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) else { break }
            let location = convert(nextEvent.locationInWindow, from: nil)
            let inside = bounds.contains(location)
            if nextEvent.type == .leftMouseUp {
                isPressed = false
                isHovered = inside
                needsDisplay = true
                if inside {
                    onToggle?()
                }
                break
            } else if isPressed != inside {
                isPressed = inside
                needsDisplay = true
            }
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    func refreshTheme() {
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let boxSize: CGFloat = 14
        let boxRect = NSRect(
            x: floor((bounds.width - boxSize) / 2),
            y: floor((bounds.height - boxSize) / 2),
            width: boxSize,
            height: boxSize
        )

        switch checkState {
        case .unchecked:
            let strokeRect = boxRect.insetBy(dx: 0.75, dy: 0.75)
            let path = NSBezierPath(
                roundedRect: strokeRect,
                xRadius: PhasmRadius.xs - 0.5,
                yRadius: PhasmRadius.xs - 0.5
            )
            if isPressed {
                PhasmColors.pillHover.setFill()
                path.fill()
            } else if isHovered {
                PhasmColors.rowHover.setFill()
                path.fill()
            }
            let borderColor = isHovered
                ? PhasmColors.textSecondary
                : PhasmColors.textTertiary.withAlphaComponent(0.65)
            borderColor.setStroke()
            path.lineWidth = 1.25
            path.stroke()

        case .checked, .mixed:
            let fillPath = NSBezierPath(
                roundedRect: boxRect,
                xRadius: PhasmRadius.xs,
                yRadius: PhasmRadius.xs
            )
            let baseColor = PhasmColors.accentBlue
            let fillColor = isPressed ? baseColor.withAlphaComponent(0.82) : baseColor
            fillColor.setFill()
            fillPath.fill()

            NSColor.white.setStroke()
            let glyph = NSBezierPath()
            glyph.lineCapStyle = .round
            glyph.lineJoinStyle = .round

            if checkState == .checked {
                glyph.lineWidth = 1.65
                glyph.move(to: NSPoint(x: boxRect.minX + 3.4, y: boxRect.minY + 7.2))
                glyph.line(to: NSPoint(x: boxRect.minX + 5.9, y: boxRect.minY + 9.7))
                glyph.line(to: NSPoint(x: boxRect.minX + 10.6, y: boxRect.minY + 4.4))
            } else {
                glyph.lineWidth = 1.75
                glyph.move(to: NSPoint(x: boxRect.minX + 3.6, y: boxRect.midY))
                glyph.line(to: NSPoint(x: boxRect.maxX - 3.6, y: boxRect.midY))
            }
            glyph.stroke()
        }
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .checkBox }
    override func accessibilityValue() -> Any? {
        switch checkState {
        case .unchecked: return 0
        case .checked: return 1
        case .mixed: return 2
        }
    }
}

@MainActor
private final class SidebarGitChangesHeaderCellView: NSView, PhasmThemeRefreshable {
    private let checkbox = PhasmCheckboxButton()
    private let label = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = PhasmColors.textSecondary
        label.lineBreakMode = .byTruncatingTail
        label.usesSingleLineMode = true
        label.translatesAutoresizingMaskIntoConstraints = false

        addSubview(checkbox)
        addSubview(label)

        NSLayoutConstraint.activate([
            checkbox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: PhasmSpacing.sm - 2),
            checkbox.centerYAnchor.constraint(equalTo: centerYAnchor),
            checkbox.widthAnchor.constraint(equalToConstant: 18),
            checkbox.heightAnchor.constraint(equalToConstant: 18),

            label.leadingAnchor.constraint(equalTo: checkbox.trailingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -PhasmSpacing.sm),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String, checkState: GitCheckState, onToggle: @escaping () -> Void) {
        label.stringValue = title
        checkbox.checkState = checkState
        checkbox.onToggle = onToggle
        checkbox.toolTip = checkState == .checked ? "Unstage all changes" : "Stage all changes"
        checkbox.setAccessibilityLabel(checkState == .checked ? "Unstage all changes" : "Stage all changes")
        refreshTheme()
    }

    func refreshTheme() {
        label.textColor = PhasmColors.textSecondary
        checkbox.refreshTheme()
    }
}

@MainActor
private final class SidebarGitHeaderCellView: NSTableCellView, PhasmThemeRefreshable {
    private let label = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = PhasmColors.textSecondary
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: PhasmSpacing.sm),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -PhasmSpacing.sm),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func refreshTheme() {
        label.textColor = PhasmColors.textSecondary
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
private final class SidebarBranchButton: NSControl, PhasmThemeRefreshable {
    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let chevronView = NSImageView()
    private var isHovered = false
    private var trackingArea: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.s
        translatesAutoresizingMaskIntoConstraints = false
        toolTip = "Switch Git Branch"

        iconView.image = PhasmIcons.lucide("git-branch", size: 12, fallbackSymbol: "arrow.triangle.branch")
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        label.font = .systemFont(ofSize: 11.5, weight: .medium)
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        chevronView.image = PhasmIcons.lucide("chevrons-up-down", size: 10, fallbackSymbol: "chevron.up.chevron.down")
        chevronView.imageScaling = .scaleProportionallyDown
        chevronView.translatesAutoresizingMaskIntoConstraints = false

        addSubview(iconView)
        addSubview(label)
        addSubview(chevronView)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 12),
            iconView.heightAnchor.constraint(equalToConstant: 12),

            label.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 5),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),

            chevronView.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 5),
            chevronView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            chevronView.centerYAnchor.constraint(equalTo: centerYAnchor),
            chevronView.widthAnchor.constraint(equalToConstant: 10),
            chevronView.heightAnchor.constraint(equalToConstant: 10),
        ])

        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setBranchName(_ name: String, ahead: Int = 0, behind: Int = 0) {
        var parts = [name]
        if ahead > 0 {
            parts.append("↑\(ahead)")
        }
        if behind > 0 {
            parts.append("↓\(behind)")
        }
        label.stringValue = parts.joined(separator: " ")
        if ahead > 0 || behind > 0 {
            let syncSummary = [ahead > 0 ? "↑\(ahead)" : nil, behind > 0 ? "↓\(behind)" : nil]
                .compactMap { $0 }
                .joined(separator: " ")
            toolTip = "Switch Git Branch (\(name) \(syncSummary))"
        } else {
            toolTip = "Switch Git Branch (\(name))"
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area

        if let window {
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
        isHovered = true
        applyAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyAppearance()
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled, let action else { return }
        sendAction(action, to: target)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func applyAppearance() {
        let bg = isHovered ? PhasmColors.pillHover : PhasmColors.rowHover
        layer?.backgroundColor = bg.resolvedCGColor(in: self)
        iconView.contentTintColor = PhasmColors.textSecondary
        label.textColor = PhasmColors.textPrimary
        chevronView.contentTintColor = PhasmColors.textTertiary
    }
}

@MainActor
private final class SidebarInputContainerView: NSView, PhasmThemeRefreshable {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.s
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false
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
        layer?.backgroundColor = PhasmColors.rowHover.resolvedCGColor(in: self)
        layer?.borderColor = PhasmColors.hairline.resolvedCGColor(in: self)
    }
}

@MainActor
private final class SidebarSplitCommitButton: NSView, PhasmThemeRefreshable {
    var onPrimaryClick: (() -> Void)?
    var onMenuClick: ((NSView) -> Void)?

    var isPrimaryEnabled: Bool = false {
        didSet {
            guard isPrimaryEnabled != oldValue else { return }
            primaryButton.isEnabled = isPrimaryEnabled
            applyAppearance()
        }
    }

    private let primaryButton = NSButton()
    private let dividerView = NSView()
    private let menuButton = NSButton()
    private var isPrimaryHovered = false
    private var isMenuHovered = false
    private var primaryTrackingArea: NSTrackingArea?
    private var menuTrackingArea: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.s
        layer?.borderWidth = 1
        layer?.masksToBounds = true
        translatesAutoresizingMaskIntoConstraints = false

        primaryButton.title = "Commit"
        primaryButton.font = .systemFont(ofSize: 11.5, weight: .medium)
        primaryButton.isBordered = false
        primaryButton.bezelStyle = .regularSquare
        primaryButton.focusRingType = .none
        primaryButton.imagePosition = .noImage
        primaryButton.wantsLayer = true
        primaryButton.isEnabled = false
        primaryButton.toolTip = "Commit Staged Changes (Cmd+K)"
        primaryButton.target = self
        primaryButton.action = #selector(primaryTapped)
        primaryButton.translatesAutoresizingMaskIntoConstraints = false
        primaryButton.setContentHuggingPriority(.required, for: .horizontal)
        primaryButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        dividerView.wantsLayer = true
        dividerView.translatesAutoresizingMaskIntoConstraints = false

        menuButton.title = ""
        menuButton.isBordered = false
        menuButton.bezelStyle = .regularSquare
        menuButton.focusRingType = .none
        menuButton.imagePosition = .imageOnly
        menuButton.image = PhasmIcons.lucide("chevron-down", size: 10, fallbackSymbol: "chevron.down")
        menuButton.imageScaling = .scaleProportionallyDown
        menuButton.wantsLayer = true
        menuButton.toolTip = "More Commit Options"
        menuButton.target = self
        menuButton.action = #selector(menuTapped)
        menuButton.translatesAutoresizingMaskIntoConstraints = false
        menuButton.setContentHuggingPriority(.required, for: .horizontal)
        menuButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        addSubview(primaryButton)
        addSubview(dividerView)
        addSubview(menuButton)

        NSLayoutConstraint.activate([
            primaryButton.topAnchor.constraint(equalTo: topAnchor),
            primaryButton.bottomAnchor.constraint(equalTo: bottomAnchor),
            primaryButton.leadingAnchor.constraint(equalTo: leadingAnchor),
            primaryButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 58),

            dividerView.topAnchor.constraint(equalTo: topAnchor),
            dividerView.bottomAnchor.constraint(equalTo: bottomAnchor),
            dividerView.leadingAnchor.constraint(equalTo: primaryButton.trailingAnchor),
            dividerView.widthAnchor.constraint(equalToConstant: 1),

            menuButton.topAnchor.constraint(equalTo: topAnchor),
            menuButton.bottomAnchor.constraint(equalTo: bottomAnchor),
            menuButton.leadingAnchor.constraint(equalTo: dividerView.trailingAnchor),
            menuButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            menuButton.widthAnchor.constraint(equalToConstant: 20),
        ])

        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let primaryTrackingArea {
            removeTrackingArea(primaryTrackingArea)
        }
        if let menuTrackingArea {
            removeTrackingArea(menuTrackingArea)
        }
        let primaryArea = NSTrackingArea(
            rect: primaryButton.frame,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: ["segment": "primary"]
        )
        let menuArea = NSTrackingArea(
            rect: menuButton.frame,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: ["segment": "menu"]
        )
        addTrackingArea(primaryArea)
        addTrackingArea(menuArea)
        primaryTrackingArea = primaryArea
        menuTrackingArea = menuArea
    }

    override func mouseEntered(with event: NSEvent) {
        guard let segment = event.trackingArea?.userInfo?["segment"] as? String else { return }
        if segment == "primary" {
            isPrimaryHovered = true
        } else if segment == "menu" {
            isMenuHovered = true
        }
        applyAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        guard let segment = event.trackingArea?.userInfo?["segment"] as? String else { return }
        if segment == "primary" {
            isPrimaryHovered = false
        } else if segment == "menu" {
            isMenuHovered = false
        }
        applyAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func applyAppearance() {
        layer?.backgroundColor = PhasmColors.pillFill.resolvedCGColor(in: self)
        layer?.borderColor = PhasmColors.pillBorder.resolvedCGColor(in: self)
        dividerView.layer?.backgroundColor = PhasmColors.pillBorder.resolvedCGColor(in: self)

        let primaryBG = (isPrimaryHovered && isPrimaryEnabled) ? PhasmColors.pillHover : .clear
        primaryButton.layer?.backgroundColor = primaryBG.resolvedCGColor(in: self)

        let menuBG = isMenuHovered ? PhasmColors.pillHover : .clear
        menuButton.layer?.backgroundColor = menuBG.resolvedCGColor(in: self)
        menuButton.contentTintColor = PhasmColors.textSecondary

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        primaryButton.attributedTitle = NSAttributedString(
            string: "Commit",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
                .foregroundColor: isPrimaryEnabled ? PhasmColors.textPrimary : PhasmColors.textTertiary,
                .paragraphStyle: paragraph,
            ]
        )
    }

    @objc private func primaryTapped() {
        guard isPrimaryEnabled else { return }
        onPrimaryClick?()
    }

    @objc private func menuTapped() {
        onMenuClick?(self)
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

@MainActor
private final class GitDirectoryCellView: NSView, PhasmThemeRefreshable {
    private let checkbox = PhasmCheckboxButton()
    private let chevronView = NSImageView()
    private let folderIconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    private var checkboxLeadingConstraint: NSLayoutConstraint?
    private var chevronWithCheckboxConstraint: NSLayoutConstraint?
    private var chevronWithoutCheckboxConstraint: NSLayoutConstraint?

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        chevronView.imageScaling = .scaleProportionallyDown
        chevronView.contentTintColor = PhasmColors.textTertiary
        chevronView.translatesAutoresizingMaskIntoConstraints = false

        folderIconView.image = PhasmIcons.lucide("folder", size: 12, fallbackSymbol: "folder")
        folderIconView.imageScaling = .scaleProportionallyDown
        folderIconView.contentTintColor = PhasmColors.textSecondary
        folderIconView.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = .systemFont(ofSize: 12, weight: .regular)
        nameLabel.textColor = PhasmColors.textSecondary
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.usesSingleLineMode = true
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        countLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        countLabel.textColor = PhasmColors.textTertiary
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        countLabel.setContentHuggingPriority(.required, for: .horizontal)
        countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        addSubview(checkbox)
        addSubview(chevronView)
        addSubview(folderIconView)
        addSubview(nameLabel)
        addSubview(countLabel)

        let checkboxLeading = checkbox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10)
        let chevronWithCheckbox = chevronView.leadingAnchor.constraint(equalTo: checkbox.trailingAnchor, constant: 2)
        let chevronWithoutCheckbox = chevronView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12)
        checkboxLeadingConstraint = checkboxLeading
        chevronWithCheckboxConstraint = chevronWithCheckbox
        chevronWithoutCheckboxConstraint = chevronWithoutCheckbox

        NSLayoutConstraint.activate([
            checkboxLeading,
            checkbox.centerYAnchor.constraint(equalTo: centerYAnchor),
            checkbox.widthAnchor.constraint(equalToConstant: 18),
            checkbox.heightAnchor.constraint(equalToConstant: 18),

            chevronWithCheckbox,
            chevronView.centerYAnchor.constraint(equalTo: centerYAnchor),
            chevronView.widthAnchor.constraint(equalToConstant: 10),
            chevronView.heightAnchor.constraint(equalToConstant: 10),

            folderIconView.leadingAnchor.constraint(equalTo: chevronView.trailingAnchor, constant: 4),
            folderIconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            folderIconView.widthAnchor.constraint(equalToConstant: 12),
            folderIconView.heightAnchor.constraint(equalToConstant: 12),

            nameLabel.leadingAnchor.constraint(equalTo: folderIconView.trailingAnchor, constant: 5),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: countLabel.leadingAnchor, constant: -6),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            countLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            countLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        displayName: String,
        fullPath: String,
        depth: Int,
        fileCount: Int,
        checkState: GitCheckState?,
        isCollapsed: Bool,
        onToggleCheck: @escaping () -> Void
    ) {
        let indent = CGFloat(depth) * 12
        if let checkState {
            checkbox.isHidden = false
            checkboxLeadingConstraint?.constant = 10 + indent
            chevronWithoutCheckboxConstraint?.isActive = false
            chevronWithCheckboxConstraint?.isActive = true
            checkbox.checkState = checkState
            checkbox.onToggle = onToggleCheck
            checkbox.toolTip = checkState == .checked ? "Unstage folder" : "Stage folder"
            checkbox.setAccessibilityLabel(checkState == .checked ? "Unstage \(displayName)" : "Stage \(displayName)")
        } else {
            checkbox.isHidden = true
            checkbox.onToggle = nil
            chevronWithCheckboxConstraint?.isActive = false
            chevronWithoutCheckboxConstraint?.constant = 12 + indent
            chevronWithoutCheckboxConstraint?.isActive = true
        }
        let chevronLucide = isCollapsed ? "chevron-right" : "chevron-down"
        let chevronSymbol = isCollapsed ? "chevron.right" : "chevron.down"
        chevronView.image = PhasmIcons.lucide(chevronLucide, size: 10, fallbackSymbol: chevronSymbol)
        nameLabel.stringValue = displayName
        countLabel.stringValue = "\(fileCount)"
        toolTip = fullPath
        refreshTheme()
    }

    func refreshTheme() {
        checkbox.refreshTheme()
        chevronView.contentTintColor = PhasmColors.textTertiary
        folderIconView.contentTintColor = PhasmColors.textSecondary
        nameLabel.textColor = PhasmColors.textSecondary
        countLabel.textColor = PhasmColors.textTertiary
    }
}

@MainActor
private final class GitEntryCellView: NSView, PhasmThemeRefreshable {
    private let checkbox = PhasmCheckboxButton()
    private let statusLabel = NSTextField(labelWithString: "")
    private let pathLabel = NSTextField(labelWithString: "")
    private var leadingConstraint: NSLayoutConstraint?

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        statusLabel.font = .monospacedSystemFont(ofSize: 11, weight: .semibold)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.setContentHuggingPriority(.required, for: .horizontal)

        pathLabel.font = .systemFont(ofSize: 12)
        pathLabel.textColor = PhasmColors.textPrimary
        pathLabel.lineBreakMode = .byTruncatingTail
        pathLabel.translatesAutoresizingMaskIntoConstraints = false
        pathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        addSubview(checkbox)
        addSubview(statusLabel)
        addSubview(pathLabel)

        let leading = checkbox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10)
        leadingConstraint = leading

        NSLayoutConstraint.activate([
            leading,
            checkbox.centerYAnchor.constraint(equalTo: centerYAnchor),
            checkbox.widthAnchor.constraint(equalToConstant: 18),
            checkbox.heightAnchor.constraint(equalToConstant: 18),

            statusLabel.leadingAnchor.constraint(equalTo: checkbox.trailingAnchor, constant: 4),
            statusLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            pathLabel.leadingAnchor.constraint(equalTo: statusLabel.trailingAnchor, constant: 5),
            pathLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            pathLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        entry: GitUnifiedChangeEntry,
        displayName: String,
        depth: Int,
        isTreeMode: Bool,
        onToggleCheck: @escaping () -> Void
    ) {
        leadingConstraint?.constant = 10 + CGFloat(depth) * 12
        checkbox.checkState = entry.checkState
        checkbox.onToggle = onToggleCheck
        checkbox.toolTip = entry.checkState == .checked ? "Unstage file" : "Stage file"
        checkbox.setAccessibilityLabel(entry.checkState == .checked ? "Unstage \(displayName)" : "Stage \(displayName)")
        let (letter, color) = badge(for: entry.primaryStatus)
        statusLabel.stringValue = letter
        statusLabel.textColor = color
        pathLabel.stringValue = displayName
        pathLabel.lineBreakMode = isTreeMode ? .byTruncatingTail : .byTruncatingHead
        pathLabel.textColor = PhasmColors.textPrimary
        toolTip = entry.checkState == .mixed ? "\(entry.path) (partially staged)" : entry.path
        checkbox.refreshTheme()
    }

    func refreshTheme() {
        checkbox.refreshTheme()
        pathLabel.textColor = PhasmColors.textPrimary
    }

    private func badge(for kind: GitFileChangeKind?) -> (String, NSColor) {
        switch kind {
        case .modified: return ("M", PhasmColors.gitModified)
        case .added: return ("A", PhasmColors.gitAdded)
        case .deleted: return ("D", PhasmColors.gitDeleted)
        case .renamed: return ("R", PhasmColors.accentBlue)
        case .copied: return ("C", PhasmColors.accentBlue)
        case .typeChanged: return ("T", PhasmColors.gitModified)
        case .unmerged: return ("U", PhasmColors.gitDeleted)
        case .untracked: return ("?", PhasmColors.gitAdded)
        case nil: return (" ", PhasmColors.textSecondary)
        }
    }
}

@MainActor
private final class GitClassicEntryCellView: NSView, PhasmThemeRefreshable {
    private let statusLabel = NSTextField(labelWithString: "")
    private let pathLabel = NSTextField(labelWithString: "")
    private let actionButton = PhasmHoverButton(
        symbolName: "plus",
        lucideName: "plus",
        iconSize: 11,
        pointSize: 10.5,
        weight: .medium,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Stage file"
    )
    private var leadingConstraint: NSLayoutConstraint?
    private var onToggleStage: (() -> Void)?

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        statusLabel.font = .monospacedSystemFont(ofSize: 11, weight: .semibold)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.setContentHuggingPriority(.required, for: .horizontal)

        pathLabel.font = .systemFont(ofSize: 12)
        pathLabel.textColor = PhasmColors.textPrimary
        pathLabel.lineBreakMode = .byTruncatingTail
        pathLabel.translatesAutoresizingMaskIntoConstraints = false
        pathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        actionButton.target = self
        actionButton.action = #selector(actionTapped)
        actionButton.setContentHuggingPriority(.required, for: .horizontal)
        actionButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        addSubview(statusLabel)
        addSubview(pathLabel)
        addSubview(actionButton)

        let leading = statusLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14)
        leadingConstraint = leading

        NSLayoutConstraint.activate([
            leading,
            statusLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            pathLabel.leadingAnchor.constraint(equalTo: statusLabel.trailingAnchor, constant: 6),
            pathLabel.trailingAnchor.constraint(lessThanOrEqualTo: actionButton.leadingAnchor, constant: -6),
            pathLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            actionButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            actionButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            actionButton.widthAnchor.constraint(equalToConstant: 20),
            actionButton.heightAnchor.constraint(equalToConstant: 20),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        entry: GitStatusEntry,
        staged: Bool,
        displayName: String,
        depth: Int,
        isTreeMode: Bool,
        onToggleStage: @escaping () -> Void
    ) {
        self.onToggleStage = onToggleStage
        leadingConstraint?.constant = 14 + CGFloat(depth) * 12
        let kind = staged ? entry.stagedStatus : entry.unstagedStatus
        let (letter, color) = badge(for: kind)
        statusLabel.stringValue = letter
        statusLabel.textColor = color
        pathLabel.stringValue = displayName
        pathLabel.lineBreakMode = isTreeMode ? .byTruncatingTail : .byTruncatingHead
        pathLabel.textColor = PhasmColors.textPrimary
        toolTip = entry.path

        if staged {
            actionButton.image = PhasmIcons.lucide("minus", size: 11, fallbackSymbol: "minus")
            actionButton.toolTip = "Unstage file"
            actionButton.setAccessibilityLabel("Unstage \(displayName)")
        } else {
            actionButton.image = PhasmIcons.lucide("plus", size: 11, fallbackSymbol: "plus")
            actionButton.toolTip = "Stage file"
            actionButton.setAccessibilityLabel("Stage \(displayName)")
        }
        actionButton.refreshTheme()
    }

    func refreshTheme() {
        pathLabel.textColor = PhasmColors.textPrimary
        actionButton.refreshTheme()
    }

    @objc private func actionTapped() {
        onToggleStage?()
    }

    private func badge(for kind: GitFileChangeKind?) -> (String, NSColor) {
        switch kind {
        case .modified: return ("M", PhasmColors.gitModified)
        case .added: return ("A", PhasmColors.gitAdded)
        case .deleted: return ("D", PhasmColors.gitDeleted)
        case .renamed: return ("R", PhasmColors.accentBlue)
        case .copied: return ("C", PhasmColors.accentBlue)
        case .typeChanged: return ("T", PhasmColors.gitModified)
        case .unmerged: return ("U", PhasmColors.gitDeleted)
        case .untracked: return ("?", PhasmColors.gitAdded)
        case nil: return (" ", PhasmColors.textSecondary)
        }
    }
}

@MainActor
private final class GitStashCellView: NSView, PhasmThemeRefreshable {
    private let refLabel = NSTextField(labelWithString: "")
    private let messageLabel = NSTextField(labelWithString: "")
    private let popButton = PhasmHoverButton(
        symbolName: "arrow.uturn.backward",
        lucideName: "undo-2",
        iconSize: 11,
        pointSize: 10.5,
        weight: .medium,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Pop Stash"
    )
    private var onPop: (() -> Void)?

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        messageLabel.font = .systemFont(ofSize: 12)
        messageLabel.textColor = PhasmColors.textPrimary
        messageLabel.lineBreakMode = .byTruncatingTail
        messageLabel.usesSingleLineMode = true
        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        messageLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        refLabel.font = .monospacedSystemFont(ofSize: 10.5, weight: .regular)
        refLabel.textColor = PhasmColors.textTertiary
        refLabel.translatesAutoresizingMaskIntoConstraints = false
        refLabel.setContentHuggingPriority(.required, for: .horizontal)
        refLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        popButton.target = self
        popButton.action = #selector(popTapped)
        popButton.setContentHuggingPriority(.required, for: .horizontal)

        addSubview(messageLabel)
        addSubview(refLabel)
        addSubview(popButton)

        NSLayoutConstraint.activate([
            messageLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            messageLabel.trailingAnchor.constraint(lessThanOrEqualTo: refLabel.leadingAnchor, constant: -6),
            messageLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            refLabel.trailingAnchor.constraint(equalTo: popButton.leadingAnchor, constant: -4),
            refLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            popButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            popButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            popButton.widthAnchor.constraint(equalToConstant: 20),
            popButton.heightAnchor.constraint(equalToConstant: 20),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(stash: GitStashEntry, onPop: @escaping () -> Void) {
        self.onPop = onPop
        messageLabel.stringValue = stash.message
        messageLabel.textColor = PhasmColors.textPrimary
        refLabel.stringValue = stash.reference
        refLabel.textColor = PhasmColors.textTertiary
        toolTip = "\(stash.reference): \(stash.message)"
    }

    func refreshTheme() {
        messageLabel.textColor = PhasmColors.textPrimary
        refLabel.textColor = PhasmColors.textTertiary
    }

    @objc private func popTapped() {
        onPop?()
    }
}

@MainActor
private final class GitCommitCellView: NSView, PhasmThemeRefreshable {
    private let chevronView = NSImageView()
    private let subjectLabel = NSTextField(labelWithString: "")
    private let refBadgeLabel = NSTextField(labelWithString: "")
    private let shaLabel = NSTextField(labelWithString: "")
    private let metaLabel = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        chevronView.imageScaling = .scaleProportionallyDown
        chevronView.contentTintColor = PhasmColors.textTertiary
        chevronView.translatesAutoresizingMaskIntoConstraints = false

        subjectLabel.font = .systemFont(ofSize: 12, weight: .medium)
        subjectLabel.textColor = PhasmColors.textPrimary
        subjectLabel.lineBreakMode = .byTruncatingTail
        subjectLabel.usesSingleLineMode = true
        subjectLabel.translatesAutoresizingMaskIntoConstraints = false
        subjectLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        refBadgeLabel.font = .systemFont(ofSize: 9.5, weight: .medium)
        refBadgeLabel.textColor = PhasmColors.accentBlue
        refBadgeLabel.wantsLayer = true
        refBadgeLabel.layer?.cornerRadius = 3
        refBadgeLabel.lineBreakMode = .byTruncatingTail
        refBadgeLabel.usesSingleLineMode = true
        refBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        refBadgeLabel.setContentHuggingPriority(.required, for: .horizontal)
        refBadgeLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

        shaLabel.font = .monospacedSystemFont(ofSize: 10.5, weight: .medium)
        shaLabel.textColor = PhasmColors.accentBlue
        shaLabel.translatesAutoresizingMaskIntoConstraints = false
        shaLabel.setContentHuggingPriority(.required, for: .horizontal)
        shaLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        metaLabel.font = .systemFont(ofSize: 10.5, weight: .regular)
        metaLabel.textColor = PhasmColors.textTertiary
        metaLabel.lineBreakMode = .byTruncatingTail
        metaLabel.usesSingleLineMode = true
        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        metaLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        addSubview(chevronView)
        addSubview(subjectLabel)
        addSubview(refBadgeLabel)
        addSubview(shaLabel)
        addSubview(metaLabel)

        NSLayoutConstraint.activate([
            chevronView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            chevronView.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            chevronView.widthAnchor.constraint(equalToConstant: 11),
            chevronView.heightAnchor.constraint(equalToConstant: 11),

            subjectLabel.leadingAnchor.constraint(equalTo: chevronView.trailingAnchor, constant: 4),
            subjectLabel.topAnchor.constraint(equalTo: topAnchor, constant: 5),
            subjectLabel.trailingAnchor.constraint(lessThanOrEqualTo: refBadgeLabel.leadingAnchor, constant: -4),

            refBadgeLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            refBadgeLabel.centerYAnchor.constraint(equalTo: subjectLabel.centerYAnchor),
            refBadgeLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 96),

            shaLabel.leadingAnchor.constraint(equalTo: subjectLabel.leadingAnchor),
            shaLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),

            metaLabel.leadingAnchor.constraint(equalTo: shaLabel.trailingAnchor, constant: 5),
            metaLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            metaLabel.centerYAnchor.constraint(equalTo: shaLabel.centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(commit: GitCommitSummary, isExpanded: Bool) {
        let chevronName = isExpanded ? "chevron-down" : "chevron-right"
        let fallbackSymbol = isExpanded ? "chevron.down" : "chevron.right"
        chevronView.image = PhasmIcons.lucide(chevronName, size: 10, fallbackSymbol: fallbackSymbol)
        chevronView.contentTintColor = PhasmColors.textTertiary

        subjectLabel.stringValue = commit.subject.isEmpty ? "(no subject)" : commit.subject
        subjectLabel.textColor = PhasmColors.textPrimary

        if let firstRef = commit.refs.first {
            let cleaned = firstRef.replacingOccurrences(of: "HEAD -> ", with: "")
            refBadgeLabel.stringValue = " \(cleaned) "
            refBadgeLabel.isHidden = false
            refBadgeLabel.textColor = PhasmColors.accentBlue
            refBadgeLabel.layer?.backgroundColor = PhasmColors.accentBlue.withAlphaComponent(0.14).cgColor
        } else {
            refBadgeLabel.stringValue = ""
            refBadgeLabel.isHidden = true
        }

        shaLabel.stringValue = commit.shortHash
        shaLabel.textColor = PhasmColors.accentBlue
        metaLabel.stringValue = "· \(commit.authorName) · \(commit.relativeDate)"
        metaLabel.textColor = PhasmColors.textTertiary

        let refLine = commit.refs.isEmpty ? "" : "\nRefs: \(commit.refs.joined(separator: ", "))"
        toolTip = "\(commit.shortHash) — \(commit.subject)\n\(commit.authorName) · \(commit.relativeDate)\(refLine)"
    }

    func refreshTheme() {
        chevronView.contentTintColor = PhasmColors.textTertiary
        subjectLabel.textColor = PhasmColors.textPrimary
        shaLabel.textColor = PhasmColors.accentBlue
        metaLabel.textColor = PhasmColors.textTertiary
        refBadgeLabel.textColor = PhasmColors.accentBlue
        refBadgeLabel.layer?.backgroundColor = PhasmColors.accentBlue.withAlphaComponent(0.14).cgColor
    }
}

@MainActor
private final class GitCommitFileCellView: NSView, PhasmThemeRefreshable {
    private let statusLabel = NSTextField(labelWithString: "")
    private let pathLabel = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        statusLabel.font = .monospacedSystemFont(ofSize: 10.5, weight: .bold)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.setContentHuggingPriority(.required, for: .horizontal)
        statusLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        pathLabel.font = .systemFont(ofSize: 11.5)
        pathLabel.textColor = PhasmColors.textSecondary
        pathLabel.lineBreakMode = .byTruncatingHead
        pathLabel.usesSingleLineMode = true
        pathLabel.translatesAutoresizingMaskIntoConstraints = false
        pathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        addSubview(statusLabel)
        addSubview(pathLabel)

        NSLayoutConstraint.activate([
            statusLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 26),
            statusLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            pathLabel.leadingAnchor.constraint(equalTo: statusLabel.trailingAnchor, constant: 6),
            pathLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            pathLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(file: GitCommitFileChange) {
        let (letter, color): (String, NSColor) = switch file.status {
        case .modified: ("M", PhasmColors.gitModified)
        case .added: ("A", PhasmColors.gitAdded)
        case .deleted: ("D", PhasmColors.gitDeleted)
        case .renamed: ("R", PhasmColors.accentBlue)
        case .copied: ("C", PhasmColors.accentBlue)
        case .typeChanged: ("T", PhasmColors.gitModified)
        case .unmerged: ("U", PhasmColors.gitDeleted)
        case .untracked: ("?", PhasmColors.gitAdded)
        }
        statusLabel.stringValue = letter
        statusLabel.textColor = color
        pathLabel.stringValue = file.path
        pathLabel.textColor = PhasmColors.textSecondary
        if let prev = file.previousPath {
            toolTip = "\(prev) → \(file.path)"
        } else {
            toolTip = file.path
        }
    }

    func refreshTheme() {
        pathLabel.textColor = PhasmColors.textSecondary
    }
}

@MainActor
private final class GitLoadMoreCellView: NSView, PhasmThemeRefreshable {
    private let label = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = PhasmColors.accentBlue
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(isLoading: Bool) {
        label.stringValue = isLoading ? "Loading more commits..." : "Load more commits..."
        label.textColor = isLoading ? PhasmColors.textTertiary : PhasmColors.accentBlue
    }

    func refreshTheme() {
        label.textColor = PhasmColors.accentBlue
    }
}
