import AppKit
import PhasmCore

enum DiffViewMode: Int {
    case unified = 0
    case sideBySide = 1
}

struct DiffTerminalTarget: Equatable {
    let tabID: UUID
    let title: String
}

struct DiffCommitContext: Equatable {
    let commitHash: String
    let shortHash: String
    let subject: String
}

struct CachedDiffEntry {
    let diff: GitFileDiff?
    let isUntracked: Bool
    let errorMessage: String?

    init(diff: GitFileDiff?, isUntracked: Bool = false, errorMessage: String? = nil) {
        self.diff = diff
        self.isUntracked = isUntracked
        self.errorMessage = errorMessage
    }
}

@MainActor
final class DiffContentView: NSView, PhasmThemeRefreshable {
    var onStageHunk: ((GitFileDiff, Int) -> Void)?
    var onUnstageHunk: ((GitFileDiff, Int) -> Void)?
    var onRevertHunk: ((GitFileDiff, Int) -> Void)?
    var onOpenFileAtLine: ((URL, Int) -> Void)?
    var onSelectPreviousFile: (() -> Void)?
    var onSelectNextFile: (() -> Void)?
    var onSwapCompareFiles: (() -> Void)?
    var onAddReviewComment: ((InlineReviewComment) -> Void)?
    var onUpdateReviewComment: ((UUID, String) -> Void)?
    var onDeleteReviewComment: ((UUID) -> Void)?
    var onClearReviewComments: (() -> Void)?
    var onSendReviewToTerminal: ((UUID?) -> Void)?
    var onSendReferenceToTerminal: ((String, UUID) -> Void)?
    var onSendCommitToAgent: ((DiffCommitContext, URL, Int?) -> Void)?

    private let headerBar = NSView()
    private let headerSeparator = PhasmHairlineView(orientation: .horizontal)
    private let reviewBar = NSView()
    private let reviewBarSeparator = PhasmHairlineView(orientation: .horizontal)
    private let reviewSummaryLabel = NSTextField(labelWithString: "")
    private let clearReviewButton = PhasmPillButton(
        title: "Clear",
        fontSize: 11,
        cornerRadius: PhasmRadius.s,
        horizontalPadding: 8,
        verticalPadding: 2,
        toolTip: "Clear All Pending Review Comments"
    )
    private let sendReviewButton = PhasmPillButton(
        title: "Send Review → Agent",
        fontSize: 11,
        cornerRadius: PhasmRadius.s,
        horizontalPadding: 10,
        verticalPadding: 2,
        toolTip: "Send Pending Review Comments to Terminal"
    )
    private var reviewBarHeightConstraint: NSLayoutConstraint?

    private let headerLabel = PhasmSelectablePathLabel()
    private let prevFileButton = PhasmHoverButton(
        symbolName: "chevron.up",
        lucideName: "chevron-up",
        iconSize: 13,
        pointSize: 11.5,
        weight: .medium,
        cornerRadius: PhasmRadius.s,
        toolTip: "Previous File"
    )
    private let nextFileButton = PhasmHoverButton(
        symbolName: "chevron.down",
        lucideName: "chevron-down",
        iconSize: 13,
        pointSize: 11.5,
        weight: .medium,
        cornerRadius: PhasmRadius.s,
        toolTip: "Next File"
    )
    private let fileNavSeparator = PhasmHairlineView(orientation: .vertical)
    private let hunkIndicatorLabel = NSTextField(labelWithString: "0/0")
    private let prevButton = PhasmHoverButton(
        symbolName: "chevron.left",
        lucideName: "chevron-left",
        iconSize: 13,
        pointSize: 11.5,
        weight: .medium,
        cornerRadius: PhasmRadius.s,
        toolTip: "Previous Change (Shift+F7)"
    )
    private let nextButton = PhasmHoverButton(
        symbolName: "chevron.right",
        lucideName: "chevron-right",
        iconSize: 13,
        pointSize: 11.5,
        weight: .medium,
        cornerRadius: PhasmRadius.s,
        toolTip: "Next Change (F7)"
    )
    private let swapButton = PhasmPillButton(
        title: "Swap",
        symbolName: "arrow.left.arrow.right",
        lucideName: "arrow-left-right",
        iconSize: 12,
        symbolPointSize: 11,
        fontSize: 11.5,
        cornerRadius: PhasmRadius.s,
        horizontalPadding: 8,
        verticalPadding: 3,
        toolTip: "Swap Left and Right Files"
    )
    private let sendCommitButton = PhasmPillButton(
        title: "Send Commit to Agent",
        symbolName: "paperplane",
        lucideName: "send",
        iconSize: 11.5,
        symbolPointSize: 10.5,
        fontSize: 11.5,
        cornerRadius: PhasmRadius.s,
        horizontalPadding: 8,
        verticalPadding: 3,
        toolTip: "Send Commit Reference to Preferred Terminal"
    )
    private let openFileButton = PhasmPillButton(
        title: "Open",
        symbolName: "arrow.up.right.square",
        lucideName: "external-link",
        iconSize: 12,
        symbolPointSize: 11,
        fontSize: 11.5,
        cornerRadius: PhasmRadius.s,
        horizontalPadding: 8,
        verticalPadding: 3,
        toolTip: "Open File at Selected Hunk"
    )
    private let modeControl = DiffModeSegmentedControl()

    private let scrollView = NSScrollView()
    private let stackView = NSStackView()
    private let emptyLabel = NSTextField(labelWithString: "No diff hunks")

    private var viewMode: DiffViewMode = .unified
    private var selectedHunkIndex: Int = 0
    private var hunkCards: [DiffHunkCardView] = []
    private var unmatchedCommentsCard: DiffUnmatchedCommentsCardView?
    private var renderGeneration: UInt64 = 0
    private var renderTask: Task<Void, Never>?

    private var currentTabID: UUID?
    private var currentWorkspaceRootURL: URL?
    private var currentFileURL: URL?
    private var currentCompareLeftURL: URL?
    private var currentCommitContext: DiffCommitContext?
    private var currentFileName: String = ""
    private var currentDiff: GitFileDiff?
    private var currentStaged: Bool = false
    private var currentIsUntracked: Bool = false
    private var currentIsLoaded: Bool = true
    private var currentErrorMessage: String?
    private var canSelectPreviousFile: Bool = false
    private var canSelectNextFile: Bool = false
    private var currentFileComments: [InlineReviewComment] = []
    private var totalWorkspaceCommentCount: Int = 0
    private var availableTerminals: [DiffTerminalTarget] = []
    private var preferredTerminalTabID: UUID?
    private var currentReadOnlyOverride: Bool = false
    private var currentAllowFileNavigationInReadOnly: Bool = false
    private var currentAllowInlineReviewInReadOnly: Bool = false
    private var currentCustomHeaderTitle: String?
    private var currentCustomHeaderToolTip: String?

    private var isCompareMode: Bool { currentCompareLeftURL != nil }
    private var isReadOnlyMode: Bool { isCompareMode || currentCommitContext != nil || currentReadOnlyOverride }
    private var isInlineReviewEnabled: Bool { !isReadOnlyMode || currentAllowInlineReviewInReadOnly }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        headerBar.wantsLayer = true
        headerBar.translatesAutoresizingMaskIntoConstraints = false

        reviewBar.wantsLayer = true
        reviewBar.translatesAutoresizingMaskIntoConstraints = false
        reviewBar.isHidden = true
        reviewBarSeparator.isHidden = true

        reviewSummaryLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        reviewSummaryLabel.textColor = PhasmColors.textSecondary
        reviewSummaryLabel.lineBreakMode = .byTruncatingTail
        reviewSummaryLabel.translatesAutoresizingMaskIntoConstraints = false
        reviewSummaryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        clearReviewButton.target = self
        clearReviewButton.action = #selector(clearReviewTapped)

        sendReviewButton.target = self
        sendReviewButton.action = #selector(sendReviewTapped)

        reviewBar.addSubview(reviewSummaryLabel)
        reviewBar.addSubview(clearReviewButton)
        reviewBar.addSubview(sendReviewButton)

        headerLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        headerLabel.textColor = PhasmColors.textPrimary

        hunkIndicatorLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        hunkIndicatorLabel.textColor = PhasmColors.textSecondary
        hunkIndicatorLabel.translatesAutoresizingMaskIntoConstraints = false
        hunkIndicatorLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        prevFileButton.target = self
        prevFileButton.action = #selector(prevFileTapped)

        nextFileButton.target = self
        nextFileButton.action = #selector(nextFileTapped)

        prevButton.target = self
        prevButton.action = #selector(prevTapped)

        nextButton.target = self
        nextButton.action = #selector(nextTapped)

        swapButton.target = self
        swapButton.action = #selector(swapTapped)
        swapButton.isHidden = true

        sendCommitButton.target = self
        sendCommitButton.action = #selector(sendCommitTapped)
        sendCommitButton.isHidden = true

        openFileButton.target = self
        openFileButton.action = #selector(openFileTapped)

        modeControl.selectedMode = viewMode
        modeControl.onModeChanged = { [weak self] mode in
            guard let self, self.viewMode != mode else { return }
            self.viewMode = mode
            self.renderCurrentDiff()
        }

        let controlsStack = NSStackView(views: [
            prevFileButton,
            nextFileButton,
            fileNavSeparator,
            hunkIndicatorLabel,
            prevButton,
            nextButton,
            swapButton,
            sendCommitButton,
            openFileButton,
            modeControl,
        ])
        controlsStack.orientation = .horizontal
        controlsStack.alignment = .centerY
        controlsStack.spacing = 6
        controlsStack.translatesAutoresizingMaskIntoConstraints = false
        controlsStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        controlsStack.setContentHuggingPriority(.required, for: .horizontal)

        headerBar.addSubview(headerLabel)
        headerBar.addSubview(controlsStack)

