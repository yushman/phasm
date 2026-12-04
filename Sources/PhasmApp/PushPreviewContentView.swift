import AppKit
import PhasmCore

enum PushPreviewSelection: Equatable, Hashable {
    case allCommits
    case commit(hash: String)

    func diffCacheKey(for path: String) -> String {
        switch self {
        case .allCommits:
            return "all:\(path)"
        case .commit(let hash):
            return "\(hash):\(path)"
        }
    }
}

struct PushPreviewViewState: Equatable {
    var isLoading: Bool = true
    var isPushing: Bool = false
    var errorMessage: String?
    var preview: GitPushPreview?
    var selection: PushPreviewSelection = .allCommits
    var commitFilesByHash: [String: [GitCommitFileChange]] = [:]
    var loadingCommitFilesHashes: Set<String> = []
    var selectedFilePath: String?
    var diffCache: [String: CachedDiffEntry] = [:]

    var activeFiles: [GitCommitFileChange] {
        guard let preview else { return [] }
        switch selection {
        case .allCommits:
            return preview.aggregateFiles
        case .commit(let hash):
            return commitFilesByHash[hash] ?? []
        }
    }

    var isLoadingActiveFiles: Bool {
        if case .commit(let hash) = selection {
            return loadingCommitFilesHashes.contains(hash)
        }
        return false
    }

    var canPush: Bool {
        guard !isLoading, !isPushing, let preview else { return false }
        return !preview.hasUpstream || !preview.commits.isEmpty
    }

    var canForcePush: Bool {
        !isLoading && !isPushing && preview != nil
    }

    static func == (lhs: PushPreviewViewState, rhs: PushPreviewViewState) -> Bool {
        lhs.isLoading == rhs.isLoading
            && lhs.isPushing == rhs.isPushing
            && lhs.errorMessage == rhs.errorMessage
            && lhs.preview == rhs.preview
            && lhs.selection == rhs.selection
            && lhs.commitFilesByHash == rhs.commitFilesByHash
            && lhs.loadingCommitFilesHashes == rhs.loadingCommitFilesHashes
            && lhs.selectedFilePath == rhs.selectedFilePath
            && lhs.diffCache.count == rhs.diffCache.count
    }
}

@MainActor
final class PushPreviewContentView: NSView, PhasmThemeRefreshable {
    var onRefresh: (() -> Void)?
    var onPush: (() -> Void)?
    var onForcePush: (() -> Void)?
    var onSelectScope: ((PushPreviewSelection) -> Void)?
    var onSelectFile: ((String) -> Void)?
    var onOpenFileAtLine: ((URL, Int) -> Void)?
    var onSendReferenceToTerminal: ((String, UUID) -> Void)?

    private let headerBar = NSView()
    private let headerSeparator = PhasmHairlineView(orientation: .horizontal)
    private let branchIcon = NSImageView()
    private let targetBranchLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private let headerSpinner = NSProgressIndicator()
    private let refreshButton = PhasmHoverButton(
        symbolName: "arrow.clockwise",
        lucideName: "refresh-cw",
        iconSize: 13,
        pointSize: 12,
        weight: .medium,
        cornerRadius: PhasmRadius.s,
        toolTip: "Refresh Push Preview"
    )
    private let forcePushButton = PhasmPillButton(
        title: "Force Push…",
        fontSize: 11.5,
        weight: .medium,
        cornerRadius: PhasmRadius.s,
        horizontalPadding: 10,
        verticalPadding: 4,
        toolTip: "Push with --force-with-lease"
    )
    private let pushButton = PushPrimaryButton(title: "Push")

    private let bodyContainer = NSView()

    private let loadingContainer = NSView()
    private let loadingSpinner = NSProgressIndicator()
    private let loadingLabel = NSTextField(labelWithString: "Loading push preview…")

    private let errorContainer = NSView()
    private let errorTitleLabel = NSTextField(labelWithString: "Unable to Load Push Preview")
    private let errorMessageLabel = NSTextField(wrappingLabelWithString: "")
    private let retryButton = PhasmPillButton(
        title: "Retry",
        symbolName: "arrow.clockwise",
        lucideName: "refresh-cw",
        iconSize: 12,
        fontSize: 12,
        cornerRadius: PhasmRadius.s,
        horizontalPadding: 12,
        verticalPadding: 4
    )

    private let emptyContainer = NSView()
    private let emptyTitleLabel = NSTextField(labelWithString: "")
    private let emptySubtitleLabel = NSTextField(wrappingLabelWithString: "")

    private let mainSplitView = PhasmSplitView()
    private let leftSplitView = PhasmSplitView()

    private let commitsSection = NSView()
    private let commitsHeaderBar = NSView()
    private let commitsHeaderLabel = NSTextField(labelWithString: "COMMITS")
    private let commitsCountLabel = NSTextField(labelWithString: "")
    private let commitsHeaderSeparator = PhasmHairlineView(orientation: .horizontal)
    private let commitsScrollView = NSScrollView()
    private let commitsTableView = NSTableView()

    private let filesSection = NSView()
    private let filesHeaderBar = NSView()
    private let filesHeaderLabel = NSTextField(labelWithString: "CHANGED FILES")
    private let filesCountLabel = NSTextField(labelWithString: "")
    private let filesHeaderSeparator = PhasmHairlineView(orientation: .horizontal)
    private let filesScrollView = NSScrollView()
    private let filesTableView = NSTableView()
    private let filesEmptyLabel = NSTextField(labelWithString: "")

