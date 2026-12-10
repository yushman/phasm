import AppKit
import PhasmCore

@MainActor
final class GitBranchesView: NSView, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, PhasmThemeRefreshable {
    var callbacks: GitPanelCallbacks

    private var localBranches: [String] = []
    private var remoteBranches: [String] = []
    private var recentBranches: [String] = []
    private var currentBranch: String?
    private var searchQuery = ""
    private var collapsedKeys: Set<String> = []
    private var rows: [GitBranchRow] = []
    private var menuTargetBranch: (fullName: String, scope: GitBranchScope)?

    private let searchBar = SidebarSearchBarView(placeholder: "Search branch…")
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()
    private let emptyLabel = NSTextField(labelWithString: "No branches")
    private let footerDivider = PhasmHairlineView(orientation: .horizontal)
    private let newBranchButton = PhasmPillButton(
        title: "New Branch…",
        symbolName: "plus",
        lucideName: "plus",
        iconSize: 12,
        symbolPointSize: 11,
        fontSize: 11.5,
        weight: .medium,
        cornerRadius: PhasmRadius.s,
        horizontalPadding: 10,
        verticalPadding: 4,
        toolTip: "Create a New Branch"
    )

    private static let sectionCellID = NSUserInterfaceItemIdentifier("GitBranchesSectionCell")
    private static let folderCellID = NSUserInterfaceItemIdentifier("GitBranchesFolderCell")
    private static let branchCellID = NSUserInterfaceItemIdentifier("GitBranchesBranchCell")
    private static let createCellID = NSUserInterfaceItemIdentifier("GitBranchesCreateCell")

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

    func update(
        localBranches: [String],
        remoteBranches: [String],
        recentBranches: [String],
        currentBranch: String?
    ) {
        self.localBranches = localBranches
        self.remoteBranches = remoteBranches
        self.recentBranches = recentBranches
        self.currentBranch = currentBranch
        rebuildRows()
    }

    func focusSearch() {
        searchBar.focus()
    }

    func refreshTheme() {
        searchBar.refreshTheme()
        emptyLabel.textColor = PhasmColors.textTertiary
        footerDivider.refreshTheme()
        newBranchButton.refreshTheme()
        tableView.reloadData()
    }