        stackView.orientation = .vertical
        stackView.alignment = .leading
        stackView.spacing = PhasmSpacing.sm
        stackView.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 16, right: 12)
        stackView.translatesAutoresizingMaskIntoConstraints = false

        let documentView = FlippedDocumentView()
        documentView.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(stackView)

        scrollView.documentView = documentView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = PhasmColors.mainBackground
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        emptyLabel.font = .systemFont(ofSize: 12.5, weight: .regular)
        emptyLabel.textColor = PhasmColors.textSecondary
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        addSubview(headerBar)
        addSubview(headerSeparator)
        addSubview(reviewBar)
        addSubview(reviewBarSeparator)
        addSubview(scrollView)
        addSubview(emptyLabel)

        let reviewBarHeight = reviewBar.heightAnchor.constraint(equalToConstant: 0)
        reviewBarHeightConstraint = reviewBarHeight

        NSLayoutConstraint.activate([
            headerBar.topAnchor.constraint(equalTo: topAnchor),
            headerBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerBar.heightAnchor.constraint(equalToConstant: 36),

            headerLabel.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: PhasmSpacing.sm),
            headerLabel.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

            controlsStack.leadingAnchor.constraint(greaterThanOrEqualTo: headerLabel.trailingAnchor, constant: PhasmSpacing.s),
            controlsStack.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -PhasmSpacing.sm),
            controlsStack.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

            prevFileButton.widthAnchor.constraint(equalToConstant: 24),
            prevFileButton.heightAnchor.constraint(equalToConstant: 24),
            nextFileButton.widthAnchor.constraint(equalToConstant: 24),
            nextFileButton.heightAnchor.constraint(equalToConstant: 24),
            fileNavSeparator.widthAnchor.constraint(equalToConstant: 1),
            fileNavSeparator.heightAnchor.constraint(equalToConstant: 14),
            prevButton.widthAnchor.constraint(equalToConstant: 24),
            prevButton.heightAnchor.constraint(equalToConstant: 24),
            nextButton.widthAnchor.constraint(equalToConstant: 24),
            nextButton.heightAnchor.constraint(equalToConstant: 24),

            headerSeparator.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            headerSeparator.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerSeparator.trailingAnchor.constraint(equalTo: trailingAnchor),

            reviewBar.topAnchor.constraint(equalTo: headerSeparator.bottomAnchor),
            reviewBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            reviewBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            reviewBarHeight,

            reviewSummaryLabel.leadingAnchor.constraint(equalTo: reviewBar.leadingAnchor, constant: PhasmSpacing.sm),
            reviewSummaryLabel.centerYAnchor.constraint(equalTo: reviewBar.centerYAnchor),

            sendReviewButton.trailingAnchor.constraint(equalTo: reviewBar.trailingAnchor, constant: -PhasmSpacing.sm),
            sendReviewButton.centerYAnchor.constraint(equalTo: reviewBar.centerYAnchor),

            clearReviewButton.trailingAnchor.constraint(equalTo: sendReviewButton.leadingAnchor, constant: -6),
            clearReviewButton.centerYAnchor.constraint(equalTo: reviewBar.centerYAnchor),
            reviewSummaryLabel.trailingAnchor.constraint(lessThanOrEqualTo: clearReviewButton.leadingAnchor, constant: -8),

            reviewBarSeparator.topAnchor.constraint(equalTo: reviewBar.bottomAnchor),
            reviewBarSeparator.leadingAnchor.constraint(equalTo: leadingAnchor),
            reviewBarSeparator.trailingAnchor.constraint(equalTo: trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: reviewBarSeparator.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

            stackView.topAnchor.constraint(equalTo: documentView.topAnchor),
            stackView.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: documentView.trailingAnchor),
            stackView.bottomAnchor.constraint(equalTo: documentView.bottomAnchor),
            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
        ])

        applyAppearance()
        updateNavigationControls()
        updateReviewBar()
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
        let mainBackground = PhasmColors.mainBackground.resolvedColor(in: self)
        layer?.backgroundColor = mainBackground.cgColor
        headerBar.layer?.backgroundColor = PhasmColors.mainBackground.resolvedCGColor(in: headerBar)
        reviewBar.layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedCGColor(in: reviewBar)
        scrollView.backgroundColor = mainBackground
        scrollView.contentView.backgroundColor = mainBackground
        headerLabel.textColor = PhasmColors.textPrimary
        hunkIndicatorLabel.textColor = PhasmColors.textSecondary
        reviewSummaryLabel.textColor = PhasmColors.textSecondary
        emptyLabel.textColor = PhasmColors.textSecondary
    }

    func update(
        tabID: UUID,
        workspaceRootURL: URL?,
        fileURL: URL,
        fileName: String,
        diff: GitFileDiff?,
        staged: Bool,
        isUntracked: Bool,
        compareLeftURL: URL? = nil,
        commitContext: DiffCommitContext? = nil,
        isReadOnlyOverride: Bool = false,
        allowFileNavigationInReadOnly: Bool = false,
        allowInlineReviewInReadOnly: Bool = false,
        customHeaderTitle: String? = nil,
        customHeaderToolTip: String? = nil,
        isLoaded: Bool = true,
        errorMessage: String? = nil,
        canSelectPreviousFile: Bool = false,
        canSelectNextFile: Bool = false,
        fileReviewComments: [InlineReviewComment],
        totalWorkspaceReviewCommentCount: Int,
        availableTerminals: [DiffTerminalTarget],
        preferredTerminalTabID: UUID?
    ) {
        let isNewTab = currentTabID != tabID
        let isNewFile = currentFileURL != fileURL
            || currentCompareLeftURL != compareLeftURL
            || currentCommitContext != commitContext
            || currentCustomHeaderTitle != customHeaderTitle
            || currentStaged != staged
        let needsRerender = isNewTab
            || currentWorkspaceRootURL != workspaceRootURL
            || isNewFile
            || currentFileName != fileName
            || currentDiff != diff
            || currentIsUntracked != isUntracked
            || currentIsLoaded != isLoaded
            || currentErrorMessage != errorMessage
            || currentFileComments != fileReviewComments
            || currentReadOnlyOverride != isReadOnlyOverride
            || currentAllowInlineReviewInReadOnly != allowInlineReviewInReadOnly
            || currentCustomHeaderToolTip != customHeaderToolTip

        currentTabID = tabID
        currentWorkspaceRootURL = workspaceRootURL
        currentFileURL = fileURL
        currentCompareLeftURL = compareLeftURL
        currentCommitContext = commitContext
        currentReadOnlyOverride = isReadOnlyOverride
        currentAllowFileNavigationInReadOnly = allowFileNavigationInReadOnly
        currentAllowInlineReviewInReadOnly = allowInlineReviewInReadOnly
        currentCustomHeaderTitle = customHeaderTitle
        currentCustomHeaderToolTip = customHeaderToolTip
        currentFileName = fileName
        currentDiff = diff
        currentStaged = staged
        currentIsUntracked = isUntracked
        currentIsLoaded = isLoaded
        currentErrorMessage = errorMessage
        self.canSelectPreviousFile = canSelectPreviousFile
        self.canSelectNextFile = canSelectNextFile
        currentFileComments = fileReviewComments
        totalWorkspaceCommentCount = totalWorkspaceReviewCommentCount
        self.availableTerminals = availableTerminals
        self.preferredTerminalTabID = preferredTerminalTabID

        if isNewTab || isNewFile {
            selectedHunkIndex = 0
        }

        let compareMode = isCompareMode
        let readOnly = isReadOnlyMode
        let showFileNav = !readOnly || allowFileNavigationInReadOnly
        prevFileButton.isHidden = !showFileNav
        nextFileButton.isHidden = !showFileNav
        fileNavSeparator.isHidden = !showFileNav
        swapButton.isHidden = !compareMode
        sendCommitButton.isHidden = (commitContext == nil)
        openFileButton.toolTip = compareMode ? "Open Both Files at Selected Hunk" : "Open File at Selected Hunk"

        prevFileButton.isEnabled = showFileNav && canSelectPreviousFile
        nextFileButton.isEnabled = showFileNav && canSelectNextFile
        updateReviewBar()
        if needsRerender {
            renderCurrentDiff(preserveComposers: !(isNewTab || isNewFile))
        }
    }

    var hunkProgress: (current: Int, total: Int)? {
        guard let count = currentDiff?.hunks.count, count > 0 else { return nil }
        return (selectedHunkIndex + 1, count)
    }

    func selectNextHunk() {
        guard !hunkCards.isEmpty else { return }
        selectedHunkIndex = min(selectedHunkIndex + 1, hunkCards.count - 1)
        updateSelectionState(scrollToActive: true)
    }

    func selectPreviousHunk() {
        guard !hunkCards.isEmpty else { return }
        selectedHunkIndex = max(selectedHunkIndex - 1, 0)
        updateSelectionState(scrollToActive: true)
    }

    private func clearRenderedCards() {
        stackView.arrangedSubviews.forEach {
            stackView.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        hunkCards.removeAll()
        unmatchedCommentsCard = nil
    }

    private func renderCurrentDiff(preserveComposers: Bool = true) {
        renderTask?.cancel()
        renderTask = nil
        renderGeneration &+= 1
        let generation = renderGeneration

        let savedNewCommentDraft: DiffHunkCardView.ActiveComposerDraft?
        let savedEditCommentDraft: DiffReviewCommentRowView.ActiveEditDraft?
        if preserveComposers {
            savedNewCommentDraft = hunkCards.compactMap { $0.captureActiveComposerDraft() }.first
            savedEditCommentDraft = hunkCards.compactMap { $0.captureActiveEditDraft() }.first
                ?? unmatchedCommentsCard?.captureActiveEditDraft()
        } else {
            savedNewCommentDraft = nil
            savedEditCommentDraft = nil
        }

        let compareLeftURL = currentCompareLeftURL
        let compareMode = compareLeftURL != nil
        let commitContext = currentCommitContext
        let readOnlyMode = isReadOnlyMode
        let inlineReviewEnabled = isInlineReviewEnabled
        let nextHeaderTitle: String
        let nextHeaderToolTip: String
        if let customHeaderTitle = currentCustomHeaderTitle {
            nextHeaderTitle = customHeaderTitle
            nextHeaderToolTip = currentCustomHeaderToolTip ?? customHeaderTitle
        } else if let leftURL = compareLeftURL, let rightURL = currentFileURL {
            let leftDisplay = FileTreeOperations.formatCopyPath(
                leftURL,
                style: .relativePath,
                rootURL: currentWorkspaceRootURL
            )
            let rightDisplay = FileTreeOperations.formatCopyPath(
                rightURL,
                style: .relativePath,
                rootURL: currentWorkspaceRootURL
            )
            nextHeaderTitle = "\(leftDisplay) ↔ \(rightDisplay)"
            nextHeaderToolTip = nextHeaderTitle
        } else if let commitContext {
            nextHeaderTitle = "\(currentFileName) — \(commitContext.shortHash): \(commitContext.subject)"
            nextHeaderToolTip = "\(commitContext.commitHash)\n\(commitContext.subject)"
        } else {
            let modeTitle = currentStaged ? "Staged" : (currentIsUntracked ? "Untracked" : "Unstaged")
            nextHeaderTitle = "\(currentFileName) — \(modeTitle)"
            nextHeaderToolTip = nextHeaderTitle
        }
        if headerLabel.stringValue != nextHeaderTitle {
            headerLabel.stringValue = nextHeaderTitle
        }
        if headerLabel.toolTip != nextHeaderToolTip {
            headerLabel.toolTip = nextHeaderToolTip
        }

        let hunks = currentDiff?.hunks ?? []
        guard let diff = currentDiff, !hunks.isEmpty else {
            clearRenderedCards()
            selectedHunkIndex = 0
            if let errorMessage = currentErrorMessage {
                emptyLabel.stringValue = errorMessage
            } else if currentDiff?.isBinary == true {
                emptyLabel.stringValue = "Binary files differ"
            } else if compareMode {
                emptyLabel.stringValue = currentIsLoaded ? "Files are identical" : "Comparing files..."
            } else if commitContext != nil {
                emptyLabel.stringValue = currentIsLoaded ? "No diff hunks" : "Loading commit diff..."
            } else if readOnlyMode {
                emptyLabel.stringValue = currentIsLoaded ? "No diff hunks" : "Loading diff..."
            } else {
                emptyLabel.stringValue = "No diff hunks"
            }
            if !inlineReviewEnabled || currentFileComments.isEmpty {
                emptyLabel.isHidden = false
            } else {
                emptyLabel.isHidden = true
                addUnmatchedCommentsCard(currentFileComments)
                if let savedEditCommentDraft {
                    unmatchedCommentsCard?.restoreActiveEditDraft(savedEditCommentDraft)
                }
            }
            updateNavigationControls()
            return
        }

        if !preserveComposers {
            clearRenderedCards()
        }

        emptyLabel.isHidden = true
        selectedHunkIndex = min(max(0, selectedHunkIndex), hunks.count - 1)
        updateNavigationControls()

        let fileURL = currentFileURL ?? URL(fileURLWithPath: currentFileName)
        let workspaceRootURL = currentWorkspaceRootURL
        let staged = currentStaged
        let isUntracked = currentIsUntracked
        let viewMode = self.viewMode
        let fileComments = currentFileComments
        let relativePath = FileTreeOperations.formatCopyPath(
            fileURL,
            style: .relativePath,
            rootURL: workspaceRootURL
        )
        let syntaxLanguage = EditorLanguageInfo.detect(
            for: fileURL,
            firstLine: diff.firstLineContent
        ).syntax

        renderTask = Task { [weak self] in
            let sideBySideRowsByHunk: [[GitSideBySideRow]]
            if viewMode == .sideBySide {
                sideBySideRowsByHunk = await Task.detached(priority: .userInitiated) {
                    var rowsByHunk: [[GitSideBySideRow]] = []
                    rowsByHunk.reserveCapacity(hunks.count)
                    for hunk in hunks {
                        if Task.isCancelled { return [] }
                        rowsByHunk.append(hunk.sideBySideRows())
                    }
                    return rowsByHunk
                }.value
            } else {
                sideBySideRowsByHunk = Array(repeating: [], count: hunks.count)
            }

            guard !Task.isCancelled else { return }

            let tokenStreamsByHunk: [DiffHunkTokenStreams?]
            if let syntaxLanguage {
                tokenStreamsByHunk = await TextMateGrammarStore.shared.tokenizeHunksAsync(
                    hunks,
                    language: syntaxLanguage
                )
            } else {
                tokenStreamsByHunk = Array(repeating: nil, count: hunks.count)
            }

            guard let self,
                  !Task.isCancelled,
                  self.renderGeneration == generation
            else {
                return
            }

            self.renderTask = nil
            self.applyRenderedDiff(
                diff: diff,
                fileURL: fileURL,
                leftFileURL: compareLeftURL,
                workspaceRootURL: workspaceRootURL,
                relativePath: relativePath,
                staged: staged,
                isUntracked: isUntracked,
                isReadOnlyCompare: readOnlyMode,
                allowInlineReview: inlineReviewEnabled,
                viewMode: viewMode,
                fileComments: inlineReviewEnabled ? fileComments : [],
                sideBySideRowsByHunk: sideBySideRowsByHunk,
                tokenStreamsByHunk: tokenStreamsByHunk,
                savedNewCommentDraft: inlineReviewEnabled ? savedNewCommentDraft : nil,
                savedEditCommentDraft: inlineReviewEnabled ? savedEditCommentDraft : nil
            )
        }
    }

    private func applyRenderedDiff(
        diff: GitFileDiff,
        fileURL: URL,
        leftFileURL: URL?,
        workspaceRootURL: URL?,
        relativePath: String,
        staged: Bool,
        isUntracked: Bool,
        isReadOnlyCompare: Bool,
        allowInlineReview: Bool,
        viewMode: DiffViewMode,
        fileComments: [InlineReviewComment],
        sideBySideRowsByHunk: [[GitSideBySideRow]],
        tokenStreamsByHunk: [DiffHunkTokenStreams?],
        savedNewCommentDraft: DiffHunkCardView.ActiveComposerDraft?,
        savedEditCommentDraft: DiffReviewCommentRowView.ActiveEditDraft?
    ) {
        clearRenderedCards()

        let hunks = diff.hunks
        emptyLabel.isHidden = true
        selectedHunkIndex = min(max(0, selectedHunkIndex), hunks.count - 1)

        var commentsByHunk: [[InlineReviewComment]] = Array(repeating: [], count: hunks.count)
        var unmatchedComments: [InlineReviewComment] = []

        for comment in fileComments {
            if let hunkHeader = comment.hunkHeader,
               let matchIndex = hunks.firstIndex(where: { $0.header == hunkHeader }) {
                commentsByHunk[matchIndex].append(comment)
            } else if let overlapIndex = hunks.firstIndex(where: { Self.hunk($0, contains: comment) }) {
                commentsByHunk[overlapIndex].append(comment)
            } else {
                unmatchedComments.append(comment)
            }
        }

        let themeSignature = DiffHunkCardView.resolveThemeSignature(for: self)

        for (index, hunk) in hunks.enumerated() {
            let sideBySideRows = index < sideBySideRowsByHunk.count ? sideBySideRowsByHunk[index] : []
            let tokenStreams = index < tokenStreamsByHunk.count ? tokenStreamsByHunk[index] : nil
            let card = DiffHunkCardView(
                hunk: hunk,
                fileURL: fileURL,
                leftFileURL: leftFileURL,
                workspaceRootURL: workspaceRootURL,
                staged: staged,
                isUntracked: isUntracked,
                isReadOnlyCompare: isReadOnlyCompare,
                allowInlineReview: allowInlineReview,
                viewMode: viewMode,
                sideBySideRows: sideBySideRows,
                tokenStreams: tokenStreams,
                isSelected: index == selectedHunkIndex,
                themeSignature: themeSignature,
                comments: commentsByHunk[index],
                availableTerminalsProvider: { [weak self] in
                    self?.availableTerminals ?? []
                },
                onSelect: { [weak self] in
                    self?.selectHunk(at: index)
                },
                onStage: { [weak self] in self?.onStageHunk?(diff, index) },
                onUnstage: { [weak self] in self?.onUnstageHunk?(diff, index) },
                onRevert: { [weak self] in self?.onRevertHunk?(diff, index) },
                onSendReferenceToTerminal: { [weak self] reference, targetTabID in
                    self?.onSendReferenceToTerminal?(reference, targetTabID)
                },
                onOpenFileAtLine: { [weak self] url, line in
                    self?.onOpenFileAtLine?(url, line)
                },
                onCreateComment: { [weak self] startLine, endLine, side, snippet, body in
                    let comment = InlineReviewComment(
                        fileURL: fileURL,
                        relativePath: relativePath,
                        startLine: startLine,
                        endLine: endLine,
                        side: side,
                        hunkHeader: hunk.header,
                        codeSnippet: snippet,
                        body: body
                    )
                    self?.onAddReviewComment?(comment)
                },
                onUpdateComment: { [weak self] id, body in
                    self?.onUpdateReviewComment?(id, body)
                },
                onDeleteComment: { [weak self] id in
                    self?.onDeleteReviewComment?(id)
                }
            )
            card.translatesAutoresizingMaskIntoConstraints = false
            stackView.addArrangedSubview(card)
            hunkCards.append(card)
            card.widthAnchor.constraint(equalTo: stackView.widthAnchor, constant: -24).isActive = true
        }

        if !unmatchedComments.isEmpty {
            addUnmatchedCommentsCard(unmatchedComments)
        }

        if let savedNewCommentDraft {
            if let matchingCard = hunkCards.first(where: { $0.hunkHeader == savedNewCommentDraft.hunkHeader }) {
                matchingCard.restoreActiveComposerDraft(savedNewCommentDraft)
            } else if hunkCards.indices.contains(selectedHunkIndex) {
                hunkCards[selectedHunkIndex].restoreActiveComposerDraft(savedNewCommentDraft)
            }
        }
        if let savedEditCommentDraft {
            var restored = false
            for card in hunkCards where card.restoreActiveEditDraft(savedEditCommentDraft) {
                restored = true
                break
            }
            if !restored {
                unmatchedCommentsCard?.restoreActiveEditDraft(savedEditCommentDraft)
            }
        }

        updateNavigationControls()
    }

    private func addUnmatchedCommentsCard(_ comments: [InlineReviewComment]) {
        let card = DiffUnmatchedCommentsCardView(
            comments: comments,
            onUpdateComment: { [weak self] id, body in
                self?.onUpdateReviewComment?(id, body)
            },
            onDeleteComment: { [weak self] id in
                self?.onDeleteReviewComment?(id)
            }
        )
        card.translatesAutoresizingMaskIntoConstraints = false
        stackView.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: stackView.widthAnchor, constant: -24).isActive = true
        unmatchedCommentsCard = card
    }

    private static func hunk(_ hunk: GitDiffHunk, contains comment: InlineReviewComment) -> Bool {
        switch comment.side {
        case .new:
            guard hunk.newCount > 0 else { return false }
            let lower = hunk.newStart
            let upper = hunk.newStart + hunk.newCount - 1
            return comment.startLine <= upper && comment.endLine >= lower
        case .old:
            guard hunk.oldCount > 0 else { return false }
            let lower = hunk.oldStart
            let upper = hunk.oldStart + hunk.oldCount - 1
            return comment.startLine <= upper && comment.endLine >= lower
        }
    }

    private func selectHunk(at index: Int) {
        guard hunkCards.indices.contains(index) else { return }
        selectedHunkIndex = index
        updateSelectionState(scrollToActive: false)
    }

    private func updateSelectionState(scrollToActive: Bool) {
        for (index, card) in hunkCards.enumerated() {
            card.setSelected(index == selectedHunkIndex)
        }
        updateNavigationControls()

        if scrollToActive, hunkCards.indices.contains(selectedHunkIndex) {
            scrollView.layoutSubtreeIfNeeded()
            let card = hunkCards[selectedHunkIndex]
            stackView.scrollToVisible(card.frame.insetBy(dx: 0, dy: -8))
        }
    }

    private func updateNavigationControls() {
        let count = currentDiff?.hunks.count ?? 0
        if count > 0 {
            hunkIndicatorLabel.stringValue = "\(selectedHunkIndex + 1)/\(count)"
            prevButton.isEnabled = selectedHunkIndex > 0
            nextButton.isEnabled = selectedHunkIndex + 1 < count
        } else {
            hunkIndicatorLabel.stringValue = "0/0"
            prevButton.isEnabled = false
            nextButton.isEnabled = false
        }
        prevFileButton.isEnabled = canSelectPreviousFile
        nextFileButton.isEnabled = canSelectNextFile
        openFileButton.isEnabled = currentFileURL != nil
    }

    private func updateReviewBar() {
        let hasComments = isInlineReviewEnabled && totalWorkspaceCommentCount > 0
        reviewBar.isHidden = !hasComments
        reviewBarSeparator.isHidden = !hasComments
        reviewBarHeightConstraint?.constant = hasComments ? 32 : 0
        if hasComments {
            let noun = totalWorkspaceCommentCount == 1 ? "review comment" : "review comments"
            reviewSummaryLabel.stringValue = "\(totalWorkspaceCommentCount) \(noun) pending"
        }
    }

    @objc private func clearReviewTapped() {
        onClearReviewComments?()
    }

    @objc private func sendReviewTapped() {
        if availableTerminals.count > 1 {
            let menu = NSMenu()
            for terminal in availableTerminals {
                let item = NSMenuItem(
                    title: terminal.title,
                    action: #selector(sendReviewToPickedTerminal(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = terminal.tabID
                item.state = (terminal.tabID == preferredTerminalTabID) ? .on : .off
                menu.addItem(item)
            }
            let anchor = NSPoint(x: 0, y: sendReviewButton.bounds.height + 4)
            menu.popUp(positioning: nil, at: anchor, in: sendReviewButton)
            return
        }
        onSendReviewToTerminal?(preferredTerminalTabID)
    }

    @objc private func sendReviewToPickedTerminal(_ sender: NSMenuItem) {
        let tabID = sender.representedObject as? UUID
        onSendReviewToTerminal?(tabID)
    }

    @objc private func prevFileTapped() {
        onSelectPreviousFile?()
    }

    @objc private func nextFileTapped() {
        onSelectNextFile?()
    }

    @objc private func prevTapped() {
        selectPreviousHunk()
    }

    @objc private func nextTapped() {
        selectNextHunk()
    }

    @objc private func swapTapped() {
        onSwapCompareFiles?()
    }

    @objc private func sendCommitTapped() {
        guard let commitContext = currentCommitContext, let fileURL = currentFileURL else { return }
        let line: Int?
        if let hunks = currentDiff?.hunks, hunks.indices.contains(selectedHunkIndex) {
            let start = hunks[selectedHunkIndex].newStart
            line = start > 0 ? start : nil
        } else {
            line = nil
        }
        onSendCommitToAgent?(commitContext, fileURL, line)
    }

    @objc private func openFileTapped() {
        guard let rightURL = currentFileURL else { return }
        let selectedHunk: GitDiffHunk? = {
            guard let hunks = currentDiff?.hunks, hunks.indices.contains(selectedHunkIndex) else {
                return nil
            }
            return hunks[selectedHunkIndex]
        }()
        if let leftURL = currentCompareLeftURL {
            let leftTargetLine = selectedHunk.map { max(1, $0.oldStart) } ?? 1
            onOpenFileAtLine?(leftURL, leftTargetLine)
        }
        let rightTargetLine = selectedHunk.map { max(1, $0.newStart) } ?? 1
        onOpenFileAtLine?(rightURL, rightTargetLine)
    }
}