    private let rightPane = NSView()
    private let diffView = DiffContentView()
    private let noFileSelectedLabel = NSTextField(labelWithString: "Select a file to inspect its diff")

    private var currentTabID: UUID = UUID()
    private var currentWorkspaceRootURL: URL?
    private var state = PushPreviewViewState()
    private var availableTerminals: [DiffTerminalTarget] = []
    private var preferredTerminalTabID: UUID?
    private var isSyncingSelection = false
    private var hasAppliedInitialSplitPositions = false

    private enum CommitRowItem: Equatable {
        case allCommits(commitCount: Int, fileCount: Int)
        case commit(GitCommitSummary)
    }

    private var commitRowItems: [CommitRowItem] = []
    private var fileRowItems: [GitCommitFileChange] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setupHeader()
        setupStateViews()
        setupSplitContent()
        setupConstraints()
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        if !hasAppliedInitialSplitPositions,
           !mainSplitView.isHidden,
           mainSplitView.bounds.width > 400,
           leftSplitView.bounds.height > 200 {
            hasAppliedInitialSplitPositions = true
            let minLeft: CGFloat = 210
            let maxLeft = max(minLeft, min(420, mainSplitView.bounds.width * 0.42))
            let proposedLeft = min(max(240, mainSplitView.bounds.width * 0.24), 300)
            let leftWidth = min(max(proposedLeft, minLeft), min(maxLeft, max(minLeft, mainSplitView.bounds.width - 320)))
            mainSplitView.setPosition(leftWidth, ofDividerAt: 0)
            leftSplitView.setPosition(leftSplitView.bounds.height * 0.48, ofDividerAt: 0)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func refreshTheme() {
        applyAppearance()
        diffView.refreshTheme()
        commitsTableView.reloadData()
        filesTableView.reloadData()
        syncTableSelections()
    }

    func selectNextHunk() {
        guard !diffView.isHidden else { return }
        diffView.selectNextHunk()
    }

    func selectPreviousHunk() {
        guard !diffView.isHidden else { return }
        diffView.selectPreviousHunk()
    }

    func update(
        tabID: UUID,
        workspaceRootURL: URL,
        state newState: PushPreviewViewState,
        availableTerminals: [DiffTerminalTarget],
        preferredTerminalTabID: UUID?
    ) {
        currentTabID = tabID
        currentWorkspaceRootURL = workspaceRootURL
        self.availableTerminals = availableTerminals
        self.preferredTerminalTabID = preferredTerminalTabID

        let previousCommits = commitRowItems
        let previousFiles = fileRowItems
        state = newState

        updateHeader()
        updateBodyVisibility()

        if let preview = state.preview, !preview.commits.isEmpty {
            var nextCommitRows: [CommitRowItem] = [
                .allCommits(commitCount: preview.commits.count, fileCount: preview.aggregateFiles.count)
            ]
            nextCommitRows.append(contentsOf: preview.commits.map { .commit($0) })
            commitRowItems = nextCommitRows
            commitsCountLabel.stringValue = "\(preview.commits.count)"

            let nextFiles = state.activeFiles
            fileRowItems = nextFiles
            filesCountLabel.stringValue = state.isLoadingActiveFiles ? "…" : "\(nextFiles.count)"

            if previousCommits != commitRowItems {
                commitsTableView.reloadData()
            }
            if previousFiles != fileRowItems {
                filesTableView.reloadData()
            }

            if state.isLoadingActiveFiles {
                filesEmptyLabel.stringValue = "Loading files…"
                filesEmptyLabel.isHidden = false
            } else if fileRowItems.isEmpty {
                filesEmptyLabel.stringValue = "No changed files"
                filesEmptyLabel.isHidden = false
            } else {
                filesEmptyLabel.isHidden = true
            }

            syncTableSelections()
            updateDiffPane()
        } else {
            commitRowItems = []
            fileRowItems = []
            commitsTableView.reloadData()
            filesTableView.reloadData()
        }
    }

    private func setupHeader() {
        headerBar.wantsLayer = true
        headerBar.translatesAutoresizingMaskIntoConstraints = false

        branchIcon.image = PhasmIcons.lucide("git-branch", size: 13, fallbackSymbol: "arrow.triangle.branch")
        branchIcon.imageScaling = .scaleProportionallyDown
        branchIcon.translatesAutoresizingMaskIntoConstraints = false

        targetBranchLabel.font = .systemFont(ofSize: 12.5, weight: .semibold)
        targetBranchLabel.lineBreakMode = .byTruncatingMiddle
        targetBranchLabel.translatesAutoresizingMaskIntoConstraints = false
        targetBranchLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        statusLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        headerSpinner.style = .spinning
        headerSpinner.controlSize = .small
        headerSpinner.isDisplayedWhenStopped = false
        headerSpinner.translatesAutoresizingMaskIntoConstraints = false

        refreshButton.target = self
        refreshButton.action = #selector(refreshTapped)

        forcePushButton.target = self
        forcePushButton.action = #selector(forcePushTapped)

        pushButton.target = self
        pushButton.action = #selector(pushTapped)

        headerBar.addSubview(branchIcon)
        headerBar.addSubview(targetBranchLabel)
        headerBar.addSubview(statusLabel)
        headerBar.addSubview(headerSpinner)
        headerBar.addSubview(refreshButton)
        headerBar.addSubview(forcePushButton)
        headerBar.addSubview(pushButton)

        addSubview(headerBar)
        addSubview(headerSeparator)
    }

    private func setupStateViews() {
        bodyContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bodyContainer)

        // Loading state
        loadingContainer.translatesAutoresizingMaskIntoConstraints = false
        loadingSpinner.style = .spinning
        loadingSpinner.controlSize = .regular
        loadingSpinner.translatesAutoresizingMaskIntoConstraints = false
        loadingLabel.font = .systemFont(ofSize: 12.5, weight: .regular)
        loadingLabel.translatesAutoresizingMaskIntoConstraints = false

        let loadingStack = NSStackView(views: [loadingSpinner, loadingLabel])
        loadingStack.orientation = .vertical
        loadingStack.alignment = .centerX
        loadingStack.spacing = PhasmSpacing.s
        loadingStack.translatesAutoresizingMaskIntoConstraints = false
        loadingContainer.addSubview(loadingStack)
        NSLayoutConstraint.activate([
            loadingStack.centerXAnchor.constraint(equalTo: loadingContainer.centerXAnchor),
            loadingStack.centerYAnchor.constraint(equalTo: loadingContainer.centerYAnchor),
        ])
        bodyContainer.addSubview(loadingContainer)

        // Error state
        errorContainer.translatesAutoresizingMaskIntoConstraints = false
        errorTitleLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        errorTitleLabel.alignment = .center
        errorMessageLabel.font = .systemFont(ofSize: 12, weight: .regular)
        errorMessageLabel.alignment = .center
        errorMessageLabel.maximumNumberOfLines = 4
        errorMessageLabel.preferredMaxLayoutWidth = 420
        retryButton.target = self
        retryButton.action = #selector(refreshTapped)

        let errorStack = NSStackView(views: [errorTitleLabel, errorMessageLabel, retryButton])
        errorStack.orientation = .vertical
        errorStack.alignment = .centerX
        errorStack.spacing = PhasmSpacing.s
        errorStack.setCustomSpacing(PhasmSpacing.sm, after: errorMessageLabel)
        errorStack.translatesAutoresizingMaskIntoConstraints = false
        errorContainer.addSubview(errorStack)
        NSLayoutConstraint.activate([
            errorStack.centerXAnchor.constraint(equalTo: errorContainer.centerXAnchor),
            errorStack.centerYAnchor.constraint(equalTo: errorContainer.centerYAnchor),
            errorStack.leadingAnchor.constraint(greaterThanOrEqualTo: errorContainer.leadingAnchor, constant: PhasmSpacing.l),
            errorStack.trailingAnchor.constraint(lessThanOrEqualTo: errorContainer.trailingAnchor, constant: -PhasmSpacing.l),
        ])
        bodyContainer.addSubview(errorContainer)

        // Empty / up-to-date state
        emptyContainer.translatesAutoresizingMaskIntoConstraints = false
        emptyTitleLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        emptyTitleLabel.alignment = .center
        emptySubtitleLabel.font = .systemFont(ofSize: 12, weight: .regular)
        emptySubtitleLabel.alignment = .center
        emptySubtitleLabel.maximumNumberOfLines = 3
        emptySubtitleLabel.preferredMaxLayoutWidth = 420

        let emptyStack = NSStackView(views: [emptyTitleLabel, emptySubtitleLabel])
        emptyStack.orientation = .vertical
        emptyStack.alignment = .centerX
        emptyStack.spacing = PhasmSpacing.xs
        emptyStack.translatesAutoresizingMaskIntoConstraints = false
        emptyContainer.addSubview(emptyStack)
        NSLayoutConstraint.activate([
            emptyStack.centerXAnchor.constraint(equalTo: emptyContainer.centerXAnchor),
            emptyStack.centerYAnchor.constraint(equalTo: emptyContainer.centerYAnchor),
            emptyStack.leadingAnchor.constraint(greaterThanOrEqualTo: emptyContainer.leadingAnchor, constant: PhasmSpacing.l),
            emptyStack.trailingAnchor.constraint(lessThanOrEqualTo: emptyContainer.trailingAnchor, constant: -PhasmSpacing.l),
        ])
        bodyContainer.addSubview(emptyContainer)
    }