    private func setupUI() {
        searchBar.onQueryChanged = { [weak self] query in
            guard let self else { return }
            self.searchQuery = query
            self.rebuildRows()
        }
        searchBar.onSubmit = { [weak self] _ in
            self?.activateFirstSearchResult()
        }
        searchBar.onCancel = { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self.tableView)
        }

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("BranchColumn"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.intercellSpacing = .zero
        tableView.style = .plain
        tableView.selectionHighlightStyle = .none
        tableView.focusRingType = .none
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(tableViewClicked)

        let contextMenu = NSMenu()
        contextMenu.autoenablesItems = false
        contextMenu.delegate = self
        tableView.menu = contextMenu

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        emptyLabel.font = .systemFont(ofSize: 11.5)
        emptyLabel.textColor = PhasmColors.textTertiary
        emptyLabel.alignment = .center
        emptyLabel.isHidden = true
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        newBranchButton.target = self
        newBranchButton.action = #selector(newBranchTapped)

        addSubview(searchBar)
        addSubview(scrollView)
        addSubview(emptyLabel)
        addSubview(footerDivider)
        addSubview(newBranchButton)

        NSLayoutConstraint.activate([
            searchBar.topAnchor.constraint(equalTo: topAnchor, constant: SidebarSearchBarView.topInset),
            searchBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SidebarSearchBarView.horizontalInset),
            searchBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -SidebarSearchBarView.horizontalInset),
            searchBar.heightAnchor.constraint(equalToConstant: SidebarSearchBarView.defaultHeight),

            scrollView.topAnchor.constraint(equalTo: searchBar.bottomAnchor, constant: SidebarSearchBarView.bottomSpacing),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: footerDivider.topAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: PhasmSpacing.m),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -PhasmSpacing.m),

            footerDivider.leadingAnchor.constraint(equalTo: leadingAnchor),
            footerDivider.trailingAnchor.constraint(equalTo: trailingAnchor),
            footerDivider.bottomAnchor.constraint(equalTo: newBranchButton.topAnchor, constant: -PhasmSpacing.s),

            newBranchButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: PhasmSpacing.s),
            newBranchButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -PhasmSpacing.s),
            newBranchButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -PhasmSpacing.s),
            newBranchButton.heightAnchor.constraint(equalToConstant: 26),
        ])
    }

    private func rebuildRows() {
        rows = GitBranchTreeBuilder.buildRows(
            localBranches: localBranches,
            remoteBranches: remoteBranches,
            recentBranches: recentBranches,
            currentBranch: currentBranch,
            query: searchQuery,
            collapsedKeys: collapsedKeys
        )
        emptyLabel.isHidden = !rows.isEmpty
        tableView.reloadData()
    }

    private func activateFirstSearchResult() {
        guard let first = rows.first else { return }
        switch first {
        case .createBranch(let name, let baseBranch):
            callbacks.onCreateBranchWithName?(name, baseBranch)
            searchBar.clear(notify: true)
        case .branch(let fullName, _, let scope, _, let isCurrent, _):
            guard !isCurrent else { return }
            checkoutBranch(fullName: fullName, scope: scope)
        case .section, .folder:
            break
        }
    }

    private func checkoutBranch(fullName: String, scope: GitBranchScope) {
        if scope == .remote {
            callbacks.onCheckoutRemoteBranch?(fullName)
        } else {
            callbacks.onSwitchBranch?(fullName)
        }
    }

    private func toggleCollapsed(key: String) {
        if collapsedKeys.contains(key) {
            collapsedKeys.remove(key)
        } else {
            collapsedKeys.insert(key)
        }
        rebuildRows()
    }

    @objc private func tableViewClicked() {
        let row = tableView.clickedRow
        guard row >= 0, row < rows.count else { return }
        callbacks.onFocusGitSection?()
        switch rows[row] {
        case .section(let key, _, _, _, _):
            toggleCollapsed(key: key)
        case .folder(let key, _, _, _, _, _, _):
            toggleCollapsed(key: key)
        case .branch(let fullName, _, let scope, _, let isCurrent, _):
            if let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? GitBranchItemCellView {
                cell.openActionsMenu()
            } else {
                let rowRect = tableView.rect(ofRow: row)
                presentBranchMenu(
                    for: fullName,
                    scope: scope,
                    isCurrent: isCurrent,
                    anchor: tableView,
                    origin: NSPoint(x: max(0, rowRect.maxX - 28), y: rowRect.maxY + 2)
                )
            }
        case .createBranch(let name, let baseBranch):
            callbacks.onCreateBranchWithName?(name, baseBranch)
            searchBar.clear(notify: true)
        }
    }

    @objc private func newBranchTapped() {
        callbacks.onFocusGitSection?()
        callbacks.onNewBranch?()
    }

    // MARK: - Branch Action Menu

    private func buildBranchMenu(
        fullName: String,
        scope: GitBranchScope,
        isCurrent: Bool
    ) -> NSMenu {
        menuTargetBranch = (fullName: fullName, scope: scope)
        let menu = NSMenu()
        menu.autoenablesItems = false

        let isLocal = scope != .remote

        let checkoutItem = NSMenuItem(
            title: "Checkout",
            action: #selector(menuCheckoutBranch),
            keyEquivalent: ""
        )
        checkoutItem.target = self
        checkoutItem.isEnabled = !isCurrent
        menu.addItem(checkoutItem)

        let trimmedCurrent = currentBranch?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasCurrentBranch = trimmedCurrent.map { !$0.isEmpty } ?? false
        let mergeTitle: String
        if let current = trimmedCurrent, !current.isEmpty {
            mergeTitle = "Merge into \(current)"
        } else {
            mergeTitle = "Merge into Current"
        }
        let mergeItem = NSMenuItem(
            title: mergeTitle,
            action: #selector(menuMergeBranch),
            keyEquivalent: ""
        )
        mergeItem.target = self
        mergeItem.isEnabled = !isCurrent && hasCurrentBranch
        menu.addItem(mergeItem)

        let newFromItem = NSMenuItem(
            title: "New Branch from…",
            action: #selector(menuNewBranchFrom),
            keyEquivalent: ""
        )
        newFromItem.target = self
        newFromItem.isEnabled = true
        menu.addItem(newFromItem)

        menu.addItem(.separator())

        let updateItem = NSMenuItem(
            title: "Update",
            action: #selector(menuUpdateBranch),
            keyEquivalent: ""
        )
        updateItem.target = self
        updateItem.isEnabled = isLocal
        menu.addItem(updateItem)

        let renameItem = NSMenuItem(
            title: "Rename…",
            action: #selector(menuRenameBranch),
            keyEquivalent: ""
        )
        renameItem.target = self
        renameItem.isEnabled = isLocal
        menu.addItem(renameItem)

        let deleteItem = NSMenuItem(
            title: "Delete…",
            action: #selector(menuDeleteBranch),
            keyEquivalent: ""
        )
        deleteItem.target = self
        deleteItem.isEnabled = isLocal && !isCurrent
        menu.addItem(deleteItem)

        return menu
    }

    private func presentBranchMenu(
        for fullName: String,
        scope: GitBranchScope,
        isCurrent: Bool,
        anchor: NSView,
        origin: NSPoint? = nil
    ) {
        let menu = buildBranchMenu(fullName: fullName, scope: scope, isCurrent: isCurrent)
        let popupOrigin = origin ?? NSPoint(x: 0, y: anchor.bounds.height + 2)
        menu.popUp(positioning: nil, at: popupOrigin, in: anchor)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = tableView.clickedRow
        guard row >= 0, row < rows.count else { return }
        guard case .branch(let fullName, _, let scope, _, let isCurrent, _) = rows[row] else { return }
        let populated = buildBranchMenu(fullName: fullName, scope: scope, isCurrent: isCurrent)
        let items = populated.items
        populated.removeAllItems()
        for item in items {
            menu.addItem(item)
        }
    }

    @objc private func menuCheckoutBranch() {
        guard let target = menuTargetBranch else { return }
        checkoutBranch(fullName: target.fullName, scope: target.scope)
    }

    @objc private func menuMergeBranch() {
        guard let target = menuTargetBranch else { return }
        guard let current = currentBranch?.trimmingCharacters(in: .whitespacesAndNewlines), !current.isEmpty else { return }
        callbacks.onMergeBranch?(target.fullName)
    }

    @objc private func menuNewBranchFrom() {
        guard let target = menuTargetBranch else { return }
        callbacks.onNewBranchFrom?(target.fullName)
    }

    @objc private func menuUpdateBranch() {
        guard let target = menuTargetBranch else { return }
        callbacks.onUpdateBranch?(target.fullName)
    }

    @objc private func menuRenameBranch() {
        guard let target = menuTargetBranch else { return }
        callbacks.onRenameBranch?(target.fullName)
    }

    @objc private func menuDeleteBranch() {
        guard let target = menuTargetBranch else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Delete branch \"\(target.fullName)\"?"
        alert.informativeText = "This runs `git branch -d` to delete the local branch."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        alert.hideAppIcon()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        callbacks.onDeleteBranch?(target.fullName)
    }

    // MARK: - NSTableViewDataSource & NSTableViewDelegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        rows.count
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        PhasmRoundedSelectionRowView(
            horizontalInset: PhasmSpacing.xs,
            verticalInset: 1,
            cornerRadius: PhasmRadius.s
        )
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard row >= 0, row < rows.count else { return 24 }
        switch rows[row] {
        case .section:
            return 24
        case .folder:
            return 24
        case .branch:
            return 25
        case .createBranch:
            return 28
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0, row < rows.count else { return nil }
        switch rows[row] {
        case .section(_, _, let title, let count, let isCollapsed):
            let cell = (tableView.makeView(withIdentifier: Self.sectionCellID, owner: self) as? GitBranchSectionCellView)
                ?? GitBranchSectionCellView(identifier: Self.sectionCellID)
            cell.configure(title: title, count: count, isCollapsed: isCollapsed)
            return cell

        case .folder(_, let scope, let displayName, let fullPath, let depth, let leafCount, let isCollapsed):
            let cell = (tableView.makeView(withIdentifier: Self.folderCellID, owner: self) as? GitBranchFolderCellView)
                ?? GitBranchFolderCellView(identifier: Self.folderCellID)
            cell.configure(
                displayName: displayName,
                fullPath: fullPath,
                scope: scope,
                depth: depth,
                leafCount: leafCount,
                isCollapsed: isCollapsed
            )
            return cell

        case .branch(let fullName, let displayName, let scope, let depth, let isCurrent, let matchRanges):
            let cell = (tableView.makeView(withIdentifier: Self.branchCellID, owner: self) as? GitBranchItemCellView)
                ?? GitBranchItemCellView(identifier: Self.branchCellID)
            cell.configure(
                fullName: fullName,
                displayName: displayName,
                scope: scope,
                depth: depth,
                isCurrent: isCurrent,
                matchRanges: matchRanges
            )
            cell.onMoreClicked = { [weak self] anchor in
                self?.presentBranchMenu(
                    for: fullName,
                    scope: scope,
                    isCurrent: isCurrent,
                    anchor: anchor
                )
            }
            return cell

        case .createBranch(let name, let baseBranch):
            let cell = (tableView.makeView(withIdentifier: Self.createCellID, owner: self) as? GitBranchCreateCellView)
                ?? GitBranchCreateCellView(identifier: Self.createCellID)
            cell.configure(name: name, baseBranch: baseBranch)
            return cell
        }
    }
}

