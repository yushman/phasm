import AppKit
import PhasmCore

@MainActor
final class FindInFilesPanelController: NSWindowController, NSWindowDelegate, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSSplitViewDelegate, PhasmThemeRefreshable {
    var onSelectMatch: ((ProjectSearchMatch) -> Void)?

    private static let previewContextBefore = 20
    private static let previewContextAfter = 30
    private static let maxPreviewFileSizeBytes = 512 * 1024
    private static let maxCachedFiles = 32

    private let titleLabel = NSTextField(labelWithString: "Find in Files (Cmd+Shift+F)")
    private let countLabel = NSTextField(labelWithString: "")
    private let searchField = NSTextField()
    private let caseSensitiveButton = NSButton()
    private let fileMaskLabel = NSTextField(labelWithString: "Files:")
    private let fileMaskField = NSTextField()
    private let excludeBinariesCheckbox = NSButton(checkboxWithTitle: "Exclude binaries", target: nil, action: nil)
    private let emptyLabel = NSTextField(labelWithString: "Type to search in project files")
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()

    private let splitView = NSSplitView()
    private let previewPathLabel = PhasmSelectablePathLabel()
    private let previewScrollView = FindInFilesPreviewScrollView()
    private let previewTextView = FindInFilesPreviewTextView()
    private let previewEmptyLabel = NSTextField(labelWithString: "Select a match to preview")
    private var previewContentSize: NSSize = .zero

    private let searchService = RipgrepSearchService()
    private var rootURL: URL?
    private var ignoredDirectories: [String] = []
    private var isCaseSensitive = false
    private var excludeBinaries = true
    private var results: [ProjectSearchMatch] = []
    private var searchTask: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?
    private var currentPreviewMatch: ProjectSearchMatch?
    private var fileLinesCache: [URL: [String]] = [:]
    private var fileLinesCacheOrder: [URL] = []
    private var hasPositionedSplitDivider = false

    init() {
        let panel = FindInFilesPanel(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 580),
            styleMask: [.titled, .fullSizeContentView, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.minSize = NSSize(width: 560, height: 420)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = true
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true

        super.init(window: panel)
        panel.delegate = self
        setupUI(in: panel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(
        relativeTo parentWindow: NSWindow?,
        rootURL: URL?,
        ignoredDirectories: [String]
    ) {
        let normalizedRoot = rootURL?.standardizedFileURL
        let rootChanged = self.rootURL != normalizedRoot
        self.rootURL = normalizedRoot
        self.ignoredDirectories = ignoredDirectories

        searchField.placeholderString = normalizedRoot == nil
            ? "Open a project folder first..."
            : "Search text or regex in project files..."

        if rootChanged {
            results = []
            tableView.reloadData()
            clearPreview()
        }

        refreshTheme()
        positionPanel(relativeTo: parentWindow)
        window?.makeKeyAndOrderFront(nil)
        if !hasPositionedSplitDivider {
            window?.layoutIfNeeded()
            let splitHeight = splitView.bounds.height
            if splitHeight > 240 {
                splitView.setPosition(floor(splitHeight * 0.52), ofDividerAt: 0)
                hasPositionedSplitDivider = true
            }
        }
        window?.makeFirstResponder(searchField)

        if !searchField.stringValue.isEmpty {
            searchField.selectText(nil)
        }

        scheduleSearch(debounce: false)
    }

    func refreshTheme() {
        titleLabel.textColor = PhasmColors.textSecondary
        countLabel.textColor = PhasmColors.textSecondary
        searchField.textColor = PhasmColors.textPrimary
        fileMaskLabel.textColor = PhasmColors.textTertiary
        fileMaskField.textColor = PhasmColors.textPrimary
        emptyLabel.textColor = PhasmColors.textSecondary
        previewPathLabel.textColor = PhasmColors.textSecondary
        previewEmptyLabel.textColor = PhasmColors.textTertiary
        previewTextView.backgroundColor = PhasmColors.mainBackground
        previewScrollView.backgroundColor = PhasmColors.mainBackground
        updateCaseButtonAppearance()
        updateExcludeBinariesAppearance()
        refreshPhasmThemeHierarchy(in: window?.contentView)
        if !results.isEmpty {
            let selected = tableView.selectedRowIndexes
            tableView.reloadData()
            if !selected.isEmpty {
                tableView.selectRowIndexes(selected, byExtendingSelection: false)
            }
        }
        if let match = currentPreviewMatch, let lines = fileLinesCache[match.url] {
            renderPreview(match: match, lines: lines)
        }
    }

    func closePanel() {
        searchTask?.cancel()
        searchTask = nil
        previewTask?.cancel()
        previewTask = nil
        clearPreview()
        fileLinesCache.removeAll()
        fileLinesCacheOrder.removeAll()
        window?.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        closePanel()
    }

    func windowDidResize(_ notification: Notification) {
        updatePreviewDocumentSize()
    }

    func controlTextDidChange(_ obj: Notification) {
        scheduleSearch(debounce: true)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.moveUp(_:)):
            moveSelection(delta: -1)
            return true
        case #selector(NSResponder.moveDown(_:)):
            moveSelection(delta: 1)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            confirmSelection()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            closePanel()
            return true
        default:
            return false
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        results.count
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        PhasmRoundedSelectionRowView()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard results.indices.contains(row) else { return nil }
        let match = results[row]
        let id = NSUserInterfaceItemIdentifier("FindInFilesCell")
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? FindInFilesResultCellView)
            ?? FindInFilesResultCellView(identifier: id)
        cell.configure(match: match)
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updatePreviewForSelectedRow()
    }

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        120
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        max(120, splitView.bounds.height - 120)
    }

