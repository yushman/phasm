import AppKit
import PhasmCore

@MainActor
final class GitHistoryView: NSView, PhasmThemeRefreshable {
    var callbacks: GitPanelCallbacks?

    private let searchBar = SidebarSearchBarView(placeholder: "Search: message, author, hash")
    private let scopeBar = NSView()
    private let scopeStack = NSStackView()
    private let branchChip = HistoryScopeChipView(
        iconName: "git-branch",
        fallbackSymbol: "arrow.triangle.branch",
        title: "HEAD",
        isAccented: false,
        showsClearButton: false
    )
    private let allFilesChip = HistoryScopeChipView(
        iconName: "file-text",
        fallbackSymbol: "doc.text",
        title: "All files",
        isAccented: false,
        showsClearButton: false
    )
    private let activeFileChip = HistoryScopeChipView(
        iconName: "file-text",
        fallbackSymbol: "doc.text",
        title: "",
        isAccented: true,
        showsClearButton: true
    )
    private let allCommitsButton = NSButton()

    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private let contextMenu = NSMenu()
    private let emptyLabel = NSTextField(wrappingLabelWithString: "")

    private var state = GitHistoryViewState()
    private var branchName: String?
    private var workspaceRootURL: URL?
    private var filterQuery: String = ""
    private var rows: [HistoryRow] = []
    private var isReloadingTable = false
    private var lastLayoutWidth: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        setupUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        let currentWidth = bounds.width
        if abs(currentWidth - lastLayoutWidth) > 1 {
            lastLayoutWidth = currentWidth
            recalculateDetailRowHeights()
        }
    }

    func update(state: GitHistoryViewState, branchName: String?, workspaceRootURL: URL?) {
        let stateChanged = self.state != state
        let branchChanged = self.branchName != branchName
        self.state = state
        self.branchName = branchName
        self.workspaceRootURL = workspaceRootURL

        if branchChanged || stateChanged {
            updateScopeChips()
        }
        if stateChanged {
            rebuildRowsAndReload()
        }
    }

    func focusSearch() {
        searchBar.focus()
    }

    func clearSearch() {
        searchBar.clear(notify: true)
    }

    @discardableResult
    func revealCommit(hash: String) -> Bool {
        if let rowIndex = commitRowIndex(for: hash) {
            selectAndScrollToRow(rowIndex)
            return true
        }
        if !filterQuery.isEmpty {
            searchBar.clear(notify: false)
            filterQuery = ""
            rebuildRowsAndReload()
            if let rowIndex = commitRowIndex(for: hash) {
                selectAndScrollToRow(rowIndex)
                return true
            }
        }
        return false
    }

    func refreshTheme() {
        searchBar.refreshTheme()
        branchChip.refreshTheme()
        allFilesChip.refreshTheme()
        activeFileChip.refreshTheme()
        applyAllCommitsButtonTheme()
        emptyLabel.textColor = PhasmColors.textTertiary
        refreshPhasmThemeHierarchy(in: tableView)
    }

    // MARK: - Setup

    private func setupUI() {
        searchBar.onQueryChanged = { [weak self] query in
            guard let self else { return }
            self.filterQuery = query
            self.rebuildRowsAndReload()
        }
        searchBar.onCancel = { [weak self] in
            self?.window?.makeFirstResponder(self?.tableView)
        }

        scopeBar.translatesAutoresizingMaskIntoConstraints = false

        scopeStack.orientation = .horizontal
        scopeStack.alignment = .centerY
        scopeStack.spacing = 6
        scopeStack.detachesHiddenViews = true
        scopeStack.translatesAutoresizingMaskIntoConstraints = false

        branchChip.onClick = { [weak self] in
            self?.callbacks?.onFocusGitSection?()
            self?.callbacks?.onSelectTab?(.branches)
        }
        branchChip.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        allFilesChip.setContentHuggingPriority(.required, for: .horizontal)
        allFilesChip.setContentCompressionResistancePriority(.required, for: .horizontal)

        activeFileChip.onClear = { [weak self] in
            self?.callbacks?.onFocusGitSection?()
            self?.callbacks?.onClearHistoryFileFilter?()
        }
        activeFileChip.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        activeFileChip.isHidden = true

        allCommitsButton.title = "All commits"
        allCommitsButton.isBordered = false
        allCommitsButton.focusRingType = .none
        allCommitsButton.target = self
        allCommitsButton.action = #selector(allCommitsTapped)
        allCommitsButton.translatesAutoresizingMaskIntoConstraints = false
        allCommitsButton.setContentHuggingPriority(.required, for: .horizontal)
        allCommitsButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        allCommitsButton.isHidden = true
        applyAllCommitsButtonTheme()

        scopeStack.addArrangedSubview(branchChip)
        scopeStack.addArrangedSubview(allFilesChip)
        scopeStack.addArrangedSubview(activeFileChip)
        scopeStack.addArrangedSubview(allCommitsButton)
        scopeBar.addSubview(scopeStack)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("GitHistoryTabColumn"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = 44
        tableView.backgroundColor = .clear
        tableView.intercellSpacing = NSSize(width: 0, height: 1)
        tableView.style = .plain
        tableView.selectionHighlightStyle = .regular
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(tableViewClicked)

        contextMenu.autoenablesItems = false
        contextMenu.delegate = self
        tableView.menu = contextMenu

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        emptyLabel.font = .systemFont(ofSize: 11.5)
        emptyLabel.textColor = PhasmColors.textTertiary
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        addSubview(searchBar)
        addSubview(scopeBar)
        addSubview(scrollView)
        addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            searchBar.topAnchor.constraint(equalTo: topAnchor, constant: SidebarSearchBarView.topInset),
            searchBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SidebarSearchBarView.horizontalInset),
            searchBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -SidebarSearchBarView.horizontalInset),
            searchBar.heightAnchor.constraint(equalToConstant: SidebarSearchBarView.defaultHeight),

            scopeBar.topAnchor.constraint(equalTo: searchBar.bottomAnchor, constant: SidebarSearchBarView.bottomSpacing),
            scopeBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SidebarSearchBarView.horizontalInset),
            scopeBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -SidebarSearchBarView.horizontalInset),
            scopeBar.heightAnchor.constraint(equalToConstant: 22),

            scopeStack.topAnchor.constraint(equalTo: scopeBar.topAnchor),
            scopeStack.bottomAnchor.constraint(equalTo: scopeBar.bottomAnchor),
            scopeStack.leadingAnchor.constraint(equalTo: scopeBar.leadingAnchor),
            scopeStack.trailingAnchor.constraint(lessThanOrEqualTo: scopeBar.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: scopeBar.bottomAnchor, constant: SidebarSearchBarView.bottomSpacing),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: PhasmSpacing.m),
            emptyLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -PhasmSpacing.m),
        ])

        updateScopeChips()
        rebuildRowsAndReload()
    }

    // MARK: - State & Rows

    private func updateScopeChips() {
        let summary = GitPanelFormatting.branchPillSummary(branch: branchName, maxLength: 20)
        branchChip.configure(title: summary.displayName, toolTip: "Branch: \(summary.fullName)")

        if let filePath = state.fileFilterPath, !filePath.isEmpty {
            let fileName = (filePath as NSString).lastPathComponent
            activeFileChip.configure(
                title: fileName.isEmpty ? filePath : fileName,
                toolTip: filePath
            )
            branchChip.isHidden = true
            allFilesChip.isHidden = true
            activeFileChip.isHidden = false
            allCommitsButton.isHidden = false
        } else {
            branchChip.isHidden = false
            allFilesChip.isHidden = false
            activeFileChip.isHidden = true
            allCommitsButton.isHidden = true
        }
    }

    private func rebuildRowsAndReload() {
        let builtRows = buildRows()
        let rowsChanged = rows != builtRows
        rows = builtRows

        if rowsChanged {
            isReloadingTable = true
            tableView.reloadData()
            isReloadingTable = false
        }

        updateEmptyState()
    }

    private func buildRows() -> [HistoryRow] {
        let filtered = GitHistoryGrouping.filterCommits(
            state.commits,
            query: filterQuery,
            filesByCommit: state.commitFilesByHash
        )
        let groups = GitHistoryGrouping.groupCommitsByDate(filtered)

        var result: [HistoryRow] = []
        for group in groups {
            result.append(.dateHeader(group.title))
            for commit in group.commits {
                let isExpanded = state.expandedCommitHash == commit.hash
                result.append(.commit(commit, isExpanded: isExpanded))
                if isExpanded {
                    result.append(.commitDetails(commit))
                    if let files = state.commitFilesByHash[commit.hash] {
                        if files.isEmpty {
                            result.append(.commitFilesEmpty(commit.hash))
                        } else {
                            for file in files {
                                result.append(.commitFile(commit, file))
                            }
                        }
                    } else if state.loadingCommitFilesHash == commit.hash {
                        result.append(.commitFilesLoading(commit.hash))
                    }
                    result.append(.commitActions(commit))
                }
            }
        }

        if state.hasMore {
            result.append(.loadMore(isLoading: state.isLoading))
        }

        return result
    }

    private func updateEmptyState() {
        if let error = state.errorMessage, !error.isEmpty {
            emptyLabel.stringValue = error
            emptyLabel.isHidden = false
            scrollView.isHidden = true
            return
        }

        if rows.isEmpty {
            if state.isLoading {
                emptyLabel.stringValue = "Loading commits…"
            } else if !filterQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                emptyLabel.stringValue = "No matching commits"
            } else if state.fileFilterPath != nil {
                emptyLabel.stringValue = "No commits for this file"
            } else {
                emptyLabel.stringValue = "No commits yet"
            }
            emptyLabel.isHidden = false
            scrollView.isHidden = true
        } else {
            emptyLabel.isHidden = true
            scrollView.isHidden = false
        }
    }

    private func recalculateDetailRowHeights() {
        var indices = IndexSet()
        for (index, row) in rows.enumerated() {
            if case .commitDetails = row {
                indices.insert(index)
            }
        }
        guard !indices.isEmpty else { return }
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0
        tableView.noteHeightOfRows(withIndexesChanged: indices)
        NSAnimationContext.endGrouping()
    }

    private func commitRowIndex(for hash: String) -> Int? {
        rows.firstIndex { row in
            if case .commit(let commit, _) = row {
                return commit.hash == hash
            }
            return false
        }
    }

    private func selectAndScrollToRow(_ row: Int) {
        guard rows.indices.contains(row) else { return }
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        tableView.scrollRowToVisible(row)
    }

    private func applyAllCommitsButtonTheme() {
        allCommitsButton.attributedTitle = NSAttributedString(
            string: "All commits",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                .foregroundColor: PhasmColors.accentBlue,
            ]
        )
    }

    private func filterHistoryToFile(_ relativePath: String) {
        callbacks?.onFocusGitSection?()
        if let onFilter = callbacks?.onFilterHistoryToFile {
            onFilter(relativePath)
        } else if let rootURL = workspaceRootURL {
            let fileURL = rootURL.appendingPathComponent(relativePath).standardizedFileURL
            callbacks?.onShowFileHistory?(fileURL)
        }
    }

    private func copyToPasteboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    // MARK: - Actions

    @objc private func allCommitsTapped() {
        callbacks?.onFocusGitSection?()
        callbacks?.onClearHistoryFileFilter?()
    }

    @objc private func tableViewClicked() {
        guard !isReloadingTable else { return }
        let row = tableView.clickedRow
        guard rows.indices.contains(row) else { return }
        callbacks?.onFocusGitSection?()

        switch rows[row] {
        case .dateHeader, .commitDetails, .commitFilesLoading, .commitFilesEmpty, .commitActions:
            break
        case .commit(let commit, _):
            callbacks?.onToggleExpandCommit?(commit)
        case .commitFile(let commit, let file):
            callbacks?.onOpenCommitFileDiff?(commit, file)
        case .loadMore(let isLoading):
            if !isLoading {
                callbacks?.onLoadMoreHistory?()
            }
        }
    }

    @objc private func contextCheckoutCommitTapped(_ sender: NSMenuItem) {
        guard let commit = sender.representedObject as? GitCommitSummary else { return }
        callbacks?.onCheckoutCommit?(commit)
    }

    @objc private func contextCherryPickCommitTapped(_ sender: NSMenuItem) {
        guard let commit = sender.representedObject as? GitCommitSummary else { return }
        callbacks?.onCherryPickCommit?(commit)
    }

    @objc private func contextRevertCommitTapped(_ sender: NSMenuItem) {
        guard let commit = sender.representedObject as? GitCommitSummary else { return }
        callbacks?.onRevertCommit?(commit)
    }

    @objc private func contextSendCommitToAgentTapped(_ sender: NSMenuItem) {
        guard let commit = sender.representedObject as? GitCommitSummary else { return }
        callbacks?.onSendCommitToAgent?(commit)
    }

    @objc private func contextCopyHashTapped(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        copyToPasteboard(text)
    }

    @objc private func contextOpenCommitFileDiffTapped(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? HistoryCommitFilePayload else { return }
        callbacks?.onOpenCommitFileDiff?(payload.commit, payload.file)
    }

    @objc private func contextOpenFileTapped(_ sender: NSMenuItem) {
        guard let fileURL = sender.representedObject as? URL else { return }
        callbacks?.onOpenFile?(fileURL)
    }

    @objc private func contextFilterToFileTapped(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        filterHistoryToFile(path)
    }
}