    private func setupSplitContent() {
        mainSplitView.isVertical = true
        mainSplitView.dividerStyle = .thin
        mainSplitView.delegate = self
        mainSplitView.translatesAutoresizingMaskIntoConstraints = false

        leftSplitView.isVertical = false
        leftSplitView.dividerStyle = .thin
        leftSplitView.delegate = self
        leftSplitView.translatesAutoresizingMaskIntoConstraints = false

        // Commits section
        commitsSection.translatesAutoresizingMaskIntoConstraints = false
        commitsHeaderBar.wantsLayer = true
        commitsHeaderBar.translatesAutoresizingMaskIntoConstraints = false
        commitsHeaderLabel.font = .systemFont(ofSize: 10.5, weight: .semibold)
        commitsHeaderLabel.translatesAutoresizingMaskIntoConstraints = false
        commitsCountLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        commitsCountLabel.translatesAutoresizingMaskIntoConstraints = false

        commitsHeaderBar.addSubview(commitsHeaderLabel)
        commitsHeaderBar.addSubview(commitsCountLabel)
        commitsSection.addSubview(commitsHeaderBar)
        commitsSection.addSubview(commitsHeaderSeparator)

        configureTableView(commitsTableView, columnID: "commit")
        commitsScrollView.documentView = commitsTableView
        commitsScrollView.hasVerticalScroller = true
        commitsScrollView.hasHorizontalScroller = false
        commitsScrollView.drawsBackground = false
        commitsScrollView.borderType = .noBorder
        commitsScrollView.translatesAutoresizingMaskIntoConstraints = false
        commitsSection.addSubview(commitsScrollView)

        NSLayoutConstraint.activate([
            commitsHeaderBar.topAnchor.constraint(equalTo: commitsSection.topAnchor),
            commitsHeaderBar.leadingAnchor.constraint(equalTo: commitsSection.leadingAnchor),
            commitsHeaderBar.trailingAnchor.constraint(equalTo: commitsSection.trailingAnchor),
            commitsHeaderBar.heightAnchor.constraint(equalToConstant: 26),

            commitsHeaderLabel.leadingAnchor.constraint(equalTo: commitsHeaderBar.leadingAnchor, constant: PhasmSpacing.sm),
            commitsHeaderLabel.centerYAnchor.constraint(equalTo: commitsHeaderBar.centerYAnchor),
            commitsCountLabel.trailingAnchor.constraint(equalTo: commitsHeaderBar.trailingAnchor, constant: -PhasmSpacing.sm),
            commitsCountLabel.centerYAnchor.constraint(equalTo: commitsHeaderBar.centerYAnchor),

            commitsHeaderSeparator.topAnchor.constraint(equalTo: commitsHeaderBar.bottomAnchor),
            commitsHeaderSeparator.leadingAnchor.constraint(equalTo: commitsSection.leadingAnchor),
            commitsHeaderSeparator.trailingAnchor.constraint(equalTo: commitsSection.trailingAnchor),

            commitsScrollView.topAnchor.constraint(equalTo: commitsHeaderSeparator.bottomAnchor),
            commitsScrollView.leadingAnchor.constraint(equalTo: commitsSection.leadingAnchor),
            commitsScrollView.trailingAnchor.constraint(equalTo: commitsSection.trailingAnchor),
            commitsScrollView.bottomAnchor.constraint(equalTo: commitsSection.bottomAnchor),
        ])

        // Files section
        filesSection.translatesAutoresizingMaskIntoConstraints = false
        filesHeaderBar.wantsLayer = true
        filesHeaderBar.translatesAutoresizingMaskIntoConstraints = false
        filesHeaderLabel.font = .systemFont(ofSize: 10.5, weight: .semibold)
        filesHeaderLabel.translatesAutoresizingMaskIntoConstraints = false
        filesCountLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        filesCountLabel.translatesAutoresizingMaskIntoConstraints = false

        filesHeaderBar.addSubview(filesHeaderLabel)
        filesHeaderBar.addSubview(filesCountLabel)
        filesSection.addSubview(filesHeaderBar)
        filesSection.addSubview(filesHeaderSeparator)

        configureTableView(filesTableView, columnID: "file")
        filesScrollView.documentView = filesTableView
        filesScrollView.hasVerticalScroller = true
        filesScrollView.hasHorizontalScroller = false
        filesScrollView.drawsBackground = false
        filesScrollView.borderType = .noBorder
        filesScrollView.translatesAutoresizingMaskIntoConstraints = false
        filesSection.addSubview(filesScrollView)

        filesEmptyLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        filesEmptyLabel.alignment = .center
        filesEmptyLabel.translatesAutoresizingMaskIntoConstraints = false
        filesEmptyLabel.isHidden = true
        filesSection.addSubview(filesEmptyLabel)

        NSLayoutConstraint.activate([
            filesHeaderBar.topAnchor.constraint(equalTo: filesSection.topAnchor),
            filesHeaderBar.leadingAnchor.constraint(equalTo: filesSection.leadingAnchor),
            filesHeaderBar.trailingAnchor.constraint(equalTo: filesSection.trailingAnchor),
            filesHeaderBar.heightAnchor.constraint(equalToConstant: 26),

            filesHeaderLabel.leadingAnchor.constraint(equalTo: filesHeaderBar.leadingAnchor, constant: PhasmSpacing.sm),
            filesHeaderLabel.centerYAnchor.constraint(equalTo: filesHeaderBar.centerYAnchor),
            filesCountLabel.trailingAnchor.constraint(equalTo: filesHeaderBar.trailingAnchor, constant: -PhasmSpacing.sm),
            filesCountLabel.centerYAnchor.constraint(equalTo: filesHeaderBar.centerYAnchor),

            filesHeaderSeparator.topAnchor.constraint(equalTo: filesHeaderBar.bottomAnchor),
            filesHeaderSeparator.leadingAnchor.constraint(equalTo: filesSection.leadingAnchor),
            filesHeaderSeparator.trailingAnchor.constraint(equalTo: filesSection.trailingAnchor),

            filesScrollView.topAnchor.constraint(equalTo: filesHeaderSeparator.bottomAnchor),
            filesScrollView.leadingAnchor.constraint(equalTo: filesSection.leadingAnchor),
            filesScrollView.trailingAnchor.constraint(equalTo: filesSection.trailingAnchor),
            filesScrollView.bottomAnchor.constraint(equalTo: filesSection.bottomAnchor),

            filesEmptyLabel.centerXAnchor.constraint(equalTo: filesScrollView.centerXAnchor),
            filesEmptyLabel.centerYAnchor.constraint(equalTo: filesScrollView.centerYAnchor),
        ])

        leftSplitView.addArrangedSubview(commitsSection)
        leftSplitView.addArrangedSubview(filesSection)

        // Right pane
        rightPane.translatesAutoresizingMaskIntoConstraints = false
        diffView.translatesAutoresizingMaskIntoConstraints = false
        diffView.onOpenFileAtLine = { [weak self] url, line in
            self?.onOpenFileAtLine?(url, line)
        }
        diffView.onSendReferenceToTerminal = { [weak self] reference, terminalTabID in
            self?.onSendReferenceToTerminal?(reference, terminalTabID)
        }
        diffView.onSelectPreviousFile = { [weak self] in
            self?.selectAdjacentFile(offset: -1)
        }
        diffView.onSelectNextFile = { [weak self] in
            self?.selectAdjacentFile(offset: 1)
        }

        noFileSelectedLabel.font = .systemFont(ofSize: 12.5, weight: .regular)
        noFileSelectedLabel.alignment = .center
        noFileSelectedLabel.translatesAutoresizingMaskIntoConstraints = false

        rightPane.addSubview(diffView)
        rightPane.addSubview(noFileSelectedLabel)
        NSLayoutConstraint.activate([
            diffView.topAnchor.constraint(equalTo: rightPane.topAnchor),
            diffView.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor),
            diffView.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor),
            diffView.bottomAnchor.constraint(equalTo: rightPane.bottomAnchor),

            noFileSelectedLabel.centerXAnchor.constraint(equalTo: rightPane.centerXAnchor),
            noFileSelectedLabel.centerYAnchor.constraint(equalTo: rightPane.centerYAnchor),
        ])

        mainSplitView.addArrangedSubview(leftSplitView)
        mainSplitView.addArrangedSubview(rightPane)
        mainSplitView.setHoldingPriority(.defaultLow + 10, forSubviewAt: 0)
        mainSplitView.setHoldingPriority(.defaultLow, forSubviewAt: 1)

        let leftMinWidth = leftSplitView.widthAnchor.constraint(greaterThanOrEqualToConstant: 210)
        leftMinWidth.priority = .defaultHigh
        let rightMinWidth = rightPane.widthAnchor.constraint(greaterThanOrEqualToConstant: 320)
        rightMinWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([leftMinWidth, rightMinWidth])

        mainSplitView.isHidden = true
        bodyContainer.addSubview(mainSplitView)
    }

    private func configureTableView(_ tableView: NSTableView, columnID: String) {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(columnID))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.backgroundColor = .clear
        tableView.intercellSpacing = NSSize(width: 0, height: 2)
        tableView.selectionHighlightStyle = .regular
        tableView.allowsEmptySelection = false
        tableView.allowsMultipleSelection = false
        tableView.focusRingType = .none
        tableView.delegate = self
        tableView.dataSource = self
    }

    private func setupConstraints() {
        NSLayoutConstraint.activate([
            headerBar.topAnchor.constraint(equalTo: topAnchor),
            headerBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerBar.heightAnchor.constraint(equalToConstant: 44),

            branchIcon.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: PhasmSpacing.sm),
            branchIcon.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            branchIcon.widthAnchor.constraint(equalToConstant: 14),
            branchIcon.heightAnchor.constraint(equalToConstant: 14),

            targetBranchLabel.leadingAnchor.constraint(equalTo: branchIcon.trailingAnchor, constant: 6),
            targetBranchLabel.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

            statusLabel.leadingAnchor.constraint(equalTo: targetBranchLabel.trailingAnchor, constant: 10),
            statusLabel.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

            pushButton.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -PhasmSpacing.sm),
            pushButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

            forcePushButton.trailingAnchor.constraint(equalTo: pushButton.leadingAnchor, constant: -6),
            forcePushButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

            refreshButton.trailingAnchor.constraint(equalTo: forcePushButton.leadingAnchor, constant: -6),
            refreshButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            refreshButton.widthAnchor.constraint(equalToConstant: 26),
            refreshButton.heightAnchor.constraint(equalToConstant: 26),

            headerSpinner.trailingAnchor.constraint(equalTo: refreshButton.leadingAnchor, constant: -8),
            headerSpinner.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: headerSpinner.leadingAnchor, constant: -8),

            headerSeparator.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            headerSeparator.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerSeparator.trailingAnchor.constraint(equalTo: trailingAnchor),

            bodyContainer.topAnchor.constraint(equalTo: headerSeparator.bottomAnchor),
            bodyContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            bodyContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            bodyContainer.bottomAnchor.constraint(equalTo: bottomAnchor),

            loadingContainer.topAnchor.constraint(equalTo: bodyContainer.topAnchor),
            loadingContainer.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            loadingContainer.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),
            loadingContainer.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor),

            errorContainer.topAnchor.constraint(equalTo: bodyContainer.topAnchor),
            errorContainer.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            errorContainer.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),
            errorContainer.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor),

            emptyContainer.topAnchor.constraint(equalTo: bodyContainer.topAnchor),
            emptyContainer.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            emptyContainer.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),
            emptyContainer.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor),

            mainSplitView.topAnchor.constraint(equalTo: bodyContainer.topAnchor),
            mainSplitView.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            mainSplitView.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),
            mainSplitView.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor),
        ])
    }

    private func applyAppearance() {
        let mainBg = PhasmColors.mainBackground.resolvedCGColor(in: self)
        let elevatedBg = PhasmColors.elevatedSurface.resolvedCGColor(in: self)

        layer?.backgroundColor = mainBg
        headerBar.layer?.backgroundColor = elevatedBg
        commitsHeaderBar.layer?.backgroundColor = elevatedBg
        filesHeaderBar.layer?.backgroundColor = elevatedBg

        branchIcon.contentTintColor = PhasmColors.accentBlue
        targetBranchLabel.textColor = PhasmColors.textPrimary
        statusLabel.textColor = PhasmColors.textSecondary

        commitsHeaderLabel.textColor = PhasmColors.textTertiary
        commitsCountLabel.textColor = PhasmColors.textTertiary
        filesHeaderLabel.textColor = PhasmColors.textTertiary
        filesCountLabel.textColor = PhasmColors.textTertiary

        loadingLabel.textColor = PhasmColors.textSecondary
        errorTitleLabel.textColor = PhasmColors.textPrimary
        errorMessageLabel.textColor = PhasmColors.textSecondary
        emptyTitleLabel.textColor = PhasmColors.textPrimary
        emptySubtitleLabel.textColor = PhasmColors.textSecondary
        filesEmptyLabel.textColor = PhasmColors.textSecondary
        noFileSelectedLabel.textColor = PhasmColors.textSecondary

        pushButton.refreshTheme()
    }

    private func updateHeader() {
        if let preview = state.preview {
            let suffix = preview.hasUpstream ? "" : " (new branch)"
            targetBranchLabel.stringValue = "\(preview.branch) → \(preview.targetDisplayName)\(suffix)"
            targetBranchLabel.toolTip = targetBranchLabel.stringValue

            if state.isPushing {
                statusLabel.stringValue = "Pushing…"
            } else if state.isLoading {
                statusLabel.stringValue = "Refreshing…"
            } else if preview.commits.isEmpty {
                statusLabel.stringValue = preview.hasUpstream ? "Up to date" : "New branch"
            } else {
                let count = preview.commits.count
                let word = count == 1 ? "commit" : "commits"
                statusLabel.stringValue = "\(count) \(word) to push"
            }
        } else if state.isLoading {
            targetBranchLabel.stringValue = "Push Preview"
            statusLabel.stringValue = "Loading…"
        } else {
            targetBranchLabel.stringValue = "Push Preview"
            statusLabel.stringValue = ""
        }

        if state.isPushing || (state.isLoading && state.preview != nil) {
            headerSpinner.startAnimation(nil)
        } else {
            headerSpinner.stopAnimation(nil)
        }

        refreshButton.isEnabled = !state.isLoading && !state.isPushing
        forcePushButton.isEnabled = state.canForcePush
        pushButton.isEnabled = state.canPush
        pushButton.title = state.isPushing ? "Pushing…" : "Push"
        pushButton.refreshTheme()
    }

    private func updateBodyVisibility() {
        let showLoading = state.isLoading && state.preview == nil
        let showError = !showLoading && state.errorMessage != nil && state.preview == nil
        let showEmpty = !showLoading && !showError && (state.preview?.commits.isEmpty ?? false)
        let showSplit = !showLoading && !showError && !showEmpty && state.preview != nil

        loadingContainer.isHidden = !showLoading
        if showLoading {
            loadingSpinner.startAnimation(nil)
        } else {
            loadingSpinner.stopAnimation(nil)
        }

        errorContainer.isHidden = !showError
        if showError {
            errorMessageLabel.stringValue = state.errorMessage ?? "Unknown error"
        }

        emptyContainer.isHidden = !showEmpty
        if showEmpty, let preview = state.preview {
            if preview.hasUpstream {
                emptyTitleLabel.stringValue = "Branch is up to date"
                emptySubtitleLabel.stringValue = "No unpushed commits for \(preview.targetDisplayName)."
            } else {
                emptyTitleLabel.stringValue = "Ready to publish \(preview.branch)"
                emptySubtitleLabel.stringValue = "Push will create \(preview.targetDisplayName) on \(preview.remote)."
            }
        }

        let wasSplitHidden = mainSplitView.isHidden
        mainSplitView.isHidden = !showSplit
        if showSplit, wasSplitHidden, !hasAppliedInitialSplitPositions {
            needsLayout = true
        }
    }

    private func syncTableSelections() {
        isSyncingSelection = true
        defer { isSyncingSelection = false }

        // Select commit row
        let targetCommitRow: Int?
        switch state.selection {
        case .allCommits:
            targetCommitRow = commitRowItems.isEmpty ? nil : 0
        case .commit(let hash):
            targetCommitRow = commitRowItems.firstIndex { item in
                if case .commit(let summary) = item {
                    return summary.hash == hash
                }
                return false
            }
        }

        if let targetCommitRow, commitsTableView.selectedRow != targetCommitRow {
            commitsTableView.selectRowIndexes(IndexSet(integer: targetCommitRow), byExtendingSelection: false)
        }

        // Select file row
        if let selectedPath = state.selectedFilePath,
           let fileRow = fileRowItems.firstIndex(where: { $0.path == selectedPath }) {
            if filesTableView.selectedRow != fileRow {
                filesTableView.selectRowIndexes(IndexSet(integer: fileRow), byExtendingSelection: false)
            }
        } else {
            filesTableView.deselectAll(nil)
        }
    }

    private func updateDiffPane() {
        guard let rootURL = currentWorkspaceRootURL,
              let selectedPath = state.selectedFilePath,
              let selectedIndex = fileRowItems.firstIndex(where: { $0.path == selectedPath })
        else {
            diffView.isHidden = true
            noFileSelectedLabel.isHidden = false
            return
        }

        diffView.isHidden = false
        noFileSelectedLabel.isHidden = true

        let fileURL = rootURL.appendingPathComponent(selectedPath).standardizedFileURL
        let cacheKey = state.selection.diffCacheKey(for: selectedPath)
        let cached = state.diffCache[cacheKey]

        let headerTitle: String
        let headerToolTip: String
        switch state.selection {
        case .allCommits:
            let count = state.preview?.commits.count ?? 0
            headerTitle = "\(fileURL.lastPathComponent) — All Commits (\(count))"
            headerToolTip = "\(selectedPath)\nAll unpushed commits"
        case .commit(let hash):
            if let commit = state.preview?.commits.first(where: { $0.hash == hash }) {
                headerTitle = "\(fileURL.lastPathComponent) — \(commit.shortHash): \(commit.subject)"
                headerToolTip = "\(selectedPath)\n\(commit.hash)\n\(commit.subject)"
            } else {
                headerTitle = "\(fileURL.lastPathComponent) — \(String(hash.prefix(7)))"
                headerToolTip = selectedPath
            }
        }

        diffView.update(
            tabID: currentTabID,
            workspaceRootURL: rootURL,
            fileURL: fileURL,
            fileName: fileURL.lastPathComponent,
            diff: cached?.diff,
            staged: false,
            isUntracked: false,
            isReadOnlyOverride: true,
            allowFileNavigationInReadOnly: true,
            customHeaderTitle: headerTitle,
            customHeaderToolTip: headerToolTip,
            isLoaded: cached != nil,
            errorMessage: cached?.errorMessage,
            canSelectPreviousFile: selectedIndex > 0,
            canSelectNextFile: selectedIndex + 1 < fileRowItems.count,
            fileReviewComments: [],
            totalWorkspaceReviewCommentCount: 0,
            availableTerminals: availableTerminals,
            preferredTerminalTabID: preferredTerminalTabID
        )
    }

    private func selectAdjacentFile(offset: Int) {
        guard let selectedPath = state.selectedFilePath,
              let currentIndex = fileRowItems.firstIndex(where: { $0.path == selectedPath })
        else { return }
        let nextIndex = currentIndex + offset
        guard fileRowItems.indices.contains(nextIndex) else { return }
        onSelectFile?(fileRowItems[nextIndex].path)
    }

    @objc private func refreshTapped() {
        onRefresh?()
    }

    @objc private func pushTapped() {
        onPush?()
    }

    @objc private func forcePushTapped() {
        onForcePush?()
    }
}