@MainActor
private final class DiffModeSegmentedControl: NSView, PhasmThemeRefreshable {
    var onModeChanged: ((DiffViewMode) -> Void)?
    var selectedMode: DiffViewMode = .unified {
        didSet { updateSelection() }
    }

    private let unifiedButton = PhasmHoverButton(
        title: "Unified",
        cornerRadius: PhasmRadius.xs,
        toolTip: "Unified Diff"
    )
    private let sideButton = PhasmHoverButton(
        title: "Side",
        cornerRadius: PhasmRadius.xs,
        toolTip: "Side-by-Side Diff"
    )

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.s
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false

        for button in [unifiedButton, sideButton] {
            button.font = .systemFont(ofSize: 11.5, weight: .medium)
            button.target = self
        }
        unifiedButton.action = #selector(unifiedTapped)
        sideButton.action = #selector(sideTapped)

        addSubview(unifiedButton)
        addSubview(sideButton)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 24),

            unifiedButton.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            unifiedButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            unifiedButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            unifiedButton.widthAnchor.constraint(equalToConstant: 56),

            sideButton.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            sideButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            sideButton.leadingAnchor.constraint(equalTo: unifiedButton.trailingAnchor, constant: 2),
            sideButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            sideButton.widthAnchor.constraint(equalToConstant: 44),
        ])

        applyAppearance()
        updateSelection()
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
        layer?.backgroundColor = PhasmColors.pillFill.resolvedCGColor(in: self)
        layer?.borderColor = PhasmColors.pillBorder.resolvedCGColor(in: self)
    }

    private func updateSelection() {
        unifiedButton.isActiveState = selectedMode == .unified
        sideButton.isActiveState = selectedMode == .sideBySide
    }

    @objc private func unifiedTapped() {
        selectedMode = .unified
        onModeChanged?(.unified)
    }

    @objc private func sideTapped() {
        selectedMode = .sideBySide
        onModeChanged?(.sideBySide)
    }
}