// MARK: - NSTableViewDataSource & NSTableViewDelegate

extension GitHistoryView: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        rows.count
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        HistoryTableRowView()
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard rows.indices.contains(row) else { return 24 }
        switch rows[row] {
        case .dateHeader:
            return 24
        case .commit:
            return 44
        case .commitDetails(let commit):
            let width = max(160, tableView.bounds.width)
            return HistoryCommitDetailsCellView.requiredHeight(for: commit, width: width)
        case .commitFilesLoading, .commitFilesEmpty, .commitFile:
            return 24
        case .commitActions:
            return 32
        case .loadMore:
            return 30
        }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        guard rows.indices.contains(row) else { return false }
        switch rows[row] {
        case .dateHeader, .commitDetails, .commitFilesLoading, .commitFilesEmpty, .commitActions:
            return false
        case .commit, .commitFile, .loadMore:
            return true
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row) else { return nil }

        switch rows[row] {
        case .dateHeader(let title):
            let id = NSUserInterfaceItemIdentifier("HistoryDateHeaderCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? GitPanelSectionHeaderCellView)
                ?? GitPanelSectionHeaderCellView(identifier: id)
            cell.configure(title: title)
            return cell

        case .commit(let commit, let isExpanded):
            let id = NSUserInterfaceItemIdentifier("HistoryCommitCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? HistoryCommitCellView)
                ?? HistoryCommitCellView(identifier: id)
            cell.configure(commit: commit, isExpanded: isExpanded)
            return cell

        case .commitDetails(let commit):
            let id = NSUserInterfaceItemIdentifier("HistoryCommitDetailsCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? HistoryCommitDetailsCellView)
                ?? HistoryCommitDetailsCellView(identifier: id)
            cell.configure(commit: commit) { [weak self] hash in
                self?.copyToPasteboard(hash)
            }
            return cell

        case .commitFilesLoading:
            let id = NSUserInterfaceItemIdentifier("HistoryStatusMessageCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? HistoryStatusMessageCellView)
                ?? HistoryStatusMessageCellView(identifier: id)
            cell.configure(text: "Loading changed files…")
            return cell

        case .commitFilesEmpty:
            let id = NSUserInterfaceItemIdentifier("HistoryStatusMessageCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? HistoryStatusMessageCellView)
                ?? HistoryStatusMessageCellView(identifier: id)
            cell.configure(text: "No changed files")
            return cell

        case .commitFile(_, let file):
            let id = NSUserInterfaceItemIdentifier("HistoryCommitFileCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? HistoryCommitFileCellView)
                ?? HistoryCommitFileCellView(identifier: id)
            cell.configure(file: file) { [weak self] in
                self?.filterHistoryToFile(file.path)
            }
            return cell

        case .commitActions(let commit):
            let id = NSUserInterfaceItemIdentifier("HistoryCommitActionsCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? HistoryCommitActionsCellView)
                ?? HistoryCommitActionsCellView(identifier: id)
            cell.configure(
                onCheckout: { [weak self] in
                    self?.callbacks?.onFocusGitSection?()
                    self?.callbacks?.onCheckoutCommit?(commit)
                },
                onCherryPick: { [weak self] in
                    self?.callbacks?.onFocusGitSection?()
                    self?.callbacks?.onCherryPickCommit?(commit)
                },
                onRevert: { [weak self] in
                    self?.callbacks?.onFocusGitSection?()
                    self?.callbacks?.onRevertCommit?(commit)
                }
            )
            return cell

        case .loadMore(let isLoading):
            let id = NSUserInterfaceItemIdentifier("HistoryLoadMoreCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? HistoryLoadMoreCellView)
                ?? HistoryLoadMoreCellView(identifier: id)
            cell.configure(isLoading: isLoading)
            return cell
        }
    }
}

// MARK: - NSMenuDelegate

extension GitHistoryView: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === contextMenu else { return }
        menu.removeAllItems()

        let row = tableView.clickedRow
        guard rows.indices.contains(row) else { return }

        switch rows[row] {
        case .dateHeader, .commitFilesLoading, .commitFilesEmpty, .loadMore:
            return

        case .commit(let commit, _), .commitDetails(let commit), .commitActions(let commit):
            let checkoutItem = NSMenuItem(
                title: "Checkout",
                action: #selector(contextCheckoutCommitTapped(_:)),
                keyEquivalent: ""
            )
            checkoutItem.target = self
            checkoutItem.representedObject = commit
            menu.addItem(checkoutItem)

            let cherryPickItem = NSMenuItem(
                title: "Cherry-pick",
                action: #selector(contextCherryPickCommitTapped(_:)),
                keyEquivalent: ""
            )
            cherryPickItem.target = self
            cherryPickItem.representedObject = commit
            menu.addItem(cherryPickItem)

            let revertItem = NSMenuItem(
                title: "Revert",
                action: #selector(contextRevertCommitTapped(_:)),
                keyEquivalent: ""
            )
            revertItem.target = self
            revertItem.representedObject = commit
            menu.addItem(revertItem)

            menu.addItem(.separator())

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
                action: #selector(contextCopyHashTapped(_:)),
                keyEquivalent: ""
            )
            copyShortItem.target = self
            copyShortItem.representedObject = commit.shortHash
            menu.addItem(copyShortItem)

            let copyFullItem = NSMenuItem(
                title: "Copy Full SHA",
                action: #selector(contextCopyHashTapped(_:)),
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
            openDiffItem.representedObject = HistoryCommitFilePayload(commit: commit, file: file)
            menu.addItem(openDiffItem)

            if let rootURL = workspaceRootURL {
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
            }

            let filterItem = NSMenuItem(
                title: "Filter History to File",
                action: #selector(contextFilterToFileTapped(_:)),
                keyEquivalent: ""
            )
            filterItem.target = self
            filterItem.representedObject = file.path
            menu.addItem(filterItem)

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
}

// MARK: - Private Models

private enum HistoryRow: Equatable {
    case dateHeader(String)
    case commit(GitCommitSummary, isExpanded: Bool)
    case commitDetails(GitCommitSummary)
    case commitFilesLoading(String)
    case commitFilesEmpty(String)
    case commitFile(GitCommitSummary, GitCommitFileChange)
    case commitActions(GitCommitSummary)
    case loadMore(isLoading: Bool)
}

private final class HistoryCommitFilePayload: NSObject {
    let commit: GitCommitSummary
    let file: GitCommitFileChange

    init(commit: GitCommitSummary, file: GitCommitFileChange) {
        self.commit = commit
        self.file = file
    }
}

// MARK: - Private Views & Cells

@MainActor
private final class HistoryTableRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        let rect = bounds.insetBy(dx: 6, dy: 0)
        let path = NSBezierPath(roundedRect: rect, xRadius: PhasmRadius.xs, yRadius: PhasmRadius.xs)
        PhasmColors.selectedRow.setFill()
        path.fill()
    }
}

@MainActor
private final class HistoryScopeChipView: NSView, PhasmThemeRefreshable {
    var onClick: (() -> Void)?
    var onClear: (() -> Void)?

    private let isAccented: Bool
    private let showsClearButton: Bool
    private let stackView = NSStackView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let clearButton = PhasmHoverButton(
        symbolName: "xmark",
        lucideName: "x",
        iconSize: 9,
        pointSize: 9,
        weight: .medium,
        cornerRadius: 3,
        toolTip: "Clear File Filter"
    )
    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?

    init(
        iconName: String,
        fallbackSymbol: String,
        title: String,
        isAccented: Bool,
        showsClearButton: Bool
    ) {
        self.isAccented = isAccented
        self.showsClearButton = showsClearButton
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.xs
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false

        iconView.image = PhasmIcons.lucide(iconName, size: 10, fallbackSymbol: fallbackSymbol)
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.setContentHuggingPriority(.required, for: .horizontal)
        iconView.setContentCompressionResistancePriority(.required, for: .horizontal)

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 10.5, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.usesSingleLineMode = true
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        clearButton.target = self
        clearButton.action = #selector(clearTapped)
        clearButton.isHidden = !showsClearButton
        clearButton.setContentHuggingPriority(.required, for: .horizontal)
        clearButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        stackView.orientation = .horizontal
        stackView.alignment = .centerY
        stackView.spacing = 4
        stackView.detachesHiddenViews = true
        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.addArrangedSubview(iconView)
        stackView.addArrangedSubview(titleLabel)
        stackView.addArrangedSubview(clearButton)
        addSubview(stackView)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 20),
            iconView.widthAnchor.constraint(equalToConstant: 10),
            iconView.heightAnchor.constraint(equalToConstant: 10),
            clearButton.widthAnchor.constraint(equalToConstant: 14),
            clearButton.heightAnchor.constraint(equalToConstant: 14),

            stackView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            stackView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: showsClearButton ? -3 : -6),
            stackView.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String, toolTip: String?) {
        titleLabel.stringValue = title
        self.toolTip = toolTip
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard onClick != nil else { return }
        isHovered = true
        applyAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        guard isHovered else { return }
        isHovered = false
        applyAppearance()
    }

    override func mouseDown(with event: NSEvent) {
        guard let onClick else {
            super.mouseDown(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        if !clearButton.isHidden, clearButton.frame.contains(convert(point, to: stackView)) {
            super.mouseDown(with: event)
            return
        }
        onClick()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func applyAppearance() {
        if isAccented {
            layer?.backgroundColor = PhasmColors.accentBlue.withAlphaComponent(0.14).resolvedCGColor(in: self)
            layer?.borderColor = PhasmColors.accentBlue.withAlphaComponent(0.32).resolvedCGColor(in: self)
            iconView.contentTintColor = PhasmColors.accentBlue
            titleLabel.textColor = PhasmColors.accentBlue
            clearButton.normalTintColor = PhasmColors.accentBlue
        } else {
            let bg = isHovered ? PhasmColors.pillHover : PhasmColors.rowHover
            layer?.backgroundColor = bg.resolvedCGColor(in: self)
            layer?.borderColor = PhasmColors.hairline.resolvedCGColor(in: self)
            iconView.contentTintColor = PhasmColors.textTertiary
            titleLabel.textColor = PhasmColors.textSecondary
            clearButton.normalTintColor = PhasmColors.textTertiary
        }
        clearButton.refreshTheme()
    }

    @objc private func clearTapped() {
        onClear?()
    }
}

@MainActor
private final class HistoryCommitCellView: NSView, PhasmThemeRefreshable {
    private let chevronView = NSImageView()
    private let subjectLabel = NSTextField(labelWithString: "")
    private let badgeStack = NSStackView()
    private let shaLabel = NSTextField(labelWithString: "")
    private let metaLabel = NSTextField(labelWithString: "")

    private var currentBadges: [GitCommitBadge] = []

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

        badgeStack.orientation = .horizontal
        badgeStack.alignment = .centerY
        badgeStack.spacing = 4
        badgeStack.translatesAutoresizingMaskIntoConstraints = false
        badgeStack.setContentHuggingPriority(.required, for: .horizontal)
        badgeStack.setContentCompressionResistancePriority(.required, for: .horizontal)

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
        addSubview(badgeStack)
        addSubview(shaLabel)
        addSubview(metaLabel)

        NSLayoutConstraint.activate([
            chevronView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            chevronView.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            chevronView.widthAnchor.constraint(equalToConstant: 11),
            chevronView.heightAnchor.constraint(equalToConstant: 11),

            subjectLabel.leadingAnchor.constraint(equalTo: chevronView.trailingAnchor, constant: 4),
            subjectLabel.topAnchor.constraint(equalTo: topAnchor, constant: 5),
            subjectLabel.trailingAnchor.constraint(lessThanOrEqualTo: badgeStack.leadingAnchor, constant: -6),

            badgeStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            badgeStack.centerYAnchor.constraint(equalTo: subjectLabel.centerYAnchor),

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
        chevronView.contentTintColor = isExpanded ? PhasmColors.textSecondary : PhasmColors.textTertiary

        subjectLabel.stringValue = commit.subject.isEmpty ? "(no subject)" : commit.subject
        subjectLabel.textColor = PhasmColors.textPrimary

        let badges = GitHistoryGrouping.commitBadges(for: commit)
        if badges != currentBadges {
            currentBadges = badges
            rebuildBadges(badges)
        } else {
            refreshBadgeThemes()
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
        refreshBadgeThemes()
    }

    private func rebuildBadges(_ badges: [GitCommitBadge]) {
        for view in badgeStack.arrangedSubviews {
            badgeStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for badge in badges {
            let pill = HistoryBadgePillView(badge: badge)
            badgeStack.addArrangedSubview(pill)
        }
        badgeStack.isHidden = badges.isEmpty
    }

    private func refreshBadgeThemes() {
        for view in badgeStack.arrangedSubviews {
            (view as? PhasmThemeRefreshable)?.refreshTheme()
        }
    }
}

@MainActor
private final class HistoryBadgePillView: NSView, PhasmThemeRefreshable {
    private let badge: GitCommitBadge
    private let label = NSTextField(labelWithString: "")

    init(badge: GitCommitBadge) {
        self.badge = badge
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 3
        translatesAutoresizingMaskIntoConstraints = false

        label.stringValue = badge.label
        label.font = .systemFont(ofSize: 9.5, weight: .semibold)
        label.lineBreakMode = .byClipping
        label.usesSingleLineMode = true
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        addSubview(label)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 15),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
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
        switch badge.kind {
        case .head:
            label.textColor = PhasmColors.accentBlue
            layer?.backgroundColor = PhasmColors.accentBlue.withAlphaComponent(0.16).resolvedCGColor(in: self)
        case .merge:
            label.textColor = PhasmColors.textSecondary
            layer?.backgroundColor = PhasmColors.pillFill.resolvedCGColor(in: self)
        case .tag:
            label.textColor = PhasmColors.gitModified
            layer?.backgroundColor = PhasmColors.gitModified.withAlphaComponent(0.16).resolvedCGColor(in: self)
        case .branch:
            label.textColor = PhasmColors.accentBlue
            layer?.backgroundColor = PhasmColors.accentBlue.withAlphaComponent(0.14).resolvedCGColor(in: self)
        }
    }
}

@MainActor
private final class HistoryCommitDetailsCellView: NSView, PhasmThemeRefreshable {
    private static let leadingIndent: CGFloat = 24
    private static let trailingInset: CGFloat = 12
    private static let headerHeight: CGFloat = 20
    private static let topPadding: CGFloat = 6
    private static let middleGap: CGFloat = 4
    private static let bottomPadding: CGFloat = 6
    private static let messageFont = NSFont.systemFont(ofSize: 11.5)

    private let accentBar = NSView()
    private let hashLabel = NSTextField(labelWithString: "")
    private let copyButton = HistoryCompactPillButton(title: "Copy", iconName: "copy", fallbackSymbol: "doc.on.doc")
    private let messageLabel = NSTextField(wrappingLabelWithString: "")

    private var currentHash: String = ""
    private var onCopyHash: ((String) -> Void)?
    private var copyFeedbackTask: Task<Void, Never>?

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        accentBar.wantsLayer = true
        accentBar.translatesAutoresizingMaskIntoConstraints = false

        hashLabel.font = .monospacedSystemFont(ofSize: 10.5, weight: .medium)
        hashLabel.textColor = PhasmColors.textSecondary
        hashLabel.lineBreakMode = .byTruncatingTail
        hashLabel.usesSingleLineMode = true
        hashLabel.translatesAutoresizingMaskIntoConstraints = false
        hashLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        copyButton.onClick = { [weak self] in
            self?.handleCopyTapped()
        }

        messageLabel.font = Self.messageFont
        messageLabel.textColor = PhasmColors.textPrimary
        messageLabel.isSelectable = true
        messageLabel.lineBreakMode = .byWordWrapping
        messageLabel.maximumNumberOfLines = 0
        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        messageLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        addSubview(accentBar)
        addSubview(hashLabel)
        addSubview(copyButton)
        addSubview(messageLabel)

        NSLayoutConstraint.activate([
            accentBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 15),
            accentBar.topAnchor.constraint(equalTo: topAnchor),
            accentBar.bottomAnchor.constraint(equalTo: bottomAnchor),
            accentBar.widthAnchor.constraint(equalToConstant: 2),

            hashLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.leadingIndent),
            hashLabel.topAnchor.constraint(equalTo: topAnchor, constant: Self.topPadding),
            hashLabel.trailingAnchor.constraint(lessThanOrEqualTo: copyButton.leadingAnchor, constant: -6),
            hashLabel.heightAnchor.constraint(equalToConstant: Self.headerHeight),

            copyButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.trailingInset),
            copyButton.centerYAnchor.constraint(equalTo: hashLabel.centerYAnchor),

            messageLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.leadingIndent),
            messageLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.trailingInset),
            messageLabel.topAnchor.constraint(equalTo: hashLabel.bottomAnchor, constant: Self.middleGap),
            messageLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -Self.bottomPadding),
        ])

        refreshTheme()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        copyFeedbackTask?.cancel()
    }

    func configure(commit: GitCommitSummary, onCopyHash: @escaping (String) -> Void) {
        copyFeedbackTask?.cancel()
        copyFeedbackTask = nil
        currentHash = commit.hash
        self.onCopyHash = onCopyHash

        hashLabel.stringValue = commit.shortHash
        hashLabel.toolTip = commit.hash
        copyButton.configure(title: "Copy", iconName: "copy", fallbackSymbol: "doc.on.doc")
        copyButton.toolTip = "Copy Full SHA (\(commit.hash))"

        let message = commit.fullMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        messageLabel.stringValue = message.isEmpty ? "(no message)" : message
        refreshTheme()
    }

    static func requiredHeight(for commit: GitCommitSummary, width: CGFloat) -> CGFloat {
        let message = commit.fullMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayText = message.isEmpty ? "(no message)" : message
        let textWidth = max(120, width - leadingIndent - trailingInset)
        let bounding = (displayText as NSString).boundingRect(
            with: NSSize(width: textWidth, height: 1000),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: messageFont]
        )
        let messageHeight = ceil(max(16, bounding.height)) + 2
        return topPadding + headerHeight + middleGap + messageHeight + bottomPadding
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTheme()
    }

    func refreshTheme() {
        accentBar.layer?.backgroundColor = PhasmColors.hairline.resolvedCGColor(in: self)
        hashLabel.textColor = PhasmColors.textSecondary
        messageLabel.textColor = PhasmColors.textPrimary
        copyButton.refreshTheme()
    }

    private func handleCopyTapped() {
        guard !currentHash.isEmpty else { return }
        onCopyHash?(currentHash)
        copyButton.configure(title: "Copied", iconName: "check", fallbackSymbol: "checkmark")

        copyFeedbackTask?.cancel()
        copyFeedbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard let self, !Task.isCancelled else { return }
            self.copyButton.configure(title: "Copy", iconName: "copy", fallbackSymbol: "doc.on.doc")
        }
    }
}