extension PushPreviewContentView: NSSplitViewDelegate {
    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        if splitView === mainSplitView {
            return 210
        }
        return 110
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        if splitView === mainSplitView {
            return max(240, min(420, splitView.bounds.width * 0.42))
        }
        return max(120, splitView.bounds.height - 110)
    }
}

extension PushPreviewContentView: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        if tableView === commitsTableView {
            return commitRowItems.count
        }
        return fileRowItems.count
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        PhasmRoundedSelectionRowView(horizontalInset: 6, verticalInset: 1, cornerRadius: PhasmRadius.s)
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if tableView === commitsTableView {
            return 42
        }
        return 26
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if tableView === commitsTableView {
            guard commitRowItems.indices.contains(row) else { return nil }
            let identifier = NSUserInterfaceItemIdentifier("PushPreviewCommitCell")
            let cell = (tableView.makeView(withIdentifier: identifier, owner: self) as? PushPreviewCommitCellView)
                ?? PushPreviewCommitCellView(identifier: identifier)
            switch commitRowItems[row] {
            case .allCommits(let commitCount, let fileCount):
                cell.configureAllCommits(commitCount: commitCount, fileCount: fileCount)
            case .commit(let summary):
                cell.configureCommit(summary)
            }
            return cell
        }

        guard fileRowItems.indices.contains(row) else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("PushPreviewFileCell")
        let cell = (tableView.makeView(withIdentifier: identifier, owner: self) as? PushPreviewFileCellView)
            ?? PushPreviewFileCellView(identifier: identifier)
        let change = fileRowItems[row]
        let fileURL = (currentWorkspaceRootURL ?? URL(fileURLWithPath: "/"))
            .appendingPathComponent(change.path)
            .standardizedFileURL
        cell.configure(change: change, fileURL: fileURL, isDark: PhasmIcons.isDark(for: self))
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isSyncingSelection, let tableView = notification.object as? NSTableView else { return }
        let row = tableView.selectedRow
        guard row >= 0 else { return }

        if tableView === commitsTableView {
            guard commitRowItems.indices.contains(row) else { return }
            switch commitRowItems[row] {
            case .allCommits:
                onSelectScope?(.allCommits)
            case .commit(let summary):
                onSelectScope?(.commit(hash: summary.hash))
            }
        } else if tableView === filesTableView {
            guard fileRowItems.indices.contains(row) else { return }
            onSelectFile?(fileRowItems[row].path)
        }
    }
}