    func splitViewDidResizeSubviews(_ notification: Notification) {
        updatePreviewDocumentSize()
    }

    @objc private func tableDoubleClicked() {
        let row = tableView.clickedRow
        guard results.indices.contains(row) else { return }
        openMatch(at: row)
    }

    @objc private func toggleCaseSensitive() {
        isCaseSensitive.toggle()
        updateCaseButtonAppearance()
        scheduleSearch(debounce: false)
    }

    @objc private func toggleExcludeBinaries() {
        excludeBinaries = excludeBinariesCheckbox.state == .on
        scheduleSearch(debounce: false)
    }

    private func setupUI(in panel: NSPanel) {
        let container = PhasmHudPanelContainerView()
        panel.contentView = container

        titleLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        titleLabel.textColor = PhasmColors.textSecondary
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        countLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        countLabel.textColor = PhasmColors.textSecondary
        countLabel.alignment = .right
        countLabel.translatesAutoresizingMaskIntoConstraints = false

        searchField.font = .systemFont(ofSize: 15)
        searchField.textColor = PhasmColors.textPrimary
        searchField.focusRingType = .none
        searchField.isBezeled = false
        searchField.drawsBackground = false
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false

        caseSensitiveButton.title = "Aa"
        caseSensitiveButton.font = .systemFont(ofSize: 11.5, weight: .semibold)
        caseSensitiveButton.isBordered = false
        caseSensitiveButton.wantsLayer = true
        caseSensitiveButton.layer?.cornerRadius = PhasmRadius.xs
        caseSensitiveButton.layer?.borderWidth = 1
        caseSensitiveButton.toolTip = "Match Case (⌥⌘C)"
        caseSensitiveButton.keyEquivalent = "c"
        caseSensitiveButton.keyEquivalentModifierMask = [.command, .option]
        caseSensitiveButton.target = self
        caseSensitiveButton.action = #selector(toggleCaseSensitive)
        caseSensitiveButton.translatesAutoresizingMaskIntoConstraints = false

        fileMaskLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        fileMaskLabel.textColor = PhasmColors.textTertiary
        fileMaskLabel.translatesAutoresizingMaskIntoConstraints = false
        fileMaskLabel.setContentHuggingPriority(.required, for: .horizontal)

        fileMaskField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        fileMaskField.textColor = PhasmColors.textPrimary
        fileMaskField.placeholderString = "*.swift, *.ts"
        fileMaskField.focusRingType = .none
        fileMaskField.isBezeled = false
        fileMaskField.drawsBackground = false
        fileMaskField.delegate = self
        fileMaskField.translatesAutoresizingMaskIntoConstraints = false

        excludeBinariesCheckbox.controlSize = .small
        excludeBinariesCheckbox.font = .systemFont(ofSize: 11.5)
        excludeBinariesCheckbox.state = .on
        excludeBinariesCheckbox.toolTip = "Skip compiled artifacts, archives, media, and other binary extensions"
        excludeBinariesCheckbox.target = self
        excludeBinariesCheckbox.action = #selector(toggleExcludeBinaries)
        excludeBinariesCheckbox.translatesAutoresizingMaskIntoConstraints = false
        excludeBinariesCheckbox.setContentHuggingPriority(.required, for: .horizontal)
        excludeBinariesCheckbox.setContentCompressionResistancePriority(.required, for: .horizontal)

        searchField.nextKeyView = fileMaskField
        fileMaskField.nextKeyView = searchField

        let filterSeparator = PhasmHairlineView(orientation: .horizontal)
        let headerSeparator = PhasmHairlineView(orientation: .horizontal)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("FindResultColumn"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = 42
        tableView.backgroundColor = .clear
        tableView.style = .plain
        tableView.selectionHighlightStyle = .regular
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(tableDoubleClicked)

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        emptyLabel.font = .systemFont(ofSize: 12.5)
        emptyLabel.textColor = PhasmColors.textSecondary
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        let resultsContainer = NSView()
        resultsContainer.translatesAutoresizingMaskIntoConstraints = false
        resultsContainer.addSubview(scrollView)
        resultsContainer.addSubview(emptyLabel)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: resultsContainer.topAnchor, constant: PhasmSpacing.xs),
            scrollView.leadingAnchor.constraint(equalTo: resultsContainer.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: resultsContainer.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: resultsContainer.bottomAnchor, constant: -PhasmSpacing.xs),

            emptyLabel.centerXAnchor.constraint(equalTo: resultsContainer.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: resultsContainer.centerYAnchor),
        ])

        let previewContainer = NSView()
        previewContainer.translatesAutoresizingMaskIntoConstraints = false

        previewPathLabel.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        previewPathLabel.textColor = PhasmColors.textSecondary

        let previewHeaderSeparator = PhasmHairlineView(orientation: .horizontal)

        previewTextView.isEditable = false
        previewTextView.isSelectable = true
        previewTextView.isRichText = true
        previewTextView.importsGraphics = false
        previewTextView.drawsBackground = true
        previewTextView.backgroundColor = PhasmColors.mainBackground
        previewTextView.textContainerInset = NSSize(width: 8, height: 6)
        previewTextView.isHorizontallyResizable = false
        previewTextView.isVerticallyResizable = false
        previewTextView.autoresizingMask = []
        previewTextView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        previewTextView.textContainer?.widthTracksTextView = false
        previewTextView.textContainer?.containerSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        previewTextView.onDoubleClick = { [weak self] in
            self?.confirmSelection()
        }

        previewScrollView.documentView = previewTextView
        previewScrollView.hasVerticalScroller = true
        previewScrollView.hasHorizontalScroller = true
        previewScrollView.autohidesScrollers = true
        previewScrollView.usesPredominantAxisScrolling = true
        previewScrollView.automaticallyAdjustsContentInsets = false
        previewScrollView.contentView.automaticallyAdjustsContentInsets = false
        previewScrollView.drawsBackground = true
        previewScrollView.backgroundColor = PhasmColors.mainBackground
        previewScrollView.translatesAutoresizingMaskIntoConstraints = false

        previewEmptyLabel.font = .systemFont(ofSize: 12)
        previewEmptyLabel.textColor = PhasmColors.textTertiary
        previewEmptyLabel.alignment = .center
        previewEmptyLabel.translatesAutoresizingMaskIntoConstraints = false

        previewContainer.addSubview(previewPathLabel)
        previewContainer.addSubview(previewHeaderSeparator)
        previewContainer.addSubview(previewScrollView)
        previewContainer.addSubview(previewEmptyLabel)
        NSLayoutConstraint.activate([
            previewPathLabel.topAnchor.constraint(equalTo: previewContainer.topAnchor, constant: 5),
            previewPathLabel.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor, constant: 14),
            previewPathLabel.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor, constant: -14),

            previewHeaderSeparator.topAnchor.constraint(equalTo: previewPathLabel.bottomAnchor, constant: 5),
            previewHeaderSeparator.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor),
            previewHeaderSeparator.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor),

            previewScrollView.topAnchor.constraint(equalTo: previewHeaderSeparator.bottomAnchor),
            previewScrollView.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor),
            previewScrollView.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor),
            previewScrollView.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor),

            previewEmptyLabel.centerXAnchor.constraint(equalTo: previewScrollView.centerXAnchor),
            previewEmptyLabel.centerYAnchor.constraint(equalTo: previewScrollView.centerYAnchor),
        ])

        splitView.isVertical = false
        splitView.dividerStyle = .thin
        splitView.delegate = self
        splitView.translatesAutoresizingMaskIntoConstraints = false
        splitView.addArrangedSubview(resultsContainer)
        splitView.addArrangedSubview(previewContainer)

        container.addSubview(titleLabel)
        container.addSubview(countLabel)
        container.addSubview(searchField)
        container.addSubview(caseSensitiveButton)
        container.addSubview(filterSeparator)
        container.addSubview(fileMaskLabel)
        container.addSubview(fileMaskField)
        container.addSubview(excludeBinariesCheckbox)
        container.addSubview(headerSeparator)
        container.addSubview(splitView)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: container.topAnchor, constant: PhasmSpacing.sm),
            titleLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),

            countLabel.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            countLabel.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: PhasmSpacing.sm),
            countLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14),

            searchField.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 6),
            searchField.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            searchField.trailingAnchor.constraint(equalTo: caseSensitiveButton.leadingAnchor, constant: -PhasmSpacing.s),
            searchField.heightAnchor.constraint(equalToConstant: 24),

            caseSensitiveButton.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            caseSensitiveButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14),
            caseSensitiveButton.widthAnchor.constraint(equalToConstant: 28),
            caseSensitiveButton.heightAnchor.constraint(equalToConstant: 22),

            filterSeparator.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 6),
            filterSeparator.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            filterSeparator.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14),

            fileMaskLabel.topAnchor.constraint(equalTo: filterSeparator.bottomAnchor, constant: 6),
            fileMaskLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),

            fileMaskField.centerYAnchor.constraint(equalTo: fileMaskLabel.centerYAnchor),
            fileMaskField.leadingAnchor.constraint(equalTo: fileMaskLabel.trailingAnchor, constant: 6),
            fileMaskField.trailingAnchor.constraint(equalTo: excludeBinariesCheckbox.leadingAnchor, constant: -PhasmSpacing.sm),
            fileMaskField.heightAnchor.constraint(equalToConstant: 18),

            excludeBinariesCheckbox.centerYAnchor.constraint(equalTo: fileMaskLabel.centerYAnchor),
            excludeBinariesCheckbox.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14),

            headerSeparator.topAnchor.constraint(equalTo: fileMaskLabel.bottomAnchor, constant: 7),
            headerSeparator.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            headerSeparator.trailingAnchor.constraint(equalTo: container.trailingAnchor),

            splitView.topAnchor.constraint(equalTo: headerSeparator.bottomAnchor),
            splitView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            splitView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])

        updateCaseButtonAppearance()
        updateExcludeBinariesAppearance()
    }

    private func updateExcludeBinariesAppearance() {
        excludeBinariesCheckbox.attributedTitle = NSAttributedString(
            string: "Exclude binaries",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11.5),
                .foregroundColor: PhasmColors.textSecondary,
            ]
        )
    }

    private func updateCaseButtonAppearance() {
        let fg: NSColor
        let bg: NSColor
        let border: NSColor
        if isCaseSensitive {
            fg = PhasmColors.accentBlue
            bg = PhasmColors.accentBlue.withAlphaComponent(0.20)
            border = PhasmColors.accentBlue.withAlphaComponent(0.55)
        } else {
            fg = PhasmColors.textSecondary
            bg = PhasmColors.pillFill
            border = PhasmColors.pillBorder
        }
        caseSensitiveButton.attributedTitle = NSAttributedString(
            string: "Aa",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
                .foregroundColor: fg,
            ]
        )
        caseSensitiveButton.layer?.backgroundColor = bg.resolvedCGColor(in: caseSensitiveButton)
        caseSensitiveButton.layer?.borderColor = border.resolvedCGColor(in: caseSensitiveButton)
    }

    private func positionPanel(relativeTo parentWindow: NSWindow?) {
        guard let panel = window else { return }
        PhasmFloatingPanelPositioner.position(panel, relativeTo: parentWindow, topOffset: 70)
    }

    private func scheduleSearch(debounce: Bool) {
        searchTask?.cancel()

        guard let rootURL else {
            results = []
            countLabel.stringValue = ""
            emptyLabel.stringValue = "Open a project folder first"
            emptyLabel.isHidden = false
            tableView.reloadData()
            clearPreview()
            return
        }

        let query = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            results = []
            countLabel.stringValue = ""
            emptyLabel.stringValue = "Type to search in project files"
            emptyLabel.isHidden = false
            tableView.reloadData()
            clearPreview()
            return
        }

        let ignored = ignoredDirectories
        let caseSensitivity: SearchCaseSensitivity = isCaseSensitive ? .sensitive : .insensitive
        let fileMask = fileMaskField.stringValue
        let excludeBinaries = self.excludeBinaries
        let service = searchService
        countLabel.stringValue = "Searching..."

        searchTask = Task { [weak self] in
            if debounce {
                try? await Task.sleep(for: .milliseconds(150))
            }
            guard !Task.isCancelled, let self else { return }

            do {
                let matches = try await service.search(
                    query: query,
                    in: rootURL,
                    ignoredDirectories: ignored,
                    caseSensitivity: caseSensitivity,
                    fileMask: fileMask,
                    excludeBinaries: excludeBinaries
                )
                guard !Task.isCancelled else { return }
                self.results = matches
                self.countLabel.stringValue = matches.isEmpty ? "0 matches" : "\(matches.count) matches"
                self.emptyLabel.stringValue = "No matches found"
                self.emptyLabel.isHidden = !matches.isEmpty
                self.tableView.reloadData()
                if !matches.isEmpty {
                    self.tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
                    self.tableView.scrollRowToVisible(0)
                    self.updatePreviewForSelectedRow()
                } else {
                    self.clearPreview()
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.results = []
                self.countLabel.stringValue = ""
                self.emptyLabel.stringValue = error.localizedDescription
                self.emptyLabel.isHidden = false
                self.tableView.reloadData()
                self.clearPreview()
            }
        }
    }

    private func updatePreviewForSelectedRow() {
        let row = tableView.selectedRow
        guard results.indices.contains(row) else {
            clearPreview()
            return
        }
        loadPreview(for: results[row])
    }

    private func clearPreview(message: String = "Select a match to preview") {
        previewTask?.cancel()
        previewTask = nil
        currentPreviewMatch = nil
        previewPathLabel.stringValue = ""
        previewTextView.textStorage?.setAttributedString(NSAttributedString())
        previewContentSize = .zero
        updatePreviewDocumentSize()
        previewEmptyLabel.stringValue = message
        previewEmptyLabel.isHidden = false
    }

    private func loadPreview(for match: ProjectSearchMatch) {
        previewTask?.cancel()
        previewTask = nil
        currentPreviewMatch = match
        previewPathLabel.stringValue = "\(match.relativePath):\(match.line)"

        if let cachedLines = fileLinesCache[match.url] {
            renderPreview(match: match, lines: cachedLines)
            return
        }

        let fileURL = match.url
        let maxBytes = Self.maxPreviewFileSizeBytes
        previewTask = Task { [weak self] in
            let loaded: Result<[String], PreviewLoadError> = await Task.detached(priority: .userInitiated) {
                Self.readFileLines(at: fileURL, maxBytes: maxBytes)
            }.value

            guard !Task.isCancelled, let self, self.currentPreviewMatch == match else { return }

            switch loaded {
            case .success(let lines):
                self.cacheFileLines(lines, for: fileURL)
                self.renderPreview(match: match, lines: lines)
            case .failure(let error):
                self.previewTextView.textStorage?.setAttributedString(NSAttributedString())
                self.previewContentSize = .zero
                self.updatePreviewDocumentSize()
                self.previewEmptyLabel.stringValue = error.message
                self.previewEmptyLabel.isHidden = false
            }
        }
    }

    private enum PreviewLoadError: Error {
        case tooLarge
        case unreadable

        var message: String {
            switch self {
            case .tooLarge:
                return "File too large to preview"
            case .unreadable:
                return "Unable to preview file"
            }
        }
    }

    private nonisolated static func readFileLines(at url: URL, maxBytes: Int) -> Result<[String], PreviewLoadError> {
        if let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
           let fileSize = values.fileSize,
           fileSize > maxBytes
        {
            return .failure(.tooLarge)
        }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            return .failure(.unreadable)
        }
        guard data.count <= maxBytes else {
            return .failure(.tooLarge)
        }
        guard let content = String(data: data, encoding: .utf8) else {
            return .failure(.unreadable)
        }
        let lines = content
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.hasSuffix("\r") ? String($0.dropLast()) : String($0) }
        return .success(lines)
    }

    private func cacheFileLines(_ lines: [String], for url: URL) {
        if fileLinesCache[url] == nil {
            fileLinesCacheOrder.append(url)
            while fileLinesCacheOrder.count > Self.maxCachedFiles {
                let evicted = fileLinesCacheOrder.removeFirst()
                fileLinesCache.removeValue(forKey: evicted)
            }
        }
        fileLinesCache[url] = lines
    }

    private func renderPreview(match: ProjectSearchMatch, lines: [String]) {
        guard !lines.isEmpty else {
            previewTextView.textStorage?.setAttributedString(NSAttributedString())
            previewContentSize = .zero
            updatePreviewDocumentSize()
            previewEmptyLabel.stringValue = "Empty file"
            previewEmptyLabel.isHidden = false
            return
        }

        previewEmptyLabel.isHidden = true

        let totalLines = lines.count
        let matchIndex = max(0, min(totalLines - 1, match.line - 1))
        let startIndex = max(0, matchIndex - Self.previewContextBefore)
        let endIndex = min(totalLines - 1, matchIndex + Self.previewContextAfter)
        let sliceLines = Array(lines[startIndex...endIndex])

        let language = EditorLanguageInfo.detect(for: match.url, firstLine: lines.first).syntax
        let tokenStreams = language.flatMap { TextMateGrammarStore.shared.tokenizeLines(sliceLines, language: $0) }

        let codeFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let syntaxTheme = makeSyntaxTheme(baseFont: codeFont)
        let gutterWidth = max(3, String(endIndex + 1).count)
        let lineHighlightColor = PhasmColors.accentBlue.withAlphaComponent(0.12)
        let matchHighlightColor = PhasmColors.accentBlue.withAlphaComponent(0.34)
        let fallbackMatchLength = max(1, searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count)

        let output = NSMutableAttributedString()
        var matchLineCharRange = NSRange(location: 0, length: 0)

        for (offset, lineText) in sliceLines.enumerated() {
            let lineNumber = startIndex + offset + 1
            let isMatchLine = lineNumber == match.line
            let lineStartLocation = output.length

            let gutterText = String(format: "%\(gutterWidth)d  ", lineNumber)
            let gutterColor = isMatchLine ? PhasmColors.textPrimary : PhasmColors.textTertiary
            output.append(NSAttributedString(
                string: gutterText,
                attributes: [
                    .font: codeFont,
                    .foregroundColor: gutterColor,
                ]
            ))

            let codeStartLocation = output.length
            let lineSuffix = offset + 1 < sliceLines.count ? "\n" : ""
            output.append(NSAttributedString(
                string: lineText + lineSuffix,
                attributes: [
                    .font: syntaxTheme.baseFont,
                    .foregroundColor: syntaxTheme.plainColor,
                ]
            ))

            if let spans = tokenStreams?[offset], !spans.isEmpty {
                let lineUTF16Length = lineText.utf16.count
                for span in spans {
                    let clampedStart = min(max(0, span.range.location), lineUTF16Length)
                    let clampedEnd = min(lineUTF16Length, clampedStart + span.range.length)
                    let clampedLength = clampedEnd - clampedStart
                    guard clampedLength > 0 else { continue }

                    let (color, isBold) = syntaxTheme.style(for: span.kind)
                    let targetRange = NSRange(location: codeStartLocation + clampedStart, length: clampedLength)
                    output.addAttribute(.foregroundColor, value: color, range: targetRange)
                    if isBold {
                        output.addAttribute(.font, value: syntaxTheme.boldFont, range: targetRange)
                    }
                }
            }

            if isMatchLine {
                let fullLineRange = NSRange(location: lineStartLocation, length: output.length - lineStartLocation)
                output.addAttribute(.backgroundColor, value: lineHighlightColor, range: fullLineRange)
                matchLineCharRange = fullLineRange

                let lineUTF16Length = lineText.utf16.count
                let colStart = min(max(0, match.column - 1), lineUTF16Length)
                let rawLen = match.matchLength ?? fallbackMatchLength
                let clampedLen = min(rawLen, lineUTF16Length - colStart)
                if clampedLen > 0 {
                    let matchRange = NSRange(location: codeStartLocation + colStart, length: clampedLen)
                    output.addAttribute(.backgroundColor, value: matchHighlightColor, range: matchRange)
                }
            }
        }

        previewTextView.textStorage?.setAttributedString(output)

        if let layoutManager = previewTextView.layoutManager,
           let textContainer = previewTextView.textContainer
        {
            layoutManager.ensureLayout(for: textContainer)
            let usedRect = layoutManager.usedRect(for: textContainer)
            let inset = previewTextView.textContainerInset
            previewContentSize = NSSize(
                width: ceil(usedRect.maxX + inset.width * 2),
                height: ceil(usedRect.maxY + inset.height * 2)
            )
            updatePreviewDocumentSize()
            let glyphRange = layoutManager.glyphRange(forCharacterRange: matchLineCharRange, actualCharacterRange: nil)
            let lineRect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
            let clipView = previewScrollView.contentView
            let visibleHeight = clipView.bounds.height
            let targetY = max(0, lineRect.midY + inset.height - (visibleHeight / 2))
            let targetOrigin = clipView.constrainBoundsRect(
                NSRect(origin: NSPoint(x: 0, y: targetY), size: clipView.bounds.size)
            ).origin
            clipView.scroll(to: targetOrigin)
            previewScrollView.reflectScrolledClipView(clipView)
        }
    }

    private func updatePreviewDocumentSize() {
        let clipSize = previewScrollView.contentView.bounds.size
        let targetSize = NSSize(
            width: max(clipSize.width, previewContentSize.width),
            height: max(clipSize.height, previewContentSize.height)
        )
        if previewTextView.frame.size != targetSize || previewTextView.frame.origin != .zero {
            previewTextView.frame = NSRect(origin: .zero, size: targetSize)
        }
    }

    private func makeSyntaxTheme(baseFont: NSFont) -> EditorSyntaxTheme {
        let palette = PhasmColors.activePalette
        let isDark: Bool
        if let palette {
            isDark = palette.appearance == .dark
        } else {
            let appearance = window?.effectiveAppearance ?? NSApp?.effectiveAppearance ?? NSAppearance.currentDrawing()
            isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }
        return EditorThemeBuilder.makeTheme(isDark: isDark, palette: palette, baseFont: baseFont)
    }

    private func moveSelection(delta: Int) {
        guard !results.isEmpty else { return }
        let current = tableView.selectedRow
        let next = current < 0 ? 0 : max(0, min(results.count - 1, current + delta))
        tableView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
        tableView.scrollRowToVisible(next)
    }

    private func confirmSelection() {
        let row = tableView.selectedRow
        let targetRow = row >= 0 ? row : 0
        guard results.indices.contains(targetRow) else { return }
        openMatch(at: targetRow)
    }

    private func openMatch(at row: Int) {
        let match = results[row]
        closePanel()
        onSelectMatch?(match)
    }
}