@MainActor
private final class HistoryCommitFileCellView: NSView, PhasmThemeRefreshable {
    private let accentBar = NSView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let pathLabel = NSTextField(labelWithString: "")
    private let historyButton = PhasmHoverButton(
        symbolName: "clock.arrow.circlepath",
        lucideName: "history",
        iconSize: 11,
        pointSize: 10.5,
        weight: .medium,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Filter History to File"
    )

    private var onFilterToFile: (() -> Void)?
    private var trackingAreaRef: NSTrackingArea?
    private var isRowHovered = false

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        accentBar.wantsLayer = true
        accentBar.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = .monospacedSystemFont(ofSize: 10.5, weight: .bold)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.setContentHuggingPriority(.required, for: .horizontal)
        statusLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        pathLabel.font = .systemFont(ofSize: 11.5)
        pathLabel.textColor = PhasmColors.textSecondary
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.usesSingleLineMode = true
        pathLabel.translatesAutoresizingMaskIntoConstraints = false
        pathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        historyButton.target = self
        historyButton.action = #selector(historyButtonTapped)
        historyButton.normalTintColor = PhasmColors.textTertiary
        historyButton.isHidden = true
        historyButton.setContentHuggingPriority(.required, for: .horizontal)
        historyButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        addSubview(accentBar)
        addSubview(statusLabel)
        addSubview(pathLabel)
        addSubview(historyButton)