@MainActor
private final class PushPreviewCommitCellView: NSTableCellView {
    private let iconView = NSImageView()
    private let hashLabel = NSTextField(labelWithString: "")
    private let titleLabel = NSTextField(labelWithString: "")
    private let metaLabel = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        hashLabel.font = .monospacedSystemFont(ofSize: 10.5, weight: .medium)
        hashLabel.setContentHuggingPriority(.required, for: .horizontal)
        hashLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        hashLabel.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 12, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        metaLabel.font = .systemFont(ofSize: 10.5, weight: .regular)
        metaLabel.lineBreakMode = .byTruncatingTail
        metaLabel.translatesAutoresizingMaskIntoConstraints = false

        let topRow = NSStackView(views: [iconView, hashLabel, titleLabel])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 5
        topRow.detachesHiddenViews = true
        topRow.translatesAutoresizingMaskIntoConstraints = false

        addSubview(topRow)
        addSubview(metaLabel)

        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 13),
            iconView.heightAnchor.constraint(equalToConstant: 13),

            topRow.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            topRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            topRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),

            metaLabel.topAnchor.constraint(equalTo: topRow.bottomAnchor, constant: 2),
            metaLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            metaLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configureAllCommits(commitCount: Int, fileCount: Int) {
        iconView.image = PhasmIcons.lucide("layers", size: 12, fallbackSymbol: "square.stack.3d.up")
        iconView.contentTintColor = PhasmColors.accentBlue
        iconView.isHidden = false
        hashLabel.isHidden = true
        titleLabel.stringValue = "All Commits (\(commitCount))"
        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = PhasmColors.textPrimary
        let fileWord = fileCount == 1 ? "file" : "files"
        metaLabel.stringValue = "\(fileCount) changed \(fileWord)"
        metaLabel.textColor = PhasmColors.textSecondary
        toolTip = "Aggregate diff across all \(commitCount) unpushed commits"
    }

    func configureCommit(_ commit: GitCommitSummary) {
        iconView.isHidden = true
        hashLabel.isHidden = false
        hashLabel.stringValue = commit.shortHash
        hashLabel.textColor = PhasmColors.accentBlue
        titleLabel.stringValue = commit.subject
        titleLabel.font = .systemFont(ofSize: 12, weight: .medium)
        titleLabel.textColor = PhasmColors.textPrimary
        metaLabel.stringValue = "\(commit.authorName) • \(commit.relativeDate)"
        metaLabel.textColor = PhasmColors.textSecondary
        toolTip = "\(commit.hash)\n\(commit.subject)\n\(commit.authorName) • \(commit.relativeDate)"
    }
}