@MainActor
private final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
private final class DiffHunkCardView: NSView, PhasmThemeRefreshable {
    struct ActiveComposerDraft {
        let hunkHeader: String
        let target: CommentTarget
        let text: String
        let selectedRange: NSRange
        let wasFocused: Bool
    }

    struct SyntaxThemeSignature: Equatable {
        let isDark: Bool
        let palette: PhasmColorPalette?
    }

    private static let codeFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)

    private let hunk: GitDiffHunk
    private let fileURL: URL
    private let leftFileURL: URL?
    private let workspaceRootURL: URL?
    private let staged: Bool
    private let isUntracked: Bool
    private let isReadOnlyCompare: Bool
    private let allowInlineReview: Bool
    private let viewMode: DiffViewMode
    private let sideBySideRows: [GitSideBySideRow]
    private let tokenStreams: DiffHunkTokenStreams?
    private var lastThemeSignature: SyntaxThemeSignature
    private let headerBar = NSView()
    private let hunkTitleLabel: NSTextField
    private let headerSeparator = PhasmHairlineView(orientation: .horizontal)
    private let commentsContainer = NSStackView()
    private var commentRows: [DiffReviewCommentRowView] = []
    private var unifiedCodeView: DiffCodeTextView?
    private var leftCodeView: DiffCodeTextView?
    private var rightCodeView: DiffCodeTextView?
    private weak var contextMenuCodeView: DiffCodeTextView?
    private var activeComposer: DiffCommentComposerView?
    private var activeComposerTarget: CommentTarget?

    var hunkHeader: String { hunk.header }

    private let availableTerminalsProvider: () -> [DiffTerminalTarget]
    private let onSelect: () -> Void
    private let onStage: () -> Void
    private let onUnstage: () -> Void
    private let onRevert: () -> Void
    private let onSendReferenceToTerminal: (String, UUID) -> Void
    private let onOpenFileAtLine: (URL, Int) -> Void
    private let onCreateComment: (Int, Int, InlineReviewSide, String?, String) -> Void
    private let onUpdateComment: (UUID, String) -> Void
    private let onDeleteComment: (UUID) -> Void
    private var isSelected: Bool

    init(
        hunk: GitDiffHunk,
        fileURL: URL,
        leftFileURL: URL? = nil,
        workspaceRootURL: URL?,
        staged: Bool,
        isUntracked: Bool,
        isReadOnlyCompare: Bool = false,
        allowInlineReview: Bool? = nil,
        viewMode: DiffViewMode,
        sideBySideRows: [GitSideBySideRow],
        tokenStreams: DiffHunkTokenStreams?,
        isSelected: Bool,
        themeSignature: SyntaxThemeSignature,
        comments: [InlineReviewComment],
        availableTerminalsProvider: @escaping () -> [DiffTerminalTarget],
        onSelect: @escaping () -> Void,
        onStage: @escaping () -> Void,
        onUnstage: @escaping () -> Void,
        onRevert: @escaping () -> Void,
        onSendReferenceToTerminal: @escaping (String, UUID) -> Void,
        onOpenFileAtLine: @escaping (URL, Int) -> Void,
        onCreateComment: @escaping (Int, Int, InlineReviewSide, String?, String) -> Void,
        onUpdateComment: @escaping (UUID, String) -> Void,
        onDeleteComment: @escaping (UUID) -> Void
    ) {
        self.hunk = hunk
        self.fileURL = fileURL
        self.leftFileURL = leftFileURL
        self.workspaceRootURL = workspaceRootURL
        self.staged = staged
        self.isUntracked = isUntracked
        self.isReadOnlyCompare = isReadOnlyCompare
        self.allowInlineReview = allowInlineReview ?? !isReadOnlyCompare
        self.viewMode = viewMode
        self.sideBySideRows = sideBySideRows
        self.tokenStreams = tokenStreams
        self.lastThemeSignature = themeSignature
        self.isSelected = isSelected
        self.availableTerminalsProvider = availableTerminalsProvider
        self.onSelect = onSelect
        self.onStage = onStage
        self.onUnstage = onUnstage
        self.onRevert = onRevert
        self.onSendReferenceToTerminal = onSendReferenceToTerminal
        self.onOpenFileAtLine = onOpenFileAtLine
        self.onCreateComment = onCreateComment
        self.onUpdateComment = onUpdateComment
        self.onDeleteComment = onDeleteComment
        self.hunkTitleLabel = NSTextField(labelWithString: hunk.header)
        super.init(frame: .zero)

        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.m
        layer?.masksToBounds = true

        headerBar.wantsLayer = true
        headerBar.translatesAutoresizingMaskIntoConstraints = false

        let hunkTitle = hunkTitleLabel
        hunkTitle.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        hunkTitle.textColor = PhasmColors.textSecondary
        hunkTitle.lineBreakMode = .byTruncatingTail
        hunkTitle.translatesAutoresizingMaskIntoConstraints = false
        hunkTitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        headerBar.addSubview(hunkTitle)

        var trailingAnchorTarget = headerBar.trailingAnchor
        var trailingSpacing: CGFloat = -8

        if !isReadOnlyCompare && !isUntracked {
            if staged {
                let unstageButton = PhasmPillButton(
                    title: "Unstage Hunk",
                    fontSize: 11,
                    cornerRadius: PhasmRadius.s,
                    horizontalPadding: 8,
                    verticalPadding: 2
                )
                unstageButton.target = self
                unstageButton.action = #selector(unstageTapped)
                headerBar.addSubview(unstageButton)
                NSLayoutConstraint.activate([
                    unstageButton.trailingAnchor.constraint(equalTo: trailingAnchorTarget, constant: trailingSpacing),
                    unstageButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
                ])
                trailingAnchorTarget = unstageButton.leadingAnchor
                trailingSpacing = -6
            } else {
                let revertButton = PhasmPillButton(
                    title: "Revert Hunk",
                    fontSize: 11,
                    cornerRadius: PhasmRadius.s,
                    horizontalPadding: 8,
                    verticalPadding: 2
                )
                revertButton.target = self
                revertButton.action = #selector(revertTapped)

                let stageButton = PhasmPillButton(
                    title: "Stage Hunk",
                    fontSize: 11,
                    cornerRadius: PhasmRadius.s,
                    horizontalPadding: 8,
                    verticalPadding: 2
                )
                stageButton.target = self
                stageButton.action = #selector(stageTapped)

                headerBar.addSubview(revertButton)
                headerBar.addSubview(stageButton)
                NSLayoutConstraint.activate([
                    revertButton.trailingAnchor.constraint(equalTo: trailingAnchorTarget, constant: trailingSpacing),
                    revertButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
                    stageButton.trailingAnchor.constraint(equalTo: revertButton.leadingAnchor, constant: -6),
                    stageButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
                ])
                trailingAnchorTarget = stageButton.leadingAnchor
                trailingSpacing = -6
            }
        }

        if self.allowInlineReview {
            let commentButton = PhasmPillButton(
                title: "Comment",
                fontSize: 11,
                cornerRadius: PhasmRadius.s,
                horizontalPadding: 8,
                verticalPadding: 2,
                toolTip: "Add Review Comment on Selected Lines or Hunk"
            )
            commentButton.target = self
            commentButton.action = #selector(commentTapped)
            headerBar.addSubview(commentButton)
            NSLayoutConstraint.activate([
                commentButton.trailingAnchor.constraint(equalTo: trailingAnchorTarget, constant: trailingSpacing),
                commentButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            ])
            trailingAnchorTarget = commentButton.leadingAnchor
            trailingSpacing = -6
        }

        let bodyView = makeBodyView()

        commentsContainer.orientation = .vertical
        commentsContainer.alignment = .leading
        commentsContainer.spacing = 0
        commentsContainer.translatesAutoresizingMaskIntoConstraints = false

        for comment in comments {
            let row = DiffReviewCommentRowView(
                comment: comment,
                onSaveEdit: { [weak self] updatedBody in
                    self?.onUpdateComment(comment.id, updatedBody)
                },
                onDelete: { [weak self] in
                    self?.onDeleteComment(comment.id)
                }
            )
            row.translatesAutoresizingMaskIntoConstraints = false
            commentsContainer.addArrangedSubview(row)
            commentRows.append(row)
            row.widthAnchor.constraint(equalTo: commentsContainer.widthAnchor).isActive = true
        }

        addSubview(headerBar)
        addSubview(headerSeparator)
        addSubview(bodyView)
        addSubview(commentsContainer)

        NSLayoutConstraint.activate([
            headerBar.topAnchor.constraint(equalTo: topAnchor),
            headerBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerBar.heightAnchor.constraint(equalToConstant: 32),

            hunkTitle.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 10),
            hunkTitle.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchorTarget, constant: trailingSpacing),
            hunkTitle.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

            headerSeparator.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            headerSeparator.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerSeparator.trailingAnchor.constraint(equalTo: trailingAnchor),

            bodyView.topAnchor.constraint(equalTo: headerSeparator.bottomAnchor),
            bodyView.leadingAnchor.constraint(equalTo: leadingAnchor),
            bodyView.trailingAnchor.constraint(equalTo: trailingAnchor),

            commentsContainer.topAnchor.constraint(equalTo: bodyView.bottomAnchor),
            commentsContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            commentsContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            commentsContainer.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        applyCardAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseDown(with event: NSEvent) {
        onSelect()
        super.mouseDown(with: event)
    }

    static func resolveThemeSignature(for view: NSView) -> SyntaxThemeSignature {
        let palette = PhasmColors.activePalette
        let isDark: Bool
        if let palette {
            isDark = palette.appearance == .dark
        } else {
            let appearance = view.window != nil
                ? view.effectiveAppearance
                : (NSApp?.effectiveAppearance ?? view.effectiveAppearance)
            isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }
        return SyntaxThemeSignature(isDark: isDark, palette: palette)
    }

    private static func makeSyntaxTheme(for signature: SyntaxThemeSignature) -> EditorSyntaxTheme {
        EditorThemeBuilder.makeTheme(
            isDark: signature.isDark,
            palette: signature.palette,
            baseFont: codeFont
        )
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyCardAppearance()
        let signature = Self.resolveThemeSignature(for: self)
        if signature != lastThemeSignature {
            lastThemeSignature = signature
            rerenderCodeViews(preservingSelection: true)
        }
    }

    func refreshTheme() {
        applyCardAppearance()
        hunkTitleLabel.textColor = PhasmColors.textSecondary
        lastThemeSignature = Self.resolveThemeSignature(for: self)
        rerenderCodeViews(preservingSelection: true)
    }

    private func rerenderCodeViews(preservingSelection: Bool) {
        let syntaxTheme = tokenStreams != nil ? Self.makeSyntaxTheme(for: lastThemeSignature) : nil
        switch viewMode {
        case .unified:
            if let codeView = unifiedCodeView {
                let savedSelection = preservingSelection ? codeView.selectedRange() : NSRange(location: NSNotFound, length: 0)
                let content = Self.attributedUnifiedLines(
                    for: hunk,
                    tokenStreams: tokenStreams,
                    syntaxTheme: syntaxTheme
                )
                codeView.setDiffContent(text: content.text, rowBackgrounds: content.backgrounds)
                let length = (codeView.string as NSString).length
                if savedSelection.location != NSNotFound, NSMaxRange(savedSelection) <= length {
                    codeView.setSelectedRange(savedSelection)
                }
            }
        case .sideBySide:
            if let leftCodeView {
                let savedSelection = preservingSelection ? leftCodeView.selectedRange() : NSRange(location: NSNotFound, length: 0)
                let leftContent = Self.attributedSideColumn(
                    rows: sideBySideRows,
                    isLeft: true,
                    tokenStreams: tokenStreams,
                    syntaxTheme: syntaxTheme
                )
                leftCodeView.setDiffContent(text: leftContent.text, rowBackgrounds: leftContent.backgrounds)
                let length = (leftCodeView.string as NSString).length
                if savedSelection.location != NSNotFound, NSMaxRange(savedSelection) <= length {
                    leftCodeView.setSelectedRange(savedSelection)
                }
            }
            if let rightCodeView {
                let savedSelection = preservingSelection ? rightCodeView.selectedRange() : NSRange(location: NSNotFound, length: 0)
                let rightContent = Self.attributedSideColumn(
                    rows: sideBySideRows,
                    isLeft: false,
                    tokenStreams: tokenStreams,
                    syntaxTheme: syntaxTheme
                )
                rightCodeView.setDiffContent(text: rightContent.text, rowBackgrounds: rightContent.backgrounds)
                let length = (rightCodeView.string as NSString).length
                if savedSelection.location != NSNotFound, NSMaxRange(savedSelection) <= length {
                    rightCodeView.setSelectedRange(savedSelection)
                }
            }
        }
    }

    func setSelected(_ selected: Bool) {
        guard isSelected != selected else { return }
        isSelected = selected
        applyCardAppearance()
    }

    private func applyCardAppearance() {
        layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedCGColor(in: self)
        headerBar.layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedCGColor(in: headerBar)
        layer?.borderWidth = 1
        let border = isSelected ? PhasmColors.focusBorder : PhasmColors.hairline
        layer?.borderColor = border.resolvedCGColor(in: self)
    }

    private func makeBodyView() -> NSView {
        let syntaxTheme = tokenStreams != nil ? Self.makeSyntaxTheme(for: lastThemeSignature) : nil
        switch viewMode {
        case .unified:
            let codeView = Self.makeCodeTextView(wrapLines: true)
            let content = Self.attributedUnifiedLines(
                for: hunk,
                tokenStreams: tokenStreams,
                syntaxTheme: syntaxTheme
            )
            codeView.setDiffContent(text: content.text, rowBackgrounds: content.backgrounds)
            configureContextMenu(for: codeView)
            unifiedCodeView = codeView
            return codeView
        case .sideBySide:
            return makeSideBySideBodyView(rows: sideBySideRows, syntaxTheme: syntaxTheme)
        }
    }

    private func makeSideBySideBodyView(
        rows: [GitSideBySideRow],
        syntaxTheme: EditorSyntaxTheme?
    ) -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let leftCodeView = Self.makeCodeTextView(wrapLines: false)
        let leftContent = Self.attributedSideColumn(
            rows: rows,
            isLeft: true,
            tokenStreams: tokenStreams,
            syntaxTheme: syntaxTheme
        )
        leftCodeView.setDiffContent(text: leftContent.text, rowBackgrounds: leftContent.backgrounds)
        configureContextMenu(for: leftCodeView)
        self.leftCodeView = leftCodeView

        let divider = PhasmHairlineView(orientation: .vertical)

        let rightCodeView = Self.makeCodeTextView(wrapLines: false)
        let rightContent = Self.attributedSideColumn(
            rows: rows,
            isLeft: false,
            tokenStreams: tokenStreams,
            syntaxTheme: syntaxTheme
        )
        rightCodeView.setDiffContent(text: rightContent.text, rowBackgrounds: rightContent.backgrounds)
        configureContextMenu(for: rightCodeView)
        self.rightCodeView = rightCodeView

        container.addSubview(leftCodeView)
        container.addSubview(divider)
        container.addSubview(rightCodeView)

        NSLayoutConstraint.activate([
            leftCodeView.topAnchor.constraint(equalTo: container.topAnchor),
            leftCodeView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            leftCodeView.bottomAnchor.constraint(equalTo: container.bottomAnchor),

            divider.topAnchor.constraint(equalTo: container.topAnchor),
            divider.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            divider.leadingAnchor.constraint(equalTo: leftCodeView.trailingAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),

            rightCodeView.topAnchor.constraint(equalTo: container.topAnchor),
            rightCodeView.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            rightCodeView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            rightCodeView.bottomAnchor.constraint(equalTo: container.bottomAnchor),

            leftCodeView.widthAnchor.constraint(equalTo: rightCodeView.widthAnchor),
        ])

        return container
    }

    struct CommentTarget {
        let startLine: Int
        let endLine: Int
        let side: InlineReviewSide
        let snippet: String?

        var rangeLabel: String {
            let base = startLine == endLine ? "L\(startLine)" : "L\(startLine)-L\(endLine)"
            return side == .old ? "\(base) (old)" : base
        }
    }

    func captureActiveComposerDraft() -> ActiveComposerDraft? {
        guard let composer = activeComposer, let target = activeComposerTarget else { return nil }
        return ActiveComposerDraft(
            hunkHeader: hunk.header,
            target: target,
            text: composer.currentDraftText,
            selectedRange: composer.currentSelectedRange,
            wasFocused: composer.isEditingFocused
        )
    }

    func restoreActiveComposerDraft(_ draft: ActiveComposerDraft) {
        presentInlineComposer(
            target: draft.target,
            initialText: draft.text,
            selectedRange: draft.selectedRange,
            focus: draft.wasFocused
        )
    }

    func captureActiveEditDraft() -> DiffReviewCommentRowView.ActiveEditDraft? {
        commentRows.compactMap { $0.captureActiveEditDraft() }.first
    }

    @discardableResult
    func restoreActiveEditDraft(_ draft: DiffReviewCommentRowView.ActiveEditDraft) -> Bool {
        for row in commentRows where row.commentID == draft.commentID {
            row.restoreActiveEditDraft(draft)
            return true
        }
        return false
    }

    private func openInlineComposer(preferredCodeView: DiffCodeTextView? = nil) {
        onSelect()
        if let existing = activeComposer {
            existing.focusInput()
            return
        }

        let target = resolveCommentTarget(preferredCodeView: preferredCodeView)
        presentInlineComposer(target: target, initialText: "", selectedRange: nil, focus: true)
    }

    private func presentInlineComposer(
        target: CommentTarget,
        initialText: String,
        selectedRange: NSRange?,
        focus: Bool
    ) {
        removeActiveComposer()
        let composer = DiffCommentComposerView(
            headerTitle: "Comment on \(target.rangeLabel)",
            initialText: initialText,
            submitTitle: "Add Comment",
            onCancel: { [weak self] in
                self?.removeActiveComposer()
            },
            onSubmit: { [weak self] text in
                guard let self else { return }
                self.removeActiveComposer()
                self.onCreateComment(target.startLine, target.endLine, target.side, target.snippet, text)
            }
        )
        composer.translatesAutoresizingMaskIntoConstraints = false
        commentsContainer.addArrangedSubview(composer)
        composer.widthAnchor.constraint(equalTo: commentsContainer.widthAnchor).isActive = true
        activeComposer = composer
        activeComposerTarget = target
        if let selectedRange {
            composer.restoreSelection(selectedRange, focus: focus)
        } else if focus {
            composer.focusInput()
        }
    }

    private func removeActiveComposer() {
        guard let composer = activeComposer else { return }
        commentsContainer.removeArrangedSubview(composer)
        composer.removeFromSuperview()
        activeComposer = nil
        activeComposerTarget = nil
    }

    private func resolveCommentTarget(preferredCodeView: DiffCodeTextView?) -> CommentTarget {
        switch viewMode {
        case .unified:
            if let codeView = unifiedCodeView,
               let target = targetFromUnifiedSelection(in: codeView) {
                return target
            }
        case .sideBySide:
            let candidates: [(DiffCodeTextView?, Bool)]
            if preferredCodeView === leftCodeView {
                candidates = [(leftCodeView, true), (rightCodeView, false)]
            } else if preferredCodeView === rightCodeView {
                candidates = [(rightCodeView, false), (leftCodeView, true)]
            } else if let responder = window?.firstResponder as? DiffCodeTextView, responder === leftCodeView {
                candidates = [(leftCodeView, true), (rightCodeView, false)]
            } else {
                candidates = [(rightCodeView, false), (leftCodeView, true)]
            }
            for (codeView, isLeft) in candidates {
                if let codeView, let target = targetFromSideSelection(in: codeView, isLeft: isLeft) {
                    return target
                }
            }
        }
        return fallbackHunkTarget()
    }

    private func targetFromUnifiedSelection(in codeView: DiffCodeTextView) -> CommentTarget? {
        let range = codeView.selectedRange()
        guard range.location != NSNotFound, range.length > 0 else { return nil }
        let lineRange = InlineReviewFormatter.lineRange(for: range, in: codeView.string)
        let startIndex = max(0, lineRange.lowerBound - 1)
        let endIndex = min(hunk.lines.count - 1, lineRange.upperBound - 1)
        guard startIndex <= endIndex, !hunk.lines.isEmpty else { return nil }

        let selectedLines = Array(hunk.lines[startIndex...endIndex])
        let newNumbers = selectedLines.compactMap(\.newLineNumber)
        let oldNumbers = selectedLines.compactMap(\.oldLineNumber)
        let snippet = Self.formatSnippet(from: selectedLines)

        if let minNew = newNumbers.min(), let maxNew = newNumbers.max() {
            return CommentTarget(startLine: minNew, endLine: maxNew, side: .new, snippet: snippet)
        }
        if let minOld = oldNumbers.min(), let maxOld = oldNumbers.max() {
            return CommentTarget(startLine: minOld, endLine: maxOld, side: .old, snippet: snippet)
        }
        return nil
    }

    private func targetFromSideSelection(in codeView: DiffCodeTextView, isLeft: Bool) -> CommentTarget? {
        let range = codeView.selectedRange()
        guard range.location != NSNotFound, range.length > 0 else { return nil }
        let lineRange = InlineReviewFormatter.lineRange(for: range, in: codeView.string)
        let startIndex = max(0, lineRange.lowerBound - 1)
        let endIndex = min(sideBySideRows.count - 1, lineRange.upperBound - 1)
        guard startIndex <= endIndex, !sideBySideRows.isEmpty else { return nil }

        let selectedLines = sideBySideRows[startIndex...endIndex].compactMap { isLeft ? $0.left : $0.right }
        guard !selectedLines.isEmpty else { return nil }

        let snippet = Self.formatSnippet(from: selectedLines)
        if isLeft {
            let oldNumbers = selectedLines.compactMap(\.oldLineNumber)
            if let minOld = oldNumbers.min(), let maxOld = oldNumbers.max() {
                return CommentTarget(startLine: minOld, endLine: maxOld, side: .old, snippet: snippet)
            }
        } else {
            let newNumbers = selectedLines.compactMap(\.newLineNumber)
            if let minNew = newNumbers.min(), let maxNew = newNumbers.max() {
                return CommentTarget(startLine: minNew, endLine: maxNew, side: .new, snippet: snippet)
            }
        }
        return nil
    }

    private func fallbackHunkTarget() -> CommentTarget {
        let changedLines = hunk.lines.filter { $0.kind != .context }
        let snippetLines = changedLines.isEmpty ? hunk.lines : changedLines
        let snippet = Self.formatSnippet(from: Array(snippetLines.prefix(8)))

        if hunk.newCount > 0 {
            let start = max(1, hunk.newStart)
            let end = max(start, hunk.newStart + hunk.newCount - 1)
            return CommentTarget(startLine: start, endLine: end, side: .new, snippet: snippet)
        }
        let start = max(1, hunk.oldStart)
        let end = max(start, hunk.oldStart + max(1, hunk.oldCount) - 1)
        return CommentTarget(startLine: start, endLine: end, side: .old, snippet: snippet)
    }

    private static func formatSnippet(from lines: [GitDiffLine]) -> String? {
        guard !lines.isEmpty else { return nil }
        let limited = lines.prefix(16).map { line -> String in
            let prefix: String
            switch line.kind {
            case .context: prefix = " "
            case .added: prefix = "+"
            case .deleted: prefix = "-"
            }
            return "\(prefix)\(line.content)"
        }
        let joined = limited.joined(separator: "\n")
        return joined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : joined
    }

    @objc private func commentTapped() {
        openInlineComposer()
    }

    private static func makeCodeTextView(wrapLines: Bool) -> DiffCodeTextView {
        let codeView = DiffCodeTextView()
        codeView.isEditable = false
        codeView.isSelectable = true
        codeView.drawsBackground = false
        codeView.isVerticallyResizable = true
        codeView.isHorizontallyResizable = false
        codeView.textContainerInset = NSSize(width: 8, height: 6)
        codeView.textContainer?.widthTracksTextView = true
        codeView.textContainer?.lineBreakMode = wrapLines ? .byWordWrapping : .byTruncatingTail
        codeView.translatesAutoresizingMaskIntoConstraints = false
        codeView.setContentCompressionResistancePriority(.required, for: .vertical)
        codeView.setContentHuggingPriority(.defaultHigh, for: .vertical)
        return codeView
    }

    private static func attributedCodeContent(
        _ content: String,
        spans: [TextMateTokenSpan],
        syntaxTheme: EditorSyntaxTheme?,
        baseFont: NSFont,
        paragraphStyle: NSParagraphStyle? = nil
    ) -> NSAttributedString {
        var baseAttrs: [NSAttributedString.Key: Any] = [
            .font: baseFont,
            .foregroundColor: PhasmColors.textPrimary,
        ]
        if let paragraphStyle {
            baseAttrs[.paragraphStyle] = paragraphStyle
        }
        let attributed = NSMutableAttributedString(string: content, attributes: baseAttrs)
        guard let syntaxTheme, !spans.isEmpty else { return attributed }

        let contentLength = (content as NSString).length
        for span in spans {
            guard span.range.location >= 0,
                  span.range.length > 0,
                  NSMaxRange(span.range) <= contentLength
            else {
                continue
            }
            let style = syntaxTheme.style(for: span.kind)
            attributed.addAttribute(.foregroundColor, value: style.color, range: span.range)
            if style.isBold {
                attributed.addAttribute(.font, value: syntaxTheme.boldFont, range: span.range)
            }
        }
        return attributed
    }

    private static func attributedUnifiedLines(
        for hunk: GitDiffHunk,
        tokenStreams: DiffHunkTokenStreams?,
        syntaxTheme: EditorSyntaxTheme?
    ) -> (text: NSAttributedString, backgrounds: [NSColor]) {
        let lines = hunk.lines
        let result = NSMutableAttributedString()
        var backgrounds: [NSColor] = []
        let font = syntaxTheme?.baseFont ?? codeFont
        let lineSpans: [[TextMateTokenSpan]] = tokenStreams.map { streams in
            hunk.mapUnifiedStreamValues(
                old: streams.oldLineTokens,
                new: streams.newLineTokens,
                fallback: []
            )
        } ?? []

        let gutterAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: PhasmColors.textSecondary,
        ]
        let newlineAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: PhasmColors.textPrimary,
        ]

        for (index, line) in lines.enumerated() {
            let oldStr = line.oldLineNumber.map { String(format: "%4d", $0) } ?? "    "
            let newStr = line.newLineNumber.map { String(format: "%4d", $0) } ?? "    "
            let marker: String
            let markerColor: NSColor
            let bgColor: NSColor

            switch line.kind {
            case .context:
                marker = " "
                markerColor = PhasmColors.textSecondary
                bgColor = .clear
            case .added:
                marker = "+"
                markerColor = PhasmColors.gitAdded
                bgColor = PhasmColors.gitAdded.withAlphaComponent(0.12)
            case .deleted:
                marker = "-"
                markerColor = PhasmColors.gitDeleted
                bgColor = PhasmColors.gitDeleted.withAlphaComponent(0.12)
            }

            result.append(NSAttributedString(string: "\(oldStr) \(newStr) ", attributes: gutterAttrs))
            result.append(NSAttributedString(string: marker, attributes: [
                .font: font,
                .foregroundColor: markerColor,
            ]))

            let spans = index < lineSpans.count ? lineSpans[index] : []
            result.append(
                attributedCodeContent(
                    line.content,
                    spans: spans,
                    syntaxTheme: syntaxTheme,
                    baseFont: font
                )
            )

            if index + 1 < lines.count {
                result.append(NSAttributedString(string: "\n", attributes: newlineAttrs))
            }
            backgrounds.append(bgColor)
        }

        return (result, backgrounds)
    }

    private static func attributedSideColumn(
        rows: [GitSideBySideRow],
        isLeft: Bool,
        tokenStreams: DiffHunkTokenStreams?,
        syntaxTheme: EditorSyntaxTheme?
    ) -> (text: NSAttributedString, backgrounds: [NSColor]) {
        let result = NSMutableAttributedString()
        var backgrounds: [NSColor] = []
        let font = syntaxTheme?.baseFont ?? codeFont
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail

        let rowSpans: [[TextMateTokenSpan]?] = tokenStreams.map { streams in
            GitDiffHunk.mapSideColumnStreamValues(
                rows: rows,
                isLeft: isLeft,
                stream: isLeft ? streams.oldLineTokens : streams.newLineTokens,
                fallback: []
            )
        } ?? []

        let gutterAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: PhasmColors.textSecondary,
            .paragraphStyle: paragraph,
        ]
        let newlineAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: PhasmColors.textPrimary,
            .paragraphStyle: paragraph,
        ]

        for (index, row) in rows.enumerated() {
            let line = isLeft ? row.left : row.right
            let hasNext = index + 1 < rows.count

            if let line {
                let lineNumber = isLeft ? line.oldLineNumber : line.newLineNumber
                let numStr = lineNumber.map { String(format: "%4d", $0) } ?? "    "
                let marker: String
                let markerColor: NSColor
                let bgColor: NSColor

                switch line.kind {
                case .context:
                    marker = " "
                    markerColor = PhasmColors.textSecondary
                    bgColor = .clear
                case .added:
                    marker = "+"
                    markerColor = PhasmColors.gitAdded
                    bgColor = PhasmColors.gitAdded.withAlphaComponent(0.12)
                case .deleted:
                    marker = "-"
                    markerColor = PhasmColors.gitDeleted
                    bgColor = PhasmColors.gitDeleted.withAlphaComponent(0.12)
                }

                result.append(NSAttributedString(string: "\(numStr) ", attributes: gutterAttrs))
                result.append(NSAttributedString(string: marker, attributes: [
                    .font: font,
                    .foregroundColor: markerColor,
                    .paragraphStyle: paragraph,
                ]))

                let spans = index < rowSpans.count ? (rowSpans[index] ?? []) : []
                result.append(
                    attributedCodeContent(
                        line.content,
                        spans: spans,
                        syntaxTheme: syntaxTheme,
                        baseFont: font,
                        paragraphStyle: paragraph
                    )
                )

                if hasNext {
                    result.append(NSAttributedString(string: "\n", attributes: newlineAttrs))
                }
                backgrounds.append(bgColor)
            } else {
                let suffix = hasNext ? "\n" : ""
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: PhasmColors.textTertiary,
                    .paragraphStyle: paragraph,
                ]
                result.append(NSAttributedString(string: "     \(suffix)", attributes: attrs))
                backgrounds.append(PhasmColors.rowHover)
            }
        }

        return (result, backgrounds)
    }

    private func configureContextMenu(for codeView: DiffCodeTextView) {
        codeView.onWillShowContextMenu = { [weak self] in
            self?.onSelect()
        }
        codeView.onBuildContextMenu = { [weak self] view in
            self?.buildContextMenu(for: view) ?? NSMenu()
        }
    }

    private func buildContextMenu(for codeView: DiffCodeTextView) -> NSMenu {
        contextMenuCodeView = codeView

        let menu = NSMenu()
        menu.autoenablesItems = false

        let sendItem = NSMenuItem(title: "Send to Terminal", action: nil, keyEquivalent: "")
        let sendSubmenu = NSMenu(title: "Send to Terminal")
        sendSubmenu.autoenablesItems = false
        let terminals = availableTerminalsProvider()
        if terminals.isEmpty {
            let emptyItem = NSMenuItem(title: "No Open Terminals", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            sendSubmenu.addItem(emptyItem)
        } else {
            for terminal in terminals {
                let item = NSMenuItem(
                    title: terminal.title,
                    action: #selector(contextSendToTerminal(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = terminal.tabID
                sendSubmenu.addItem(item)
            }
        }
        sendItem.submenu = sendSubmenu
        menu.addItem(sendItem)

        if allowInlineReview {
            let addCommentItem = NSMenuItem(
                title: "Add Review Comment...",
                action: #selector(contextAddComment),
                keyEquivalent: ""
            )
            addCommentItem.target = self
            menu.addItem(addCommentItem)
        }

        menu.addItem(.separator())

        let copyItem = NSMenuItem(
            title: "Copy",
            action: #selector(NSText.copy(_:)),
            keyEquivalent: ""
        )
        copyItem.target = codeView
        copyItem.isEnabled = codeView.selectedRange().length > 0
        menu.addItem(copyItem)

        let copyRefItem = NSMenuItem(
            title: "Copy Reference",
            action: #selector(contextCopyReference),
            keyEquivalent: ""
        )
        copyRefItem.target = self
        menu.addItem(copyRefItem)

        menu.addItem(.separator())

        let openFileItem = NSMenuItem(
            title: "Open File at Line",
            action: #selector(contextOpenFileAtLine),
            keyEquivalent: ""
        )
        openFileItem.target = self
        menu.addItem(openFileItem)

        if !isReadOnlyCompare && !isUntracked {
            menu.addItem(.separator())
            if staged {
                let unstageItem = NSMenuItem(
                    title: "Unstage Hunk",
                    action: #selector(unstageTapped),
                    keyEquivalent: ""
                )
                unstageItem.target = self
                menu.addItem(unstageItem)
            } else {
                let stageItem = NSMenuItem(
                    title: "Stage Hunk",
                    action: #selector(stageTapped),
                    keyEquivalent: ""
                )
                stageItem.target = self
                menu.addItem(stageItem)

                let revertItem = NSMenuItem(
                    title: "Revert Hunk",
                    action: #selector(revertTapped),
                    keyEquivalent: ""
                )
                revertItem.target = self
                menu.addItem(revertItem)
            }
        }

        menu.addItem(.separator())

        let selectAllItem = NSMenuItem(
            title: "Select All",
            action: #selector(NSText.selectAll(_:)),
            keyEquivalent: ""
        )
        selectAllItem.target = codeView
        selectAllItem.isEnabled = !codeView.string.isEmpty
        menu.addItem(selectAllItem)

        return menu
    }

    private func targetFileURL(for codeView: DiffCodeTextView?) -> URL {
        if isReadOnlyCompare,
           viewMode == .sideBySide,
           codeView === leftCodeView,
           let leftFileURL {
            return leftFileURL
        }
        return fileURL
    }

    private func formattedReference(for codeView: DiffCodeTextView?) -> String {
        let target = resolveCommentTarget(preferredCodeView: codeView)
        return InlineReviewFormatter.formatEditorReference(
            fileURL: targetFileURL(for: codeView),
            workspaceRoot: workspaceRootURL,
            lineRange: target.startLine...target.endLine
        )
    }

    @objc private func contextSendToTerminal(_ sender: NSMenuItem) {
        guard let targetTabID = sender.representedObject as? UUID else { return }
        let reference = formattedReference(for: contextMenuCodeView)
        onSendReferenceToTerminal(reference, targetTabID)
    }

    @objc private func contextAddComment() {
        openInlineComposer(preferredCodeView: contextMenuCodeView)
    }

    @objc private func contextCopyReference() {
        let reference = formattedReference(for: contextMenuCodeView)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(reference, forType: .string)
    }

    @objc private func contextOpenFileAtLine() {
        let target = resolveCommentTarget(preferredCodeView: contextMenuCodeView)
        onOpenFileAtLine(targetFileURL(for: contextMenuCodeView), target.startLine)
    }

    @objc private func stageTapped() {
        onStage()
    }

    @objc private func unstageTapped() {
        onUnstage()
    }

    @objc private func revertTapped() {
        onRevert()
    }
}

@MainActor
private final class DiffCodeTextView: NSTextView {
    var rowBackgrounds: [NSColor] = []
    private var lineStartOffsets: [Int] = []
    var onWillShowContextMenu: (() -> Void)?
    var onBuildContextMenu: ((DiffCodeTextView) -> NSMenu)?

    override func rightMouseDown(with event: NSEvent) {
        onWillShowContextMenu?()
        if window?.firstResponder !== self {
            window?.makeFirstResponder(self)
        }
        if let contextMenu = menu(for: event) {
            NSMenu.popUpContextMenu(contextMenu, with: event, for: self)
            return
        }
        super.rightMouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        onBuildContextMenu?(self)
    }

    override var intrinsicContentSize: NSSize {
        guard let layoutManager, let textContainer else {
            return NSSize(width: NSView.noIntrinsicMetric, height: 20)
        }
        layoutManager.ensureLayout(for: textContainer)
        let usedHeight = layoutManager.usedRect(for: textContainer).height
        let height = max(20, ceil(usedHeight + textContainerInset.height * 2))
        return NSSize(width: NSView.noIntrinsicMetric, height: height)
    }

    override func setFrameSize(_ newSize: NSSize) {
        let previousWidth = bounds.width
        super.setFrameSize(newSize)
        if abs(newSize.width - previousWidth) > 0.01 {
            invalidateIntrinsicContentSize()
        }
    }

    override func didChangeText() {
        super.didChangeText()
        invalidateIntrinsicContentSize()
    }

    func setDiffContent(text: NSAttributedString, rowBackgrounds: [NSColor]) {
        self.rowBackgrounds = rowBackgrounds
        var starts: [Int] = [0]
        var offset = 0
        for unit in text.string.utf16 {
            offset += 1
            if unit == 0x0A {
                starts.append(offset)
            }
        }
        self.lineStartOffsets = starts
        textStorage?.setAttributedString(text)
        invalidateIntrinsicContentSize()
    }

    private func lineIndex(forCharLocation location: Int) -> Int {
        guard !lineStartOffsets.isEmpty else { return 0 }
        var low = 0
        var high = lineStartOffsets.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if lineStartOffsets[mid] <= location {
                low = mid
            } else {
                high = mid - 1
            }
        }
        return low
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard !rowBackgrounds.isEmpty,
              let layoutManager,
              let textContainer
        else { return }

        let origin = textContainerOrigin
        let containerRect = rect.offsetBy(dx: -origin.x, dy: -origin.y)
        let visibleGlyphRange = layoutManager.glyphRange(forBoundingRect: containerRect, in: textContainer)
        guard visibleGlyphRange.length > 0 else { return }

        layoutManager.enumerateLineFragments(forGlyphRange: visibleGlyphRange) { lineRect, _, _, glyphRange, _ in
            let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
            let currentLineIndex = self.lineIndex(forCharLocation: charRange.location)

            if currentLineIndex < self.rowBackgrounds.count {
                let color = self.rowBackgrounds[currentLineIndex]
                if color != .clear {
                    let fillRect = NSRect(
                        x: 0,
                        y: lineRect.origin.y + origin.y,
                        width: self.bounds.width,
                        height: lineRect.height
                    )
                    if fillRect.intersects(rect) {
                        color.setFill()
                        fillRect.fill()
                    }
                }
            }
        }
    }
}

