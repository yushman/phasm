import AppKit
import PhasmCore

@MainActor
final class GitChangesView: NSView, PhasmThemeRefreshable {
    let callbacks: GitPanelCallbacks

    var gitStagingMode: GitStagingMode = .multiFile {
        didSet {
            guard oldValue != gitStagingMode else { return }
            tableView.allowsMultipleSelection = (gitStagingMode == .multiFile)
            if currentGitStatus != nil {
                rebuildRowsAndReload()
            }
        }
    }

    private let filterRowView = NSView()
    private let searchBar = SidebarSearchBarView(placeholder: "Filter files…")
    private let viewModeButton = PhasmHoverButton(
        symbolName: "list.bullet.indent",
        lucideName: "folder-tree",
        iconSize: 12,
        pointSize: 11,
        weight: .medium,
        cornerRadius: PhasmRadius.xs,
        toolTip: "View: Tree (click for Flat)"
    )

    private let scrollView = NSScrollView()
    private let tableView = GitChangesListTableView()
    private let contextMenu = NSMenu()

    private static let commitInputMinHeight: CGFloat = 26
    private static let commitInputMaxHeight: CGFloat = 96
    private static let commitInputFont = NSFont.systemFont(ofSize: 12)

    private let commitDivider = PhasmHairlineView()
    private let commitFieldContainer = GitPanelInputContainerView()
    private let commitScrollView = NSScrollView()
    private let commitTextView = CommitMessageTextView()
    private let commitPlaceholderLabel = NSTextField(labelWithString: "Commit message (Cmd+K)")
    private let commitSplitButton = GitPanelSplitCommitButton()
    private var commitFieldContainerHeightConstraint: NSLayoutConstraint?
    private var lastCommitInputWidth: CGFloat = 0
    private var pendingCommitHeightUpdate = false

    private var activeWorkspaceRootURL: URL?
    private var lastRepoRootURL: URL?
    private var currentGitStatus: GitRepositoryStatus?
    private var stashes: [GitStashEntry] = []
    private var lastTurnSnapshot: GitTurnSnapshot?
    private var isRemoteBusy = false
    private var filterQuery = ""
    private var isTreeMode = true
    private var collapsedDirectoryKeys: Set<String> = []
    private var isLastTurnCollapsed = false
    private var isStashesCollapsed = false

    private var rows: [GitChangesRow] = []
    private var lastRowsInput: GitChangesRowsInput?
    private var rowsBuildGeneration: UInt64 = 0
    private var rowsBuildTask: Task<Void, Never>?
    private var isReloadingTable = false
    private var suppressNextClickRow: Int?

    init(callbacks: GitPanelCallbacks = GitPanelCallbacks()) {
        self.callbacks = callbacks
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setupUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setGitStagingMode(_ mode: GitStagingMode) {
        gitStagingMode = mode
    }

    func update(
        rootURL: URL?,
        gitStatus: GitRepositoryStatus?,
        stashes: [GitStashEntry],
        lastTurnSnapshot: GitTurnSnapshot? = nil,
        isRemoteBusy: Bool
    ) {
        let standardizedRoot = rootURL?.standardizedFileURL
        if standardizedRoot != lastRepoRootURL {
            lastRepoRootURL = standardizedRoot
            collapsedDirectoryKeys.removeAll()
            isLastTurnCollapsed = false
            isStashesCollapsed = false
        }

        activeWorkspaceRootURL = rootURL
        currentGitStatus = gitStatus
        self.stashes = (rootURL != nil && gitStatus != nil) ? stashes : []
        self.lastTurnSnapshot = (rootURL != nil && gitStatus != nil) ? lastTurnSnapshot : nil
        self.isRemoteBusy = isRemoteBusy

        guard gitStatus != nil else {
            rowsBuildTask?.cancel()
            rowsBuildTask = nil
            rowsBuildGeneration &+= 1
            lastRowsInput = nil
            if !rows.isEmpty {
                rows = []
                isReloadingTable = true
                tableView.reloadData()
                isReloadingTable = false
            }
            updateCommitControls()
            return
        }

        updateCommitControls()
        rebuildRowsAndReload()
    }

    override func layout() {
        super.layout()
        let currentWidth = commitScrollView.contentSize.width
        if currentWidth > 0, abs(currentWidth - lastCommitInputWidth) > 0.5 {
            lastCommitInputWidth = currentWidth
            scheduleCommitInputHeightUpdate()
        }
    }

    private func scheduleCommitInputHeightUpdate() {
        guard !pendingCommitHeightUpdate else { return }
        pendingCommitHeightUpdate = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingCommitHeightUpdate = false
            self.updateCommitInputHeight()
        }
    }

    func focusFilter() {
        callbacks.onFocusGitSection?()
        searchBar.focus()
    }

    func focusCommitInput() {
        callbacks.onFocusGitSection?()
        window?.makeFirstResponder(commitTextView)
    }

    func submitCommitFromShortcut() {
        guard let gitStatus = currentGitStatus, !gitStatus.stagedEntries.isEmpty else {
            NSSound.beep()
            return
        }
        let message = commitTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        if message.isEmpty {
            focusCommitInput()
            return
        }
        callbacks.onCommit?(message, false)
    }

    func amendCommitFromMenu() {
        let hasStaged = !(currentGitStatus?.stagedEntries.isEmpty ?? true)
        let message = commitTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        if hasStaged || !message.isEmpty {
            callbacks.onCommit?(message, true)
        } else {
            focusCommitInput()
        }
    }

    func clearCommitMessage() {
        commitTextView.string = ""
        commitScrollView.contentView.scroll(to: .zero)
        commitScrollView.reflectScrolledClipView(commitScrollView.contentView)
        updateCommitPlaceholderVisibility()
        updateCommitInputHeight()
        updateCommitControls()
    }

    func handleKeyEquivalent(_ event: NSEvent) -> Bool {
        guard !isHidden,
              activeWorkspaceRootURL != nil,
              currentGitStatus != nil,
              let firstResponderView = window?.firstResponder as? NSView,
              firstResponderView.isDescendant(of: self) else {
            return false
        }

        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if modifiers == .command, chars == "f" {
            focusFilter()
            return true
        }
        if modifiers == .command,
           (event.keyCode == 36 || event.keyCode == 76),
           (firstResponderView === commitTextView || firstResponderView.isDescendant(of: commitFieldContainer)) {
            commitPrimaryTapped()
            return true
        }
        return false
    }

    func refreshTheme() {
        searchBar.refreshTheme()
        viewModeButton.refreshTheme()
        commitDivider.refreshTheme()
        commitFieldContainer.refreshTheme()
        commitTextView.textColor = PhasmColors.textPrimary
        commitTextView.insertionPointColor = PhasmColors.textPrimary
        commitTextView.typingAttributes = [
            .font: Self.commitInputFont,
            .foregroundColor: PhasmColors.textPrimary,
        ]
        commitPlaceholderLabel.textColor = PhasmColors.textTertiary
        commitSplitButton.refreshTheme()
        refreshPhasmThemeHierarchy(in: tableView)
    }

    private func setupUI() {
        filterRowView.translatesAutoresizingMaskIntoConstraints = false

        searchBar.onQueryChanged = { [weak self] query in
            guard let self else { return }
            self.filterQuery = query
            self.rebuildRowsAndReload()
        }
        searchBar.onCancel = { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self.tableView)
        }

        viewModeButton.target = self
        viewModeButton.action = #selector(viewModeTapped)
        viewModeButton.setContentHuggingPriority(.required, for: .horizontal)
        viewModeButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        updateViewModeButton()

