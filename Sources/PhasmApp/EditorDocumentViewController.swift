import AppKit
import ImageIO
import PhasmCore
import STTextView
import STTextViewCommon

@MainActor
final class EditorDocumentViewController: NSViewController {
    var onMarkDirty: ((Bool) -> Void)?
    var onSave: ((String) -> Void)?
    var onReloadExternalChange: (() -> Void)?
    var onKeepLocalChanges: (() -> Void)?
    var onActivate: (() -> Void)?
    var openTerminalTargetsProvider: (() -> [(tabID: UUID, title: String)])?
    var onSendSelectionToTerminal: ((UUID) -> Void)?
    var onRevealInProjectTree: ((URL) -> Void)?
    var onOpenInBrowser: ((URL) -> Void)?
    var pluginActionsProvider: ((URL?) -> [PluginAction])?
    var onRunPluginAction: ((PluginAction) -> Void)?

    let tabID: UUID

    private let pathBar = NSView()
    private let pathLabel = PhasmSelectablePathLabel()
    private let trailingActionsStack = NSStackView()
    private let markdownModeSwitcher = EditorMarkdownModeSwitcherView()
    private let openInBrowserButton = PhasmHoverButton(
        symbolName: "globe",
        lucideName: "globe",
        iconSize: 12,
        pointSize: 11,
        weight: .regular,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Open in Browser"
    )
    private let copyPathButton = PhasmHoverButton(
        symbolName: "doc.on.doc",
        lucideName: "copy",
        iconSize: 12,
        pointSize: 11,
        weight: .regular,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Copy Path"
    )
    private let revealInProjectTreeButton = PhasmHoverButton(
        symbolName: "scope",
        lucideName: "crosshair",
        iconSize: 12,
        pointSize: 11,
        weight: .regular,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Reveal in Project Files"
    )
    private let languageButton = EditorLanguageButton()
    private let pathSeparator = PhasmHairlineView(orientation: .horizontal)

    private let bannerView = NSView()
    private let bannerSeparator = PhasmHairlineView(orientation: .horizontal)
    private let bannerLabel = NSTextField(labelWithString: "File changed on disk.")
    private let reloadButton = PhasmPillButton(
        title: "Reload",
        fontSize: 11.5,
        cornerRadius: PhasmRadius.s,
        horizontalPadding: 10,
        verticalPadding: 3
    )
    private let keepButton = PhasmPillButton(
        title: "Keep",
        fontSize: 11.5,
        cornerRadius: PhasmRadius.s,
        horizontalPadding: 10,
        verticalPadding: 3
    )
    private var bannerHeightConstraint: NSLayoutConstraint?

    private let gutterView = EditorGutterView()
    private var gutterWidthConstraint: NSLayoutConstraint?
    private let editorScrollView: NSScrollView
    private let textView: PhasmTextView
    private let foldContentManagerDelegate = EditorFoldContentManagerDelegate()
    private let markdownPreviewView = EditorMarkdownPreviewView()
    private let imagePreviewView = EditorImagePreviewView()
    private let binaryFallbackView = EditorBinaryFallbackView()
    private let workspacePillView = PhasmWorkspaceStatusPillView()
    private let cursorPillView = EditorCursorPillView()
    private let findBarView = EditorFindBarView()
    private let goToLineBarView = EditorGoToLineBarView()
    private var workspacePillBottomConstraint: NSLayoutConstraint?

    private var fileURL: URL?
    private var displayKind: FileDisplayKind = .text
    private var isMarkdownPreviewActive = false
    private var manualLanguageOverride: EditorLanguageInfo?
    private var hasLoadedInitialContent = false
    private var contentLoadGeneration: UInt64 = 0
    nonisolated(unsafe) private var contentLoadTask: Task<Void, Never>?
    private var isLoadingContent = false
    private var pendingNavigation: (line: Int, column: Int?)?

    private enum LoadedDisplayContent: Sendable {
        case cgImage(CGImage, byteCount: Int)
        case imageData(Data, byteCount: Int)
        case binary(byteCount: Int)
        case text(String, byteCount: Int)
    }

    var isEditableTextDocument: Bool {
        displayKind == .text
    }

    var isMarkdownDocument: Bool {
        isEditableTextDocument && (fileURL.map(MarkdownRenderer.isMarkdownFile) ?? false)
    }

    var isMermaidDocument: Bool {
        isEditableTextDocument && (fileURL.map(MarkdownRenderer.isMermaidFile) ?? false)
    }

    var supportsDocumentPreview: Bool {
        isMarkdownDocument || isMermaidDocument
    }

    var isHTMLDocument: Bool {
        isEditableTextDocument && (fileURL.map(MarkdownRenderer.isHTMLFile) ?? false)
    }

    var isScratchDocument: Bool {
        fileURL.map { ScratchFileStore.isScratchFile($0) } ?? false
    }

    var isShowingMarkdownPreview: Bool {
        isMarkdownPreviewActive && supportsDocumentPreview
    }

    var isEditorTextViewFirstResponder: Bool {
        guard isEditableTextDocument, !isShowingMarkdownPreview, isViewLoaded else { return false }
        return view.window?.firstResponder === textView
    }

    var isFindBarOpen: Bool {
        isViewLoaded && !findBarView.isHidden
    }

    var isGoToLineBarOpen: Bool {
        isViewLoaded && !goToLineBarView.isHidden
    }

    private var isProgrammaticEdit = false
    private var editorFont: NSFont = .monospacedSystemFont(ofSize: 13, weight: .regular)
    private var editorFontName: String = "SFMono-Regular"
    private var editorFontSize: CGFloat = 13
    private var tabWidth: Int = 4
    private var themePreference: PhasmTheme = .system
    private var activePalette: PhasmColorPalette?
    private var largeFileThresholdBytes: Int = 1_048_576
    private var byteCount: Int = 0
    private var hasExternalUpdate = false
    private var cursorPosition: (line: Int, column: Int) = (1, 1)

    private let syntaxPluginID = STPluginIdentifier("phasm.textmate.syntax")
    private var activeSyntaxLanguage: EditorSyntaxLanguage?
    private var activeThemeSignature: ThemeSignature?
    private var isSyntaxHighlightingActive = false
    private var lastAppliedNavigation: (line: Int?, column: Int?) = (nil, nil)
    private var gitGutterMarkers: [Int: GitGutterLineKind] = [:]
    private var lineIndex = EditorLineIndex(text: "")
    private var foldState = EditorFoldState()
    nonisolated(unsafe) private var foldingTask: Task<Void, Never>?
    private var foldingGeneration: UInt64 = 0
    private var foldBadgeViews: [Int: EditorFoldBadgeButton] = [:]
    private var pendingFoldBadgeUpdate = false
    private var pendingFoldLayoutRefreshAfterEdit = false
    private var pendingLineIndexEdits: [(range: NSRange, replacement: String)] = []
    private var documentEditGeneration: UInt64 = 0
    private var highlightedBracketRanges: [NSTextRange] = []
    private var highlightedFindMatchRanges: [NSTextRange] = []
    private var highlightedFindSlice: Range<Int>?
    private var highlightedActiveFindMatchIndex: Int?
    private var findMatches: [NSRange] = []
    private var activeFindMatchIndex: Int?
    private var findRegexError: String?
    nonisolated(unsafe) private var findSearchTask: Task<Void, Never>?
    private var findSearchGeneration: UInt64 = 0
    nonisolated(unsafe) private var replaceAllTask: Task<Void, Never>?
    private var replaceAllGeneration: UInt64 = 0
    private var preferredVerticalCursorColumn: Int?
    private var isAdjustingVerticalCursors = false

    private struct ThemeSignature: Equatable {
        let isDark: Bool
        let palette: PhasmColorPalette?
        let fontName: String
        let fontSize: CGFloat
    }

    private struct PathBarRenderState: Equatable {
        let path: String?
        let themeSignature: ThemeSignature
    }

    private var renderedPathBarState: PathBarRenderState?