@MainActor
private final class DiffReviewCommentRowView: NSView, PhasmThemeRefreshable {
    struct ActiveEditDraft {
        let commentID: UUID
        let text: String
        let selectedRange: NSRange
        let wasFocused: Bool
    }

    private let comment: InlineReviewComment
    private let onSaveEdit: (String) -> Void
    private let onDelete: () -> Void

    private let separator = PhasmHairlineView(orientation: .horizontal)
    private let contentStack = NSStackView()
    private let displayView = NSView()
    private var badgeLabel: NSTextField?
    private var bodyLabel: NSTextField?
    private var editorView: DiffCommentComposerView?

    var commentID: UUID { comment.id }

    init(
        comment: InlineReviewComment,
        onSaveEdit: @escaping (String) -> Void,
        onDelete: @escaping () -> Void
    ) {
        self.comment = comment
        self.onSaveEdit = onSaveEdit
        self.onDelete = onDelete
        super.init(frame: .zero)

        wantsLayer = true

        contentStack.orientation = .vertical
        contentStack.alignment = .leading
        contentStack.spacing = 0
        contentStack.translatesAutoresizingMaskIntoConstraints = false

        setupDisplayView()
        contentStack.addArrangedSubview(displayView)
        displayView.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true

        addSubview(separator)
        addSubview(contentStack)

        NSLayoutConstraint.activate([
            separator.topAnchor.constraint(equalTo: topAnchor),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),

            contentStack.topAnchor.constraint(equalTo: separator.bottomAnchor),
            contentStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentStack.bottomAnchor.constraint(equalTo: bottomAnchor),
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
        layer?.backgroundColor = PhasmColors.mainBackground.resolvedCGColor(in: self)
        badgeLabel?.textColor = PhasmColors.textSecondary
        bodyLabel?.textColor = PhasmColors.textPrimary
    }

    func captureActiveEditDraft() -> ActiveEditDraft? {
        guard let editorView else { return nil }
        return ActiveEditDraft(
            commentID: comment.id,
            text: editorView.currentDraftText,
            selectedRange: editorView.currentSelectedRange,
            wasFocused: editorView.isEditingFocused
        )
    }

    func restoreActiveEditDraft(_ draft: ActiveEditDraft) {
        presentEditor(initialText: draft.text, selectedRange: draft.selectedRange, focus: draft.wasFocused)
    }

    private func setupDisplayView() {
        displayView.translatesAutoresizingMaskIntoConstraints = false

        let badgeLabel = NSTextField(labelWithString: comment.lineRangeLabel)
        badgeLabel.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        badgeLabel.textColor = PhasmColors.textSecondary
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        self.badgeLabel = badgeLabel

        let editButton = PhasmPillButton(
            title: "Edit",
            fontSize: 10.5,
            cornerRadius: PhasmRadius.xs,
            horizontalPadding: 7,
            verticalPadding: 1
        )
        editButton.target = self
        editButton.action = #selector(editTapped)

        let deleteButton = PhasmPillButton(
            title: "Delete",
            fontSize: 10.5,
            cornerRadius: PhasmRadius.xs,
            horizontalPadding: 7,
            verticalPadding: 1
        )
        deleteButton.target = self
        deleteButton.action = #selector(deleteTapped)

        let bodyLabel = NSTextField(wrappingLabelWithString: comment.body)
        bodyLabel.font = .systemFont(ofSize: 12, weight: .regular)
        bodyLabel.textColor = PhasmColors.textPrimary
        bodyLabel.isSelectable = true
        bodyLabel.translatesAutoresizingMaskIntoConstraints = false
        self.bodyLabel = bodyLabel

        displayView.addSubview(badgeLabel)
        displayView.addSubview(editButton)
        displayView.addSubview(deleteButton)
        displayView.addSubview(bodyLabel)

        NSLayoutConstraint.activate([
            badgeLabel.topAnchor.constraint(equalTo: displayView.topAnchor, constant: 8),
            badgeLabel.leadingAnchor.constraint(equalTo: displayView.leadingAnchor, constant: 10),

            deleteButton.trailingAnchor.constraint(equalTo: displayView.trailingAnchor, constant: -10),
            deleteButton.centerYAnchor.constraint(equalTo: badgeLabel.centerYAnchor),

            editButton.trailingAnchor.constraint(equalTo: deleteButton.leadingAnchor, constant: -6),
            editButton.centerYAnchor.constraint(equalTo: badgeLabel.centerYAnchor),
            badgeLabel.trailingAnchor.constraint(lessThanOrEqualTo: editButton.leadingAnchor, constant: -8),

            bodyLabel.topAnchor.constraint(equalTo: badgeLabel.bottomAnchor, constant: 4),
            bodyLabel.leadingAnchor.constraint(equalTo: displayView.leadingAnchor, constant: 10),
            bodyLabel.trailingAnchor.constraint(equalTo: displayView.trailingAnchor, constant: -10),
            bodyLabel.bottomAnchor.constraint(equalTo: displayView.bottomAnchor, constant: -8),
        ])
    }

    @objc private func editTapped() {
        guard editorView == nil else { return }
        presentEditor(initialText: comment.body, selectedRange: nil, focus: true)
    }

    private func presentEditor(initialText: String, selectedRange: NSRange?, focus: Bool) {
        closeEditor()
        displayView.isHidden = true
        let composer = DiffCommentComposerView(
            headerTitle: "Edit comment on \(comment.lineRangeLabel)",
            initialText: initialText,
            submitTitle: "Save",
            onCancel: { [weak self] in
                self?.closeEditor()
            },
            onSubmit: { [weak self] updatedText in
                guard let self else { return }
                self.closeEditor()
                self.onSaveEdit(updatedText)
            }
        )
        composer.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(composer)
        composer.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true
        editorView = composer
        if let selectedRange {
            composer.restoreSelection(selectedRange, focus: focus)
        } else if focus {
            composer.focusInput()
        }
    }

    private func closeEditor() {
        if let editorView {
            contentStack.removeArrangedSubview(editorView)
            editorView.removeFromSuperview()
            self.editorView = nil
        }
        displayView.isHidden = false
    }

    @objc private func deleteTapped() {
        onDelete()
    }
}

@MainActor
private final class DiffCommentComposerView: NSView, PhasmThemeRefreshable {
    private let onCancel: () -> Void
    private let onSubmit: (String) -> Void

