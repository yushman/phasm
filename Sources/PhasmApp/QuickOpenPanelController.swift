import AppKit
import PhasmCore

enum QuickOpenMode: Sendable {
    case projectFiles
    case recentAndAgent
}

private struct QuickOpenItem: Sendable {
    let entry: ProjectFileEntry
    let isAgentTouched: Bool
}

@MainActor
final class QuickOpenPanelController: NSWindowController, NSWindowDelegate, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, PhasmThemeRefreshable {
    var onSelectFile: ((URL) -> Void)?
    var onClose: (() -> Void)?

    private let modeLabel = NSTextField(labelWithString: "")
    private let searchField = NSTextField()
    private let emptyLabel = NSTextField(labelWithString: "No matching files")
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()

    private var mode: QuickOpenMode = .projectFiles
    private var rootURL: URL?
    private var isIndexing = false
    private var allProjectEntries: [ProjectFileEntry] = []
    private var recentEntries: [QuickOpenItem] = []
    private var agentTouchedPaths: Set<String> = []
    private var displayedItems: [QuickOpenItem] = []
    private var filterTask: Task<Void, Never>?
    private var filterGeneration: UInt64 = 0

    init() {
        let panel = QuickOpenPanel(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 390),
            styleMask: [.titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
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
        mode: QuickOpenMode,
        relativeTo parentWindow: NSWindow?,
        rootURL: URL?,
        entries: [ProjectFileEntry],
        recentAndAgentFiles: [(url: URL, isAgentTouched: Bool)],
        agentTouchedPaths: Set<String>,
        isIndexing: Bool = false
    ) {
        self.mode = mode
        self.rootURL = rootURL?.standardizedFileURL
        self.isIndexing = isIndexing
        self.allProjectEntries = entries
        self.agentTouchedPaths = agentTouchedPaths

        let resolvedRootPrefix: String? = self.rootURL.map { root in
            let resolvedRoot = root.resolvingSymlinksInPath().path
            return resolvedRoot.hasSuffix("/") ? resolvedRoot : resolvedRoot + "/"
        }
        self.recentEntries = recentAndAgentFiles.map { item in
            let resolved = item.url.standardizedFileURL.resolvingSymlinksInPath().path
            let relPath = Self.displayRelativePath(
                for: item.url,
                resolvedPath: resolved,
                resolvedRootPrefix: resolvedRootPrefix
            )
            let entry = ProjectFileEntry(url: item.url, relativePath: relPath, resolvedPath: resolved)
            return QuickOpenItem(entry: entry, isAgentTouched: item.isAgentTouched)
        }

        switch mode {
        case .projectFiles:
            modeLabel.stringValue = "Quick Open (Cmd+Shift+O)"
            searchField.placeholderString = rootURL == nil
                ? "Open a project folder first..."
                : "Type file name or path..."
        case .recentAndAgent:
            modeLabel.stringValue = "Recent & Agent Files (Cmd+E)"
            searchField.placeholderString = "Filter recent and agent-touched files..."
        }

        searchField.stringValue = ""
        refreshTheme()
        applyFilter()
        positionPanel(relativeTo: parentWindow)

        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(searchField)
    }

    func updateProjectEntries(
        _ entries: [ProjectFileEntry],
        for rootURL: URL? = nil,
        isIndexing: Bool = false
    ) {
        if let rootURL, let currentRoot = self.rootURL,
           rootURL.standardizedFileURL != currentRoot {
            return
        }
        self.allProjectEntries = entries
        self.isIndexing = isIndexing
        if mode == .projectFiles {
            applyFilter()
        }
    }

    func refreshTheme() {
        modeLabel.textColor = PhasmColors.textSecondary
        searchField.textColor = PhasmColors.textPrimary
        emptyLabel.textColor = PhasmColors.textSecondary
        refreshPhasmThemeHierarchy(in: window?.contentView)
        if !displayedItems.isEmpty {
            let selected = tableView.selectedRowIndexes
            tableView.reloadData()
            if !selected.isEmpty {
                tableView.selectRowIndexes(selected, byExtendingSelection: false)
            }
        }
    }

    func closePanel() {
        filterTask?.cancel()
        filterTask = nil
        filterGeneration &+= 1
        let wasVisible = window?.isVisible ?? false
        window?.orderOut(nil)
        if wasVisible {
            onClose?()
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        closePanel()
    }

    func controlTextDidChange(_ obj: Notification) {
        applyFilter()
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
        displayedItems.count
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        PhasmRoundedSelectionRowView()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard displayedItems.indices.contains(row) else { return nil }
        let item = displayedItems[row]
        let id = NSUserInterfaceItemIdentifier("QuickOpenCell")
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? QuickOpenResultCellView)
            ?? QuickOpenResultCellView(identifier: id)
        cell.configure(entry: item.entry, isAgentTouched: item.isAgentTouched)
        return cell
    }

    @objc private func tableDoubleClicked() {
        let row = tableView.clickedRow
        guard displayedItems.indices.contains(row) else { return }
        openItem(at: row)
    }

    private func setupUI(in panel: NSPanel) {
        let container = PhasmHudPanelContainerView()
        panel.contentView = container

        modeLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        modeLabel.textColor = PhasmColors.textSecondary
        modeLabel.translatesAutoresizingMaskIntoConstraints = false

        searchField.font = .systemFont(ofSize: 15)
        searchField.textColor = PhasmColors.textPrimary
        searchField.focusRingType = .none
        searchField.isBezeled = false
        searchField.drawsBackground = false
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false

        let separator = PhasmHairlineView(orientation: .horizontal)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("ResultColumn"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = 36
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

        container.addSubview(modeLabel)
        container.addSubview(searchField)
        container.addSubview(separator)
        container.addSubview(scrollView)
        container.addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            modeLabel.topAnchor.constraint(equalTo: container.topAnchor, constant: PhasmSpacing.sm),
            modeLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            modeLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14),

            searchField.topAnchor.constraint(equalTo: modeLabel.bottomAnchor, constant: 6),
            searchField.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            searchField.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14),
            searchField.heightAnchor.constraint(equalToConstant: 24),

            separator.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: PhasmSpacing.s),
            separator.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: container.trailingAnchor),

            scrollView.topAnchor.constraint(equalTo: separator.bottomAnchor, constant: PhasmSpacing.xs),
            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -PhasmSpacing.xs),

            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor),
        ])
    }

    private func positionPanel(relativeTo parentWindow: NSWindow?) {
        guard let panel = window else { return }
        PhasmFloatingPanelPositioner.position(panel, relativeTo: parentWindow, topOffset: 90)
    }

    private func applyFilter() {
        filterTask?.cancel()
        filterGeneration &+= 1
        let generation = filterGeneration

        let query = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let currentMode = mode
        let projectEntries = allProjectEntries
        let recent = recentEntries
        let touchedPaths = agentTouchedPaths
        let indexing = isIndexing

        let emptyMessage: String
        switch currentMode {
        case .projectFiles:
            if projectEntries.isEmpty {
                emptyMessage = indexing ? "Indexing project files..." : "No project files indexed"
            } else {
                emptyMessage = "No matching files"
            }
        case .recentAndAgent:
            emptyMessage = recent.isEmpty
                ? "No recent or agent-touched files"
                : "No matching files"
        }

        filterTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard !Task.isCancelled else { return }

            let items: [QuickOpenItem]
            switch currentMode {
            case .projectFiles:
                let ranked = FuzzyMatcher.filterAndRank(query: query, entries: projectEntries, limit: 100)
                guard !Task.isCancelled else { return }
                if touchedPaths.isEmpty {
                    items = ranked.map { QuickOpenItem(entry: $0, isAgentTouched: false) }
                } else {
                    items = ranked.map { entry in
                        QuickOpenItem(entry: entry, isAgentTouched: touchedPaths.contains(entry.resolvedPath))
                    }
                }

            case .recentAndAgent:
                if query.isEmpty {
                    items = recent
                } else {
                    let scored = recent.compactMap { item -> (item: QuickOpenItem, score: Int)? in
                        guard let s = FuzzyMatcher.score(query: query, entry: item.entry) else { return nil }
                        return (item, s)
                    }
                    guard !Task.isCancelled else { return }
                    items = scored
                        .sorted { lhs, rhs in
                            if lhs.score != rhs.score { return lhs.score > rhs.score }
                            return lhs.item.entry.fileName.count < rhs.item.entry.fileName.count
                        }
                        .map(\.item)
                }
            }

            guard !Task.isCancelled else { return }

            await MainActor.run {
                guard let self, self.filterGeneration == generation else { return }
                self.displayedItems = items
                self.emptyLabel.stringValue = emptyMessage
                self.emptyLabel.isHidden = !items.isEmpty
                self.tableView.reloadData()

                if !items.isEmpty {
                    self.tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
                    self.tableView.scrollRowToVisible(0)
                }
            }
        }
    }

    private func moveSelection(delta: Int) {
        guard !displayedItems.isEmpty else { return }
        let current = tableView.selectedRow
        let next: Int
        if current < 0 {
            next = 0
        } else {
            next = max(0, min(displayedItems.count - 1, current + delta))
        }
        tableView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
        tableView.scrollRowToVisible(next)
    }

    private func confirmSelection() {
        let row = tableView.selectedRow
        let targetRow = row >= 0 ? row : 0
        guard displayedItems.indices.contains(targetRow) else { return }
        openItem(at: targetRow)
    }

    private func openItem(at row: Int) {
        let url = displayedItems[row].entry.url
        closePanel()
        onSelectFile?(url)
    }

    private static func displayRelativePath(for url: URL, resolvedPath: String, resolvedRootPrefix: String?) -> String {
        if let resolvedRootPrefix, resolvedPath.hasPrefix(resolvedRootPrefix) {
            return String(resolvedPath.dropFirst(resolvedRootPrefix.count))
        }
        return url.standardizedFileURL.path
    }
}