    init(tabID: UUID, fileURL: URL?) {
        self.tabID = tabID
        self.fileURL = fileURL?.standardizedFileURL
        let scrollView = PhasmTextView.scrollableTextView()
        self.editorScrollView = scrollView
        self.textView = scrollView.documentView as! PhasmTextView
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        contentLoadTask?.cancel()
        findSearchTask?.cancel()
        replaceAllTask?.cancel()
        foldingTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    override func loadView() {
        let rootView = EditorContainerView()
        rootView.wantsLayer = true
        rootView.onEffectiveAppearanceChange = { [weak self] in
            self?.handleAppearanceChanged()
        }
        rootView.onMouseDown = { [weak self] in
            self?.onActivate?()
        }
        view = rootView

        setupPathBar()
        setupBanner()
        setupEditor()

        workspacePillView.isHidden = true
        markdownPreviewView.isHidden = true
        imagePreviewView.isHidden = true
        binaryFallbackView.isHidden = true
        findBarView.isHidden = true
        goToLineBarView.isHidden = true

        setupOverlayBars()
        cursorPillView.onClick = { [weak self] in
            self?.onActivate?()
            self?.showGoToLineBar()
        }

        view.addSubview(pathBar)
        view.addSubview(pathSeparator)
        view.addSubview(bannerView)
        view.addSubview(gutterView)
        view.addSubview(editorScrollView)
        view.addSubview(markdownPreviewView)
        view.addSubview(imagePreviewView)
        view.addSubview(binaryFallbackView)
        view.addSubview(findBarView)
        view.addSubview(goToLineBarView)
        view.addSubview(workspacePillView)
        view.addSubview(cursorPillView)

        let bannerHeight = bannerView.heightAnchor.constraint(equalToConstant: 0)
        bannerHeightConstraint = bannerHeight
        let gutterWidth = gutterView.widthAnchor.constraint(equalToConstant: gutterView.requiredWidth())
        gutterWidthConstraint = gutterWidth
        let workspacePillBottom = workspacePillView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -10)
        workspacePillBottomConstraint = workspacePillBottom

        NSLayoutConstraint.activate([
            pathBar.topAnchor.constraint(equalTo: view.topAnchor),
            pathBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            pathBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            pathBar.heightAnchor.constraint(equalToConstant: PhasmDesign.pathBarHeight),

            pathSeparator.topAnchor.constraint(equalTo: pathBar.bottomAnchor),
            pathSeparator.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            pathSeparator.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            bannerView.topAnchor.constraint(equalTo: pathSeparator.bottomAnchor),
            bannerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bannerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bannerHeight,

            gutterView.topAnchor.constraint(equalTo: bannerView.bottomAnchor),
            gutterView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            gutterView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            gutterWidth,

            editorScrollView.topAnchor.constraint(equalTo: bannerView.bottomAnchor),
            editorScrollView.leadingAnchor.constraint(equalTo: gutterView.trailingAnchor),
            editorScrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            editorScrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            markdownPreviewView.topAnchor.constraint(equalTo: bannerView.bottomAnchor),
            markdownPreviewView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            markdownPreviewView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            markdownPreviewView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            imagePreviewView.topAnchor.constraint(equalTo: bannerView.bottomAnchor),
            imagePreviewView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            imagePreviewView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            imagePreviewView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            binaryFallbackView.topAnchor.constraint(equalTo: bannerView.bottomAnchor),
            binaryFallbackView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            binaryFallbackView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            binaryFallbackView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            workspacePillView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            workspacePillBottom,
            workspacePillView.trailingAnchor.constraint(lessThanOrEqualTo: cursorPillView.leadingAnchor, constant: -8),

            cursorPillView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            cursorPillView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -10),

            findBarView.topAnchor.constraint(equalTo: bannerView.bottomAnchor, constant: 8),
            findBarView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),

            goToLineBarView.topAnchor.constraint(equalTo: bannerView.bottomAnchor, constant: 8),
            goToLineBarView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
        ])

        updatePathBar()
        updateCursorPosition()
    }

    func applyConfig(_ config: PhasmConfig) {
        let size = CGFloat(config.editorFontSize)
        editorFontName = config.editorFontName
        editorFontSize = size
        editorFont = NSFont(name: config.editorFontName, size: size)
            ?? .monospacedSystemFont(ofSize: size, weight: .regular)
        tabWidth = config.tabWidth
        themePreference = config.theme
        activePalette = config.resolvePalette()
        largeFileThresholdBytes = config.largeFileThresholdBytes

        if isViewLoaded {
            applyEditorFormatting()
            updatePathBar()
            markdownModeSwitcher.refreshTheme()
            openInBrowserButton.applyAppearance()
            copyPathButton.applyAppearance()
            revealInProjectTreeButton.applyAppearance()
            languageButton.refreshTheme()
            pathSeparator.refreshTheme()
            cursorPillView.refreshTheme()
            workspacePillView.refreshTheme()
            findBarView.refreshTheme()
            goToLineBarView.refreshTheme()
            markdownPreviewView.refreshTheme()
            imagePreviewView.refreshTheme()
            binaryFallbackView.refreshTheme()
            bannerLabel.textColor = PhasmColors.textPrimary
            bannerView.layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedCGColor(in: bannerView)
            bannerSeparator.refreshTheme()
            reloadButton.refreshTheme()
            keepButton.refreshTheme()
            if hasLoadedInitialContent, isEditableTextDocument {
                applyLargeFileBehavior(byteCount: byteCount, hasExternalUpdate: hasExternalUpdate)
                let isLarge = byteCount > largeFileThresholdBytes
                syncSyntaxHighlighting(isLarge: isLarge, forceReattach: false)
                updateMatchingBracketHighlight()
                if isFindBarOpen {
                    clearFindMatchHighlights()
                    updateFindMatchHighlights()
                }
                if isShowingMarkdownPreview {
                    refreshMarkdownPreview()
                }
            }
        }
    }

    func refreshTheme(theme: PhasmTheme, palette: PhasmColorPalette?) {
        themePreference = theme
        activePalette = palette
        handleAppearanceChanged()
    }

    func configure(
        tab: MainTabItem,
        workspaceName: String? = nil,
        branchName: String? = nil,
        showWorkspacePill: Bool = false,
        fileContentProvider: () -> String?
    ) {
        loadViewIfNeeded()
        fileURL = tab.fileURL?.standardizedFileURL
        hasExternalUpdate = tab.hasExternalUpdate

        if !hasLoadedInitialContent {
            hasLoadedInitialContent = true
            if case .file(let line, let column) = tab.kind, let line {
                pendingNavigation = (line, column)
            }
            let preloaded = fileContentProvider()
            loadDisplayContent(
                resetImageZoom: true,
                preloadedText: preloaded,
                forceReattachSyntax: false,
                refreshMarkdownOnComplete: false
            )
        } else if isLoadingContent {
            if case .file(let line, let column) = tab.kind, let line {
                pendingNavigation = (line, column)
            }
            updatePathBar()
        } else if isEditableTextDocument {
            let currentText = textView.text ?? ""
            byteCount = currentText.utf8.count
            let isLarge = byteCount > largeFileThresholdBytes
            applyLargeFileBehavior(byteCount: byteCount, hasExternalUpdate: tab.hasExternalUpdate)
            updatePathBar()
            syncSyntaxHighlighting(isLarge: isLarge, forceReattach: false)

            if case .file(let line, let column) = tab.kind,
               let line,
               lastAppliedNavigation.line != line || lastAppliedNavigation.column != column {
                lastAppliedNavigation = (line, column)
                scrollTo(line: line, column: column ?? 1)
            }

            updateCursorPosition()
        } else {
            updatePathBar()
            setBannerVisible(false)
        }

        let hasWorkspace = !(workspaceName?.isEmpty ?? true)
        workspacePillView.update(workspaceName: workspaceName, branchName: branchName)
        workspacePillView.isHidden = !showWorkspacePill || !hasWorkspace
    }

    func reloadContent(_ content: String?) {
        loadViewIfNeeded()
        hasLoadedInitialContent = true
        hasExternalUpdate = false
        removeSyntaxHighlightingPlugin()
        let wasImage = (displayKind == .image)
        loadDisplayContent(
            resetImageZoom: !wasImage,
            preloadedText: content,
            forceReattachSyntax: true,
            refreshMarkdownOnComplete: true
        )
    }

    func replaceTextPreservingCursor(_ newText: String, markDirty: Bool) {
        loadViewIfNeeded()
        guard isEditableTextDocument else { return }
        let savedCursor = cursorPosition
        let savedOrigin = editorScrollView.contentView.bounds.origin

        setTextProgrammatically(newText)
        byteCount = newText.utf8.count

        let nsText = newText as NSString
        let targetLocation = utf16Location(forLine: savedCursor.line, column: savedCursor.column, in: nsText)
        textView.textSelection = NSRange(location: targetLocation, length: 0)

        let maxY = max(0, (editorScrollView.documentView?.bounds.height ?? 0) - editorScrollView.contentView.bounds.height)
        let clampedOrigin = NSPoint(x: savedOrigin.x, y: min(max(0, savedOrigin.y), maxY))
        editorScrollView.contentView.scroll(to: clampedOrigin)
        editorScrollView.reflectScrolledClipView(editorScrollView.contentView)

        updateCursorPosition()
        recomputeFolding(debounceNanoseconds: 0)
        if isShowingMarkdownPreview {
            refreshMarkdownPreview()
        }
        if markDirty {
            onMarkDirty?(true)
        }
    }

    func currentText() -> String {
        textView.text ?? ""
    }

    func currentSelectionReference(workspaceRoot: URL?) -> String? {
        guard isEditableTextDocument, let fileURL else { return nil }
        let text = textView.text ?? ""
        let selected = textView.selectedRange()
        let safeRange = selected.location == NSNotFound ? NSRange(location: 0, length: 0) : selected
        return InlineReviewFormatter.formatEditorReference(
            fileURL: fileURL,
            workspaceRoot: workspaceRoot,
            utf16Range: safeRange,
            in: text
        )
    }

    func currentActionContext(workspaceRoot: URL?, socketPath: String?) -> PluginActionContextData {
        guard isEditableTextDocument else {
            return PluginActionContextData(
                workspaceRoot: workspaceRoot,
                fileURL: fileURL,
                line: nil,
                selection: nil,
                socketPath: socketPath
            )
        }
        let text = textView.text ?? ""
        let nsText = text as NSString
        let selected = textView.selectedRange()
        let safeRange = selected.location == NSNotFound ? NSRange(location: 0, length: 0) : selected
        let clampedStart = max(0, min(safeRange.location, nsText.length))
        let clampedLength = max(0, min(safeRange.length, nsText.length - clampedStart))
        let clampedRange = NSRange(location: clampedStart, length: clampedLength)

        let lineRange = InlineReviewFormatter.lineRange(for: clampedRange, in: text)
        let selectionText = clampedRange.length > 0 ? nsText.substring(with: clampedRange) : nil

        return PluginActionContextData(
            workspaceRoot: workspaceRoot,
            fileURL: fileURL,
            line: lineRange.lowerBound,
            selection: selectionText,
            socketPath: socketPath
        )
    }

    func saveDocument() {
        guard isEditableTextDocument, hasLoadedInitialContent else { return }
        onSave?(textView.text ?? "")
    }

    func focusEditor() {
        loadViewIfNeeded()
        if isEditableTextDocument {
            view.window?.makeFirstResponder(textView)
        } else {
            view.window?.makeFirstResponder(view)
        }
    }

    func setGitGutterMarkers(_ markers: [Int: GitGutterLineKind]) {
        guard markers != gitGutterMarkers else { return }
        gitGutterMarkers = markers
        if isViewLoaded {
            gutterView.gitGutterMarkers = markers
            gutterView.needsDisplay = true
        }
    }

    func toggleLineComment() {
        guard isEditableTextDocument, isViewLoaded, textView.isEditable else { return }
        let text = textView.text ?? ""
        let selection = textView.selectedRange()
        let syntax = EditorEditing.commentSyntax(
            forExtension: fileURL?.pathExtension,
            fileName: fileURL?.lastPathComponent,
            languageDisplayName: manualLanguageOverride?.displayName
        )
        let edit = EditorEditing.toggleLineComment(in: text, selection: selection, syntax: syntax)
        textView.breakUndoCoalescing()
        textView.applyUndoableEdit(edit)
        textView.breakUndoCoalescing()
        updateCursorPosition()
        updateMatchingBracketHighlight()
    }

    func moveLines(_ direction: LineMoveDirection) {
        guard isEditableTextDocument, isViewLoaded, textView.isEditable else { return }
        let text = textView.text ?? ""
        let selection = textView.selectedRange()
        guard let edit = EditorEditing.moveLines(direction, in: text, selection: selection) else { return }
        textView.breakUndoCoalescing()
        textView.applyUndoableEdit(edit)
        textView.breakUndoCoalescing()
        textView.scrollRangeToVisible(edit.selectedRange)
        updateCursorPosition()
        updateMatchingBracketHighlight()
    }

    func toggleMarkdownPreview() {
        guard supportsDocumentPreview else { return }
        loadViewIfNeeded()
        isMarkdownPreviewActive.toggle()
        syncMarkdownPreviewVisibility()
    }

    private func setMarkdownPreviewActive(_ active: Bool) {
        onActivate?()
        guard supportsDocumentPreview else { return }
        loadViewIfNeeded()
        guard isMarkdownPreviewActive != active else {
            if !active && isEditableTextDocument {
                view.window?.makeFirstResponder(textView)
            }
            return
        }
        isMarkdownPreviewActive = active
        syncMarkdownPreviewVisibility()
    }

    private func syncMarkdownPreviewVisibility() {
        let showPreview = isShowingMarkdownPreview
        gutterView.isHidden = (displayKind != .text) || showPreview
        editorScrollView.isHidden = (displayKind != .text) || showPreview
        markdownPreviewView.isHidden = !showPreview
        cursorPillView.isHidden = (displayKind != .text) || showPreview
        languageButton.isHidden = (displayKind != .text)

        markdownModeSwitcher.isPreviewActive = showPreview

        if showPreview {
            closeFindBar(restoreFocus: false)
            closeGoToLineBar(restoreFocus: false)
            refreshMarkdownPreview()
        } else if isEditableTextDocument {
            view.window?.makeFirstResponder(textView)
        }
    }

    private func refreshMarkdownPreview() {
        guard isShowingMarkdownPreview else { return }
        let isDark = currentThemeSignature().isDark
        if isMermaidDocument {
            markdownPreviewView.renderMermaid(
                source: textView.text ?? "",
                baseURL: fileURL,
                isDark: isDark,
                palette: activePalette
            )
        } else {
            markdownPreviewView.render(
                markdown: textView.text ?? "",
                baseURL: fileURL,
                isDark: isDark,
                palette: activePalette
            )
        }
    }

    private func setupPathBar() {
        pathBar.translatesAutoresizingMaskIntoConstraints = false

        pathLabel.font = .systemFont(ofSize: 12, weight: .regular)
        pathLabel.textColor = PhasmColors.textPrimary

        markdownModeSwitcher.onSelectMode = { [weak self] showPreview in
            self?.setMarkdownPreviewActive(showPreview)
        }

        openInBrowserButton.target = self
        openInBrowserButton.action = #selector(openInBrowserButtonTapped)

        copyPathButton.target = self
        copyPathButton.action = #selector(copyPathButtonTapped)

        revealInProjectTreeButton.target = self
        revealInProjectTreeButton.action = #selector(revealInProjectTreeButtonTapped)

        languageButton.target = self
        languageButton.action = #selector(languageButtonTapped)

        trailingActionsStack.orientation = .horizontal
        trailingActionsStack.alignment = .centerY
        trailingActionsStack.spacing = PhasmSpacing.xs
        trailingActionsStack.detachesHiddenViews = true
        trailingActionsStack.translatesAutoresizingMaskIntoConstraints = false
        trailingActionsStack.setContentHuggingPriority(.required, for: .horizontal)
        trailingActionsStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        trailingActionsStack.addArrangedSubview(markdownModeSwitcher)
        for button in [openInBrowserButton, copyPathButton, revealInProjectTreeButton] {
            trailingActionsStack.addArrangedSubview(button)
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 22),
                button.heightAnchor.constraint(equalToConstant: 22),
            ])
        }
        trailingActionsStack.addArrangedSubview(languageButton)

        pathBar.addSubview(pathLabel)
        pathBar.addSubview(trailingActionsStack)

        NSLayoutConstraint.activate([
            pathLabel.leadingAnchor.constraint(equalTo: pathBar.leadingAnchor, constant: PhasmSpacing.sm),
            pathLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingActionsStack.leadingAnchor, constant: -PhasmSpacing.s),
            pathLabel.centerYAnchor.constraint(equalTo: pathBar.centerYAnchor),

            trailingActionsStack.trailingAnchor.constraint(equalTo: pathBar.trailingAnchor, constant: -PhasmSpacing.s),
            trailingActionsStack.centerYAnchor.constraint(equalTo: pathBar.centerYAnchor),
        ])
    }

    private func effectiveLanguageInfo() -> EditorLanguageInfo {
        if let manualLanguageOverride {
            return manualLanguageOverride
        }
        if let fileURL {
            let firstLine = EditorLanguageInfo.firstLine(of: textView.text ?? "")
            return EditorLanguageInfo.detect(for: fileURL, firstLine: firstLine)
        }
        return .plainText
    }

    private func updatePathBar() {
        let targetState = PathBarRenderState(
            path: fileURL?.path,
            themeSignature: currentThemeSignature()
        )
        if renderedPathBarState != targetState {
            renderedPathBarState = targetState
            if let fileURL {
                let fullPath = fileURL.path
                let fileName = fileURL.lastPathComponent
                let directoryPrefix = String(fullPath.dropLast(fileName.count))

                let paragraph = NSMutableParagraphStyle()
                paragraph.lineBreakMode = .byTruncatingMiddle

                let font = NSFont.systemFont(ofSize: 12, weight: .regular)
                let attributed = NSMutableAttributedString(
                    string: directoryPrefix,
                    attributes: [
                        .font: font,
                        .foregroundColor: PhasmColors.textSecondary,
                        .paragraphStyle: paragraph,
                    ]
                )
                attributed.append(
                    NSAttributedString(
                        string: fileName,
                        attributes: [
                            .font: font,
                            .foregroundColor: PhasmColors.textPrimary,
                            .paragraphStyle: paragraph,
                        ]
                    )
                )
                pathLabel.setAttributedPath(attributed, fallbackTextColor: PhasmColors.textPrimary)
                pathLabel.toolTip = fullPath
            } else {
                pathLabel.textColor = PhasmColors.textPrimary
                pathLabel.stringValue = ""
                pathLabel.toolTip = nil
            }
        }

        let hasFile = fileURL != nil
        let isScratch = isScratchDocument
        let showMarkdownToggle = supportsDocumentPreview
        let showOpenInBrowser = isHTMLDocument

        markdownModeSwitcher.isEnabled = showMarkdownToggle
        markdownModeSwitcher.isHidden = !showMarkdownToggle
        markdownModeSwitcher.isPreviewActive = isShowingMarkdownPreview
        openInBrowserButton.isEnabled = showOpenInBrowser
        openInBrowserButton.isHidden = !showOpenInBrowser
        copyPathButton.isEnabled = hasFile
        copyPathButton.isHidden = !hasFile
        revealInProjectTreeButton.isEnabled = hasFile && !isScratch
        revealInProjectTreeButton.isHidden = !hasFile || isScratch

        languageButton.isHidden = !isEditableTextDocument
        if isEditableTextDocument {
            languageButton.setTitle(effectiveLanguageInfo().displayName)
        }
    }

    private func loadDisplayContent(
        resetImageZoom: Bool,
        preloadedText: String?,
        forceReattachSyntax: Bool,
        refreshMarkdownOnComplete: Bool
    ) {
        contentLoadTask?.cancel()
        contentLoadTask = nil
        contentLoadGeneration &+= 1
        let generation = contentLoadGeneration

        findSearchTask?.cancel()
        findSearchTask = nil
        findSearchGeneration &+= 1
        replaceAllTask?.cancel()
        replaceAllTask = nil
        replaceAllGeneration &+= 1
        documentEditGeneration &+= 1
        resetFoldingState()

        guard let url = fileURL else {
            isLoadingContent = false
            applyDisplayMode(.text)
            let loaded = preloadedText ?? ""
            setTextProgrammatically(loaded)
            byteCount = loaded.utf8.count
            finishApplyingLoadedText(
                forceReattachSyntax: forceReattachSyntax,
                refreshMarkdown: refreshMarkdownOnComplete
            )
            return
        }

        if let preloadedText {
            isLoadingContent = false
            applyDisplayMode(.text)
            setTextProgrammatically(preloadedText)
            byteCount = preloadedText.utf8.count
            finishApplyingLoadedText(
                forceReattachSyntax: forceReattachSyntax,
                refreshMarkdown: refreshMarkdownOnComplete
            )
            return
        }

        isLoadingContent = true
        updatePathBar()
        let expectedTabID = tabID
        contentLoadTask = Task { [weak self] in
            let loaded = await Task.detached(priority: .userInitiated) {
                Self.loadFileContentFromDisk(at: url)
            }.value
            guard let self,
                  !Task.isCancelled,
                  self.contentLoadGeneration == generation,
                  self.tabID == expectedTabID,
                  self.fileURL == url
            else { return }
            self.contentLoadTask = nil
            self.isLoadingContent = false
            self.applyLoadedDisplayContent(
                loaded,
                url: url,
                resetImageZoom: resetImageZoom,
                forceReattachSyntax: forceReattachSyntax,
                refreshMarkdownOnComplete: refreshMarkdownOnComplete
            )
        }
    }

    private nonisolated static func loadFileContentFromDisk(at url: URL) -> LoadedDisplayContent {
        let fileSize = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        switch FileContentClassifier.classifyFile(at: url) {
        case .image:
            if let data = try? Data(contentsOf: url) {
                if let source = CGImageSourceCreateWithData(data as CFData, nil),
                   let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                    return .cgImage(cgImage, byteCount: fileSize ?? data.count)
                }
                return .imageData(data, byteCount: fileSize ?? data.count)
            }
            return .binary(byteCount: fileSize ?? 0)
        case .binary:
            return .binary(byteCount: fileSize ?? 0)
        case .text:
            let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            return .text(text, byteCount: fileSize ?? text.utf8.count)
        }
    }

    private func applyLoadedDisplayContent(
        _ loaded: LoadedDisplayContent,
        url: URL,
        resetImageZoom: Bool,
        forceReattachSyntax: Bool,
        refreshMarkdownOnComplete: Bool
    ) {
        switch loaded {
        case .cgImage(let cgImage, let size):
            let image = NSImage(
                cgImage: cgImage,
                size: NSSize(width: cgImage.width, height: cgImage.height)
            )
            applyDisplayMode(.image)
            imagePreviewView.configure(url: url, image: image, resetZoom: resetImageZoom)
            byteCount = size
            updatePathBar()
            setBannerVisible(false)
        case .imageData(let data, let size):
            if let image = NSImage(data: data) {
                applyDisplayMode(.image)
                imagePreviewView.configure(url: url, image: image, resetZoom: resetImageZoom)
            } else {
                applyDisplayMode(.binary)
                binaryFallbackView.configure(url: url)
            }
            byteCount = size
            updatePathBar()
            setBannerVisible(false)
        case .binary(let size):
            applyDisplayMode(.binary)
            binaryFallbackView.configure(url: url)
            byteCount = size
            updatePathBar()
            setBannerVisible(false)
        case .text(let text, let size):
            applyDisplayMode(.text)
            setTextProgrammatically(text)
            byteCount = size
            finishApplyingLoadedText(
                forceReattachSyntax: forceReattachSyntax,
                refreshMarkdown: refreshMarkdownOnComplete
            )
        }
    }

    private func finishApplyingLoadedText(forceReattachSyntax: Bool, refreshMarkdown: Bool) {
        let isLarge = byteCount > largeFileThresholdBytes
        applyLargeFileBehavior(byteCount: byteCount, hasExternalUpdate: hasExternalUpdate)
        updatePathBar()
        syncSyntaxHighlighting(isLarge: isLarge, forceReattach: forceReattachSyntax)
        var prebuiltIndex: EditorLineIndex?
        if byteCount <= 512_000 {
            let currentText = textView.text ?? ""
            let idx = EditorLineIndex(text: currentText)
            lineIndex = idx
            prebuiltIndex = idx
            foldContentManagerDelegate.lineIndex = idx
            gutterView.lineIndex = idx
            updateGutterWidth()
        }
        recomputeFolding(debounceNanoseconds: 0, existingLineIndex: prebuiltIndex)
        if let nav = pendingNavigation {
            pendingNavigation = nil
            lastAppliedNavigation = (nav.line, nav.column)
            scrollTo(line: nav.line, column: nav.column ?? 1)
        }
        updateCursorPosition()
        gutterView.needsDisplay = true
        if refreshMarkdown && isShowingMarkdownPreview {
            refreshMarkdownPreview()
        }
    }

    private func applyDisplayMode(_ kind: FileDisplayKind) {
        displayKind = kind
        if kind != .text || !supportsDocumentPreview {
            isMarkdownPreviewActive = false
        }
        let showPreview = isShowingMarkdownPreview
        gutterView.isHidden = (kind != .text) || showPreview
        editorScrollView.isHidden = (kind != .text) || showPreview
        markdownPreviewView.isHidden = !showPreview
        imagePreviewView.isHidden = (kind != .image)
        binaryFallbackView.isHidden = (kind != .binary)
        cursorPillView.isHidden = (kind != .text) || showPreview
        languageButton.isHidden = (kind != .text)
        workspacePillBottomConstraint?.constant = (kind == .image) ? -(EditorImagePreviewView.toolbarHeight + 10) : -10
        if kind != .text {
            closeFindBar(restoreFocus: false)
            closeGoToLineBar(restoreFocus: false)
            setBannerVisible(false)
            removeSyntaxHighlightingPlugin()
        }
    }

    private func setupBanner() {
        bannerView.wantsLayer = true
        bannerView.translatesAutoresizingMaskIntoConstraints = false
        bannerView.isHidden = true

        bannerLabel.font = .systemFont(ofSize: 12, weight: .medium)
        bannerLabel.textColor = PhasmColors.textPrimary
        bannerLabel.lineBreakMode = .byTruncatingTail
        bannerLabel.translatesAutoresizingMaskIntoConstraints = false
        bannerLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        reloadButton.target = self
        reloadButton.action = #selector(reloadBannerTapped)

        keepButton.target = self
        keepButton.action = #selector(keepBannerTapped)

        bannerView.addSubview(bannerLabel)
        bannerView.addSubview(reloadButton)
        bannerView.addSubview(keepButton)
        bannerView.addSubview(bannerSeparator)

        NSLayoutConstraint.activate([
            bannerLabel.leadingAnchor.constraint(equalTo: bannerView.leadingAnchor, constant: PhasmSpacing.sm),
            bannerLabel.trailingAnchor.constraint(lessThanOrEqualTo: reloadButton.leadingAnchor, constant: -PhasmSpacing.s),
            bannerLabel.centerYAnchor.constraint(equalTo: bannerView.centerYAnchor),

            keepButton.trailingAnchor.constraint(equalTo: bannerView.trailingAnchor, constant: -PhasmSpacing.sm),
            keepButton.centerYAnchor.constraint(equalTo: bannerView.centerYAnchor),

            reloadButton.trailingAnchor.constraint(equalTo: keepButton.leadingAnchor, constant: -6),
            reloadButton.centerYAnchor.constraint(equalTo: bannerView.centerYAnchor),

            bannerSeparator.leadingAnchor.constraint(equalTo: bannerView.leadingAnchor),
            bannerSeparator.trailingAnchor.constraint(equalTo: bannerView.trailingAnchor),
            bannerSeparator.bottomAnchor.constraint(equalTo: bannerView.bottomAnchor),
        ])
    }

    private func setupEditor() {
        editorScrollView.hasVerticalScroller = true
        editorScrollView.hasHorizontalScroller = false
        editorScrollView.drawsBackground = true
        editorScrollView.backgroundColor = PhasmColors.mainBackground
        editorScrollView.translatesAutoresizingMaskIntoConstraints = false
        editorScrollView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        editorScrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(editorScrollViewBoundsDidChange(_:)),
            name: NSView.boundsDidChangeNotification,
            object: editorScrollView.contentView
        )

        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = true
        textView.isIncrementalSearchingEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticTextCompletionEnabled = false
        textView.highlightSelectedLine = true
        textView.showsLineNumbers = false
        textView.isHorizontallyResizable = false
        textView.textDelegate = self
        textView.textContentManager.delegate = foldContentManagerDelegate

        textView.onHandleTypedCharacter = { [weak self] character in
            guard let self else { return nil }
            let text = self.textView.text ?? ""
            return EditorEditing.handleTypedCharacter(character, in: text, selection: self.textView.selectedRange())
        }
        textView.onHandleBackspace = { [weak self] in
            guard let self else { return nil }
            let text = self.textView.text ?? ""
            return EditorEditing.handleBackspace(in: text, selection: self.textView.selectedRange())
        }
        textView.onHandleNewline = { [weak self] in
            guard let self else { return nil }
            let text = self.textView.text ?? ""
            return EditorEditing.handleNewline(in: text, selection: self.textView.selectedRange(), tabWidth: self.tabWidth)
        }
        textView.onHandleEscape = { [weak self] in
            self?.handleEscapeKey() ?? false
        }
        textView.onTextFinderAction = { [weak self] action in
            self?.handleTextFinderAction(action)
        }
        textView.onPopulateContextMenu = { [weak self] menu in
            self?.populateContextMenu(menu)
        }
        textView.onDidLayout = { [weak self] in
            self?.handleTextViewDidLayout()
        }

        gutterView.textView = textView
        gutterView.gitGutterMarkers = gitGutterMarkers
        gutterView.onActivate = { [weak self] in
            self?.onActivate?()
        }
        gutterView.onToggleFold = { [weak self] line in
            self?.toggleFold(atLine: line)
        }

        applyEditorFormatting()
    }

    private func applyEditorFormatting() {
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            let mainBackground = PhasmColors.mainBackground.resolvedColor(in: view)
            let textPrimary = PhasmColors.textPrimary.resolvedColor(in: view)
            let selectedLineHighlight = PhasmColors.selectedLineHighlight.resolvedColor(in: view)
            let insertionColor = (activePalette.flatMap { NSColor.phasmHex($0.cursor) } ?? PhasmColors.textPrimary)
                .resolvedColor(in: view)

            view.layer?.backgroundColor = mainBackground.cgColor
            editorScrollView.backgroundColor = mainBackground
            editorScrollView.contentView.backgroundColor = mainBackground

            textView.font = editorFont
            textView.textColor = textPrimary
            textView.insertionPointColor = insertionColor
            textView.backgroundColor = mainBackground
            textView.selectedLineHighlightColor = selectedLineHighlight
            textView.needsDisplay = true

            gutterView.editorFont = editorFont
            updateGutterWidth()
            gutterView.needsDisplay = true

            for badge in foldBadgeViews.values {
                badge.refreshTheme()
            }
        }

        let spaceWidth = (" " as NSString).size(withAttributes: [.font: editorFont]).width
        let tabInterval = max(12, spaceWidth * CGFloat(tabWidth))
        let paragraph = NSMutableParagraphStyle()
        paragraph.tabStops = []
        paragraph.defaultTabInterval = tabInterval
        textView.defaultParagraphStyle = paragraph
    }

    private func currentThemeSignature() -> ThemeSignature {
        let isDark: Bool
        switch themePreference {
        case .dark:
            isDark = true
        case .light:
            isDark = false
        case .ghostty, .preset:
            if let activePalette {
                isDark = activePalette.appearance == .dark
            } else {
                let effective = isViewLoaded ? view.effectiveAppearance : NSApp.effectiveAppearance
                isDark = effective.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            }
        case .system:
            let effective = isViewLoaded ? view.effectiveAppearance : NSApp.effectiveAppearance
            isDark = effective.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }
        return ThemeSignature(
            isDark: isDark,
            palette: activePalette,
            fontName: editorFontName,
            fontSize: editorFontSize
        )
    }

    private func handleAppearanceChanged() {
        guard isViewLoaded else { return }
        applyEditorFormatting()
        updatePathBar()
        markdownModeSwitcher.refreshTheme()
        openInBrowserButton.applyAppearance()
        copyPathButton.applyAppearance()
        revealInProjectTreeButton.applyAppearance()
        languageButton.refreshTheme()
        pathSeparator.refreshTheme()
        cursorPillView.refreshTheme()
        workspacePillView.refreshTheme()
        findBarView.refreshTheme()
        goToLineBarView.refreshTheme()
        markdownPreviewView.refreshTheme()
        imagePreviewView.refreshTheme()
        binaryFallbackView.refreshTheme()
        bannerLabel.textColor = PhasmColors.textPrimary
        bannerView.layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedCGColor(in: bannerView)
        bannerSeparator.refreshTheme()
        reloadButton.refreshTheme()
        keepButton.refreshTheme()
        guard hasLoadedInitialContent, isEditableTextDocument else { return }
        let isLarge = byteCount > largeFileThresholdBytes
        syncSyntaxHighlighting(isLarge: isLarge, forceReattach: false)
        updateMatchingBracketHighlight()
        if isFindBarOpen {
            clearFindMatchHighlights()
            updateFindMatchHighlights()
        }
        if isShowingMarkdownPreview {
            refreshMarkdownPreview()
        }
    }

    private func syncSyntaxHighlighting(isLarge: Bool, forceReattach: Bool) {
        let targetLanguage: EditorSyntaxLanguage? = isLarge ? nil : effectiveLanguageInfo().syntax
        let signature = currentThemeSignature()
        let shouldBeActive = targetLanguage != nil

        if !forceReattach,
           activeSyntaxLanguage == targetLanguage,
           activeThemeSignature == signature,
           isSyntaxHighlightingActive == shouldBeActive {
            return
        }

        removeSyntaxHighlightingPlugin()
        applyEditorFormatting()

        guard let targetLanguage else {
            activeThemeSignature = signature
            return
        }

        let theme = EditorThemeBuilder.makeTheme(
            isDark: signature.isDark,
            palette: signature.palette,
            baseFont: editorFont
        )
        textView.addPlugin(TextMateSyntaxPlugin(language: targetLanguage, theme: theme), id: syntaxPluginID)
        activeSyntaxLanguage = targetLanguage
        activeThemeSignature = signature
        isSyntaxHighlightingActive = true
    }

    private func removeSyntaxHighlightingPlugin() {
        if isSyntaxHighlightingActive {
            textView.removePlugin(syntaxPluginID)
        }
        if !textView.textLayoutManager.documentRange.isEmpty {
            textView.textLayoutManager.removeRenderingAttribute(
                .foregroundColor,
                for: textView.textLayoutManager.documentRange
            )
            textView.textLayoutManager.removeRenderingAttribute(
                .font,
                for: textView.textLayoutManager.documentRange
            )
        }
        activeSyntaxLanguage = nil
        isSyntaxHighlightingActive = false
    }

    private func applyLargeFileBehavior(byteCount: Int, hasExternalUpdate: Bool) {
        let isLarge = byteCount > largeFileThresholdBytes
        editorScrollView.hasHorizontalScroller = isLarge
        textView.isHorizontallyResizable = isLarge
        updateBanner(
            hasExternalUpdate: hasExternalUpdate,
            largeFileByteCount: isLarge ? byteCount : nil
        )
    }

    private func updateBanner(hasExternalUpdate: Bool, largeFileByteCount: Int?) {
        if hasExternalUpdate {
            bannerLabel.stringValue = "File changed on disk."
            reloadButton.isHidden = false
            keepButton.isHidden = false
            bannerView.layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedCGColor(in: bannerView)
            setBannerVisible(true)
        } else if let largeFileByteCount {
            let formatted = ByteCountFormatter.string(fromByteCount: Int64(largeFileByteCount), countStyle: .file)
            bannerLabel.stringValue = "Large file (\(formatted)) — syntax highlighting and line wrapping disabled for performance."
            reloadButton.isHidden = true
            keepButton.isHidden = true
            bannerView.layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedCGColor(in: bannerView)
            setBannerVisible(true)
        } else {
            setBannerVisible(false)
        }
    }

    private func setBannerVisible(_ visible: Bool) {
        bannerView.isHidden = !visible
        bannerHeightConstraint?.constant = visible ? 34 : 0
    }

    private func setTextProgrammatically(_ text: String) {
        isProgrammaticEdit = true
        pendingLineIndexEdits.removeAll(keepingCapacity: true)
        documentEditGeneration &+= 1
        textView.text = text
        isProgrammaticEdit = false
    }

    private func scrollTo(line: Int, column: Int) {
        let text = (textView.text ?? "") as NSString
        guard text.length > 0 else { return }

        if foldState.unfoldContaining(line: line) {
            applyFoldStateChange(affectedLineRange: nil)
        }

        let targetLocation = utf16Location(forLine: line, column: column, in: text)
        let selection = NSRange(location: targetLocation, length: 0)
        textView.textSelection = selection
        textView.scrollRangeToVisible(selection)
    }

    private func utf16Location(forLine line: Int, column: Int, in text: NSString) -> Int {
        EditorSearch.utf16Location(forLine: line, column: column, in: text as String)
    }

    private func updateCursorPosition() {
        let contentManager = textView.textContentManager
        let docRange = contentManager.documentRange
        let docLength = max(0, contentManager.offset(from: docRange.location, to: docRange.endLocation))
        let rawLocation = textView.selectedRange().location
        let location = rawLocation == NSNotFound ? 0 : max(0, min(rawLocation, docLength))

        let lineNumber: Int
        let columnNumber: Int
        if lineIndex.totalUTF16Length == docLength {
            (lineNumber, columnNumber) = lineIndex.lineAndColumn(forUTF16Offset: location)
        } else {
            let text = textView.text ?? ""
            let utf16 = text.utf16
            let clamped = min(location, utf16.count)
            var line = 1
            var lastNewlineOffset = -1
            var offset = 0
            for unit in utf16 {
                if offset >= clamped {
                    break
                }
                if unit == 0x0A {
                    line += 1
                    lastNewlineOffset = offset
                }
                offset += 1
            }
            lineNumber = line
            columnNumber = clamped - lastNewlineOffset
        }

        cursorPosition = (lineNumber, columnNumber)
        let selections = textView.textLayoutManager.textSelections
        cursorPillView.update(line: lineNumber, column: columnNumber, cursorCount: selections.count)

        var selectedLines: Set<Int> = []
        var hasNonEmptySelection = false
        for selection in selections {
            for range in selection.textRanges {
                if !range.isEmpty {
                    hasNonEmptySelection = true
                }
                let nsRange = NSRange(range, in: contentManager)
                if nsRange.location != NSNotFound {
                    selectedLines.insert(lineIndex.lineNumber(forUTF16Offset: nsRange.location))
                }
            }
        }
        if selectedLines.isEmpty {
            selectedLines.insert(lineNumber)
        }
        gutterView.selectedLines = selectedLines
        gutterView.highlightSelectedLine = !hasNonEmptySelection
        gutterView.needsDisplay = true
    }

    // MARK: - Code Folding & Custom Gutter

    func toggleFold(atLine line: Int) {
        guard isEditableTextDocument, !isShowingMarkdownPreview, isViewLoaded else { return }
        if foldState.isFolded(line: line) {
            unfold(atLine: line)
        } else {
            fold(atLine: line)
        }
    }

    func fold(atLine line: Int) {
        guard isEditableTextDocument, !isShowingMarkdownPreview, isViewLoaded else { return }
        guard let region = foldState.region(atStartLine: line),
              foldState.fold(atLine: line)
        else { return }
        applyFoldStateChange(affectedLineRange: region.startLine...region.endLine)
        moveCursorsOutOfHiddenLines()
    }

    func unfold(atLine line: Int) {
        guard isEditableTextDocument, !isShowingMarkdownPreview, isViewLoaded else { return }
        let region = foldState.region(atStartLine: line)
        guard foldState.unfold(atLine: line) else { return }
        let affected = region.map { $0.startLine...$0.endLine }
        applyFoldStateChange(affectedLineRange: affected)
    }

    func foldAtCursor() {
        guard isEditableTextDocument, !isShowingMarkdownPreview, isViewLoaded else { return }
        let line = cursorPosition.line
        if let region = foldState.innermostUnfoldedRegion(containingLine: line) {
            fold(atLine: region.startLine)
        }
    }

    func unfoldAtCursor() {
        guard isEditableTextDocument, !isShowingMarkdownPreview, isViewLoaded else { return }
        let line = cursorPosition.line
        if foldState.isFolded(line: line) {
            unfold(atLine: line)
        } else if foldState.unfoldContaining(line: line) {
            applyFoldStateChange(affectedLineRange: nil)
        }
    }

    func foldAll() {
        guard isEditableTextDocument, !isShowingMarkdownPreview, isViewLoaded else { return }
        guard foldState.foldAll() else { return }
        applyFoldStateChange(affectedLineRange: nil)
        moveCursorsOutOfHiddenLines()
    }

    func unfoldAll() {
        guard isEditableTextDocument, !isShowingMarkdownPreview, isViewLoaded else { return }
        guard foldState.unfoldAll() else { return }
        applyFoldStateChange(affectedLineRange: nil)
    }

    private func resetFoldingState() {
        foldingTask?.cancel()
        foldingTask = nil
        foldingGeneration &+= 1
        pendingLineIndexEdits.removeAll(keepingCapacity: true)
        lineIndex = EditorLineIndex(text: "")
        foldState = EditorFoldState()
        foldContentManagerDelegate.lineIndex = lineIndex
        foldContentManagerDelegate.foldState = foldState
        gutterView.lineIndex = lineIndex
        gutterView.foldState = foldState
        clearFoldBadgeViews()
        if isViewLoaded {
            updateGutterWidth()
            gutterView.needsDisplay = true
        }
    }

    private func recomputeFolding(debounceNanoseconds: UInt64, existingLineIndex: EditorLineIndex? = nil) {
        guard isViewLoaded, isEditableTextDocument else { return }
        foldingTask?.cancel()
        foldingTask = nil
        foldingGeneration &+= 1
        let generation = foldingGeneration

        foldingTask = Task { [weak self] in
            if debounceNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: debounceNanoseconds)
            }
            guard !Task.isCancelled,
                  let self,
                  self.foldingGeneration == generation,
                  self.isEditableTextDocument
            else { return }
            let text = self.textView.text ?? ""
            let currentTabWidth = self.tabWidth
            let largeThreshold = self.largeFileThresholdBytes
            let reusableIndex = (existingLineIndex?.totalUTF16Length == text.utf16.count) ? existingLineIndex : nil
            let computed = await Task.detached(priority: .userInitiated) { () -> (EditorLineIndex, [EditorFoldRegion]) in
                let idx = reusableIndex ?? EditorLineIndex(text: text)
                if text.utf8.count > largeThreshold {
                    return (idx, [])
                }
                let regions = EditorFolding.computeFoldRegions(in: text, tabWidth: currentTabWidth)
                return (idx, regions)
            }.value
            guard !Task.isCancelled,
                  self.foldingGeneration == generation,
                  self.isEditableTextDocument
            else { return }
            self.foldingTask = nil

            let (newIndex, newRegions) = computed
            self.lineIndex = newIndex
            let hiddenChanged = self.foldState.reconcile(with: newRegions)
            self.foldContentManagerDelegate.lineIndex = newIndex
            self.foldContentManagerDelegate.foldState = self.foldState
            self.gutterView.lineIndex = newIndex
            self.gutterView.foldState = self.foldState
            self.updateGutterWidth()

            if hiddenChanged {
                self.invalidateTextLayoutForFolding(affectedLineRange: nil)
            }
            self.updateCursorPosition()
            self.gutterView.needsDisplay = true
            self.updateFoldBadges()
        }
    }

    private func applyFoldStateChange(affectedLineRange: ClosedRange<Int>?) {
        foldContentManagerDelegate.lineIndex = lineIndex
        foldContentManagerDelegate.foldState = foldState
        gutterView.foldState = foldState
        invalidateTextLayoutForFolding(affectedLineRange: affectedLineRange)
        gutterView.needsDisplay = true
        updateFoldBadges()
        if isFindBarOpen {
            highlightedFindSlice = nil
            updateFindMatchHighlights()
        } else {
            updateMatchingBracketHighlight()
        }
    }

    private func invalidateTextLayoutForFolding(affectedLineRange: ClosedRange<Int>?) {
        let docRange = textView.textContentManager.documentRange
        let invalidationRange: NSTextRange
        if let affectedLineRange {
            let startNS = lineIndex.utf16Range(forLine: affectedLineRange.lowerBound)
            let endNS = lineIndex.utf16Range(forLine: affectedLineRange.upperBound)
            let combined = NSRange(
                location: startNS.location,
                length: max(0, NSMaxRange(endNS) - startNS.location)
            )
            invalidationRange = textRange(for: combined) ?? docRange
        } else {
            invalidationRange = docRange
        }
        textView.textLayoutManager.invalidateLayout(for: invalidationRange)
        textView.textLayoutManager.textViewportLayoutController.layoutViewport()
        textView.needsLayout = true
        textView.needsDisplay = true
    }

    private func moveCursorsOutOfHiddenLines() {
        guard !foldState.hiddenLineRanges.isEmpty else { return }
        let text = textView.text ?? ""
        let docStart = textView.textContentManager.documentRange.location
        let selections = textView.textLayoutManager.textSelections
        var didMove = false
        var seenOffsets: Set<Int> = []
        var updated: [NSTextSelection] = []
        updated.reserveCapacity(selections.count)

        for selection in selections {
            guard let firstRange = selection.textRanges.first else {
                updated.append(selection)
                continue
            }
            let nsRange = NSRange(firstRange, in: textView.textContentManager)
            guard nsRange.location != NSNotFound else {
                updated.append(selection)
                continue
            }
            let startLine = lineIndex.lineNumber(forUTF16Offset: nsRange.location)
            let endOffset = nsRange.length > 0 ? max(nsRange.location, NSMaxRange(nsRange) - 1) : nsRange.location
            let endLine = lineIndex.lineNumber(forUTF16Offset: endOffset)

            if foldState.isLineHidden(startLine) || foldState.isLineHidden(endLine) {
                let anchorLine = foldState.isLineHidden(startLine) ? startLine : endLine
                let targetLine = foldState.outermostFoldedRegion(hidingLine: anchorLine)?.startLine ?? anchorLine
                let targetOffset = lineIndex.contentEndUTF16Offset(forLine: targetLine, in: text)
                didMove = true
                if seenOffsets.insert(targetOffset).inserted,
                   let loc = textView.textContentManager.location(docStart, offsetBy: targetOffset) {
                    updated.append(NSTextSelection(loc, affinity: .downstream))
                }
            } else {
                if nsRange.length == 0 {
                    seenOffsets.insert(nsRange.location)
                }
                updated.append(selection)
            }
        }

        if didMove, !updated.isEmpty {
            textView.textLayoutManager.textSelections = updated
            updateCursorPosition()
        }
    }

    private func updateGutterWidth() {
        guard let gutterWidthConstraint else { return }
        let target = gutterView.requiredWidth()
        if abs(gutterWidthConstraint.constant - target) > 0.5 {
            gutterWidthConstraint.constant = target
        }
    }

    private func handleTextViewDidLayout() {
        guard isViewLoaded, isEditableTextDocument, !isShowingMarkdownPreview else { return }
        gutterView.needsDisplay = true
        scheduleFoldBadgeUpdate()
    }

    private func scheduleFoldBadgeUpdate() {
        guard !pendingFoldBadgeUpdate else { return }
        pendingFoldBadgeUpdate = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingFoldBadgeUpdate = false
            self.updateFoldBadges()
        }
    }

    private func clearFoldBadgeViews() {
        for badge in foldBadgeViews.values {
            badge.removeFromSuperview()
        }
        foldBadgeViews.removeAll()
    }

    private func updateFoldBadges() {
        guard isViewLoaded, isEditableTextDocument, !isShowingMarkdownPreview, !foldState.foldedStartLines.isEmpty else {
            if !foldBadgeViews.isEmpty {
                clearFoldBadgeViews()
            }
            return
        }

        let contentManager = textView.textContentManager
        let layoutManager = textView.textLayoutManager
        let docRange = contentManager.documentRange
        guard !docRange.isEmpty else {
            clearFoldBadgeViews()
            return
        }

        let visibleRect = textView.visibleRect
        let startLocation = layoutManager.textViewportLayoutController.viewportRange?.location ?? docRange.location
        var visibleFoldedLines: Set<Int> = []

        layoutManager.enumerateTextLayoutFragments(from: startLocation, options: []) { fragment in
            let frame = fragment.layoutFragmentFrame
            if frame.maxY < visibleRect.minY - 40 {
                return true
            }
            if frame.minY > visibleRect.maxY + 40 {
                return false
            }

            let offset = contentManager.offset(from: docRange.location, to: fragment.rangeInElement.location)
            guard offset >= 0 else { return true }
            let line = self.lineIndex.lineNumber(forUTF16Offset: offset)
            guard self.foldState.isFolded(line: line) else { return true }

            visibleFoldedLines.insert(line)

            let lineFragment = fragment.textLineFragments.last(where: { !$0.isExtraLineFragment })
                ?? fragment.textLineFragments.first
            let badgeWidth: CGFloat = 24
            let badgeHeight: CGFloat = max(13, min(16, (lineFragment?.typographicBounds.height ?? 16) - 2))
            let x = frame.minX + (lineFragment?.typographicBounds.maxX ?? 0) + 6
            let lineMidY = frame.minY + (lineFragment?.typographicBounds.midY ?? frame.height * 0.5)
            let badgeFrame = NSRect(
                x: floor(x),
                y: floor(lineMidY - badgeHeight * 0.5),
                width: badgeWidth,
                height: badgeHeight
            )

            let badge: EditorFoldBadgeButton
            if let existing = self.foldBadgeViews[line] {
                badge = existing
            } else {
                badge = EditorFoldBadgeButton(frame: badgeFrame)
                badge.onClick = { [weak self] in
                    self?.unfold(atLine: line)
                }
                self.textView.addSubview(badge)
                self.foldBadgeViews[line] = badge
            }
            if badge.frame != badgeFrame {
                badge.frame = badgeFrame
            }
            return true
        }

        for (line, badge) in foldBadgeViews where !visibleFoldedLines.contains(line) {
            badge.removeFromSuperview()
            foldBadgeViews.removeValue(forKey: line)
        }
    }

    // MARK: - Find & Replace, Go to Line, Multi-Cursor

    func showFindBar(replace: Bool) {
        guard isEditableTextDocument, !isShowingMarkdownPreview else { return }
        loadViewIfNeeded()
        closeGoToLineBar(restoreFocus: false)

        let selected = textView.selectedRange()
        if selected.location != NSNotFound, selected.length > 0 {
            let nsText = (textView.text ?? "") as NSString
            if NSMaxRange(selected) <= nsText.length {
                let selectedText = nsText.substring(with: selected)
                if !selectedText.contains("\n") && !selectedText.contains("\r") {
                    findBarView.query = selectedText
                }
            }
        }

        findBarView.setReplaceExpanded(replace)
        findBarView.isHidden = false
        findBarView.refreshTheme()
        performFindSearch(
            anchorOffset: textView.selectedRange().location,
            selectActiveMatch: false,
            debounceNanoseconds: 0
        )
        findBarView.focusFindField(selectAll: true)
    }

    func findNextMatch() {
        guard isEditableTextDocument, !isShowingMarkdownPreview else { return }
        loadViewIfNeeded()
        if findBarView.isHidden {
            if findBarView.query.isEmpty {
                showFindBar(replace: false)
                return
            }
            findBarView.isHidden = false
            findBarView.refreshTheme()
            performFindSearch(
                anchorOffset: NSMaxRange(textView.selectedRange()),
                selectActiveMatch: true,
                debounceNanoseconds: 0
            )
            return
        }
        guard !findMatches.isEmpty else { return }
        if let current = activeFindMatchIndex {
            activeFindMatchIndex = (current + 1) % findMatches.count
        } else {
            let offset = textView.selectedRange().location == NSNotFound ? 0 : NSMaxRange(textView.selectedRange())
            activeFindMatchIndex = EditorSearch.nextMatchIndex(in: findMatches, fromOffset: offset)
        }
        revealActiveFindMatch()
    }

    func findPreviousMatch() {
        guard isEditableTextDocument, !isShowingMarkdownPreview else { return }
        loadViewIfNeeded()
        if findBarView.isHidden {
            if findBarView.query.isEmpty {
                showFindBar(replace: false)
                return
            }
            findBarView.isHidden = false
            findBarView.refreshTheme()
            let offset = textView.selectedRange().location == NSNotFound ? 0 : textView.selectedRange().location
            performFindSearch(
                anchorOffset: offset,
                selectActiveMatch: true,
                preferPreviousMatch: true,
                debounceNanoseconds: 0
            )
            return
        }
        guard !findMatches.isEmpty else { return }
        if let current = activeFindMatchIndex {
            activeFindMatchIndex = (current - 1 + findMatches.count) % findMatches.count
        } else {
            let offset = textView.selectedRange().location == NSNotFound ? 0 : textView.selectedRange().location
            activeFindMatchIndex = EditorSearch.previousMatchIndex(in: findMatches, beforeOffset: offset)
        }
        revealActiveFindMatch()
    }

    func closeFindBar(restoreFocus: Bool = true) {
        guard isViewLoaded else { return }
        findSearchTask?.cancel()
        findSearchTask = nil
        findSearchGeneration &+= 1
        replaceAllTask?.cancel()
        replaceAllTask = nil
        replaceAllGeneration &+= 1
        let wasVisible = !findBarView.isHidden
        findBarView.isHidden = true
        findMatches = []
        activeFindMatchIndex = nil
        findRegexError = nil
        clearFindMatchHighlights()
        updateMatchingBracketHighlight()
        if wasVisible && restoreFocus && isEditableTextDocument && !isShowingMarkdownPreview {
            view.window?.makeFirstResponder(textView)
        }
    }

    func showGoToLineBar() {
        guard isEditableTextDocument, !isShowingMarkdownPreview else { return }
        loadViewIfNeeded()
        closeFindBar(restoreFocus: false)
        goToLineBarView.isHidden = false
        goToLineBarView.refreshTheme()
        goToLineBarView.prepareAndFocus(currentLine: cursorPosition.line, currentColumn: cursorPosition.column)
    }

    func closeGoToLineBar(restoreFocus: Bool = true) {
        guard isViewLoaded else { return }
        let wasVisible = !goToLineBarView.isHidden
        goToLineBarView.isHidden = true
        if wasVisible && restoreFocus && isEditableTextDocument && !isShowingMarkdownPreview {
            view.window?.makeFirstResponder(textView)
        }
    }

    func addNextOccurrence() {
        guard isEditableTextDocument, !isShowingMarkdownPreview, isViewLoaded else { return }
        let text = textView.text ?? ""
        let nsText = text as NSString
        guard nsText.length > 0 else { return }

        let selections = textView.textLayoutManager.textSelections
        let existingRanges = selections.flatMap(\.textRanges).map {
            NSRange($0, in: textView.textContentManager)
        }.filter { $0.location != NSNotFound }

        let primaryRange = existingRanges.first ?? textView.selectedRange()
        guard primaryRange.location != NSNotFound else { return }

        if primaryRange.length == 0 {
            guard let wordRange = EditorMultiCursor.wordRange(at: primaryRange.location, in: text) else {
                return
            }
            textView.textSelection = wordRange
            textView.scrollRangeToVisible(wordRange)
            return
        }

        guard NSMaxRange(primaryRange) <= nsText.length else { return }
        let query = nsText.substring(with: primaryRange)
        let anchorEnd = existingRanges.last.map { NSMaxRange($0) } ?? NSMaxRange(primaryRange)
        guard let nextRange = EditorMultiCursor.nextOccurrenceRange(
            of: query,
            in: text,
            existingRanges: existingRanges,
            after: anchorEnd
        ) else {
            return
        }

        if foldState.unfoldIntersecting(utf16Range: nextRange, in: lineIndex) {
            applyFoldStateChange(affectedLineRange: nil)
        }
        guard let nextTextRange = textRange(for: nextRange) else {
            return
        }

        let newSelection = NSTextSelection(range: nextTextRange, affinity: .downstream, granularity: .character)
        textView.textLayoutManager.textSelections = selections + [newSelection]
        textView.scrollRangeToVisible(nextRange)
        textView.needsLayout = true
        textView.needsDisplay = true
    }

    func addCursorVertically(_ direction: LineMoveDirection) {
        guard isEditableTextDocument, !isShowingMarkdownPreview, isViewLoaded else { return }
        let text = textView.text ?? ""
        let nsText = text as NSString

        let selections = textView.textLayoutManager.textSelections
        let offsets: [Int] = selections.compactMap { selection in
            guard let firstRange = selection.textRanges.first else { return nil }
            let range = NSRange(firstRange, in: textView.textContentManager)
            return range.location == NSNotFound ? nil : range.location
        }
        guard !offsets.isEmpty else { return }

        let anchorOffset = (direction == .up) ? offsets.min()! : offsets.max()!
        let preferredCol: Int
        if let existingPreferred = preferredVerticalCursorColumn {
            preferredCol = existingPreferred
        } else {
            let clamped = min(max(0, anchorOffset), nsText.length)
            let lineStart: Int
            if nsText.length == 0 {
                lineStart = 0
            } else if clamped >= nsText.length, nsText.character(at: nsText.length - 1) == 0x0A {
                lineStart = nsText.length
            } else {
                lineStart = nsText.lineRange(for: NSRange(location: min(clamped, nsText.length - 1), length: 0)).location
            }
            preferredCol = clamped - lineStart
            preferredVerticalCursorColumn = preferredCol
        }

        guard let targetOffset = EditorMultiCursor.verticalCursorOffset(
            from: anchorOffset,
            direction: direction,
            in: text,
            preferredColumn: preferredCol
        ),
              !offsets.contains(targetOffset)
        else {
            return
        }

        let targetLine = lineIndex.lineNumber(forUTF16Offset: targetOffset)
        if foldState.isLineHidden(targetLine), foldState.unfoldContaining(line: targetLine) {
            applyFoldStateChange(affectedLineRange: nil)
        }

        guard let targetLoc = textView.textContentManager.location(
            textView.textContentManager.documentRange.location,
            offsetBy: targetOffset
        ) else {
            return
        }

        let newSelection = NSTextSelection(targetLoc, affinity: .downstream)
        isAdjustingVerticalCursors = true
        textView.textLayoutManager.textSelections = selections + [newSelection]
        isAdjustingVerticalCursors = false
        textView.scrollRangeToVisible(NSRange(location: targetOffset, length: 0))
        textView.needsLayout = true
        textView.needsDisplay = true
    }

    @discardableResult
    func collapseMultipleCursors() -> Bool {
        guard isViewLoaded else { return false }
        let selections = textView.textLayoutManager.textSelections
        guard selections.count > 1, let first = selections.first else { return false }
        textView.textLayoutManager.textSelections = [first]
        textView.needsLayout = true
        textView.needsDisplay = true
        return true
    }

    private func setupOverlayBars() {
        findBarView.onQueryChanged = { [weak self] in
            guard let self else { return }
            let anchor = self.textView.selectedRange().location
            self.performFindSearch(
                anchorOffset: anchor == NSNotFound ? 0 : anchor,
                selectActiveMatch: false,
                debounceNanoseconds: 60_000_000
            )
        }
        findBarView.onOptionsChanged = { [weak self] in
            guard let self else { return }
            let anchor = self.textView.selectedRange().location
            self.performFindSearch(
                anchorOffset: anchor == NSNotFound ? 0 : anchor,
                selectActiveMatch: false,
                debounceNanoseconds: 0
            )
        }
        findBarView.onFindNext = { [weak self] in
            self?.findNextMatch()
        }
        findBarView.onFindPrevious = { [weak self] in
            self?.findPreviousMatch()
        }
        findBarView.onReplaceCurrent = { [weak self] in
            self?.replaceCurrentMatch()
        }
        findBarView.onReplaceAll = { [weak self] in
            self?.replaceAllMatches()
        }
        findBarView.onClose = { [weak self] in
            self?.closeFindBar(restoreFocus: true)
        }

        goToLineBarView.onSubmit = { [weak self] target in
            guard let self else { return }
            self.closeGoToLineBar(restoreFocus: true)
            self.scrollTo(line: target.line, column: target.column)
            self.updateCursorPosition()
        }
        goToLineBarView.onClose = { [weak self] in
            self?.closeGoToLineBar(restoreFocus: true)
        }
    }

    private func handleEscapeKey() -> Bool {
        if isGoToLineBarOpen {
            closeGoToLineBar(restoreFocus: true)
            return true
        }
        if isFindBarOpen {
            closeFindBar(restoreFocus: true)
            return true
        }
        return collapseMultipleCursors()
    }

    private func handleTextFinderAction(_ action: NSTextFinder.Action) {
        switch action {
        case .showFindInterface:
            showFindBar(replace: false)
        case .showReplaceInterface:
            showFindBar(replace: true)
        case .nextMatch:
            findNextMatch()
        case .previousMatch:
            findPreviousMatch()
        case .hideFindInterface, .hideReplaceInterface:
            closeFindBar(restoreFocus: true)
        default:
            break
        }
    }

    private func performFindSearch(
        anchorOffset: Int,
        selectActiveMatch: Bool,
        preferPreviousMatch: Bool = false,
        debounceNanoseconds: UInt64
    ) {
        findSearchTask?.cancel()
        findSearchTask = nil
        findSearchGeneration &+= 1
        let generation = findSearchGeneration

        if findBarView.query.isEmpty {
            findMatches = []
            activeFindMatchIndex = nil
            findRegexError = nil
            findBarView.updateMatchStatus(
                currentIndex: nil,
                totalCount: 0,
                regexError: nil
            )
            clearFindMatchHighlights()
            updateMatchingBracketHighlight()
            return
        }

        let safeAnchor = anchorOffset == NSNotFound ? 0 : max(0, anchorOffset)

        findSearchTask = Task { [weak self] in
            if debounceNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: debounceNanoseconds)
            }
            guard !Task.isCancelled,
                  let self,
                  self.findSearchGeneration == generation,
                  self.isFindBarOpen
            else { return }
            let query = self.findBarView.query
            guard !query.isEmpty else { return }
            let options = self.findBarView.options
            let text = self.textView.text ?? ""
            let result = await Task.detached(priority: .userInitiated) {
                EditorSearch.findMatches(query: query, in: text, options: options)
            }.value
            guard !Task.isCancelled,
                  self.findSearchGeneration == generation,
                  self.isFindBarOpen
            else { return }
            self.findSearchTask = nil

            self.clearFindMatchHighlights()
            self.findMatches = result.matches
            self.findRegexError = result.regexError

            if preferPreviousMatch {
                self.activeFindMatchIndex = EditorSearch.previousMatchIndex(in: self.findMatches, beforeOffset: safeAnchor)
            } else {
                self.activeFindMatchIndex = EditorSearch.nextMatchIndex(in: self.findMatches, fromOffset: safeAnchor)
            }

            self.findBarView.updateMatchStatus(
                currentIndex: self.activeFindMatchIndex,
                totalCount: self.findMatches.count,
                regexError: self.findRegexError
            )

            if let index = self.activeFindMatchIndex, self.findMatches.indices.contains(index) {
                let matchRange = self.findMatches[index]
                if self.foldState.unfoldIntersecting(utf16Range: matchRange, in: self.lineIndex) {
                    self.applyFoldStateChange(affectedLineRange: nil)
                }
                if selectActiveMatch {
                    self.textView.textSelection = matchRange
                }
                self.textView.scrollRangeToVisible(matchRange)
            }
            self.updateFindMatchHighlights()
        }
    }

    private func revealActiveFindMatch() {
        findBarView.updateMatchStatus(
            currentIndex: activeFindMatchIndex,
            totalCount: findMatches.count,
            regexError: findRegexError
        )
        if let index = activeFindMatchIndex, findMatches.indices.contains(index) {
            let matchRange = findMatches[index]
            if foldState.unfoldIntersecting(utf16Range: matchRange, in: lineIndex) {
                applyFoldStateChange(affectedLineRange: nil)
            }
            textView.textSelection = matchRange
            textView.scrollRangeToVisible(matchRange)
        }
        updateFindMatchHighlights()
    }

    private func replaceCurrentMatch() {
        guard isEditableTextDocument, textView.isEditable,
              let index = activeFindMatchIndex,
              findMatches.indices.contains(index)
        else { return }

        let text = textView.text ?? ""
        let matchRange = findMatches[index]
        guard let edit = EditorSearch.replaceMatch(
            at: matchRange,
            with: findBarView.replacementText,
            in: text,
            query: findBarView.query,
            options: findBarView.options
        ) else { return }

        textView.breakUndoCoalescing()
        textView.applyUndoableEdit(edit)
        textView.breakUndoCoalescing()
        activeFindMatchIndex = nil
        performFindSearch(
            anchorOffset: NSMaxRange(edit.selectedRange),
            selectActiveMatch: true,
            debounceNanoseconds: 0
        )
    }

    private func replaceAllMatches() {
        guard isEditableTextDocument, textView.isEditable else { return }
        let query = findBarView.query
        guard !query.isEmpty else { return }
        let replacement = findBarView.replacementText
        let options = findBarView.options
        let snapshotText = textView.text ?? ""
        let expectedEditGeneration = documentEditGeneration

        replaceAllTask?.cancel()
        replaceAllTask = nil
        replaceAllGeneration &+= 1
        let generation = replaceAllGeneration

        replaceAllTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                EditorSearch.replaceAll(
                    query: query,
                    with: replacement,
                    in: snapshotText,
                    options: options
                )
            }.value
            guard let self,
                  !Task.isCancelled,
                  self.replaceAllGeneration == generation,
                  self.documentEditGeneration == expectedEditGeneration,
                  self.isEditableTextDocument,
                  self.textView.isEditable,
                  (self.textView.text ?? "") == snapshotText
            else { return }
            self.replaceAllTask = nil
            guard let result else { return }

            self.textView.breakUndoCoalescing()
            self.textView.applyUndoableEdit(result.edit)
            self.textView.breakUndoCoalescing()
            self.activeFindMatchIndex = nil
            self.performFindSearch(
                anchorOffset: result.edit.selectedRange.location,
                selectActiveMatch: false,
                debounceNanoseconds: 0
            )
        }
    }

    @objc private func editorScrollViewBoundsDidChange(_ notification: Notification) {
        gutterView.needsDisplay = true
        updateFoldBadges()
        guard isFindBarOpen, !findMatches.isEmpty else { return }
        updateFindMatchHighlights()
    }

    private func visibleSearchHighlightRange() -> NSRange {
        let contentManager = textView.textContentManager
        let docRange = contentManager.documentRange
        let docStart = docRange.location
        let docLength = max(0, contentManager.offset(from: docStart, to: docRange.endLocation))
        let buffer = 4000

        if let viewport = textView.textLayoutManager.textViewportLayoutController.viewportRange,
           let clamped = viewport.intersection(docRange),
           !clamped.isEmpty {
            let rawStart = max(0, contentManager.offset(from: docStart, to: clamped.location))
            let rawEnd = max(rawStart, contentManager.offset(from: docStart, to: clamped.endLocation))
            let start = max(0, rawStart - buffer)
            let end = min(docLength, rawEnd + buffer)
            return NSRange(location: start, length: max(0, end - start))
        }

        let center: Int
        if let active = activeFindMatchIndex, findMatches.indices.contains(active) {
            center = findMatches[active].location
        } else {
            let sel = textView.selectedRange().location
            center = sel == NSNotFound ? 0 : min(max(0, sel), docLength)
        }
        let start = max(0, center - buffer)
        let end = min(docLength, center + buffer)
        return NSRange(location: start, length: max(0, end - start))
    }

    private func updateFindMatchHighlights() {
        guard isViewLoaded, isFindBarOpen, !findMatches.isEmpty else {
            clearFindMatchHighlights()
            updateMatchingBracketHighlight()
            return
        }

        let visibleRange = visibleSearchHighlightRange()
        let rawSlice = EditorSearch.matchIndexRange(in: findMatches, intersecting: visibleRange)
        let maxHighlighted = 500
        let targetSlice: Range<Int>
        if rawSlice.count <= maxHighlighted {
            targetSlice = rawSlice
        } else if let active = activeFindMatchIndex, rawSlice.contains(active) {
            let half = maxHighlighted / 2
            let start = max(rawSlice.lowerBound, min(active - half, rawSlice.upperBound - maxHighlighted))
            targetSlice = start..<(start + maxHighlighted)
        } else {
            targetSlice = rawSlice.lowerBound..<(rawSlice.lowerBound + maxHighlighted)
        }

        if highlightedFindSlice == targetSlice && highlightedActiveFindMatchIndex == activeFindMatchIndex {
            return
        }

        let normalColor = PhasmColors.findMatchHighlight
        let activeColor = PhasmColors.findActiveMatchHighlight

        if highlightedFindSlice == targetSlice {
            let docRange = textView.textContentManager.documentRange
            var didUpdate = false
            for (idx, color) in [(highlightedActiveFindMatchIndex, normalColor), (activeFindMatchIndex, activeColor)] {
                guard let idx,
                      targetSlice.contains(idx),
                      findMatches.indices.contains(idx),
                      let tr = textRange(for: findMatches[idx])
                else { continue }
                if let clamped = tr.intersection(docRange), !clamped.isEmpty {
                    textView.textLayoutManager.removeRenderingAttribute(.backgroundColor, for: clamped)
                }
                textView.textLayoutManager.addRenderingAttribute(.backgroundColor, value: color, for: tr)
                didUpdate = true
            }
            highlightedActiveFindMatchIndex = activeFindMatchIndex
            if didUpdate {
                textView.needsLayout = true
                textView.needsDisplay = true
            }
            return
        }

        clearFindMatchHighlights()

        var ranges: [NSTextRange] = []
        ranges.reserveCapacity(targetSlice.count)

        for idx in targetSlice {
            guard let tr = textRange(for: findMatches[idx]) else { continue }
            let color = (idx == activeFindMatchIndex) ? activeColor : normalColor
            textView.textLayoutManager.addRenderingAttribute(.backgroundColor, value: color, for: tr)
            ranges.append(tr)
        }

        highlightedFindMatchRanges = ranges
        highlightedFindSlice = targetSlice
        highlightedActiveFindMatchIndex = activeFindMatchIndex
        if !ranges.isEmpty {
            textView.needsLayout = true
            textView.needsDisplay = true
        }
    }

    private func clearFindMatchHighlights() {
        highlightedFindSlice = nil
        highlightedActiveFindMatchIndex = nil
        guard !highlightedFindMatchRanges.isEmpty else { return }
        let docRange = textView.textContentManager.documentRange
        for textRange in highlightedFindMatchRanges {
            if let clamped = textRange.intersection(docRange), !clamped.isEmpty {
                textView.textLayoutManager.removeRenderingAttribute(.backgroundColor, for: clamped)
            }
        }
        highlightedFindMatchRanges.removeAll()
        textView.needsLayout = true
        textView.needsDisplay = true
    }

    private func textRange(for range: NSRange) -> NSTextRange? {
        guard range.location != NSNotFound else { return nil }
        let docStart = textView.textContentManager.documentRange.location
        guard let start = textView.textContentManager.location(docStart, offsetBy: range.location),
              let end = textView.textContentManager.location(start, offsetBy: range.length)
        else { return nil }
        return NSTextRange(location: start, end: end)
    }

    private func updateMatchingBracketHighlight() {
        clearMatchingBracketHighlight()

        guard isViewLoaded,
              !isFindBarOpen,
              byteCount <= largeFileThresholdBytes,
              textView.textLayoutManager.textSelections.count <= 1 else {
            return
        }
        let selection = textView.selectedRange()
        guard selection.location != NSNotFound, selection.length == 0 else {
            return
        }

        let text = textView.text ?? ""
        guard let match = EditorEditing.findMatchingBracket(in: text, caretLocation: selection.location) else {
            return
        }

        let highlightColor = PhasmColors.bracketMatchHighlight
        let docStart = textView.textContentManager.documentRange.location
        var textRanges: [NSTextRange] = []
        for location in [match.openLocation, match.closeLocation] {
            guard let start = textView.textContentManager.location(docStart, offsetBy: location),
                  let end = textView.textContentManager.location(start, offsetBy: 1),
                  let textRange = NSTextRange(location: start, end: end)
            else { continue }
            textView.textLayoutManager.addRenderingAttribute(.backgroundColor, value: highlightColor, for: textRange)
            textRanges.append(textRange)
        }
        highlightedBracketRanges = textRanges
        if !textRanges.isEmpty {
            textView.needsLayout = true
        }
    }

    private func clearMatchingBracketHighlight() {
        guard !highlightedBracketRanges.isEmpty else { return }
        let docRange = textView.textContentManager.documentRange
        for textRange in highlightedBracketRanges {
            if let clamped = textRange.intersection(docRange), !clamped.isEmpty {
                textView.textLayoutManager.removeRenderingAttribute(.backgroundColor, for: clamped)
            }
        }
        highlightedBracketRanges.removeAll()
        textView.needsLayout = true
    }

    @objc private func openInBrowserButtonTapped() {
        onActivate?()
        guard let fileURL else { return }
        onOpenInBrowser?(fileURL)
    }

    @objc private func copyPathButtonTapped() {
        guard let fileURL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(fileURL.path, forType: .string)
    }

    @objc private func revealInProjectTreeButtonTapped() {
        guard let fileURL else { return }
        onRevealInProjectTree?(fileURL)
    }

    @objc private func languageButtonTapped() {
        let menu = NSMenu()
        let activeSyntax = effectiveLanguageInfo().syntax

        let plainItem = NSMenuItem(
            title: EditorLanguageInfo.plainText.displayName,
            action: #selector(languageMenuItemTapped(_:)),
            keyEquivalent: ""
        )
        plainItem.target = self
        plainItem.tag = -1
        plainItem.state = (activeSyntax == nil) ? .on : .off
        menu.addItem(plainItem)
        menu.addItem(.separator())

        for (index, language) in EditorSyntaxLanguage.allCases.enumerated() {
            let item = NSMenuItem(
                title: language.displayName,
                action: #selector(languageMenuItemTapped(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.tag = index
            item.state = (activeSyntax == language) ? .on : .off
            menu.addItem(item)
        }

        let anchor = NSPoint(x: 0, y: languageButton.bounds.height + 4)
        menu.popUp(positioning: nil, at: anchor, in: languageButton)
    }

    @objc private func languageMenuItemTapped(_ sender: NSMenuItem) {
        if sender.tag < 0 {
            manualLanguageOverride = .plainText
        } else if EditorSyntaxLanguage.allCases.indices.contains(sender.tag) {
            manualLanguageOverride = EditorLanguageInfo(syntax: EditorSyntaxLanguage.allCases[sender.tag])
        } else {
            return
        }
        updatePathBar()
        let isLarge = byteCount > largeFileThresholdBytes
        syncSyntaxHighlighting(isLarge: isLarge, forceReattach: false)
    }

    @objc private func reloadBannerTapped() {
        onReloadExternalChange?()
    }

    @objc private func keepBannerTapped() {
        onKeepLocalChanges?()
    }

    private func populateContextMenu(_ menu: NSMenu) {
        if !menu.items.isEmpty, menu.items.last?.isSeparatorItem == false {
            menu.addItem(.separator())
        }
        menu.addItem(makeSendToTerminalMenuItem())
        if fileURL != nil {
            let blameItem = NSMenuItem(
                title: "Git Blame Line",
                action: #selector(gitBlameLineMenuItemTapped(_:)),
                keyEquivalent: ""
            )
            blameItem.target = self
            blameItem.isEnabled = isEditableTextDocument
            menu.addItem(blameItem)

            let historyItem = NSMenuItem(
                title: "Git History for File",
                action: #selector(gitHistoryForFileMenuItemTapped(_:)),
                keyEquivalent: ""
            )
            historyItem.target = self
            menu.addItem(historyItem)
        }
        if let pluginActionsItem = makePluginActionsMenuItem() {
            menu.addItem(pluginActionsItem)
        }
    }

    func currentBlameContext() -> (fileURL: URL, line: Int, content: String, anchorView: NSView, anchorRect: NSRect)? {
        guard isEditableTextDocument, let fileURL else { return nil }
        let content = textView.text ?? ""
        let rawSelection = textView.textSelection
        let location = rawSelection.location == NSNotFound ? 0 : rawSelection.location
        let length = rawSelection.location == NSNotFound ? 0 : rawSelection.length
        let line = InlineReviewFormatter.lineRange(
            for: NSRange(location: location, length: length),
            in: content
        ).lowerBound

        var anchorRect = NSRect(
            x: max(12, textView.visibleRect.minX + 24),
            y: textView.visibleRect.minY + 24,
            width: 2,
            height: 16
        )
        let docStart = textView.textContentManager.documentRange.location
        if let textLoc = textView.textContentManager.location(docStart, offsetBy: min(location, content.utf16.count)) {
            let textRange = NSTextRange(location: textLoc)
            textView.textLayoutManager.enumerateTextSegments(
                in: textRange,
                type: .standard,
                options: []
            ) { _, rect, _, _ in
                if !rect.isEmpty {
                    anchorRect = NSRect(x: rect.minX, y: rect.minY, width: max(2, rect.width), height: max(14, rect.height))
                }
                return false
            }
        }
        if !textView.visibleRect.intersects(anchorRect) {
            anchorRect = NSRect(
                x: textView.visibleRect.minX + 24,
                y: textView.visibleRect.minY + 24,
                width: 2,
                height: 16
            )
        }

        return (fileURL: fileURL, line: line, content: content, anchorView: textView, anchorRect: anchorRect)
    }

    @objc private func gitBlameLineMenuItemTapped(_ sender: Any?) {
        NSApp.sendAction(Selector(("gitBlameLine:")), to: nil, from: self)
    }

    @objc private func gitHistoryForFileMenuItemTapped(_ sender: Any?) {
        guard let fileURL else { return }
        NSApp.sendAction(Selector(("gitHistoryForFileFromSender:")), to: nil, from: fileURL)
    }

    private func makePluginActionsMenuItem() -> NSMenuItem? {
        let actions = pluginActionsProvider?(fileURL) ?? []
        guard !actions.isEmpty else { return nil }

        let parentItem = NSMenuItem(title: "Plugin Actions", action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: "Plugin Actions")
        submenu.autoenablesItems = false
        for action in actions {
            let item = NSMenuItem(
                title: action.name,
                action: #selector(runPluginActionMenuItemTapped(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = action
            submenu.addItem(item)
        }
        parentItem.submenu = submenu
        return parentItem
    }

    @objc private func runPluginActionMenuItemTapped(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? PluginAction else { return }
        onRunPluginAction?(action)
    }

    private func makeSendToTerminalMenuItem() -> NSMenuItem {
        let sendItem = NSMenuItem(title: "Send to Terminal", action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: "Send to Terminal")
        submenu.autoenablesItems = false

        let targets = openTerminalTargetsProvider?() ?? []
        if targets.isEmpty {
            let emptyItem = NSMenuItem(title: "No Open Terminals", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            submenu.addItem(emptyItem)
        } else {
            let hasFile = fileURL != nil
            for target in targets {
                let item = NSMenuItem(
                    title: target.title,
                    action: #selector(sendSelectionToTerminalMenuItemTapped(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = target.tabID
                item.isEnabled = hasFile
                submenu.addItem(item)
            }
        }

        sendItem.submenu = submenu
        return sendItem
    }

    @objc private func sendSelectionToTerminalMenuItemTapped(_ sender: NSMenuItem) {
        guard let targetTerminalTabID = sender.representedObject as? UUID else { return }
        onSendSelectionToTerminal?(targetTerminalTabID)
    }
}

extension EditorDocumentViewController: @preconcurrency STTextViewDelegate {
    func textView(_ textView: STTextView, willChangeTextIn affectedCharRange: NSTextRange, replacementString: String) {
        guard !isProgrammaticEdit else { return }
        let nsRange = NSRange(affectedCharRange, in: textView.textContentManager)
        guard nsRange.location != NSNotFound else { return }

        pendingLineIndexEdits.append((range: nsRange, replacement: replacementString))

        guard !foldState.foldedStartLines.isEmpty else { return }

        let startLine = lineIndex.lineNumber(forUTF16Offset: nsRange.location)
        let endOffset = nsRange.length > 0 ? max(nsRange.location, NSMaxRange(nsRange) - 1) : nsRange.location
        let endLine = lineIndex.lineNumber(forUTF16Offset: endOffset)

        let unfolded = foldState.unfoldIntersecting(utf16Range: nsRange, in: lineIndex)

        let removedNewlines = max(0, endLine - startLine)
        let utf8 = Array(replacementString.utf8)
        var addedNewlines = 0
        var idx = 0
        while idx < utf8.count {
            let byte = utf8[idx]
            if byte == 0x0A {
                addedNewlines += 1
            } else if byte == 0x0D {
                if idx + 1 == utf8.count || utf8[idx + 1] != 0x0A {
                    addedNewlines += 1
                }
            }
            idx += 1
        }
        let lineDelta = addedNewlines - removedNewlines
        if lineDelta != 0 {
            foldState.shiftFoldedLines(afterLine: endLine, delta: lineDelta)
        }

        if unfolded || lineDelta != 0 {
            foldContentManagerDelegate.foldState = foldState
            pendingFoldLayoutRefreshAfterEdit = true
        }
    }

    func textViewDidChangeText(_ notification: Notification) {
        documentEditGeneration &+= 1

        var reusableLineIndex: EditorLineIndex?
        if !isProgrammaticEdit {
            let edits = pendingLineIndexEdits
            pendingLineIndexEdits.removeAll(keepingCapacity: true)
            let currentLength = textView.textContentManager.offset(
                from: textView.textContentManager.documentRange.location,
                to: textView.textContentManager.documentRange.endLocation
            )
            var updatedIndex = lineIndex
            let appliedAll =
                !edits.isEmpty
                && edits.allSatisfy {
                    updatedIndex.applyEdit(utf16Range: $0.range, replacement: $0.replacement)
                }
            if appliedAll, updatedIndex.totalUTF16Length == currentLength {
                lineIndex = updatedIndex
                reusableLineIndex = updatedIndex
            } else if currentLength <= 512_000 {
                let rebuilt = EditorLineIndex(text: textView.text ?? "")
                lineIndex = rebuilt
                reusableLineIndex = rebuilt
            }
            if reusableLineIndex != nil {
                foldContentManagerDelegate.lineIndex = lineIndex
                gutterView.lineIndex = lineIndex
                updateGutterWidth()
                gutterView.needsDisplay = true
            }
        } else {
            pendingLineIndexEdits.removeAll(keepingCapacity: true)
        }

        if pendingFoldLayoutRefreshAfterEdit {
            pendingFoldLayoutRefreshAfterEdit = false
            applyFoldStateChange(affectedLineRange: nil)
        }
        if isFindBarOpen {
            let anchor = textView.selectedRange().location
            performFindSearch(
                anchorOffset: anchor == NSNotFound ? 0 : anchor,
                selectActiveMatch: false,
                debounceNanoseconds: 60_000_000
            )
        } else {
            updateMatchingBracketHighlight()
        }
        recomputeFolding(debounceNanoseconds: 80_000_000, existingLineIndex: reusableLineIndex)
        guard !isProgrammaticEdit else { return }
        onMarkDirty?(true)
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        if !isAdjustingVerticalCursors {
            preferredVerticalCursorColumn = nil
        }
        updateCursorPosition()
        updateMatchingBracketHighlight()
    }
}

private final class EditorFoldContentManagerDelegate: NSObject, NSTextContentManagerDelegate {
    var lineIndex = EditorLineIndex(text: "")
    var foldState = EditorFoldState()

    func textContentManager(
        _ textContentManager: NSTextContentManager,
        shouldEnumerate textElement: NSTextElement,
        options: NSTextContentManager.EnumerationOptions
    ) -> Bool {
        if foldState.hiddenLineRanges.isEmpty {
            return true
        }
        guard let elementRange = textElement.elementRange else {
            return true
        }
        let docStart = textContentManager.documentRange.location
        let offset = textContentManager.offset(from: docStart, to: elementRange.location)
        guard offset >= 0 else { return true }
        let line = lineIndex.lineNumber(forUTF16Offset: offset)
        return !foldState.isLineHidden(line)
    }
}

@MainActor
private final class PhasmTextView: STTextView {
    var onHandleTypedCharacter: ((String) -> EditorEdit?)?
    var onHandleBackspace: (() -> EditorEdit?)?
    var onHandleNewline: (() -> EditorEdit?)?
    var onHandleEscape: (() -> Bool)?
    var onTextFinderAction: ((NSTextFinder.Action) -> Void)?
    var onPopulateContextMenu: ((NSMenu) -> Void)?
    var onDidLayout: (() -> Void)?
    private var isRelayingOutViewport = false
    private var pendingOptionClickEvent: NSEvent?
    private var optionDidDrag = false

    override func layout() {
        super.layout()

        guard !isRelayingOutViewport else { return }
        let visible = visibleRect.intersection(bounds)
        let viewportBounds = textLayoutManager.textViewportLayoutController.viewportBounds
        if !visible.isEmpty,
           visible.minY < viewportBounds.minY || visible.maxY > viewportBounds.maxY {
            isRelayingOutViewport = true
            defer { isRelayingOutViewport = false }
            super.layout()
        }
        onDidLayout?()
    }

    override func rightMouseDown(with event: NSEvent) {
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
        guard let menu = super.menu(for: event) else { return nil }
        onPopulateContextMenu?(menu)
        return menu
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        if isEditable,
           !hasMarkedText(),
           replacementRange == .notFound,
           textLayoutManager.textSelections.count <= 1,
           let text = string as? String,
           text.count == 1,
           let edit = onHandleTypedCharacter?(text) {
            if edit.replacementRange.length == 0 && edit.replacementText.isEmpty {
                textSelection = edit.selectedRange
            } else {
                applyUndoableEdit(edit)
            }
            return
        }

        super.insertText(string, replacementRange: replacementRange)
    }

    override func deleteBackward(_ sender: Any?) {
        if isEditable,
           !hasMarkedText(),
           textLayoutManager.textSelections.count <= 1,
           let edit = onHandleBackspace?() {
            applyUndoableEdit(edit)
            return
        }

        super.deleteBackward(sender)
    }

    override func insertNewline(_ sender: Any?) {
        if isEditable,
           !hasMarkedText(),
           textLayoutManager.textSelections.count <= 1,
           let edit = onHandleNewline?() {
            breakUndoCoalescing()
            applyUndoableEdit(edit)
            breakUndoCoalescing()
            return
        }

        super.insertNewline(sender)
    }

    func applyUndoableEdit(_ edit: EditorEdit) {
        guard let start = textContentManager.location(
            textContentManager.documentRange.location,
            offsetBy: edit.replacementRange.location
        ),
              let end = textContentManager.location(start, offsetBy: edit.replacementRange.length),
              let textRange = NSTextRange(location: start, end: end)
        else { return }

        if shouldChangeText(in: textRange, replacementString: edit.replacementText) {
            replaceCharacters(in: textRange, with: edit.replacementText)
            textSelection = edit.selectedRange
        }
    }

    override func cancelOperation(_ sender: Any?) {
        if onHandleEscape?() == true {
            return
        }
        super.cancelOperation(sender)
    }

    override func moveToBeginningOfLine(_ sender: Any?) {
        applySmartHome(extending: false)
    }

    override func moveToLeftEndOfLine(_ sender: Any?) {
        applySmartHome(extending: false)
    }

    override func moveToBeginningOfLineAndModifySelection(_ sender: Any?) {
        applySmartHome(extending: true)
    }

    override func moveToLeftEndOfLineAndModifySelection(_ sender: Any?) {
        applySmartHome(extending: true)
    }

    override func keyDown(with event: NSEvent) {
        if isSelectable, !hasMarkedText() {
            let cleanModifiers = event.modifierFlags
                .intersection(.deviceIndependentFlagsMask)
                .subtracting([.numericPad, .function, .capsLock])

            if let homeScalar = UnicodeScalar(NSHomeFunctionKey),
               event.charactersIgnoringModifiers == String(homeScalar) {
                if cleanModifiers.isEmpty {
                    moveToBeginningOfLine(nil)
                    return
                }
                if cleanModifiers == .shift {
                    moveToBeginningOfLineAndModifySelection(nil)
                    return
                }
            }

            if let endScalar = UnicodeScalar(NSEndFunctionKey),
               event.charactersIgnoringModifiers == String(endScalar) {
                if cleanModifiers.isEmpty {
                    moveToEndOfLine(nil)
                    return
                }
                if cleanModifiers == .shift {
                    moveToEndOfLineAndModifySelection(nil)
                    return
                }
            }
        }

        super.keyDown(with: event)
    }

    private func applySmartHome(extending: Bool) {
        guard isSelectable else { return }
        let currentSelections = textLayoutManager.textSelections
        guard !currentSelections.isEmpty else { return }

        let contentText = text ?? ""
        let docStart = textContentManager.documentRange.location
        var updatedSelections: [NSTextSelection] = []
        updatedSelections.reserveCapacity(currentSelections.count)
        var primaryScrollLocation: NSTextLocation?

        for selection in currentSelections {
            guard let firstRange = selection.textRanges.first,
                  let lastRange = selection.textRanges.last
            else {
                updatedSelections.append(selection)
                continue
            }

            let spanRange = NSTextRange(location: firstRange.location, end: lastRange.endLocation) ?? firstRange
            let nsSpan = NSRange(spanRange, in: textContentManager)
            guard nsSpan.location != NSNotFound else {
                updatedSelections.append(selection)
                continue
            }

            let isBackward = nsSpan.length > 0 && selection.affinity == .upstream
            let anchorOffset = isBackward ? NSMaxRange(nsSpan) : nsSpan.location
            let activeOffset = (nsSpan.length == 0 || isBackward) ? nsSpan.location : NSMaxRange(nsSpan)

            let targetOffset = EditorMultiCursor.smartLineStartOffset(for: activeOffset, in: contentText)
            guard let targetLoc = textContentManager.location(docStart, offsetBy: targetOffset) else {
                updatedSelections.append(selection)
                continue
            }

            primaryScrollLocation = targetLoc

            if !extending {
                updatedSelections.append(NSTextSelection(targetLoc, affinity: .downstream))
            } else if targetOffset == anchorOffset {
                updatedSelections.append(NSTextSelection(targetLoc, affinity: .downstream))
            } else if let anchorLoc = textContentManager.location(docStart, offsetBy: anchorOffset) {
                if targetOffset < anchorOffset,
                   let newRange = NSTextRange(location: targetLoc, end: anchorLoc) {
                    updatedSelections.append(NSTextSelection(range: newRange, affinity: .upstream, granularity: .character))
                } else if targetOffset > anchorOffset,
                          let newRange = NSTextRange(location: anchorLoc, end: targetLoc) {
                    updatedSelections.append(NSTextSelection(range: newRange, affinity: .downstream, granularity: .character))
                } else {
                    updatedSelections.append(NSTextSelection(targetLoc, affinity: .downstream))
                }
            } else {
                updatedSelections.append(selection)
            }
        }

        textLayoutManager.textSelections = updatedSelections
        if let primaryScrollLocation {
            scrollRangeToVisible(NSTextRange(location: primaryScrollLocation))
        }
        needsLayout = true
        needsDisplay = true
    }

    override func performTextFinderAction(_ sender: Any?) {
        if let menuItem = sender as? NSMenuItem,
           let action = NSTextFinder.Action(rawValue: menuItem.tag),
           let onTextFinderAction {
            onTextFinderAction(action)
            return
        }
        super.performTextFinderAction(sender)
    }

    override func mouseDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.type == .leftMouseDown,
           event.clickCount == 1,
           flags == [.option] {
            pendingOptionClickEvent = event
            optionDidDrag = false
            return
        }

        if event.type == .leftMouseDown,
           event.clickCount == 1,
           flags == [.command] || flags == [.option, .shift],
           let translatedEvent = NSEvent.mouseEvent(
               with: event.type,
               location: event.locationInWindow,
               modifierFlags: [.control, .shift],
               timestamp: event.timestamp,
               windowNumber: event.windowNumber,
               context: nil,
               eventNumber: event.eventNumber,
               clickCount: event.clickCount,
               pressure: event.pressure
           ) {
            super.mouseDown(with: translatedEvent)
            return
        }

        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        if let pending = pendingOptionClickEvent {
            if !optionDidDrag {
                optionDidDrag = true
                super.mouseDown(with: pending)
            }
            super.mouseDragged(with: event)
            return
        }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if let pending = pendingOptionClickEvent {
            pendingOptionClickEvent = nil
            if optionDidDrag {
                optionDidDrag = false
                super.mouseUp(with: event)
            } else {
                if window?.firstResponder !== self {
                    window?.makeFirstResponder(self)
                }
                let localPoint = convert(pending.locationInWindow, from: nil)
                let contentPoint = NSPoint(x: localPoint.x - (gutterView?.frame.width ?? 0), y: localPoint.y)
                toggleInsertionPoint(at: contentPoint)
            }
            return
        }
        super.mouseUp(with: event)
    }

    private func toggleInsertionPoint(at point: NSPoint) {
        guard isSelectable,
              let location = textLayoutManager.textSelectionNavigation.textSelections(
                  interactingAt: point,
                  inContainerAt: textLayoutManager.documentRange.location,
                  anchors: [],
                  modifiers: [],
                  selecting: false,
                  bounds: textLayoutManager.usageBoundsForTextContainer
              ).first?.textRanges.first?.location
        else { return }

        var selections = textLayoutManager.textSelections
        if let existingIndex = selections.firstIndex(where: { sel in
            sel.textRanges.count == 1
                && sel.textRanges[0].isEmpty
                && sel.textRanges[0].location.compare(location) == .orderedSame
        }) {
            if selections.count > 1 {
                selections.remove(at: existingIndex)
                textLayoutManager.textSelections = selections
                needsLayout = true
                needsDisplay = true
            }
            return
        }

        selections.append(NSTextSelection(location, affinity: .downstream))
        textLayoutManager.textSelections = selections
        needsLayout = true
        needsDisplay = true
    }
}

@MainActor
private final class EditorContainerView: NSView {
    var onEffectiveAppearanceChange: (() -> Void)?
    var onMouseDown: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onEffectiveAppearanceChange?()
    }

    override func mouseDown(with event: NSEvent) {
        onMouseDown?()
        super.mouseDown(with: event)
    }
}

@MainActor
private final class EditorLanguageButton: NSControl {
    private let label = NSTextField(labelWithString: "")
    private var isHovered = false
    private var trackingArea: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.xs
        translatesAutoresizingMaskIntoConstraints = false
        toolTip = "Select Syntax Language"

        label.font = .systemFont(ofSize: 12, weight: .regular)
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false

        addSubview(label)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 22),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setTitle(_ title: String) {
        label.stringValue = title
        invalidateIntrinsicContentSize()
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

    private func applyAppearance() {
        let bg: NSColor = isHovered ? PhasmColors.rowHover : .clear
        layer?.backgroundColor = bg.resolvedCGColor(in: self)
        label.textColor = isHovered ? PhasmColors.textPrimary : PhasmColors.textSecondary
    }
}

extension EditorLanguageButton: PhasmThemeRefreshable {
    func refreshTheme() {
        applyAppearance()
    }
}

@MainActor
private final class EditorCursorPillView: NSView {
    var onClick: (() -> Void)?

    private let label = NSTextField(labelWithString: "Ln 1, Col 1 · UTF-8")
    private var isHovered = false
    private var hoverTrackingArea: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.s
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false
        toolTip = "Go to Line (⌘L)"

        label.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        label.textColor = PhasmColors.textSecondary
        label.translatesAutoresizingMaskIntoConstraints = false

        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
        ])

        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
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
        applyAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyAppearance()
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func update(line: Int, column: Int, cursorCount: Int = 1) {
        if cursorCount > 1 {
            label.stringValue = "Ln \(line), Col \(column) (\(cursorCount) cursors) · UTF-8"
        } else {
            label.stringValue = "Ln \(line), Col \(column) · UTF-8"
        }
    }

    private func applyAppearance() {
        let bg: NSColor = isHovered ? PhasmColors.pillHover : PhasmColors.elevatedSurface
        layer?.backgroundColor = bg.resolvedCGColor(in: self)
        layer?.borderColor = (isHovered ? PhasmColors.focusBorder : PhasmColors.panelBorder).resolvedCGColor(in: self)
        label.textColor = isHovered ? PhasmColors.textPrimary : PhasmColors.textSecondary
    }
}