    private let separator = PhasmHairlineView(orientation: .horizontal)
    private let titleLabel = NSTextField(labelWithString: "")
    private let hintLabel = NSTextField(labelWithString: "⌘↩ to save · Esc to cancel")
    private let scrollView = NSScrollView()
    private let textView = DiffCommentInputTextView()

    var currentDraftText: String { textView.string }
    var currentSelectedRange: NSRange { textView.selectedRange() }
    var isEditingFocused: Bool { window?.firstResponder === textView }
    private let cancelButton = PhasmPillButton(
        title: "Cancel",
        fontSize: 11,
        cornerRadius: PhasmRadius.s,
        horizontalPadding: 8,
        verticalPadding: 2
    )
    private let submitButton: PhasmPillButton

    init(
        headerTitle: String,
        initialText: String,
        submitTitle: String,
        onCancel: @escaping () -> Void,
        onSubmit: @escaping (String) -> Void
    ) {
        self.onCancel = onCancel
        self.onSubmit = onSubmit
        self.submitButton = PhasmPillButton(
            title: submitTitle,
            fontSize: 11,
            cornerRadius: PhasmRadius.s,
            horizontalPadding: 10,
            verticalPadding: 2
        )
        super.init(frame: .zero)

        wantsLayer = true

        titleLabel.stringValue = headerTitle
        titleLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        titleLabel.textColor = PhasmColors.textSecondary
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = false
        textView.allowsUndo = true
        textView.font = .systemFont(ofSize: 12, weight: .regular)
        textView.textColor = PhasmColors.textPrimary
        textView.insertionPointColor = PhasmColors.textPrimary
        textView.backgroundColor = PhasmColors.elevatedSurface
        textView.textContainerInset = NSSize(width: 6, height: 6)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.string = initialText
        textView.onSubmitShortcut = { [weak self] in self?.submitTapped() }
        textView.onCancelShortcut = { [weak self] in self?.cancelTapped() }

        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = PhasmColors.elevatedSurface
        scrollView.wantsLayer = true
        scrollView.layer?.cornerRadius = PhasmRadius.s
        scrollView.layer?.borderWidth = 1
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        cancelButton.target = self
        cancelButton.action = #selector(cancelTapped)

        submitButton.target = self
        submitButton.action = #selector(submitTapped)

        hintLabel.font = .systemFont(ofSize: 10.5, weight: .regular)
        hintLabel.textColor = PhasmColors.textTertiary
        hintLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(separator)
        addSubview(titleLabel)
        addSubview(scrollView)
        addSubview(hintLabel)
        addSubview(cancelButton)
        addSubview(submitButton)

        NSLayoutConstraint.activate([
            separator.topAnchor.constraint(equalTo: topAnchor),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),

            titleLabel.topAnchor.constraint(equalTo: separator.bottomAnchor, constant: 8),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),

            scrollView.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 6),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            scrollView.heightAnchor.constraint(equalToConstant: 64),

            hintLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            hintLabel.centerYAnchor.constraint(equalTo: submitButton.centerYAnchor),

            submitButton.topAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: 8),
            submitButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            submitButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),

            cancelButton.trailingAnchor.constraint(equalTo: submitButton.leadingAnchor, constant: -6),
            cancelButton.centerYAnchor.constraint(equalTo: submitButton.centerYAnchor),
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

    func focusInput() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self.textView)
            let length = (self.textView.string as NSString).length
            self.textView.setSelectedRange(NSRange(location: length, length: 0))
        }
    }

    func restoreSelection(_ range: NSRange, focus: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let length = (self.textView.string as NSString).length
            let clampedLoc = range.location == NSNotFound ? length : max(0, min(range.location, length))
            let clampedLen = max(0, min(range.length, length - clampedLoc))
            if focus {
                self.window?.makeFirstResponder(self.textView)
            }
            self.textView.setSelectedRange(NSRange(location: clampedLoc, length: clampedLen))
        }
    }

    private func applyAppearance() {
        let elevated = PhasmColors.elevatedSurface.resolvedColor(in: self)
        layer?.backgroundColor = PhasmColors.mainBackground.resolvedCGColor(in: self)
        scrollView.backgroundColor = elevated
        scrollView.contentView.backgroundColor = elevated
        scrollView.layer?.borderColor = PhasmColors.panelBorder.resolvedCGColor(in: scrollView)
        textView.backgroundColor = elevated
        textView.textColor = PhasmColors.textPrimary
        textView.insertionPointColor = PhasmColors.textPrimary
        titleLabel.textColor = PhasmColors.textSecondary
        hintLabel.textColor = PhasmColors.textTertiary
    }

    @objc private func cancelTapped() {
        onCancel()
    }

    @objc private func submitTapped() {
        let trimmed = textView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onSubmit(trimmed)
    }
}