@MainActor
private final class PushPreviewFileCellView: NSTableCellView {
    private let badgeLabel = NSTextField(labelWithString: "")
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let dirLabel = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        badgeLabel.font = .monospacedSystemFont(ofSize: 10.5, weight: .bold)
        badgeLabel.alignment = .center
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false

        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = .systemFont(ofSize: 12, weight: .regular)
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        nameLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        dirLabel.font = .systemFont(ofSize: 11, weight: .regular)
        dirLabel.lineBreakMode = .byTruncatingHead
        dirLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        dirLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        dirLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(badgeLabel)
        addSubview(iconView)
        addSubview(nameLabel)
        addSubview(dirLabel)

        NSLayoutConstraint.activate([
            badgeLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            badgeLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            badgeLabel.widthAnchor.constraint(equalToConstant: 14),

            iconView.leadingAnchor.constraint(equalTo: badgeLabel.trailingAnchor, constant: 5),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 14),
            iconView.heightAnchor.constraint(equalToConstant: 14),

            nameLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 5),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            dirLabel.leadingAnchor.constraint(equalTo: nameLabel.trailingAnchor, constant: 6),
            dirLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            dirLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(change: GitCommitFileChange, fileURL: URL, isDark: Bool) {
        let (code, color) = statusBadge(for: change.status)
        badgeLabel.stringValue = code
        badgeLabel.textColor = color

        iconView.image = PhasmIcons.fileIcon(for: fileURL, isDirectory: false, isDark: isDark, size: 14)

        let nsPath = change.path as NSString
        let fileName = nsPath.lastPathComponent
        let dirPath = nsPath.deletingLastPathComponent

        nameLabel.stringValue = fileName
        nameLabel.textColor = PhasmColors.textPrimary
        if dirPath.isEmpty || dirPath == "." {
            dirLabel.stringValue = ""
            dirLabel.isHidden = true
        } else {
            dirLabel.stringValue = dirPath
            dirLabel.textColor = PhasmColors.textTertiary
            dirLabel.isHidden = false
        }

        if let previousPath = change.previousPath {
            toolTip = "\(previousPath) → \(change.path)"
        } else {
            toolTip = change.path
        }
    }