        NSLayoutConstraint.activate([
            accentBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 15),
            accentBar.topAnchor.constraint(equalTo: topAnchor),
            accentBar.bottomAnchor.constraint(equalTo: bottomAnchor),
            accentBar.widthAnchor.constraint(equalToConstant: 2),

            statusLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            statusLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            statusLabel.widthAnchor.constraint(equalToConstant: 12),

            pathLabel.leadingAnchor.constraint(equalTo: statusLabel.trailingAnchor, constant: 5),
            pathLabel.trailingAnchor.constraint(lessThanOrEqualTo: historyButton.leadingAnchor, constant: -4),
            pathLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            historyButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            historyButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            historyButton.widthAnchor.constraint(equalToConstant: 18),
            historyButton.heightAnchor.constraint(equalToConstant: 18),
        ])

        refreshTheme()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(file: GitCommitFileChange, onFilterToFile: @escaping () -> Void) {
        self.onFilterToFile = onFilterToFile
        let style = GitStatusBadgeStyle.style(for: file.status)
        statusLabel.stringValue = style.letter
        statusLabel.textColor = style.color
        pathLabel.stringValue = file.path
        pathLabel.textColor = PhasmColors.textSecondary
        if let prev = file.previousPath {
            toolTip = "\(prev) → \(file.path)"
        } else {
            toolTip = file.path
        }
        updateHoverVisibility()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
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
            let inside = bounds.contains(point)
            if isRowHovered != inside {
                isRowHovered = inside
                updateHoverVisibility()
            }
        } else if isRowHovered {
            isRowHovered = false
            updateHoverVisibility()
        }
    }

    override func mouseEntered(with event: NSEvent) {
        isRowHovered = true
        updateHoverVisibility()
    }

    override func mouseExited(with event: NSEvent) {
        isRowHovered = false
        updateHoverVisibility()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTheme()
    }

    func refreshTheme() {
        accentBar.layer?.backgroundColor = PhasmColors.hairline.resolvedCGColor(in: self)
        pathLabel.textColor = PhasmColors.textSecondary
        historyButton.normalTintColor = PhasmColors.textTertiary
        historyButton.refreshTheme()
    }

    private func updateHoverVisibility() {
        historyButton.isHidden = !isRowHovered
    }

    @objc private func historyButtonTapped() {
        onFilterToFile?()
    }
}