extension EditorCursorPillView: PhasmThemeRefreshable {
    func refreshTheme() {
        applyAppearance()
    }
}

@MainActor
private final class EditorMarkdownModeSwitcherView: NSView {
    var onSelectMode: ((Bool) -> Void)?

    var isEnabled = true {
        didSet {
            editButton.isEnabled = isEnabled
            previewButton.isEnabled = isEnabled
            applyAppearance()
        }
    }

    var isPreviewActive = false {
        didSet {
            guard isPreviewActive != oldValue else { return }
            syncButtonStates()
        }
    }

    private let leadingDivider = PhasmHairlineView(orientation: .vertical)
    private let trailingDivider = PhasmHairlineView(orientation: .vertical)
    private let editButton = PhasmHoverButton(
        symbolName: "text.alignleft",
        pointSize: 12,
        weight: .medium,
        cornerRadius: 5,
        toolTip: "Editor Only (⌘⇧V)"
    )
    private let previewButton = PhasmHoverButton(
        symbolName: "photo",
        pointSize: 12,
        weight: .regular,
        cornerRadius: 5,
        toolTip: "Preview Only (⌘⇧V)"
    )

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)

        editButton.setAccessibilityLabel("Editor Only (⌘⇧V)")
        editButton.target = self
        editButton.action = #selector(editButtonTapped)

        previewButton.setAccessibilityLabel("Preview Only (⌘⇧V)")
        previewButton.target = self
        previewButton.action = #selector(previewButtonTapped)

        addSubview(leadingDivider)
        addSubview(editButton)
        addSubview(previewButton)
        addSubview(trailingDivider)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 22),

            leadingDivider.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            leadingDivider.centerYAnchor.constraint(equalTo: centerYAnchor),
            leadingDivider.widthAnchor.constraint(equalToConstant: 1),
            leadingDivider.heightAnchor.constraint(equalToConstant: 14),

            editButton.leadingAnchor.constraint(equalTo: leadingDivider.trailingAnchor, constant: 6),
            editButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            editButton.widthAnchor.constraint(equalToConstant: 24),
            editButton.heightAnchor.constraint(equalToConstant: 22),

            previewButton.leadingAnchor.constraint(equalTo: editButton.trailingAnchor, constant: 2),
            previewButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            previewButton.widthAnchor.constraint(equalToConstant: 24),
            previewButton.heightAnchor.constraint(equalToConstant: 22),

            trailingDivider.leadingAnchor.constraint(equalTo: previewButton.trailingAnchor, constant: 6),
            trailingDivider.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            trailingDivider.centerYAnchor.constraint(equalTo: centerYAnchor),
            trailingDivider.widthAnchor.constraint(equalToConstant: 1),
            trailingDivider.heightAnchor.constraint(equalToConstant: 14),
        ])

        syncButtonStates()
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

    func applyAppearance() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let activeBackground = NSColor.labelColor.withAlphaComponent(isDark ? 0.14 : 0.10)
        let dividerColor = NSColor.separatorColor.withAlphaComponent(0.6)

        leadingDivider.setColor(dividerColor)
        trailingDivider.setColor(dividerColor)

        for button in [editButton, previewButton] {
            button.activeBackgroundColor = activeBackground
            button.hoverBackgroundColor = PhasmColors.rowHover
            button.normalTintColor = PhasmColors.textSecondary
            button.activeTintColor = PhasmColors.textPrimary
            button.applyAppearance()
        }
    }

    private func syncButtonStates() {
        editButton.isActiveState = !isPreviewActive
        previewButton.isActiveState = isPreviewActive
    }

    @objc private func editButtonTapped() {
        onSelectMode?(false)
    }

    @objc private func previewButtonTapped() {
        onSelectMode?(true)
    }
}

extension EditorMarkdownModeSwitcherView: PhasmThemeRefreshable {
    func refreshTheme() {
        applyAppearance()
    }
}
