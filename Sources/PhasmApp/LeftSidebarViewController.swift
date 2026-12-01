import AppKit
import PhasmCore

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
    var onStagePath: ((String) -> Void)?
    var onUnstagePath: ((String) -> Void)?
    var onDiscardPath: ((String, Bool) -> Void)?
    var onCommit: ((String, Bool) -> Void)?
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

    private let gitSectionView = SidebarSectionContainerView(title: "Git")
    private let branchButton = SidebarBranchButton()
    private let pullButton = PhasmHoverButton(
        symbolName: "arrow.down",
        lucideName: "arrow-down",
        iconSize: 12,
        pointSize: 11.5,
        weight: .medium,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Pull"
    )
    private let pushButton = PhasmHoverButton(
        symbolName: "arrow.up",
        lucideName: "arrow-up",
        iconSize: 12,
        pointSize: 11.5,
        weight: .medium,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Push"
    )
    private let gitMoreButton = PhasmHoverButton(
        symbolName: "ellipsis.circle",
        lucideName: "ellipsis",
        iconSize: 12,
        pointSize: 11.5,
        weight: .medium,
        cornerRadius: PhasmRadius.xs,
        toolTip: "More Git Actions"
    )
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
    private let commitButton = PhasmPillButton(
        title: "Commit",
        fontSize: 11.5,
        weight: .medium,
        cornerRadius: PhasmRadius.s,
        horizontalPadding: 10,
        verticalPadding: 3,
        toolTip: "Commit Staged Changes (Cmd+K)"
    )
    private let amendCheckbox = NSButton(checkboxWithTitle: "Amend", target: nil, action: nil)
    private let gitEmptyLabel = NSTextField(wrappingLabelWithString: "No Git repository")
    private let gitScrollView = NSScrollView()
    private let gitTableView = NSTableView()
    private let gitContextMenu = NSMenu()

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
    private var lastGitRowsInput: GitRowsInput?
    private var gitRowsBuildGeneration: UInt64 = 0
    private var gitRowsBuildTask: Task<Void, Never>?
    private var currentGitStatus: GitRepositoryStatus?
    private var gitStashes: [GitStashEntry] = []
    private var isGitRemoteBusy = false
    private var gitFilterQuery: String = ""
    private var isGitTreeMode: Bool = true
    private var collapsedGitDirectoryKeys: Set<String> = []
    private var availableBranches: [String] = []
    private var selectedBranchName: String = ""
    private var isReloadingTables = false
    private var suppressNextClickAction: (tableID: ObjectIdentifier, row: Int)?

    private let canonicalSectionOrder: [SidebarSection] = [.workspaces, .terminals, .git]
    private var visibleSections: Set<SidebarSection> = Set(SidebarSection.allCases)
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
        stashes: [GitStashEntry] = [],
        isGitRemoteBusy: Bool = false,
        showAgentStatus: Bool = false
    ) {
        loadViewIfNeeded()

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
            isRemoteBusy: isGitRemoteBusy
        )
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

    func focusCommitInput(amend: Bool = false) {
        loadViewIfNeeded()
        if amend {
            amendCheckbox.state = .on
            updateCommitControls()
        }
        view.window?.makeFirstResponder(commitField)
    }

    func submitCommitFromShortcut() {
        let amend = amendCheckbox.state == .on
        guard let gitStatus = currentGitStatus, amend || !gitStatus.stagedEntries.isEmpty else {
            NSSound.beep()
            return
        }
        let message = commitField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !amend && message.isEmpty {
            focusCommitInput()
            return
        }
        onCommit?(message, amend)
    }

    func clearCommitMessage() {
        commitField.stringValue = ""
        amendCheckbox.state = .off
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
        }
    }

    private func sectionView(for section: SidebarSection) -> NSView {
        switch section {
        case .workspaces: return workspacesSectionView
        case .terminals: return terminalsSectionView
        case .git: return gitSectionView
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
        gitSectionView.onRefreshTheme = { [weak self] in
            guard let self else { return }
            self.gitFilterField.textColor = PhasmColors.textPrimary
            self.gitFilterIconView.contentTintColor = PhasmColors.textTertiary
            self.gitFilterClearButton.normalTintColor = PhasmColors.textTertiary
            self.commitField.textColor = PhasmColors.textPrimary
            self.applyAmendCheckboxAppearance()
            self.gitEmptyLabel.textColor = PhasmColors.textTertiary
            let ahead = self.currentGitStatus?.branch.ahead ?? 0
            let behind = self.currentGitStatus?.branch.behind ?? 0
            self.pullButton.normalTintColor = behind > 0 ? PhasmColors.accentBlue : nil
            self.pushButton.normalTintColor = ahead > 0 ? PhasmColors.accentBlue : nil
        }

        branchButton.target = self
        branchButton.action = #selector(branchButtonTapped)
        branchButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        pullButton.target = self
        pullButton.action = #selector(pullButtonTapped)
        pullButton.setContentHuggingPriority(.required, for: .horizontal)
        pullButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        pushButton.target = self
        pushButton.action = #selector(pushButtonTapped)
        pushButton.setContentHuggingPriority(.required, for: .horizontal)
        pushButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        gitMoreButton.target = self
        gitMoreButton.action = #selector(gitMoreButtonTapped)
        gitMoreButton.setContentHuggingPriority(.required, for: .horizontal)
        gitMoreButton.setContentCompressionResistancePriority(.required, for: .horizontal)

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
        commitField.translatesAutoresizingMaskIntoConstraints = false
        commitField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        commitFieldContainer.addSubview(commitField)

        commitButton.target = self
        commitButton.action = #selector(commitTapped)
        commitButton.setContentHuggingPriority(.required, for: .horizontal)

        amendCheckbox.target = self
        amendCheckbox.action = #selector(amendCheckboxToggled)
        amendCheckbox.controlSize = .small
        amendCheckbox.font = .systemFont(ofSize: 11)
        amendCheckbox.translatesAutoresizingMaskIntoConstraints = false
        applyAmendCheckboxAppearance()

        configureSidebarTable(
            gitTableView,
            scrollView: gitScrollView,
            columnID: "GitColumn",
            rowHeight: 24,
            action: #selector(gitTableClicked)
        )
        gitContextMenu.autoenablesItems = false
        gitContextMenu.delegate = self
        gitTableView.menu = gitContextMenu

        gitEmptyLabel.font = .systemFont(ofSize: 11.5)
        gitEmptyLabel.textColor = PhasmColors.textTertiary
        gitEmptyLabel.alignment = .center
        gitEmptyLabel.translatesAutoresizingMaskIntoConstraints = false
        gitEmptyLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let body = gitSectionView.contentView
        body.addSubview(branchButton)
        body.addSubview(pullButton)
        body.addSubview(pushButton)
        body.addSubview(gitMoreButton)
        body.addSubview(gitFilterContainer)
        body.addSubview(gitViewModeButton)
        body.addSubview(gitScrollView)
        body.addSubview(commitDivider)
        body.addSubview(commitFieldContainer)
        body.addSubview(commitButton)
        body.addSubview(amendCheckbox)
        body.addSubview(gitEmptyLabel)

        NSLayoutConstraint.activate([
            branchButton.topAnchor.constraint(equalTo: body.topAnchor, constant: 2),
            branchButton.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: PhasmSpacing.sm),
            branchButton.trailingAnchor.constraint(lessThanOrEqualTo: pullButton.leadingAnchor, constant: -4),
            branchButton.heightAnchor.constraint(equalToConstant: 24),

            pullButton.centerYAnchor.constraint(equalTo: branchButton.centerYAnchor),
            pullButton.trailingAnchor.constraint(equalTo: pushButton.leadingAnchor, constant: -2),
            pullButton.widthAnchor.constraint(equalToConstant: 22),
            pullButton.heightAnchor.constraint(equalToConstant: 22),

            pushButton.centerYAnchor.constraint(equalTo: branchButton.centerYAnchor),
            pushButton.trailingAnchor.constraint(equalTo: gitMoreButton.leadingAnchor, constant: -2),
            pushButton.widthAnchor.constraint(equalToConstant: 22),
            pushButton.heightAnchor.constraint(equalToConstant: 22),

            gitMoreButton.centerYAnchor.constraint(equalTo: branchButton.centerYAnchor),
            gitMoreButton.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -PhasmSpacing.sm),
            gitMoreButton.widthAnchor.constraint(equalToConstant: 22),
            gitMoreButton.heightAnchor.constraint(equalToConstant: 22),

            gitFilterContainer.topAnchor.constraint(equalTo: branchButton.bottomAnchor, constant: 6),
            gitFilterContainer.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: PhasmSpacing.sm),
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

            gitViewModeButton.centerYAnchor.constraint(equalTo: gitFilterContainer.centerYAnchor),
            gitViewModeButton.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -PhasmSpacing.sm),
            gitViewModeButton.widthAnchor.constraint(equalToConstant: 22),
            gitViewModeButton.heightAnchor.constraint(equalToConstant: 22),

            gitScrollView.topAnchor.constraint(equalTo: gitFilterContainer.bottomAnchor, constant: 4),
            gitScrollView.leadingAnchor.constraint(equalTo: body.leadingAnchor),
            gitScrollView.trailingAnchor.constraint(equalTo: body.trailingAnchor),
            gitScrollView.bottomAnchor.constraint(equalTo: commitDivider.topAnchor),

            commitDivider.leadingAnchor.constraint(equalTo: body.leadingAnchor),
            commitDivider.trailingAnchor.constraint(equalTo: body.trailingAnchor),
            commitDivider.bottomAnchor.constraint(equalTo: commitFieldContainer.topAnchor, constant: -6),

            commitFieldContainer.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: PhasmSpacing.sm),
            commitFieldContainer.trailingAnchor.constraint(equalTo: commitButton.leadingAnchor, constant: -6),
            commitFieldContainer.bottomAnchor.constraint(equalTo: amendCheckbox.topAnchor, constant: -4),
            commitFieldContainer.heightAnchor.constraint(equalToConstant: 26),

            commitField.leadingAnchor.constraint(equalTo: commitFieldContainer.leadingAnchor, constant: PhasmSpacing.s),
            commitField.trailingAnchor.constraint(equalTo: commitFieldContainer.trailingAnchor, constant: -PhasmSpacing.s),
            commitField.centerYAnchor.constraint(equalTo: commitFieldContainer.centerYAnchor),

            commitButton.centerYAnchor.constraint(equalTo: commitFieldContainer.centerYAnchor),
            commitButton.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -PhasmSpacing.sm),
            commitButton.heightAnchor.constraint(equalToConstant: 26),

            amendCheckbox.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: PhasmSpacing.sm),
            amendCheckbox.bottomAnchor.constraint(equalTo: body.bottomAnchor, constant: -6),

            gitEmptyLabel.centerYAnchor.constraint(equalTo: body.centerYAnchor),
            gitEmptyLabel.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: 14),
            gitEmptyLabel.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -14),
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
        isRemoteBusy: Bool
    ) {
        let hasRepo = rootURL != nil && gitStatus != nil
        if rootURL?.standardizedFileURL != lastGitRepoRootURL {
            lastGitRepoRootURL = rootURL?.standardizedFileURL
            collapsedGitDirectoryKeys.removeAll()
        }
        currentGitStatus = gitStatus
        gitStashes = hasRepo ? stashes : []
        isGitRemoteBusy = isRemoteBusy

        branchButton.isHidden = !hasRepo
        pullButton.isHidden = !hasRepo
        pushButton.isHidden = !hasRepo
        gitMoreButton.isHidden = !hasRepo
        gitFilterContainer.isHidden = !hasRepo
        gitViewModeButton.isHidden = !hasRepo
        commitDivider.isHidden = !hasRepo
        commitFieldContainer.isHidden = !hasRepo
        commitButton.isHidden = !hasRepo
        amendCheckbox.isHidden = !hasRepo
        gitScrollView.isHidden = !hasRepo
        gitEmptyLabel.isHidden = hasRepo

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

        pullButton.isEnabled = !isRemoteBusy
        pushButton.isEnabled = !isRemoteBusy
        pullButton.toolTip = behind > 0 ? "Pull (↓\(behind))" : "Pull"
        pushButton.toolTip = ahead > 0 ? "Push (↑\(ahead))" : "Push"
        pullButton.normalTintColor = behind > 0 ? PhasmColors.accentBlue : nil
        pushButton.normalTintColor = ahead > 0 ? PhasmColors.accentBlue : nil

        updateCommitControls()
        rebuildGitRowsAndReload()
    }

    private func rebuildGitRowsAndReload() {
        guard let gitStatus = currentGitStatus else { return }

        let input = GitRowsInput(
            entries: gitStatus.entries,
            stashes: gitStashes,
            filterQuery: gitFilterQuery.trimmingCharacters(in: .whitespacesAndNewlines),
            isTreeMode: isGitTreeMode,
            collapsedDirectoryKeys: collapsedGitDirectoryKeys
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

        gitRowsBuildTask = Task.detached(priority: .userInitiated) { [weak self] in
            let rows = Self.buildGitRows(for: input)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.gitRowsBuildGeneration == generation else { return }
                self.gitRowsBuildTask = nil
                self.applyBuiltGitRows(rows)
            }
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
        let stagedAll = input.entries.filter(\.isStaged)
        let changesAll = input.entries.filter { $0.isUnstaged || $0.isUntracked }
        let isFiltering = !input.filterQuery.isEmpty
        let staged = GitFileTreeBuilder.filter(stagedAll, query: input.filterQuery)
        let changes = GitFileTreeBuilder.filter(changesAll, query: input.filterQuery)

        if !staged.isEmpty {
            let countLabel = isFiltering ? "\(staged.count)/\(stagedAll.count)" : "\(staged.count)"
            rows.append(.header("Staged (\(countLabel))"))
            appendGitFileRows(
                from: staged,
                staged: true,
                sectionKey: "staged",
                isTreeMode: input.isTreeMode,
                collapsedDirectoryKeys: input.collapsedDirectoryKeys,
                into: &rows
            )
        }
        if !changes.isEmpty {
            let countLabel = isFiltering ? "\(changes.count)/\(changesAll.count)" : "\(changes.count)"
            rows.append(.header("Changes (\(countLabel))"))
            appendGitFileRows(
                from: changes,
                staged: false,
                sectionKey: "changes",
                isTreeMode: input.isTreeMode,
                collapsedDirectoryKeys: input.collapsedDirectoryKeys,
                into: &rows
            )
        }
        if stagedAll.isEmpty && changesAll.isEmpty {
            rows.append(.header("Working tree clean"))
        } else if staged.isEmpty && changes.isEmpty {
            rows.append(.header("No matching files"))
        }
        if !input.stashes.isEmpty {
            rows.append(.header("Stashes (\(input.stashes.count))"))
            rows.append(contentsOf: input.stashes.map { .stash($0) })
        }
        return rows
    }

    nonisolated private static func appendGitFileRows(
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
                case .directory(let key, let displayName, let fullPath, let depth, let fileCount, let isCollapsed):
                    rows.append(
                        .directory(
                            key: key,
                            displayName: displayName,
                            fullPath: fullPath,
                            depth: depth,
                            fileCount: fileCount,
                            isCollapsed: isCollapsed
                        )
                    )
                case .file(let entry, let displayName, let depth):
                    rows.append(.entry(entry, staged: staged, displayName: displayName, depth: depth))
                }
            }
        } else {
            rows.append(contentsOf: entries.map { .entry($0, staged: staged, displayName: $0.path, depth: 0) })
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
        case .directory(let key, _, _, _, _, _):
            toggleGitDirectoryCollapsed(key: key)
        case .entry(let entry, let staged, _, _):
            guard let rootURL = activeWorkspaceRootURL else { return }
            let fileURL = rootURL.appendingPathComponent(entry.path).standardizedFileURL
            onOpenDiff?(fileURL, staged)
        case .header, .stash:
            break
        }
    }

    private func applyAmendCheckboxAppearance() {
        amendCheckbox.attributedTitle = NSAttributedString(
            string: "Amend",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: PhasmColors.textSecondary,
            ]
        )
    }

    private func updateCommitControls() {
        let amend = amendCheckbox.state == .on
        commitField.placeholderString = amend ? "New message (empty keeps previous)" : "Commit message (Cmd+K)"
        let title = amend ? "Amend" : "Commit"
        if commitButton.title != title {
            commitButton.title = title
            commitButton.refreshTheme()
            commitButton.invalidateIntrinsicContentSize()
        }
        commitButton.toolTip = amend ? "Amend Last Commit (Cmd+K)" : "Commit Staged Changes (Cmd+K)"
        let hasStaged = !(currentGitStatus?.stagedEntries.isEmpty ?? true)
        commitButton.isEnabled = amend || hasStaged
    }

    @objc private func amendCheckboxToggled() {
        onFocusSection?(.git)
        updateCommitControls()
    }

    @objc private func commitTapped() {
        onFocusSection?(.git)
        let amend = amendCheckbox.state == .on
        guard let gitStatus = currentGitStatus, amend || !gitStatus.stagedEntries.isEmpty else { return }
        let message = commitField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !amend && message.isEmpty { return }
        onCommit?(message, amend)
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

        let hasUnstagedOrUntracked = currentGitStatus?.entries.contains { $0.isUnstaged || $0.isUntracked } ?? false
        let hasStaged = !(currentGitStatus?.stagedEntries.isEmpty ?? true)
        let hasAnyChanges = !(currentGitStatus?.entries.isEmpty ?? true)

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

    @objc private func contextToggleStageTapped(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? GitEntryContextPayload else { return }
        if payload.staged {
            onUnstagePath?(payload.entry.path)
        } else {
            onStagePath?(payload.entry.path)
        }
    }

    @objc private func contextDiscardTapped(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? GitEntryContextPayload else { return }
        let entry = payload.entry
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Discard changes to \"\(entry.path)\"?"
        alert.informativeText = entry.isUntracked
            ? "This untracked file will be permanently deleted from disk."
            : "Your uncommitted changes to this file will be permanently lost."
        alert.addButton(withTitle: "Discard")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.hideAppIcon()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        onDiscardPath?(entry.path, entry.isUntracked)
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
}

extension LeftSidebarViewController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        if tableView === workspacesTableView {
            return workspaces.count
        }
        if tableView === terminalsTableView {
            return terminalRows.count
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
        return 24
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        if tableView === gitTableView,
           gitRows.indices.contains(row) {
            switch gitRows[row] {
            case .header, .directory:
                let rowView = NSTableRowView()
                rowView.selectionHighlightStyle = .none
                return rowView
            case .entry, .stash:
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

        guard gitRows.indices.contains(row) else { return nil }
        switch gitRows[row] {
        case .header(let title):
            let id = NSUserInterfaceItemIdentifier("GitHeaderCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView)
                ?? makeGitHeaderCell(identifier: id)
            cell.textField?.stringValue = title
            return cell
        case .directory(_, let displayName, let fullPath, let depth, let fileCount, let isCollapsed):
            let id = NSUserInterfaceItemIdentifier("GitDirectoryCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? GitDirectoryCellView)
                ?? GitDirectoryCellView(identifier: id)
            cell.configure(
                displayName: displayName,
                fullPath: fullPath,
                depth: depth,
                fileCount: fileCount,
                isCollapsed: isCollapsed
            )
            return cell
        case .entry(let entry, let staged, let displayName, let depth):
            let id = NSUserInterfaceItemIdentifier("GitEntryCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? GitEntryCellView)
                ?? GitEntryCellView(identifier: id)
            cell.configure(
                entry: entry,
                staged: staged,
                displayName: displayName,
                depth: depth,
                isTreeMode: isGitTreeMode
            ) { [weak self] in
                if staged {
                    self?.onUnstagePath?(entry.path)
                } else {
                    self?.onStagePath?(entry.path)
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
            case .header, .directory:
                return false
            case .entry, .stash:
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
            let row = gitTableView.selectedRow
            guard gitRows.indices.contains(row),
                  case .entry(let entry, let staged, _, _) = gitRows[row],
                  let rootURL = activeWorkspaceRootURL
            else {
                return
            }
            recordSelectionHandled(for: tableView, row: row)
            onFocusSection?(.git)
            let fileURL = rootURL.appendingPathComponent(entry.path).standardizedFileURL
            onOpenDiff?(fileURL, staged)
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
}

private enum GitSidebarRow: Equatable, Sendable {
    case header(String)
    case directory(key: String, displayName: String, fullPath: String, depth: Int, fileCount: Int, isCollapsed: Bool)
    case entry(GitStatusEntry, staged: Bool, displayName: String, depth: Int)
    case stash(GitStashEntry)
}

private final class GitEntryContextPayload: NSObject {
    let entry: GitStatusEntry
    let staged: Bool
    let fileURL: URL

    init(entry: GitStatusEntry, staged: Bool, fileURL: URL) {
        self.entry = entry
        self.staged = staged
        self.fileURL = fileURL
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
        guard menu === gitContextMenu else { return }
        menu.removeAllItems()

        let row = gitTableView.clickedRow
        guard gitRows.indices.contains(row) else { return }

        switch gitRows[row] {
        case .header, .directory:
            return
        case .entry(let entry, let staged, _, _):
            guard let rootURL = activeWorkspaceRootURL else { return }
            let fileURL = rootURL.appendingPathComponent(entry.path).standardizedFileURL
            let payload = GitEntryContextPayload(entry: entry, staged: staged, fileURL: fileURL)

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

            menu.addItem(makeSendToTerminalMenuItem(for: fileURL))

            menu.addItem(.separator())

            let stageItem = NSMenuItem(
                title: staged ? "Unstage" : "Stage",
                action: #selector(contextToggleStageTapped(_:)),
                keyEquivalent: ""
            )
            stageItem.target = self
            stageItem.representedObject = payload
            menu.addItem(stageItem)

            if !staged {
                let discardItem = NSMenuItem(
                    title: "Discard Changes...",
                    action: #selector(contextDiscardTapped(_:)),
                    keyEquivalent: ""
                )
                discardItem.target = self
                discardItem.representedObject = payload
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
        guard obj.object as? NSTextField === gitFilterField else { return }
        gitFilterQuery = gitFilterField.stringValue
        gitFilterClearButton.isHidden = gitFilterQuery.isEmpty
        rebuildGitRowsAndReload()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if control === gitFilterField,
           commandSelector == #selector(NSResponder.cancelOperation(_:)),
           !gitFilterQuery.isEmpty {
            gitFilterClearTapped()
            return true
        }
        return false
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
private final class SidebarSectionContainerView: NSView, PhasmThemeRefreshable {
    var onAddTapped: (() -> Void)?
    var onSectionClicked: (() -> Void)?
    var onRefreshTheme: (() -> Void)?

    let contentView = NSView()
    private let headerView = NSView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let addButton: PhasmHoverButton?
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
    private let chevronView = NSImageView()
    private let folderIconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    private var leadingConstraint: NSLayoutConstraint?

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

        addSubview(chevronView)
        addSubview(folderIconView)
        addSubview(nameLabel)
        addSubview(countLabel)

        let leading = chevronView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12)
        leadingConstraint = leading

        NSLayoutConstraint.activate([
            leading,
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
        isCollapsed: Bool
    ) {
        leadingConstraint?.constant = 12 + CGFloat(depth) * 12
        let chevronLucide = isCollapsed ? "chevron-right" : "chevron-down"
        let chevronSymbol = isCollapsed ? "chevron.right" : "chevron.down"
        chevronView.image = PhasmIcons.lucide(chevronLucide, size: 10, fallbackSymbol: chevronSymbol)
        nameLabel.stringValue = displayName
        countLabel.stringValue = "\(fileCount)"
        toolTip = fullPath
        refreshTheme()
    }

    func refreshTheme() {
        chevronView.contentTintColor = PhasmColors.textTertiary
        folderIconView.contentTintColor = PhasmColors.textSecondary
        nameLabel.textColor = PhasmColors.textSecondary
        countLabel.textColor = PhasmColors.textTertiary
    }
}

@MainActor
private final class GitEntryCellView: NSView, PhasmThemeRefreshable {
    private let statusLabel = NSTextField(labelWithString: "")
    private let pathLabel = NSTextField(labelWithString: "")
    private let actionButton = PhasmHoverButton(
        symbolName: "plus",
        lucideName: "plus",
        iconSize: 11,
        pointSize: 10.5,
        weight: .medium,
        cornerRadius: PhasmRadius.xs
    )
    private var statusLeadingConstraint: NSLayoutConstraint?
    private var onAction: (() -> Void)?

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

        addSubview(statusLabel)
        addSubview(pathLabel)
        addSubview(actionButton)

        let leading = statusLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14)
        statusLeadingConstraint = leading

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
        onAction: @escaping () -> Void
    ) {
        self.onAction = onAction
        statusLeadingConstraint?.constant = 14 + CGFloat(depth) * 12
        let kind = staged ? entry.stagedStatus : entry.unstagedStatus
        let (letter, color) = badge(for: kind)
        statusLabel.stringValue = letter
        statusLabel.textColor = color
        pathLabel.stringValue = displayName
        pathLabel.lineBreakMode = isTreeMode ? .byTruncatingTail : .byTruncatingHead
        pathLabel.textColor = PhasmColors.textPrimary
        toolTip = entry.path
        let iconName = staged ? "minus" : "plus"
        actionButton.image = PhasmIcons.lucide(iconName, size: 11, fallbackSymbol: iconName)
        actionButton.imageScaling = .scaleProportionallyDown
        actionButton.setAccessibilityLabel(staged ? "Unstage" : "Stage")
        actionButton.toolTip = staged ? "Unstage file" : "Stage file"
    }

    func refreshTheme() {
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

    @objc private func actionTapped() {
        onAction?()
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