@MainActor
private final class HistoryCommitActionsCellView: NSView, PhasmThemeRefreshable {
    private let accentBar = NSView()
    private let stackView = NSStackView()
    private let checkoutButton = HistoryCompactPillButton(title: "Checkout", iconName: nil, fallbackSymbol: nil)
    private let cherryPickButton = HistoryCompactPillButton(title: "Cherry-pick", iconName: nil, fallbackSymbol: nil)
    private let revertButton = HistoryCompactPillButton(title: "Revert", iconName: nil, fallbackSymbol: nil)

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        accentBar.wantsLayer = true
        accentBar.translatesAutoresizingMaskIntoConstraints = false

        checkoutButton.toolTip = "Checkout commit (detached HEAD)"
        cherryPickButton.toolTip = "Cherry-pick commit onto current branch"
        revertButton.toolTip = "Revert commit"

        stackView.orientation = .horizontal
        stackView.alignment = .centerY
        stackView.spacing = 6
        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.addArrangedSubview(checkoutButton)
        stackView.addArrangedSubview(cherryPickButton)
        stackView.addArrangedSubview(revertButton)

        addSubview(accentBar)
        addSubview(stackView)

        NSLayoutConstraint.activate([
            accentBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 15),
            accentBar.topAnchor.constraint(equalTo: topAnchor),
            accentBar.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            accentBar.widthAnchor.constraint(equalToConstant: 2),

            stackView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            stackView.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            stackView.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        refreshTheme()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        onCheckout: @escaping () -> Void,
        onCherryPick: @escaping () -> Void,
        onRevert: @escaping () -> Void
    ) {
        checkoutButton.onClick = onCheckout
        cherryPickButton.onClick = onCherryPick
        revertButton.onClick = onRevert
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTheme()
    }