@MainActor
private final class DiffCommentInputTextView: NSTextView {
    var onSubmitShortcut: (() -> Void)?
    var onCancelShortcut: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.keyCode == 53 { // Escape
            onCancelShortcut?()
            return
        }
        if mods == .command && (event.keyCode == 36 || event.keyCode == 76) { // Cmd+Return / Cmd+Enter
            onSubmitShortcut?()
            return
        }
        super.keyDown(with: event)
    }
}

@MainActor
private final class DiffUnmatchedCommentsCardView: NSView, PhasmThemeRefreshable {
    private let headerBar = NSView()
    private let titleLabel = NSTextField(labelWithString: "Review Comments")
    private let rowsStack = NSStackView()
    private var commentRows: [DiffReviewCommentRowView] = []

    init(
        comments: [InlineReviewComment],
        onUpdateComment: @escaping (UUID, String) -> Void,
        onDeleteComment: @escaping (UUID) -> Void
    ) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.m
        layer?.masksToBounds = true
        layer?.borderWidth = 1

        headerBar.wantsLayer = true
        headerBar.translatesAutoresizingMaskIntoConstraints = false

        let title = titleLabel
        title.font = .systemFont(ofSize: 11.5, weight: .medium)
        title.textColor = PhasmColors.textSecondary
        title.translatesAutoresizingMaskIntoConstraints = false
        headerBar.addSubview(title)

        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = 0
        rowsStack.translatesAutoresizingMaskIntoConstraints = false

        for comment in comments {
            let row = DiffReviewCommentRowView(
                comment: comment,
                onSaveEdit: { updatedBody in onUpdateComment(comment.id, updatedBody) },
                onDelete: { onDeleteComment(comment.id) }
            )
            row.translatesAutoresizingMaskIntoConstraints = false
            rowsStack.addArrangedSubview(row)
            commentRows.append(row)
            row.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
        }

        addSubview(headerBar)
        addSubview(rowsStack)

        NSLayoutConstraint.activate([
            headerBar.topAnchor.constraint(equalTo: topAnchor),
            headerBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerBar.heightAnchor.constraint(equalToConstant: 28),

            title.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 10),
            title.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

            rowsStack.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            rowsStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            rowsStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            rowsStack.bottomAnchor.constraint(equalTo: bottomAnchor),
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

    func captureActiveEditDraft() -> DiffReviewCommentRowView.ActiveEditDraft? {
        commentRows.compactMap { $0.captureActiveEditDraft() }.first
    }

    @discardableResult
    func restoreActiveEditDraft(_ draft: DiffReviewCommentRowView.ActiveEditDraft) -> Bool {
        for row in commentRows where row.commentID == draft.commentID {
            row.restoreActiveEditDraft(draft)
            return true
        }
        return false
    }

    private func applyAppearance() {
        layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedCGColor(in: self)
        layer?.borderColor = PhasmColors.hairline.resolvedCGColor(in: self)
        headerBar.layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedCGColor(in: headerBar)
        titleLabel.textColor = PhasmColors.textSecondary
    }
}