@MainActor
private final class QuickOpenPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class QuickOpenResultCellView: NSView, PhasmThemeRefreshable {
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let pathLabel = NSTextField(labelWithString: "")
    private let agentDot = NSView()

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = .systemFont(ofSize: 13, weight: .medium)
        nameLabel.textColor = PhasmColors.textPrimary
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.setContentHuggingPriority(.required, for: .horizontal)

        pathLabel.font = .systemFont(ofSize: 11.5)
        pathLabel.textColor = PhasmColors.textSecondary
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.translatesAutoresizingMaskIntoConstraints = false
        pathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        agentDot.wantsLayer = true
        agentDot.layer?.cornerRadius = 3
        agentDot.translatesAutoresizingMaskIntoConstraints = false
        agentDot.toolTip = "Edited by Agent"

        addSubview(iconView)
        addSubview(nameLabel)
        addSubview(pathLabel)
        addSubview(agentDot)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),

            nameLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: PhasmSpacing.s),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            pathLabel.leadingAnchor.constraint(equalTo: nameLabel.trailingAnchor, constant: PhasmSpacing.s),
            pathLabel.trailingAnchor.constraint(lessThanOrEqualTo: agentDot.leadingAnchor, constant: -PhasmSpacing.s),
            pathLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            agentDot.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            agentDot.centerYAnchor.constraint(equalTo: centerYAnchor),
            agentDot.widthAnchor.constraint(equalToConstant: 6),
            agentDot.heightAnchor.constraint(equalToConstant: 6),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(entry: ProjectFileEntry, isAgentTouched: Bool) {
        iconView.image = PhasmIcons.fileIcon(
            for: entry.url,
            isDirectory: false,
            isDark: PhasmIcons.isDark(for: self),
            size: 16
        )
        iconView.contentTintColor = nil
        nameLabel.stringValue = entry.fileName
        pathLabel.stringValue = entry.relativePath == entry.fileName ? "" : entry.relativePath
        agentDot.isHidden = !isAgentTouched
        refreshTheme()
    }

    func refreshTheme() {
        nameLabel.textColor = PhasmColors.textPrimary
        pathLabel.textColor = PhasmColors.textSecondary
        agentDot.layer?.backgroundColor = PhasmColors.accentBlue.resolvedCGColor(in: self)
    }
}