        filterRowView.addSubview(searchBar)
        filterRowView.addSubview(viewModeButton)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("GitChangesColumn"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = 24
        tableView.backgroundColor = .clear
        tableView.intercellSpacing = NSSize(width: 0, height: 1)
        tableView.style = .plain
        tableView.selectionHighlightStyle = .regular
        tableView.allowsMultipleSelection = (gitStagingMode == .multiFile)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(tableClicked)
        tableView.onSpaceKey = { [weak self] in
            self?.toggleStagingForSelectedRows()
        }

        contextMenu.autoenablesItems = false
        contextMenu.delegate = self
        tableView.menu = contextMenu

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        commitPlaceholderLabel.font = Self.commitInputFont
        commitPlaceholderLabel.textColor = PhasmColors.textTertiary
        commitPlaceholderLabel.lineBreakMode = .byTruncatingTail
        commitPlaceholderLabel.usesSingleLineMode = true
        commitPlaceholderLabel.translatesAutoresizingMaskIntoConstraints = false
        commitPlaceholderLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        commitTextView.isEditable = true
        commitTextView.isSelectable = true
        commitTextView.isFieldEditor = false
        commitTextView.isRichText = false
        commitTextView.importsGraphics = false
        commitTextView.allowsUndo = true
        commitTextView.drawsBackground = false
        commitTextView.isAutomaticQuoteSubstitutionEnabled = false
        commitTextView.isAutomaticDashSubstitutionEnabled = false
        commitTextView.isAutomaticTextReplacementEnabled = false
        commitTextView.font = Self.commitInputFont
        commitTextView.textColor = PhasmColors.textPrimary
        commitTextView.insertionPointColor = PhasmColors.textPrimary
        commitTextView.typingAttributes = [
            .font: Self.commitInputFont,
            .foregroundColor: PhasmColors.textPrimary,
        ]
        commitTextView.textContainerInset = NSSize(width: PhasmSpacing.s - 1, height: 4)
        commitTextView.textContainer?.lineFragmentPadding = 0
        commitTextView.textContainer?.widthTracksTextView = true
        commitTextView.textContainer?.heightTracksTextView = false
        commitTextView.isHorizontallyResizable = false
        commitTextView.isVerticallyResizable = true
        commitTextView.minSize = NSSize(width: 0, height: 0)
        commitTextView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        commitTextView.autoresizingMask = [.width]
        commitTextView.delegate = self
        commitTextView.onSubmitShortcut = { [weak self] in
            self?.commitPrimaryTapped()
        }

        commitScrollView.documentView = commitTextView
        commitScrollView.hasVerticalScroller = true
        commitScrollView.hasHorizontalScroller = false
        commitScrollView.autohidesScrollers = true
        commitScrollView.borderType = .noBorder
        commitScrollView.drawsBackground = false
        commitScrollView.translatesAutoresizingMaskIntoConstraints = false
        commitScrollView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        commitFieldContainer.onClickBackground = { [weak self] in
            self?.focusCommitInput()
        }
        commitFieldContainer.addSubview(commitPlaceholderLabel)
        commitFieldContainer.addSubview(commitScrollView)

        commitSplitButton.onPrimaryClick = { [weak self] in
            self?.commitPrimaryTapped()
        }
        commitSplitButton.onMenuClick = { [weak self] anchorView in
            self?.showCommitMenu(anchoredTo: anchorView)
        }
        commitSplitButton.setContentHuggingPriority(.required, for: .horizontal)
        commitSplitButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        addSubview(filterRowView)
        addSubview(scrollView)
        addSubview(commitDivider)
        addSubview(commitFieldContainer)
        addSubview(commitSplitButton)

        let containerHeightConstraint = commitFieldContainer.heightAnchor.constraint(equalToConstant: Self.commitInputMinHeight)
        commitFieldContainerHeightConstraint = containerHeightConstraint

        NSLayoutConstraint.activate([
            filterRowView.topAnchor.constraint(equalTo: topAnchor, constant: SidebarSearchBarView.topInset),
            filterRowView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SidebarSearchBarView.horizontalInset),
            filterRowView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -SidebarSearchBarView.horizontalInset),
            filterRowView.heightAnchor.constraint(equalToConstant: SidebarSearchBarView.defaultHeight),

            searchBar.centerYAnchor.constraint(equalTo: filterRowView.centerYAnchor),
            searchBar.leadingAnchor.constraint(equalTo: filterRowView.leadingAnchor),
            searchBar.trailingAnchor.constraint(equalTo: viewModeButton.leadingAnchor, constant: -4),
            searchBar.heightAnchor.constraint(equalToConstant: SidebarSearchBarView.defaultHeight),

            viewModeButton.centerYAnchor.constraint(equalTo: filterRowView.centerYAnchor),
            viewModeButton.trailingAnchor.constraint(equalTo: filterRowView.trailingAnchor),
            viewModeButton.widthAnchor.constraint(equalToConstant: 22),
            viewModeButton.heightAnchor.constraint(equalToConstant: 22),

            scrollView.topAnchor.constraint(equalTo: filterRowView.bottomAnchor, constant: SidebarSearchBarView.bottomSpacing),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: commitDivider.topAnchor),

            commitDivider.leadingAnchor.constraint(equalTo: leadingAnchor),
            commitDivider.trailingAnchor.constraint(equalTo: trailingAnchor),
            commitDivider.bottomAnchor.constraint(equalTo: commitFieldContainer.topAnchor, constant: -6),

            commitFieldContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: PhasmSpacing.sm),
            commitFieldContainer.trailingAnchor.constraint(equalTo: commitSplitButton.leadingAnchor, constant: -6),
            commitFieldContainer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            containerHeightConstraint,

            commitPlaceholderLabel.leadingAnchor.constraint(equalTo: commitFieldContainer.leadingAnchor, constant: PhasmSpacing.s),
            commitPlaceholderLabel.trailingAnchor.constraint(equalTo: commitFieldContainer.trailingAnchor, constant: -PhasmSpacing.s),
            commitPlaceholderLabel.topAnchor.constraint(equalTo: commitFieldContainer.topAnchor, constant: 5),

            commitScrollView.topAnchor.constraint(equalTo: commitFieldContainer.topAnchor, constant: 1),
            commitScrollView.bottomAnchor.constraint(equalTo: commitFieldContainer.bottomAnchor, constant: -1),
            commitScrollView.leadingAnchor.constraint(equalTo: commitFieldContainer.leadingAnchor, constant: 1),
            commitScrollView.trailingAnchor.constraint(equalTo: commitFieldContainer.trailingAnchor, constant: -1),

            commitSplitButton.bottomAnchor.constraint(equalTo: commitFieldContainer.bottomAnchor),
            commitSplitButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -PhasmSpacing.sm),
            commitSplitButton.heightAnchor.constraint(equalToConstant: 26),
        ])
    }

    private func rebuildRowsAndReload() {
        guard let gitStatus = currentGitStatus else { return }

        let input = GitChangesRowsInput(
            entries: gitStatus.entries,
            stashes: stashes,
            lastTurnSnapshot: lastTurnSnapshot,
            filterQuery: filterQuery.trimmingCharacters(in: .whitespacesAndNewlines),
            isTreeMode: isTreeMode,
            collapsedDirectoryKeys: collapsedDirectoryKeys,
            isLastTurnCollapsed: isLastTurnCollapsed,
            isStashesCollapsed: isStashesCollapsed,
            stagingMode: gitStagingMode
        )
        guard input != lastRowsInput else { return }
        lastRowsInput = input

        rowsBuildTask?.cancel()
        rowsBuildTask = nil
        rowsBuildGeneration &+= 1
        let generation = rowsBuildGeneration

        if input.entries.count <= 200 {
            applyBuiltRows(Self.buildRows(for: input))
            return
        }

        rowsBuildTask = Task { [weak self] in
            let built = await Task.detached(priority: .userInitiated) {
                Self.buildRows(for: input)
            }.value
            guard let self, !Task.isCancelled, self.rowsBuildGeneration == generation else { return }
            self.rowsBuildTask = nil
            self.applyBuiltRows(built)
        }
    }

    private func applyBuiltRows(_ newRows: [GitChangesRow]) {
        let changed = rows != newRows
        rows = newRows
        if changed {
            isReloadingTable = true
            tableView.reloadData()
            isReloadingTable = false
        }
    }

    nonisolated private static func buildRows(for input: GitChangesRowsInput) -> [GitChangesRow] {
        var result: [GitChangesRow] = []
        let isFiltering = !input.filterQuery.isEmpty

        if let snapshot = input.lastTurnSnapshot, !snapshot.isEmpty {
            let filteredTurnFiles: [GitTurnDiffFile]
            if isFiltering {
                let needle = input.filterQuery.lowercased()
                filteredTurnFiles = snapshot.files.filter { $0.path.lowercased().contains(needle) }
            } else {
                filteredTurnFiles = snapshot.files
            }
            if !isFiltering || !filteredTurnFiles.isEmpty {
                let turnTitle = isFiltering
                    ? "Last Turn (\(filteredTurnFiles.count)/\(snapshot.files.count))"
                    : "Last Turn (\(snapshot.files.count))"
                let turnAdditions = filteredTurnFiles.reduce(0) { $0 + $1.additions }
                let turnDeletions = filteredTurnFiles.reduce(0) { $0 + $1.deletions }
                result.append(
                    .lastTurnHeader(
                        title: turnTitle,
                        additions: turnAdditions,
                        deletions: turnDeletions,
                        isCollapsed: input.isLastTurnCollapsed
                    )
                )
                if !input.isLastTurnCollapsed {
                    result.append(contentsOf: filteredTurnFiles.map { .lastTurnFile($0) })
                }
            }
        }

        switch input.stagingMode {
        case .multiFile:
            let allUnified = GitFileTreeBuilder.unifiedEntries(
                from: GitRepositoryStatus(branch: GitBranchStatus(), entries: input.entries)
            )
            let filtered = GitFileTreeBuilder.filter(allUnified, query: input.filterQuery)

            if allUnified.isEmpty {
                result.append(.header("Working tree clean"))
            } else if filtered.isEmpty {
                result.append(.header("No matching files"))
            } else {
                let stagedCount = allUnified.filter(\.hasStagedChanges).count
                let title = isFiltering
                    ? "Changes (\(filtered.count)/\(allUnified.count))"
                    : "Changes (\(stagedCount)/\(allUnified.count))"
                let headerCheckState = GitFileTreeBuilder.aggregatedCheckState(for: filtered)
                result.append(
                    .changesHeader(
                        title: title,
                        checkState: headerCheckState,
                        paths: filtered.map(\.path),
                        isFiltered: isFiltering
                    )
                )
                appendUnifiedFileRows(
                    from: filtered,
                    isTreeMode: input.isTreeMode,
                    collapsedDirectoryKeys: input.collapsedDirectoryKeys,
                    into: &result
                )
            }

        case .singleFile:
            let allStaged = input.entries.filter(\.isStaged)
            let allChanges = input.entries.filter { $0.isUnstaged || $0.isUntracked }
            let filteredStaged = GitFileTreeBuilder.filter(allStaged, query: input.filterQuery)
            let filteredChanges = GitFileTreeBuilder.filter(allChanges, query: input.filterQuery)

            if allStaged.isEmpty && allChanges.isEmpty {
                result.append(.header("Working tree clean"))
            } else if filteredStaged.isEmpty && filteredChanges.isEmpty {
                result.append(.header("No matching files"))
            } else {
                if !filteredStaged.isEmpty {
                    let stagedTitle = isFiltering
                        ? "Staged (\(filteredStaged.count)/\(allStaged.count))"
                        : "Staged (\(allStaged.count))"
                    result.append(.header(stagedTitle))
                    appendClassicFileRows(
                        from: filteredStaged,
                        staged: true,
                        sectionKey: "staged",
                        isTreeMode: input.isTreeMode,
                        collapsedDirectoryKeys: input.collapsedDirectoryKeys,
                        into: &result
                    )
                }
                if !filteredChanges.isEmpty {
                    let changesTitle = isFiltering
                        ? "Changes (\(filteredChanges.count)/\(allChanges.count))"
                        : "Changes (\(allChanges.count))"
                    result.append(.header(changesTitle))
                    appendClassicFileRows(
                        from: filteredChanges,
                        staged: false,
                        sectionKey: "changes",
                        isTreeMode: input.isTreeMode,
                        collapsedDirectoryKeys: input.collapsedDirectoryKeys,
                        into: &result
                    )
                }
            }
        }

        if !input.stashes.isEmpty {
            result.append(.stashesHeader(count: input.stashes.count, isCollapsed: input.isStashesCollapsed))
            if !input.isStashesCollapsed {
                result.append(contentsOf: input.stashes.map { .stash($0) })
            }
        }
        return result
    }

    nonisolated private static func appendUnifiedFileRows(
        from entries: [GitUnifiedChangeEntry],
        isTreeMode: Bool,
        collapsedDirectoryKeys: Set<String>,
        into rows: inout [GitChangesRow]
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
                            isCollapsed: isCollapsed,
                            actions: GitFileTreeBuilder.directoryActions(for: entries, directoryPath: fullPath)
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

    nonisolated private static func appendClassicFileRows(
        from entries: [GitStatusEntry],
        staged: Bool,
        sectionKey: String,
        isTreeMode: Bool,
        collapsedDirectoryKeys: Set<String>,
        into rows: inout [GitChangesRow]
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
                            isCollapsed: isCollapsed,
                            actions: GitFileTreeBuilder.directoryActions(
                                for: entries,
                                directoryPath: fullPath,
                                staged: staged
                            )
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

    private func updateViewModeButton() {
        let lucideName = isTreeMode ? "folder-tree" : "list"
        let symbolName = isTreeMode ? "list.bullet.indent" : "list.bullet"
        viewModeButton.image = PhasmIcons.lucide(lucideName, size: 12, fallbackSymbol: symbolName)
        viewModeButton.toolTip = isTreeMode ? "View: Tree (click for Flat)" : "View: Flat (click for Tree)"
    }

    @objc private func viewModeTapped() {
        callbacks.onFocusGitSection?()
        isTreeMode.toggle()
        updateViewModeButton()
        rebuildRowsAndReload()
    }

    private func toggleDirectoryCollapsed(key: String) {
        if collapsedDirectoryKeys.contains(key) {
            collapsedDirectoryKeys.remove(key)
        } else {
            collapsedDirectoryKeys.insert(key)
        }
        rebuildRowsAndReload()
    }

    private func toggleStashesCollapsed() {
        isStashesCollapsed.toggle()
        rebuildRowsAndReload()
    }

    private func consumeSuppressedClick(row: Int) -> Bool {
        guard suppressNextClickRow == row else { return false }
        suppressNextClickRow = nil
        return true
    }

    private func recordSelectionHandled(row: Int) {
        suppressNextClickRow = row
        DispatchQueue.main.async { [weak self] in
            guard let self, self.suppressNextClickRow == row else { return }
            self.suppressNextClickRow = nil
        }
    }

    @objc private func tableClicked() {
        let row = tableView.clickedRow
        guard !consumeSuppressedClick(row: row) else { return }
        callbacks.onFocusGitSection?()
        guard rows.indices.contains(row) else { return }

        switch rows[row] {
        case .directory(let key, _, _, _, _, _, _, _, _):
            toggleDirectoryCollapsed(key: key)
        case .lastTurnHeader:
            isLastTurnCollapsed.toggle()
            rebuildRowsAndReload()
        case .stashesHeader:
            toggleStashesCollapsed()
        case .lastTurnFile(let file):
            guard tableView.selectedRowIndexes.count <= 1 else { return }
            guard let snapshot = lastTurnSnapshot else { return }
            callbacks.onOpenTurnDiffFile?(snapshot, file)
        case .entry(let entry, _, _):
            guard tableView.selectedRowIndexes.count <= 1 else { return }
            guard let rootURL = activeWorkspaceRootURL else { return }
            let fileURL = rootURL.appendingPathComponent(entry.path).standardizedFileURL
            callbacks.onOpenDiff?(fileURL, entry.preferredDiffStaged)
        case .classicEntry(let entry, let staged, _, _):
            guard let rootURL = activeWorkspaceRootURL else { return }
            let fileURL = rootURL.appendingPathComponent(entry.path).standardizedFileURL
            callbacks.onOpenDiff?(fileURL, staged)
        case .header, .changesHeader, .stash:
            break
        }
    }

    private func toggleStagingForSelectedRows() {
        callbacks.onFocusGitSection?()
        var selectedUnified: [GitUnifiedChangeEntry] = []
        var selectedClassic: [(entry: GitStatusEntry, staged: Bool)] = []
        for row in tableView.selectedRowIndexes where rows.indices.contains(row) {
            switch rows[row] {
            case .entry(let entry, _, _):
                selectedUnified.append(entry)
            case .classicEntry(let entry, let staged, _, _):
                selectedClassic.append((entry, staged))
            case .header, .changesHeader, .lastTurnHeader, .stashesHeader, .directory, .lastTurnFile, .stash:
                break
            }
        }

        if !selectedUnified.isEmpty {
            let paths = selectedUnified.map(\.path)
            let state = GitFileTreeBuilder.aggregatedCheckState(for: selectedUnified)
            if state == .checked {
                callbacks.onUnstagePaths?(paths)
            } else {
                callbacks.onStagePaths?(paths)
            }
        } else if let first = selectedClassic.first {
            if first.staged {
                callbacks.onUnstagePaths?([first.entry.path])
            } else {
                callbacks.onStagePaths?([first.entry.path])
            }
        }
    }

    private func openFileHistory(for relativePath: String) {
        callbacks.onFocusGitSection?()
        if let rootURL = activeWorkspaceRootURL,
           let onShowFileHistory = callbacks.onShowFileHistory {
            let fileURL = rootURL.appendingPathComponent(relativePath).standardizedFileURL
            onShowFileHistory(fileURL)
        } else {
            callbacks.onFilterHistoryToFile?(relativePath)
        }
    }

    private func updateCommitPlaceholderVisibility() {
        commitPlaceholderLabel.isHidden = !commitTextView.string.isEmpty
    }

    private func updateCommitInputHeight() {
        guard let heightConstraint = commitFieldContainerHeightConstraint,
              let layoutManager = commitTextView.layoutManager,
              let textContainer = commitTextView.textContainer else { return }

        let availableWidth = commitScrollView.contentSize.width
        if availableWidth > 0 {
            let targetContainerWidth = max(1, availableWidth - commitTextView.textContainerInset.width * 2)
            if abs(textContainer.containerSize.width - targetContainerWidth) > 0.5 {
                textContainer.containerSize = NSSize(width: targetContainerWidth, height: .greatestFiniteMagnitude)
            }
            if abs(commitTextView.frame.width - availableWidth) > 0.5 {
                commitTextView.setFrameSize(NSSize(width: availableWidth, height: commitTextView.frame.height))
            }
        }

        layoutManager.ensureLayout(for: textContainer)
        let usedRect = layoutManager.usedRect(for: textContainer)
        let contentHeight = ceil(usedRect.height + commitTextView.textContainerInset.height * 2) + 2
        let clampedHeight = min(max(contentHeight, Self.commitInputMinHeight), Self.commitInputMaxHeight)
        if abs(heightConstraint.constant - clampedHeight) > 0.5 {
            heightConstraint.constant = clampedHeight
        }
    }

    private func updateCommitControls() {
        let hasStaged = !(currentGitStatus?.stagedEntries.isEmpty ?? true)
        let hasMessage = !commitTextView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        commitSplitButton.isPrimaryEnabled = hasStaged && hasMessage
    }

    private func commitPrimaryTapped() {
        callbacks.onFocusGitSection?()
        guard let gitStatus = currentGitStatus, !gitStatus.stagedEntries.isEmpty else { return }
        let message = commitTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return }
        callbacks.onCommit?(message, false)
    }

    private func showCommitMenu(anchoredTo anchorView: NSView) {
        callbacks.onFocusGitSection?()
        let menu = NSMenu()
        menu.autoenablesItems = false

        let hasStaged = !(currentGitStatus?.stagedEntries.isEmpty ?? true)
        let trimmedMessage = commitTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)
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
        commitAndPushItem.isEnabled = hasStaged && hasMessage && !isRemoteBusy
        menu.addItem(commitAndPushItem)

        let anchor = NSPoint(x: 0, y: anchorView.bounds.height + 4)
        menu.popUp(positioning: nil, at: anchor, in: anchorView)
    }

    @objc private func commitMenuCommitTapped() {
        commitPrimaryTapped()
    }

    @objc private func commitMenuAmendTapped() {
        callbacks.onFocusGitSection?()
        let hasStaged = !(currentGitStatus?.stagedEntries.isEmpty ?? true)
        let message = commitTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard hasStaged || !message.isEmpty else { return }
        callbacks.onCommit?(message, true)
    }

    @objc private func commitMenuCommitAndPushTapped() {
        callbacks.onFocusGitSection?()
        guard let gitStatus = currentGitStatus, !gitStatus.stagedEntries.isEmpty, !isRemoteBusy else { return }
        let message = commitTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return }
        callbacks.onCommitAndPush?(message)
    }

    @objc private func contextOpenDiffTapped(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? GitChangesEntryContextPayload else { return }
        callbacks.onOpenDiff?(payload.fileURL, payload.staged)
    }

    @objc private func contextOpenTurnDiffTapped(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? GitChangesTurnFileContextPayload else { return }
        callbacks.onOpenTurnDiffFile?(payload.snapshot, payload.file)
    }

    @objc private func contextOpenFileTapped(_ sender: NSMenuItem) {
        guard let fileURL = sender.representedObject as? URL else { return }
        callbacks.onOpenFile?(fileURL)
    }

    @objc private func contextShowFileHistoryTapped(_ sender: NSMenuItem) {
        guard let fileURL = sender.representedObject as? URL else { return }
        callbacks.onShowFileHistory?(fileURL)
    }

    @objc private func contextSendToTerminalTapped(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? GitChangesSendToTerminalPayload else { return }
        callbacks.onSendFileToTerminal?(payload.fileURL, payload.targetTerminalTabID)
    }

    @objc private func contextStagePathsTapped(_ sender: NSMenuItem) {
        guard let paths = sender.representedObject as? [String], !paths.isEmpty else { return }
        callbacks.onStagePaths?(paths)
    }

    @objc private func contextUnstagePathsTapped(_ sender: NSMenuItem) {
        guard let paths = sender.representedObject as? [String], !paths.isEmpty else { return }
        callbacks.onUnstagePaths?(paths)
    }

    @objc private func contextDiscardEntriesTapped(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? GitChangesDiscardPayload, !payload.entries.isEmpty else {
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
        callbacks.onDiscardEntries?(payload.entries)
    }

    @objc private func contextPopStashTapped(_ sender: NSMenuItem) {
        guard let stash = sender.representedObject as? GitStashEntry else { return }
        callbacks.onPopStash?(stash.reference)
    }

    @objc private func contextApplyStashTapped(_ sender: NSMenuItem) {
        guard let stash = sender.representedObject as? GitStashEntry else { return }
        callbacks.onApplyStash?(stash.reference)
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
        callbacks.onDropStash?(stash.reference)
    }

    private func makeSendToTerminalMenuItem(for fileURL: URL) -> NSMenuItem {
        let sendItem = NSMenuItem(title: "Send to Terminal", action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: "Send to Terminal")
        submenu.autoenablesItems = false

        let targets = callbacks.openTerminalTargetsProvider?() ?? []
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
                item.representedObject = GitChangesSendToTerminalPayload(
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

extension GitChangesView: NSTextViewDelegate {
    func textDidChange(_ notification: Notification) {
        guard let textView = notification.object as? NSTextView, textView === commitTextView else { return }
        updateCommitPlaceholderVisibility()
        updateCommitInputHeight()
        updateCommitControls()
    }
}

extension GitChangesView: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        rows.count
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        24
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        guard rows.indices.contains(row) else { return PhasmRoundedSelectionRowView() }
        switch rows[row] {
        case .header, .changesHeader, .lastTurnHeader, .stashesHeader, .directory:
            let rowView = NSTableRowView()
            rowView.selectionHighlightStyle = .none
            return rowView
        case .entry, .classicEntry, .lastTurnFile, .stash:
            return PhasmRoundedSelectionRowView()
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row) else { return nil }
        switch rows[row] {
        case .header(let title):
            let id = NSUserInterfaceItemIdentifier("GitChangesSectionHeaderCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? GitPanelSectionHeaderCellView)
                ?? GitPanelSectionHeaderCellView(identifier: id)
            cell.configure(title: title)
            return cell

        case .changesHeader(let title, let checkState, let paths, let isFiltered):
            let id = NSUserInterfaceItemIdentifier("GitChangesMasterHeaderCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? GitChangesHeaderCellView)
                ?? GitChangesHeaderCellView(identifier: id)
            cell.configure(title: title, checkState: checkState) { [weak self] in
                guard let self else { return }
                self.callbacks.onFocusGitSection?()
                if checkState == .checked {
                    if isFiltered {
                        self.callbacks.onUnstagePaths?(paths)
                    } else {
                        self.callbacks.onUnstageAll?()
                    }
                } else {
                    if isFiltered {
                        self.callbacks.onStagePaths?(paths)
                    } else {
                        self.callbacks.onStageAll?()
                    }
                }
            }
            return cell

        case .lastTurnHeader(let title, let additions, let deletions, let isCollapsed):
            let id = NSUserInterfaceItemIdentifier("GitChangesLastTurnHeaderCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? GitChangesLastTurnHeaderCellView)
                ?? GitChangesLastTurnHeaderCellView(identifier: id)
            cell.configure(title: title, additions: additions, deletions: deletions, isCollapsed: isCollapsed)
            return cell

        case .lastTurnFile(let file):
            let id = NSUserInterfaceItemIdentifier("GitChangesLastTurnFileCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? GitChangesLastTurnFileCellView)
                ?? GitChangesLastTurnFileCellView(identifier: id)
            cell.configure(file: file)
            return cell

        case .stashesHeader(let count, let isCollapsed):
            let id = NSUserInterfaceItemIdentifier("GitChangesStashesHeaderCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? GitChangesStashesHeaderCellView)
                ?? GitChangesStashesHeaderCellView(identifier: id)
            cell.configure(count: count, isCollapsed: isCollapsed)
            return cell

        case .directory(_, let displayName, let fullPath, let depth, let fileCount, let checkState, let filePaths, let isCollapsed, _):
            let id = NSUserInterfaceItemIdentifier("GitChangesDirectoryCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? GitChangesDirectoryCellView)
                ?? GitChangesDirectoryCellView(identifier: id)
            cell.configure(
                displayName: displayName,
                fullPath: fullPath,
                depth: depth,
                fileCount: fileCount,
                checkState: checkState,
                isCollapsed: isCollapsed
            ) { [weak self] in
                guard let self, let checkState else { return }
                self.callbacks.onFocusGitSection?()
                if checkState == .checked {
                    self.callbacks.onUnstagePaths?(filePaths)
                } else {
                    self.callbacks.onStagePaths?(filePaths)
                }
            }
            return cell

        case .entry(let entry, let displayName, let depth):
            let id = NSUserInterfaceItemIdentifier("GitChangesEntryCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? GitChangesEntryCellView)
                ?? GitChangesEntryCellView(identifier: id)
            cell.configure(
                entry: entry,
                displayName: displayName,
                depth: depth,
                onToggleCheck: { [weak self] in
                    guard let self else { return }
                    self.callbacks.onFocusGitSection?()
                    if entry.checkState == .checked {
                        self.callbacks.onUnstagePaths?([entry.path])
                    } else {
                        self.callbacks.onStagePaths?([entry.path])
                    }
                },
                onShowHistory: { [weak self] in
                    self?.openFileHistory(for: entry.path)
                }
            )
            return cell

        case .classicEntry(let entry, let staged, let displayName, let depth):
            let id = NSUserInterfaceItemIdentifier("GitChangesClassicEntryCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? GitChangesClassicEntryCellView)
                ?? GitChangesClassicEntryCellView(identifier: id)
            cell.configure(
                entry: entry,
                staged: staged,
                displayName: displayName,
                depth: depth,
                onToggleStage: { [weak self] in
                    guard let self else { return }
                    self.callbacks.onFocusGitSection?()
                    if staged {
                        self.callbacks.onUnstagePaths?([entry.path])
                    } else {
                        self.callbacks.onStagePaths?([entry.path])
                    }
                },
                onShowHistory: { [weak self] in
                    self?.openFileHistory(for: entry.path)
                }
            )
            return cell

        case .stash(let stash):
            let id = NSUserInterfaceItemIdentifier("GitChangesStashCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? GitChangesStashCellView)
                ?? GitChangesStashCellView(identifier: id)
            cell.configure(stash: stash) { [weak self] in
                self?.callbacks.onPopStash?(stash.reference)
            }
            return cell
        }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        guard rows.indices.contains(row) else { return false }
        switch rows[row] {
        case .header, .changesHeader, .lastTurnHeader, .stashesHeader, .directory:
            return false
        case .entry, .classicEntry, .lastTurnFile, .stash:
            return true
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isReloadingTable else { return }
        guard tableView.selectedRowIndexes.count == 1 else {
            callbacks.onFocusGitSection?()
            return
        }

        let row = tableView.selectedRow
        guard rows.indices.contains(row) else { return }
        switch rows[row] {
        case .entry(let entry, _, _):
            guard let rootURL = activeWorkspaceRootURL else { return }
            recordSelectionHandled(row: row)
            callbacks.onFocusGitSection?()
            let fileURL = rootURL.appendingPathComponent(entry.path).standardizedFileURL
            callbacks.onOpenDiff?(fileURL, entry.preferredDiffStaged)
        case .classicEntry(let entry, let staged, _, _):
            guard let rootURL = activeWorkspaceRootURL else { return }
            recordSelectionHandled(row: row)
            callbacks.onFocusGitSection?()
            let fileURL = rootURL.appendingPathComponent(entry.path).standardizedFileURL
            callbacks.onOpenDiff?(fileURL, staged)
        case .lastTurnFile(let file):
            guard let snapshot = lastTurnSnapshot else { return }
            recordSelectionHandled(row: row)
            callbacks.onFocusGitSection?()
            callbacks.onOpenTurnDiffFile?(snapshot, file)
        case .header, .changesHeader, .lastTurnHeader, .stashesHeader, .directory, .stash:
            return
        }
    }
}

extension GitChangesView: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === contextMenu else { return }
        menu.removeAllItems()

        let row = tableView.clickedRow
        guard rows.indices.contains(row) else { return }

        switch rows[row] {
        case .header, .changesHeader, .lastTurnHeader, .stashesHeader:
            return

        case .lastTurnFile(let file):
            guard let rootURL = activeWorkspaceRootURL, let snapshot = lastTurnSnapshot else { return }
            let fileURL = rootURL.appendingPathComponent(file.path).standardizedFileURL

            let openDiffItem = NSMenuItem(
                title: "Open Diff",
                action: #selector(contextOpenTurnDiffTapped(_:)),
                keyEquivalent: ""
            )
            openDiffItem.target = self
            openDiffItem.representedObject = GitChangesTurnFileContextPayload(snapshot: snapshot, file: file)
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

        case .directory(_, _, let fullPath, _, _, _, _, _, let actions):
            guard let rootURL = activeWorkspaceRootURL else { return }
            let folderURL = rootURL.appendingPathComponent(fullPath).standardizedFileURL

            let historyItem = NSMenuItem(
                title: "Git History for Folder",
                action: #selector(contextShowFileHistoryTapped(_:)),
                keyEquivalent: ""
            )
            historyItem.target = self
            historyItem.representedObject = folderURL
            historyItem.isEnabled = actions.hasTrackedFiles
            menu.addItem(historyItem)

            menu.addItem(makeSendToTerminalMenuItem(for: folderURL))

            let hasGitActions = !actions.stageablePaths.isEmpty
                || !actions.unstageablePaths.isEmpty
                || !actions.discardableEntries.isEmpty
            if hasGitActions {
                menu.addItem(.separator())
            }

            if !actions.stageablePaths.isEmpty {
                let stageItem = NSMenuItem(
                    title: "Stage (\(actions.stageablePaths.count))",
                    action: #selector(contextStagePathsTapped(_:)),
                    keyEquivalent: ""
                )
                stageItem.target = self
                stageItem.representedObject = actions.stageablePaths
                menu.addItem(stageItem)
            }

            if !actions.unstageablePaths.isEmpty {
                let unstageItem = NSMenuItem(
                    title: "Unstage (\(actions.unstageablePaths.count))",
                    action: #selector(contextUnstagePathsTapped(_:)),
                    keyEquivalent: ""
                )
                unstageItem.target = self
                unstageItem.representedObject = actions.unstageablePaths
                menu.addItem(unstageItem)
            }

            if !actions.discardableEntries.isEmpty {
                let discardItem = NSMenuItem(
                    title: "Discard Changes (\(actions.discardableEntries.count))...",
                    action: #selector(contextDiscardEntriesTapped(_:)),
                    keyEquivalent: ""
                )
                discardItem.target = self
                discardItem.representedObject = GitChangesDiscardPayload(
                    entries: actions.discardableEntries.map { ($0.path, $0.isUntracked) }
                )
                menu.addItem(discardItem)
            }

        case .entry(let clickedEntry, _, _):
            guard let rootURL = activeWorkspaceRootURL else { return }

            let targetEntries: [GitUnifiedChangeEntry]
            if tableView.selectedRowIndexes.contains(row) {
                var selected: [GitUnifiedChangeEntry] = []
                for idx in tableView.selectedRowIndexes where rows.indices.contains(idx) {
                    if case .entry(let entry, _, _) = rows[idx] {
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
                    discardItem.representedObject = GitChangesDiscardPayload(
                        entries: discardableEntries.map { ($0.path, $0.isUntracked) }
                    )
                    menu.addItem(discardItem)
                }
                return
            }

            let entry = targetEntries[0]
            let fileURL = rootURL.appendingPathComponent(entry.path).standardizedFileURL
            let payload = GitChangesEntryContextPayload(fileURL: fileURL, staged: entry.preferredDiffStaged)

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
                discardItem.representedObject = GitChangesDiscardPayload(entries: [(entry.path, entry.isUntracked)])
                menu.addItem(discardItem)
            }

        case .classicEntry(let entry, let staged, _, _):
            guard let rootURL = activeWorkspaceRootURL else { return }
            let fileURL = rootURL.appendingPathComponent(entry.path).standardizedFileURL
            let payload = GitChangesEntryContextPayload(fileURL: fileURL, staged: staged)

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
                discardItem.representedObject = GitChangesDiscardPayload(entries: [(entry.path, entry.isUntracked)])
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
}

private struct GitChangesRowsInput: Equatable, Sendable {
    let entries: [GitStatusEntry]
    let stashes: [GitStashEntry]
    let lastTurnSnapshot: GitTurnSnapshot?
    let filterQuery: String
    let isTreeMode: Bool
    let collapsedDirectoryKeys: Set<String>
    let isLastTurnCollapsed: Bool
    let isStashesCollapsed: Bool
    let stagingMode: GitStagingMode
}

private enum GitChangesRow: Equatable, Sendable {
    case header(String)
    case changesHeader(title: String, checkState: GitCheckState, paths: [String], isFiltered: Bool)
    case lastTurnHeader(title: String, additions: Int, deletions: Int, isCollapsed: Bool)
    case lastTurnFile(GitTurnDiffFile)
    case stashesHeader(count: Int, isCollapsed: Bool)
    case directory(
        key: String,
        displayName: String,
        fullPath: String,
        depth: Int,
        fileCount: Int,
        checkState: GitCheckState?,
        filePaths: [String],
        isCollapsed: Bool,
        actions: GitDirectoryActions
    )
    case entry(GitUnifiedChangeEntry, displayName: String, depth: Int)
    case classicEntry(GitStatusEntry, staged: Bool, displayName: String, depth: Int)
    case stash(GitStashEntry)
}

private final class GitChangesEntryContextPayload: NSObject {
    let fileURL: URL
    let staged: Bool

    init(fileURL: URL, staged: Bool) {
        self.fileURL = fileURL
        self.staged = staged
    }
}

private final class GitChangesTurnFileContextPayload: NSObject {
    let snapshot: GitTurnSnapshot
    let file: GitTurnDiffFile

    init(snapshot: GitTurnSnapshot, file: GitTurnDiffFile) {
        self.snapshot = snapshot
        self.file = file
    }
}

private final class GitChangesDiscardPayload: NSObject {
    let entries: [(path: String, isUntracked: Bool)]

    init(entries: [(path: String, isUntracked: Bool)]) {
        self.entries = entries
    }
}

private final class GitChangesSendToTerminalPayload: NSObject {
    let fileURL: URL
    let targetTerminalTabID: UUID

    init(fileURL: URL, targetTerminalTabID: UUID) {
        self.fileURL = fileURL
        self.targetTerminalTabID = targetTerminalTabID
    }
}

@MainActor
private final class GitChangesListTableView: NSTableView {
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
private final class GitChangesHeaderCellView: NSView, PhasmThemeRefreshable {
    private let checkbox = GitPanelCheckboxButton()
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
private final class GitChangesStashesHeaderCellView: NSView, PhasmThemeRefreshable {
    private let chevronView = NSImageView()
    private let label = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        chevronView.imageScaling = .scaleProportionallyDown
        chevronView.contentTintColor = PhasmColors.textTertiary
        chevronView.translatesAutoresizingMaskIntoConstraints = false

        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = PhasmColors.textSecondary
        label.lineBreakMode = .byTruncatingTail
        label.usesSingleLineMode = true
        label.translatesAutoresizingMaskIntoConstraints = false

        addSubview(chevronView)
        addSubview(label)

        NSLayoutConstraint.activate([
            chevronView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: PhasmSpacing.sm),
            chevronView.centerYAnchor.constraint(equalTo: centerYAnchor),
            chevronView.widthAnchor.constraint(equalToConstant: 10),
            chevronView.heightAnchor.constraint(equalToConstant: 10),

            label.leadingAnchor.constraint(equalTo: chevronView.trailingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -PhasmSpacing.sm),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(count: Int, isCollapsed: Bool) {
        let chevronLucide = isCollapsed ? "chevron-right" : "chevron-down"
        let chevronSymbol = isCollapsed ? "chevron.right" : "chevron.down"
        chevronView.image = PhasmIcons.lucide(chevronLucide, size: 10, fallbackSymbol: chevronSymbol)
        label.stringValue = "Stashes (\(count))"
        refreshTheme()
    }

    func refreshTheme() {
        chevronView.contentTintColor = PhasmColors.textTertiary
        label.textColor = PhasmColors.textSecondary
    }
}

@MainActor
private final class GitChangesLastTurnHeaderCellView: NSView, PhasmThemeRefreshable {
    private let chevronView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let statsLabel = NSTextField(labelWithString: "")
    private var additions: Int = 0
    private var deletions: Int = 0

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        chevronView.imageScaling = .scaleProportionallyDown
        chevronView.contentTintColor = PhasmColors.textTertiary
        chevronView.translatesAutoresizingMaskIntoConstraints = false

        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = PhasmColors.textSecondary
        label.lineBreakMode = .byTruncatingTail
        label.usesSingleLineMode = true
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false

        statsLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        statsLabel.lineBreakMode = .byClipping
        statsLabel.usesSingleLineMode = true
        statsLabel.setContentHuggingPriority(.required, for: .horizontal)
        statsLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        statsLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(chevronView)
        addSubview(label)
        addSubview(statsLabel)

        NSLayoutConstraint.activate([
            chevronView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: PhasmSpacing.sm),
            chevronView.centerYAnchor.constraint(equalTo: centerYAnchor),
            chevronView.widthAnchor.constraint(equalToConstant: 10),
            chevronView.heightAnchor.constraint(equalToConstant: 10),

            label.leadingAnchor.constraint(equalTo: chevronView.trailingAnchor, constant: 4),
            label.trailingAnchor.constraint(lessThanOrEqualTo: statsLabel.leadingAnchor, constant: -6),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),

            statsLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -PhasmSpacing.sm),
            statsLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String, additions: Int, deletions: Int, isCollapsed: Bool) {
        self.additions = additions
        self.deletions = deletions
        let chevronLucide = isCollapsed ? "chevron-right" : "chevron-down"
        let chevronSymbol = isCollapsed ? "chevron.right" : "chevron.down"
        chevronView.image = PhasmIcons.lucide(chevronLucide, size: 10, fallbackSymbol: chevronSymbol)
        label.stringValue = title
        refreshTheme()
    }

    func refreshTheme() {
        chevronView.contentTintColor = PhasmColors.textTertiary
        label.textColor = PhasmColors.textSecondary
        statsLabel.attributedStringValue = Self.makeStatsString(additions: additions, deletions: deletions)
    }

    fileprivate static func makeStatsString(additions: Int, deletions: Int) -> NSAttributedString {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        let result = NSMutableAttributedString()
        if additions > 0 {
            result.append(NSAttributedString(
                string: "+\(additions)",
                attributes: [.font: font, .foregroundColor: PhasmColors.gitAdded]
            ))
        }
        if deletions > 0 {
            if result.length > 0 {
                result.append(NSAttributedString(string: " ", attributes: [.font: font]))
            }
            result.append(NSAttributedString(
                string: "-\(deletions)",
                attributes: [.font: font, .foregroundColor: PhasmColors.gitDeleted]
            ))
        }
        return result
    }
}

@MainActor
private final class GitChangesLastTurnFileCellView: NSView, PhasmThemeRefreshable {
    private let badgeLabel = NSTextField(labelWithString: "")
    private let nameLabel = NSTextField(labelWithString: "")
    private let dirLabel = NSTextField(labelWithString: "")
    private let statsLabel = NSTextField(labelWithString: "")
    private var currentFile: GitTurnDiffFile?

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        badgeLabel.font = .monospacedSystemFont(ofSize: 10.5, weight: .semibold)
        badgeLabel.alignment = .center
        badgeLabel.setContentHuggingPriority(.required, for: .horizontal)
        badgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = .systemFont(ofSize: 12)
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.usesSingleLineMode = true
        nameLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        dirLabel.font = .systemFont(ofSize: 11)
        dirLabel.lineBreakMode = .byTruncatingHead
        dirLabel.usesSingleLineMode = true
        dirLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        dirLabel.translatesAutoresizingMaskIntoConstraints = false

        statsLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        statsLabel.lineBreakMode = .byClipping
        statsLabel.usesSingleLineMode = true
        statsLabel.setContentHuggingPriority(.required, for: .horizontal)
        statsLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        statsLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(badgeLabel)
        addSubview(nameLabel)
        addSubview(dirLabel)
        addSubview(statsLabel)

        NSLayoutConstraint.activate([
            badgeLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: PhasmSpacing.sm + 8),
            badgeLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            badgeLabel.widthAnchor.constraint(equalToConstant: 14),

            nameLabel.leadingAnchor.constraint(equalTo: badgeLabel.trailingAnchor, constant: 4),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            dirLabel.leadingAnchor.constraint(equalTo: nameLabel.trailingAnchor, constant: 5),
            dirLabel.trailingAnchor.constraint(lessThanOrEqualTo: statsLabel.leadingAnchor, constant: -6),
            dirLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            statsLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -PhasmSpacing.sm),
            statsLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(file: GitTurnDiffFile) {
        currentFile = file
        let url = URL(fileURLWithPath: file.path)
        nameLabel.stringValue = url.lastPathComponent
        let dir = url.deletingLastPathComponent().path
        let normalizedDir = (dir == "/" || dir == "." || dir.isEmpty) ? "" : dir.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        dirLabel.stringValue = normalizedDir
        dirLabel.isHidden = normalizedDir.isEmpty
        toolTip = file.previousPath.map { "\($0) → \(file.path)" } ?? file.path
        refreshTheme()
    }

    func refreshTheme() {
        guard let file = currentFile else { return }
        let style = GitStatusBadgeStyle.style(for: file.status)
        badgeLabel.stringValue = style.letter
        badgeLabel.textColor = style.color
        nameLabel.textColor = PhasmColors.textPrimary
        dirLabel.textColor = PhasmColors.textTertiary
        if file.isBinary {
            statsLabel.attributedStringValue = NSAttributedString(
                string: "bin",
                attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium),
                    .foregroundColor: PhasmColors.textTertiary,
                ]
            )
        } else {
            statsLabel.attributedStringValue = GitChangesLastTurnHeaderCellView.makeStatsString(
                additions: file.additions,
                deletions: file.deletions
            )
        }
    }
}

@MainActor
private final class GitChangesDirectoryCellView: NSView, PhasmThemeRefreshable {
    private let checkbox = GitPanelCheckboxButton()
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
private final class GitChangesEntryCellView: NSView, PhasmThemeRefreshable {
    private let checkbox = GitPanelCheckboxButton()
    private let statusLabel = NSTextField(labelWithString: "")
    private let pathLabel = NSTextField(labelWithString: "")
    private let historyButton = PhasmHoverButton(
        symbolName: "clock.arrow.circlepath",
        lucideName: "history",
        iconSize: 11,
        pointSize: 10.5,
        weight: .medium,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Git History for File"
    )

    private var leadingConstraint: NSLayoutConstraint?
    private var pathTrailingNormalConstraint: NSLayoutConstraint?
    private var pathTrailingHoverConstraint: NSLayoutConstraint?
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false
    private var isUntracked = false
    private var onShowHistory: (() -> Void)?

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        statusLabel.font = .monospacedSystemFont(ofSize: 11, weight: .semibold)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.setContentHuggingPriority(.required, for: .horizontal)

        pathLabel.font = .systemFont(ofSize: 12)
        pathLabel.textColor = PhasmColors.textPrimary
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.usesSingleLineMode = true
        pathLabel.translatesAutoresizingMaskIntoConstraints = false
        pathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        historyButton.target = self
        historyButton.action = #selector(historyTapped)
        historyButton.isHidden = true
        historyButton.setContentHuggingPriority(.required, for: .horizontal)
        historyButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        addSubview(checkbox)
        addSubview(statusLabel)
        addSubview(pathLabel)
        addSubview(historyButton)

        let leading = checkbox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10)
        let trailingNormal = pathLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12)
        let trailingHover = pathLabel.trailingAnchor.constraint(lessThanOrEqualTo: historyButton.leadingAnchor, constant: -4)
        leadingConstraint = leading
        pathTrailingNormalConstraint = trailingNormal
        pathTrailingHoverConstraint = trailingHover

        NSLayoutConstraint.activate([
            leading,
            checkbox.centerYAnchor.constraint(equalTo: centerYAnchor),
            checkbox.widthAnchor.constraint(equalToConstant: 18),
            checkbox.heightAnchor.constraint(equalToConstant: 18),

            statusLabel.leadingAnchor.constraint(equalTo: checkbox.trailingAnchor, constant: 4),
            statusLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            pathLabel.leadingAnchor.constraint(equalTo: statusLabel.trailingAnchor, constant: 5),
            trailingNormal,
            pathLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            historyButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            historyButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            historyButton.widthAnchor.constraint(equalToConstant: 20),
            historyButton.heightAnchor.constraint(equalToConstant: 20),
        ])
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
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area

        if let window {
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            setHovered(bounds.contains(point))
        } else {
            setHovered(false)
        }
    }

    override func mouseEntered(with event: NSEvent) {
        setHovered(true)
    }

    override func mouseExited(with event: NSEvent) {
        setHovered(false)
    }

    func configure(
        entry: GitUnifiedChangeEntry,
        displayName: String,
        depth: Int,
        onToggleCheck: @escaping () -> Void,
        onShowHistory: @escaping () -> Void
    ) {
        self.onShowHistory = onShowHistory
        self.isUntracked = entry.isUntracked

        leadingConstraint?.constant = 10 + CGFloat(depth) * 12
        checkbox.checkState = entry.checkState
        checkbox.onToggle = onToggleCheck
        checkbox.toolTip = entry.checkState == .checked ? "Unstage file" : "Stage file"
        checkbox.setAccessibilityLabel(entry.checkState == .checked ? "Unstage \(displayName)" : "Stage \(displayName)")

        let (letter, color) = GitStatusBadgeStyle.badge(for: entry.primaryStatus)
        statusLabel.stringValue = letter
        statusLabel.textColor = color
        pathLabel.stringValue = displayName
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.textColor = PhasmColors.textPrimary
        toolTip = entry.checkState == .mixed ? "\(entry.path) (partially staged)" : entry.path

        historyButton.isEnabled = !entry.isUntracked
        historyButton.alphaValue = entry.isUntracked ? 0.35 : 1.0
        historyButton.toolTip = entry.isUntracked
            ? "No Git history for untracked file"
            : "Git History for File"
        historyButton.setAccessibilityLabel("Git History for \(displayName)")
        updateHistoryButtonVisibility()

        checkbox.refreshTheme()
        historyButton.refreshTheme()
    }

    func refreshTheme() {
        checkbox.refreshTheme()
        pathLabel.textColor = PhasmColors.textPrimary
        historyButton.refreshTheme()
    }

    private func setHovered(_ hovered: Bool) {
        guard isHovered != hovered else { return }
        isHovered = hovered
        updateHistoryButtonVisibility()
    }

    private func updateHistoryButtonVisibility() {
        historyButton.isHidden = !isHovered
        pathTrailingNormalConstraint?.isActive = !isHovered
        pathTrailingHoverConstraint?.isActive = isHovered
    }

    @objc private func historyTapped() {
        guard !isUntracked else { return }
        onShowHistory?()
    }
}

@MainActor
private final class GitChangesClassicEntryCellView: NSView, PhasmThemeRefreshable {
    private let statusLabel = NSTextField(labelWithString: "")
    private let pathLabel = NSTextField(labelWithString: "")
    private let historyButton = PhasmHoverButton(
        symbolName: "clock.arrow.circlepath",
        lucideName: "history",
        iconSize: 11,
        pointSize: 10.5,
        weight: .medium,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Git History for File"
    )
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
    private var pathTrailingNormalConstraint: NSLayoutConstraint?
    private var pathTrailingHoverConstraint: NSLayoutConstraint?
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false
    private var isUntracked = false
    private var onToggleStage: (() -> Void)?
    private var onShowHistory: (() -> Void)?

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        statusLabel.font = .monospacedSystemFont(ofSize: 11, weight: .semibold)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.setContentHuggingPriority(.required, for: .horizontal)

        pathLabel.font = .systemFont(ofSize: 12)
        pathLabel.textColor = PhasmColors.textPrimary
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.usesSingleLineMode = true
        pathLabel.translatesAutoresizingMaskIntoConstraints = false
        pathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        historyButton.target = self
        historyButton.action = #selector(historyTapped)
        historyButton.isHidden = true
        historyButton.setContentHuggingPriority(.required, for: .horizontal)
        historyButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        actionButton.target = self
        actionButton.action = #selector(actionTapped)
        actionButton.setContentHuggingPriority(.required, for: .horizontal)
        actionButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        addSubview(statusLabel)
        addSubview(pathLabel)
        addSubview(historyButton)
        addSubview(actionButton)

        let leading = statusLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14)
        let trailingNormal = pathLabel.trailingAnchor.constraint(lessThanOrEqualTo: actionButton.leadingAnchor, constant: -6)
        let trailingHover = pathLabel.trailingAnchor.constraint(lessThanOrEqualTo: historyButton.leadingAnchor, constant: -4)
        leadingConstraint = leading
        pathTrailingNormalConstraint = trailingNormal
        pathTrailingHoverConstraint = trailingHover

        NSLayoutConstraint.activate([
            leading,
            statusLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            pathLabel.leadingAnchor.constraint(equalTo: statusLabel.trailingAnchor, constant: 6),
            trailingNormal,
            pathLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            historyButton.trailingAnchor.constraint(equalTo: actionButton.leadingAnchor, constant: -2),
            historyButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            historyButton.widthAnchor.constraint(equalToConstant: 20),
            historyButton.heightAnchor.constraint(equalToConstant: 20),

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

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area

        if let window {
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            setHovered(bounds.contains(point))
        } else {
            setHovered(false)
        }
    }

    override func mouseEntered(with event: NSEvent) {
        setHovered(true)
    }

    override func mouseExited(with event: NSEvent) {
        setHovered(false)
    }

    func configure(
        entry: GitStatusEntry,
        staged: Bool,
        displayName: String,
        depth: Int,
        onToggleStage: @escaping () -> Void,
        onShowHistory: @escaping () -> Void
    ) {
        self.onToggleStage = onToggleStage
        self.onShowHistory = onShowHistory
        self.isUntracked = entry.isUntracked

        leadingConstraint?.constant = 14 + CGFloat(depth) * 12
        let kind = staged ? entry.stagedStatus : entry.unstagedStatus
        let (letter, color) = GitStatusBadgeStyle.badge(for: kind)
        statusLabel.stringValue = letter
        statusLabel.textColor = color
        pathLabel.stringValue = displayName
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.textColor = PhasmColors.textPrimary
        toolTip = entry.path

        historyButton.isEnabled = !entry.isUntracked
        historyButton.alphaValue = entry.isUntracked ? 0.35 : 1.0
        historyButton.toolTip = entry.isUntracked
            ? "No Git history for untracked file"
            : "Git History for File"
        historyButton.setAccessibilityLabel("Git History for \(displayName)")
        updateHistoryButtonVisibility()

        if staged {
            actionButton.image = PhasmIcons.lucide("minus", size: 11, fallbackSymbol: "minus")
            actionButton.toolTip = "Unstage file"
            actionButton.setAccessibilityLabel("Unstage \(displayName)")
        } else {
            actionButton.image = PhasmIcons.lucide("plus", size: 11, fallbackSymbol: "plus")
            actionButton.toolTip = "Stage file"
            actionButton.setAccessibilityLabel("Stage \(displayName)")
        }
        historyButton.refreshTheme()
        actionButton.refreshTheme()
    }

    func refreshTheme() {
        pathLabel.textColor = PhasmColors.textPrimary
        historyButton.refreshTheme()
        actionButton.refreshTheme()
    }

    private func setHovered(_ hovered: Bool) {
        guard isHovered != hovered else { return }
        isHovered = hovered
        updateHistoryButtonVisibility()
    }

    private func updateHistoryButtonVisibility() {
        historyButton.isHidden = !isHovered
        pathTrailingNormalConstraint?.isActive = !isHovered
        pathTrailingHoverConstraint?.isActive = isHovered
    }

    @objc private func actionTapped() {
        onToggleStage?()
    }

    @objc private func historyTapped() {
        guard !isUntracked else { return }
        onShowHistory?()
    }
}

@MainActor
private final class GitChangesStashCellView: NSView, PhasmThemeRefreshable {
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
        popButton.refreshTheme()
    }

    func refreshTheme() {
        messageLabel.textColor = PhasmColors.textPrimary
        refLabel.textColor = PhasmColors.textTertiary
        popButton.refreshTheme()
    }

    @objc private func popTapped() {
        onPop?()
    }
}

@MainActor
private final class CommitMessageTextView: NSTextView {
    var onSubmitShortcut: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if mods == .command && (event.keyCode == 36 || event.keyCode == 76) {
            onSubmitShortcut?()
            return
        }
        super.keyDown(with: event)
    }

    override func insertTab(_ sender: Any?) {
        window?.selectNextKeyView(self)
    }

    override func insertBacktab(_ sender: Any?) {
        window?.selectPreviousKeyView(self)
    }
}