// MARK: - Cells

@MainActor
private final class GitBranchSectionCellView: NSTableCellView {
    private let chevronView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        chevronView.imageScaling = .scaleProportionallyDown
        chevronView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.usesSingleLineMode = true
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        countLabel.font = .monospacedSystemFont(ofSize: 10.5, weight: .regular)
        countLabel.alignment = .right
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        countLabel.setContentHuggingPriority(.required, for: .horizontal)
        countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        addSubview(chevronView)
        addSubview(titleLabel)
        addSubview(countLabel)

        NSLayoutConstraint.activate([
            chevronView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            chevronView.centerYAnchor.constraint(equalTo: centerYAnchor),
            chevronView.widthAnchor.constraint(equalToConstant: 11),
            chevronView.heightAnchor.constraint(equalToConstant: 11),

            titleLabel.leadingAnchor.constraint(equalTo: chevronView.trailingAnchor, constant: 4),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: countLabel.leadingAnchor, constant: -6),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            countLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            countLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String, count: Int, isCollapsed: Bool) {
        chevronView.image = PhasmIcons.lucide(
            isCollapsed ? "chevron-right" : "chevron-down",
            size: 11,
            fallbackSymbol: isCollapsed ? "chevron.right" : "chevron.down"
        )
        chevronView.contentTintColor = PhasmColors.textTertiary
        titleLabel.stringValue = title
        titleLabel.textColor = PhasmColors.textSecondary
        countLabel.stringValue = "\(count)"
        countLabel.textColor = PhasmColors.textTertiary
    }
}