    private func statusBadge(for kind: GitFileChangeKind) -> (String, NSColor) {
        switch kind {
        case .added:
            return ("A", PhasmColors.gitAdded)
        case .modified:
            return ("M", PhasmColors.gitModified)
        case .deleted:
            return ("D", PhasmColors.gitDeleted)
        case .renamed:
            return ("R", PhasmColors.accentBlue)
        case .copied:
            return ("C", PhasmColors.accentBlue)
        case .typeChanged:
            return ("T", PhasmColors.gitModified)
        case .untracked:
            return ("?", PhasmColors.gitAdded)
        case .unmerged:
            return ("U", PhasmColors.gitDeleted)
        }
    }
}

@MainActor
private final class PushPrimaryButton: NSButton {
    private var isHovered = false
    private var hoverTrackingArea: NSTrackingArea?

    init(title: String) {
        super.init(frame: .zero)
        self.title = title
        font = .systemFont(ofSize: 12, weight: .semibold)
        isBordered = false
        bezelStyle = .regularSquare
        focusRingType = .none
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.s
        translatesAutoresizingMaskIntoConstraints = false
        refreshTheme()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(width: max(68, base.width + 24), height: max(26, base.height + 8))
    }

    override var isEnabled: Bool {
        didSet { refreshTheme() }
    }

    override var title: String {
        didSet {
            invalidateIntrinsicContentSize()
            refreshTheme()
        }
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
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        refreshTheme()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        refreshTheme()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshTheme()
    }

    func refreshTheme() {
        let bg: NSColor
        if !isEnabled {
            bg = PhasmColors.pillFill
        } else if isHovered {
            bg = PhasmColors.accentBlue.withAlphaComponent(0.88)
        } else {
            bg = PhasmColors.accentBlue
        }
        layer?.backgroundColor = bg.resolvedCGColor(in: self)

        let textColor: NSColor = isEnabled ? .white : PhasmColors.textTertiary
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: font ?? NSFont.systemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: textColor,
                .paragraphStyle: paragraph,
            ]
        )
    }
}