@MainActor
private final class FindInFilesPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class FindInFilesPreviewScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        if event.scrollingDeltaX != 0 && event.scrollingDeltaY == 0 {
            let savedY = contentView.bounds.origin.y
            super.scrollWheel(with: event)
            if abs(contentView.bounds.origin.y - savedY) > 0.001 {
                contentView.scroll(to: NSPoint(x: contentView.bounds.origin.x, y: savedY))
                reflectScrolledClipView(contentView)
            }
            return
        }
        super.scrollWheel(with: event)
    }
}

@MainActor
private final class FindInFilesPreviewTextView: NSTextView {
    var onDoubleClick: (() -> Void)?

    convenience init() {
        let textStorage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        layoutManager.allowsNonContiguousLayout = false
        textStorage.addLayoutManager(layoutManager)

        let textContainer = NSTextContainer(
            size: NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        )
        textContainer.widthTracksTextView = false
        textContainer.heightTracksTextView = false
        layoutManager.addTextContainer(textContainer)

        self.init(frame: .zero, textContainer: textContainer)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onDoubleClick?()
            return
        }
        super.mouseDown(with: event)
    }
}

@MainActor
private final class FindInFilesResultCellView: NSView, PhasmThemeRefreshable {
    private let locationLabel = NSTextField(labelWithString: "")
    private let snippetLabel = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        locationLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        locationLabel.textColor = PhasmColors.textPrimary
        locationLabel.lineBreakMode = .byTruncatingMiddle
        locationLabel.translatesAutoresizingMaskIntoConstraints = false
        locationLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        snippetLabel.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        snippetLabel.textColor = PhasmColors.textSecondary
        snippetLabel.lineBreakMode = .byTruncatingTail
        snippetLabel.translatesAutoresizingMaskIntoConstraints = false
        snippetLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        addSubview(locationLabel)
        addSubview(snippetLabel)

        NSLayoutConstraint.activate([
            locationLabel.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            locationLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            locationLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),

            snippetLabel.topAnchor.constraint(equalTo: locationLabel.bottomAnchor, constant: 2),
            snippetLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            snippetLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(match: ProjectSearchMatch) {
        locationLabel.stringValue = "\(match.relativePath):\(match.line)"
        snippetLabel.stringValue = match.lineText.trimmingCharacters(in: .whitespacesAndNewlines)
        refreshTheme()
    }

    func refreshTheme() {
        locationLabel.textColor = PhasmColors.textPrimary
        snippetLabel.textColor = PhasmColors.textSecondary
    }
}