@MainActor
private final class GitBranchFolderCellView: NSTableCellView {
    private let chevronView = NSImageView()
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")
    private var leadingConstraint: NSLayoutConstraint?

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        chevronView.imageScaling = .scaleProportionallyDown
        chevronView.translatesAutoresizingMaskIntoConstraints = false

        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = .systemFont(ofSize: 12, weight: .medium)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.usesSingleLineMode = true
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        countLabel.font = .monospacedSystemFont(ofSize: 10.5, weight: .regular)
        countLabel.alignment = .right
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        countLabel.setContentHuggingPriority(.required, for: .horizontal)
        countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        addSubview(chevronView)
        addSubview(iconView)
        addSubview(nameLabel)
        addSubview(countLabel)

        let leading = chevronView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14)
        leadingConstraint = leading

        NSLayoutConstraint.activate([
            leading,
            chevronView.centerYAnchor.constraint(equalTo: centerYAnchor),
            chevronView.widthAnchor.constraint(equalToConstant: 11),
            chevronView.heightAnchor.constraint(equalToConstant: 11),

            iconView.leadingAnchor.constraint(equalTo: chevronView.trailingAnchor, constant: 4),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 12),
            iconView.heightAnchor.constraint(equalToConstant: 12),

            nameLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 5),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: countLabel.leadingAnchor, constant: -6),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            countLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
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
        scope: GitBranchScope,
        depth: Int,
        leafCount: Int,
        isCollapsed: Bool
    ) {
        leadingConstraint?.constant = 14 + CGFloat(depth) * 14
        chevronView.image = PhasmIcons.lucide(
            isCollapsed ? "chevron-right" : "chevron-down",
            size: 11,
            fallbackSymbol: isCollapsed ? "chevron.right" : "chevron.down"
        )
        chevronView.contentTintColor = PhasmColors.textTertiary

        if scope == .remote && depth == 0 {
            iconView.image = PhasmIcons.lucide("cloud", size: 12, fallbackSymbol: "cloud")
            iconView.contentTintColor = PhasmColors.textSecondary
        } else {
            iconView.image = PhasmIcons.lucide(
                isCollapsed ? "folder" : "folder-open",
                size: 12,
                fallbackSymbol: isCollapsed ? "folder" : "folder.fill"
            )
            iconView.contentTintColor = PhasmColors.folderNeutral
        }

        nameLabel.stringValue = displayName
        nameLabel.textColor = PhasmColors.textPrimary
        countLabel.stringValue = "\(leafCount)"
        countLabel.textColor = PhasmColors.textTertiary
        toolTip = fullPath
    }
}

@MainActor
private final class GitBranchItemCellView: NSTableCellView {
    var onMoreClicked: ((NSView) -> Void)?

    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let moreButton = PhasmHoverButton(
        symbolName: "chevron.right",
        lucideName: "chevron-right",
        iconSize: 12,
        pointSize: 11,
        weight: .medium,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Branch Actions"
    )
    private var leadingConstraint: NSLayoutConstraint?
    private var hoverTrackingArea: NSTrackingArea?
    private var isHovered = false
    private var isMenuOpen = false

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.usesSingleLineMode = true
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        moreButton.target = self
        moreButton.action = #selector(moreTapped)
        moreButton.isHidden = true
        moreButton.setContentHuggingPriority(.required, for: .horizontal)
        moreButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        addSubview(iconView)
        addSubview(nameLabel)
        addSubview(moreButton)

