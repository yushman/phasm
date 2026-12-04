import AppKit
import PhasmCore

@MainActor
final class GitPanelContainerView: NSView, PhasmThemeRefreshable {
    let callbacks: GitPanelCallbacks

    private(set) var activeTab: GitPanelTab = .changes

    private let headerView = NSView()
    private let titleLabel = NSTextField(labelWithString: "Git")
    private let branchPill = SidebarBranchPillButton()
    private let repoMenuButton = PhasmHoverButton(
        symbolName: "ellipsis",
        lucideName: "ellipsis",
        iconSize: 13,
        pointSize: 12,
        weight: .medium,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Repository Actions"
    )
    private let headerDivider = PhasmHairlineView(orientation: .horizontal)
    private let contentContainer = NSView()
    private let emptyLabel = NSTextField(labelWithString: "No Git repository")

    private let branchesView: GitBranchesView
    private let changesView: GitChangesView
    private let historyView = GitHistoryView()

    private var rootURL: URL?
    private var gitStatus: GitRepositoryStatus?
    private var stashes: [GitStashEntry] = []
    private var isRemoteBusy = false
    private var isFocused = false

    private var hasRepository: Bool {
        rootURL != nil && gitStatus != nil
    }

    init(callbacks: GitPanelCallbacks = GitPanelCallbacks()) {
        self.callbacks = callbacks
        self.branchesView = GitBranchesView(callbacks: callbacks)
        self.changesView = GitChangesView(callbacks: callbacks)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        historyView.callbacks = callbacks
        setupUI()
        applyVisibilityState()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setActiveTab(_ tab: GitPanelTab) {
        activeTab = tab
        applyVisibilityState()
    }

    func setGitStagingMode(_ mode: GitStagingMode) {
        changesView.setGitStagingMode(mode)
    }

    func updateRepository(
        rootURL: URL?,
        gitStatus: GitRepositoryStatus?,
        localBranches: [String],
        remoteBranches: [String],
        recentBranches: [String],
        stashes: [GitStashEntry],
        isRemoteBusy: Bool
    ) {
        self.rootURL = rootURL
        self.gitStatus = gitStatus
        self.stashes = (rootURL != nil && gitStatus != nil) ? stashes : []
        self.isRemoteBusy = isRemoteBusy

        let branchStatus = gitStatus?.branch
        branchPill.configure(
            branch: branchStatus?.head,
            ahead: branchStatus?.ahead ?? 0,
            behind: branchStatus?.behind ?? 0
        )

        branchesView.update(
            localBranches: localBranches,
            remoteBranches: remoteBranches,
            recentBranches: recentBranches,
            currentBranch: (branchStatus?.isDetached == true) ? nil : branchStatus?.head
        )
        changesView.update(
            rootURL: rootURL,
            gitStatus: gitStatus,
            stashes: stashes,
            isRemoteBusy: isRemoteBusy
        )

        applyVisibilityState()
    }

    func updateHistory(_ state: GitHistoryViewState) {
        historyView.update(
            state: state,
            branchName: gitStatus?.branch.head,
            workspaceRootURL: rootURL
        )
    }

    func focusFilter() {
        guard hasRepository else { return }
        callbacks.onFocusGitSection?()
        switch activeTab {
        case .branches:
            branchesView.focusSearch()
        case .changes:
            changesView.focusFilter()
        case .history:
            historyView.focusSearch()
        }
    }

    func focusCommitInput() {
        guard hasRepository else { return }
        if activeTab != .changes {
            setActiveTab(.changes)
        }
        changesView.focusCommitInput()
    }

    func submitCommitFromShortcut() {
        guard hasRepository else { return }
        if activeTab != .changes {
            setActiveTab(.changes)
        }
        changesView.submitCommitFromShortcut()
    }

    func amendCommitFromMenu() {
        guard hasRepository else { return }
        if activeTab != .changes {
            setActiveTab(.changes)
        }
        changesView.amendCommitFromMenu()
    }

    func clearCommitMessage() {
        changesView.clearCommitMessage()
    }

    @discardableResult
    func revealCommit(hash: String) -> Bool {
        historyView.revealCommit(hash: hash)
    }

    func handleKeyEquivalent(_ event: NSEvent) -> Bool {
        guard !isHidden,
              hasRepository,
              let firstResponderView = window?.firstResponder as? NSView,
              firstResponderView.isDescendant(of: self) else {
            return false
        }

        if activeTab == .changes, changesView.handleKeyEquivalent(event) {
            return true
        }

        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if modifiers == .command, chars == "f" {
            focusFilter()
            return true
        }
        return false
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
        branchPill.refreshTheme()
        repoMenuButton.refreshTheme()
        headerDivider.refreshTheme()
        emptyLabel.textColor = PhasmColors.textTertiary
        branchesView.refreshTheme()
        changesView.refreshTheme()
        historyView.refreshTheme()
    }

    private func applyFocusAppearance() {
        titleLabel.textColor = isFocused ? PhasmColors.textPrimary : PhasmColors.textSecondary
    }

    // MARK: - Private

    private func setupUI() {
        headerView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 12, weight: .medium)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        branchPill.onClick = { [weak self] in
            guard let self else { return }
            self.callbacks.onFocusGitSection?()
            if let onSelectTab = self.callbacks.onSelectTab {
                onSelectTab(.branches)
            } else {
                self.setActiveTab(.branches)
            }
        }
        branchPill.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        repoMenuButton.target = self
        repoMenuButton.action = #selector(repoMenuTapped)
        repoMenuButton.setContentHuggingPriority(.required, for: .horizontal)
        repoMenuButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        headerView.addSubview(titleLabel)
        headerView.addSubview(branchPill)
        headerView.addSubview(repoMenuButton)

        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(branchesView)
        contentContainer.addSubview(changesView)
        contentContainer.addSubview(historyView)

        emptyLabel.font = .systemFont(ofSize: 12)
        emptyLabel.textColor = PhasmColors.textTertiary
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(headerView)
        addSubview(headerDivider)
        addSubview(contentContainer)
        addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: topAnchor),
            headerView.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerView.heightAnchor.constraint(equalToConstant: 30),