    func refreshTheme() {
        accentBar.layer?.backgroundColor = PhasmColors.hairline.resolvedCGColor(in: self)
        checkoutButton.refreshTheme()
        cherryPickButton.refreshTheme()
        revertButton.refreshTheme()
    }
}

@MainActor
private final class HistoryCompactPillButton: NSControl, PhasmThemeRefreshable {
    var onClick: (() -> Void)?

    private let stackView = NSStackView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }

    init(title: String, iconName: String?, fallbackSymbol: String?) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.xs
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false

        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.setContentHuggingPriority(.required, for: .horizontal)
        iconView.setContentCompressionResistancePriority(.required, for: .horizontal)

        titleLabel.font = .systemFont(ofSize: 10.5, weight: .medium)
        titleLabel.lineBreakMode = .byClipping
        titleLabel.usesSingleLineMode = true
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        stackView.orientation = .horizontal
        stackView.alignment = .centerY
        stackView.spacing = 4
        stackView.detachesHiddenViews = true
        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.addArrangedSubview(iconView)
        stackView.addArrangedSubview(titleLabel)
        addSubview(stackView)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 20),
            iconView.widthAnchor.constraint(equalToConstant: 10),
            iconView.heightAnchor.constraint(equalToConstant: 10),
            stackView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            stackView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            stackView.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        configure(title: title, iconName: iconName, fallbackSymbol: fallbackSymbol)
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String, iconName: String?, fallbackSymbol: String?) {
        titleLabel.stringValue = title
        if let iconName, let fallbackSymbol {
            iconView.image = PhasmIcons.lucide(iconName, size: 10, fallbackSymbol: fallbackSymbol)
            iconView.isHidden = false
        } else {
            iconView.image = nil
            iconView.isHidden = true
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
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
        guard isEnabled else { return }
        onClick?()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func applyAppearance() {
        let bg = isHovered ? PhasmColors.pillHover : PhasmColors.pillFill
        layer?.backgroundColor = bg.resolvedCGColor(in: self)
        layer?.borderColor = PhasmColors.pillBorder.resolvedCGColor(in: self)
        iconView.contentTintColor = PhasmColors.textSecondary
        titleLabel.textColor = isHovered ? PhasmColors.textPrimary : PhasmColors.textSecondary
    }
}

@MainActor
private final class HistoryStatusMessageCellView: NSView, PhasmThemeRefreshable {
    private let accentBar = NSView()
    private let label = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        accentBar.wantsLayer = true
        accentBar.translatesAutoresizingMaskIntoConstraints = false

        label.font = .systemFont(ofSize: 11)
        label.textColor = PhasmColors.textTertiary
        label.lineBreakMode = .byTruncatingTail
        label.usesSingleLineMode = true
        label.translatesAutoresizingMaskIntoConstraints = false

        addSubview(accentBar)
        addSubview(label)

        NSLayoutConstraint.activate([
            accentBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 15),
            accentBar.topAnchor.constraint(equalTo: topAnchor),
            accentBar.bottomAnchor.constraint(equalTo: bottomAnchor),
            accentBar.widthAnchor.constraint(equalToConstant: 2),

            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        refreshTheme()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(text: String) {
        label.stringValue = text
        refreshTheme()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTheme()
    }

    func refreshTheme() {
        accentBar.layer?.backgroundColor = PhasmColors.hairline.resolvedCGColor(in: self)
        label.textColor = PhasmColors.textTertiary
    }
}

@MainActor
private final class HistoryLoadMoreCellView: NSView, PhasmThemeRefreshable {
    private let label = NSTextField(labelWithString: "")
    private var isLoadingState = false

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
        isLoadingState = isLoading
        label.stringValue = isLoading ? "Loading more commits…" : "Load more commits…"
        refreshTheme()
    }

    func refreshTheme() {
        label.textColor = isLoadingState ? PhasmColors.textTertiary : PhasmColors.accentBlue
    }
}