        let leading = iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16)
        leadingConstraint = leading

        NSLayoutConstraint.activate([
            leading,
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 12),
            iconView.heightAnchor.constraint(equalToConstant: 12),

            nameLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: moreButton.leadingAnchor, constant: -4),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            moreButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            moreButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            moreButton.widthAnchor.constraint(equalToConstant: 20),
            moreButton.heightAnchor.constraint(equalToConstant: 18),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        fullName: String,
        displayName: String,
        scope: GitBranchScope,
        depth: Int,
        isCurrent: Bool,
        matchRanges: [NSRange]
    ) {
        leadingConstraint?.constant = 16 + CGFloat(depth) * 14

        if isCurrent {
            iconView.image = PhasmIcons.lucide("check", size: 12, fallbackSymbol: "checkmark")
            iconView.contentTintColor = PhasmColors.accentBlue
        } else if scope == .remote {
            iconView.image = PhasmIcons.lucide("cloud", size: 11.5, fallbackSymbol: "cloud")
            iconView.contentTintColor = PhasmColors.textTertiary
        } else if scope == .recent {
            iconView.image = PhasmIcons.lucide("clock", size: 11.5, fallbackSymbol: "clock")
            iconView.contentTintColor = PhasmColors.textTertiary
        } else {
            iconView.image = PhasmIcons.lucide("git-branch", size: 11.5, fallbackSymbol: "arrow.triangle.branch")
            iconView.contentTintColor = PhasmColors.textSecondary
        }

        let baseFont = NSFont.systemFont(ofSize: 12, weight: isCurrent ? .semibold : .regular)
        let baseColor = isCurrent ? PhasmColors.accentBlue : PhasmColors.textPrimary

        if matchRanges.isEmpty {
            nameLabel.font = baseFont
            nameLabel.textColor = baseColor
            nameLabel.stringValue = displayName
        } else {
            let attributed = NSMutableAttributedString(
                string: displayName,
                attributes: [
                    .font: baseFont,
                    .foregroundColor: baseColor,
                ]
            )
            let totalLength = attributed.length
            let highlightFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
            let highlightBackground = PhasmColors.accentBlue.withAlphaComponent(0.16)
            for range in matchRanges {
                guard range.location >= 0, range.location + range.length <= totalLength else { continue }
                attributed.addAttributes(
                    [
                        .font: highlightFont,
                        .foregroundColor: PhasmColors.accentBlue,
                        .backgroundColor: highlightBackground,
                    ],
                    range: range
                )
            }
            nameLabel.attributedStringValue = attributed
        }

        toolTip = isCurrent ? "\(fullName) (current)" : fullName
        moreButton.refreshTheme()
        updateMoreButtonVisibility()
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
            isHovered = bounds.contains(point)
        } else {
            isHovered = false
        }
        updateMoreButtonVisibility()
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateMoreButtonVisibility()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateMoreButtonVisibility()
    }

    private func updateMoreButtonVisibility() {
        moreButton.isHidden = !(isHovered || isMenuOpen)
    }

    func openActionsMenu() {
        isMenuOpen = true
        updateMoreButtonVisibility()
        onMoreClicked?(moreButton)
        isMenuOpen = false
        if let window {
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            isHovered = bounds.contains(point)
        } else {
            isHovered = false
        }
        updateMoreButtonVisibility()
    }

    @objc private func moreTapped() {
        openActionsMenu()
    }
}

@MainActor
private final class GitBranchCreateCellView: NSTableCellView {
    private let iconView = NSImageView()
    private let label = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        iconView.image = PhasmIcons.lucide("plus", size: 12, fallbackSymbol: "plus")
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.lineBreakMode = .byTruncatingMiddle
        label.usesSingleLineMode = true
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        addSubview(iconView)
        addSubview(label)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 12),
            iconView.heightAnchor.constraint(equalToConstant: 12),

            label.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(name: String, baseBranch: String?) {
        iconView.contentTintColor = PhasmColors.accentBlue
        label.textColor = PhasmColors.accentBlue
        if let baseBranch, !baseBranch.isEmpty {
            label.stringValue = "Create \(name) from \(baseBranch)"
        } else {
            label.stringValue = "Create \(name)"
        }
        toolTip = label.stringValue
    }
}