            titleLabel.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: PhasmSpacing.sm),
            titleLabel.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),

            branchPill.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: PhasmSpacing.s),
            branchPill.trailingAnchor.constraint(lessThanOrEqualTo: repoMenuButton.leadingAnchor, constant: -PhasmSpacing.xs),
            branchPill.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            branchPill.heightAnchor.constraint(equalToConstant: 22),

            repoMenuButton.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -PhasmSpacing.s),
            repoMenuButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            repoMenuButton.widthAnchor.constraint(equalToConstant: 24),
            repoMenuButton.heightAnchor.constraint(equalToConstant: 22),

            headerDivider.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            headerDivider.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerDivider.trailingAnchor.constraint(equalTo: trailingAnchor),

            contentContainer.topAnchor.constraint(equalTo: headerDivider.bottomAnchor),
            contentContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: bottomAnchor),

            branchesView.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            branchesView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            branchesView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            branchesView.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),

            changesView.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            changesView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            changesView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            changesView.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),

            historyView.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            historyView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            historyView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            historyView.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: PhasmSpacing.m),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -PhasmSpacing.m),
        ])
        applyFocusAppearance()
    }

    private func applyVisibilityState() {
        let hasRepo = hasRepository
        branchPill.isHidden = !hasRepo
        repoMenuButton.isHidden = !hasRepo
        headerDivider.isHidden = !hasRepo
        contentContainer.isHidden = !hasRepo
        emptyLabel.isHidden = hasRepo

        branchPill.isActive = (activeTab == .branches)
        branchesView.isHidden = !hasRepo || activeTab != .branches
        changesView.isHidden = !hasRepo || activeTab != .changes
        historyView.isHidden = !hasRepo || activeTab != .history
    }

    @objc private func repoMenuTapped() {
        callbacks.onFocusGitSection?()
        guard let gitStatus else { return }

        let menu = NSMenu()
        menu.autoenablesItems = false

        let ahead = gitStatus.branch.ahead
        let pushTitle = ahead > 0 ? "Push (↑\(ahead))" : "Push"

        let pullItem = NSMenuItem(title: "Pull", action: #selector(menuPullTapped), keyEquivalent: "")
        pullItem.target = self
        pullItem.isEnabled = !isRemoteBusy
        menu.addItem(pullItem)

        let pushItem = NSMenuItem(title: pushTitle, action: #selector(menuPushTapped), keyEquivalent: "")
        pushItem.target = self
        pushItem.isEnabled = !isRemoteBusy
        menu.addItem(pushItem)

        let fetchItem = NSMenuItem(title: "Fetch", action: #selector(menuFetchTapped), keyEquivalent: "")
        fetchItem.target = self
        fetchItem.isEnabled = !isRemoteBusy
        menu.addItem(fetchItem)

        let forcePushItem = NSMenuItem(title: "Force Push…", action: #selector(menuForcePushTapped), keyEquivalent: "")
        forcePushItem.target = self
        forcePushItem.isEnabled = !isRemoteBusy
        menu.addItem(forcePushItem)

        menu.addItem(.separator())

        let hasUnstagedOrUntracked = gitStatus.entries.contains { $0.isUnstaged || $0.isUntracked }
        let hasStaged = !gitStatus.stagedEntries.isEmpty
        let hasAnyChanges = !gitStatus.entries.isEmpty

        let stageAllItem = NSMenuItem(title: "Stage All", action: #selector(menuStageAllTapped), keyEquivalent: "")
        stageAllItem.target = self
        stageAllItem.isEnabled = hasUnstagedOrUntracked
        menu.addItem(stageAllItem)

        let unstageAllItem = NSMenuItem(title: "Unstage All", action: #selector(menuUnstageAllTapped), keyEquivalent: "")
        unstageAllItem.target = self
        unstageAllItem.isEnabled = hasStaged
        menu.addItem(unstageAllItem)

        menu.addItem(.separator())

        let stashChangesItem = NSMenuItem(title: "Stash Changes…", action: #selector(menuStashChangesTapped), keyEquivalent: "")
        stashChangesItem.target = self
        stashChangesItem.isEnabled = hasAnyChanges
        menu.addItem(stashChangesItem)

        let popLatestStashItem = NSMenuItem(title: "Pop Latest Stash", action: #selector(menuPopLatestStashTapped), keyEquivalent: "")
        popLatestStashItem.target = self
        popLatestStashItem.isEnabled = !stashes.isEmpty
        menu.addItem(popLatestStashItem)

        menu.addItem(.separator())

        let consoleItem = NSMenuItem(title: "Git Console…", action: #selector(menuGitConsoleTapped), keyEquivalent: "")
        consoleItem.target = self
        consoleItem.isEnabled = true
        menu.addItem(consoleItem)

        let anchor = NSPoint(x: 0, y: repoMenuButton.bounds.height + 4)
        menu.popUp(positioning: nil, at: anchor, in: repoMenuButton)
    }

    @objc private func menuPullTapped() {
        callbacks.onPull?()
    }

    @objc private func menuPushTapped() {
        callbacks.onPush?()
    }

    @objc private func menuFetchTapped() {
        callbacks.onFetch?()
    }

    @objc private func menuForcePushTapped() {
        callbacks.onForcePush?()
    }

    @objc private func menuStageAllTapped() {
        callbacks.onStageAll?()
    }

    @objc private func menuUnstageAllTapped() {
        callbacks.onUnstageAll?()
    }

    @objc private func menuStashChangesTapped() {
        callbacks.onStashChanges?()
    }

    @objc private func menuPopLatestStashTapped() {
        callbacks.onPopStash?(nil)
    }

    @objc private func menuGitConsoleTapped() {
        callbacks.onOpenGitConsole?()
    }
}
