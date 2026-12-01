import AppKit
import PhasmCore

enum SearchEverywhereTab: Int, CaseIterable, Sendable {
    case all = 0
    case classes = 1
    case files = 2

    var title: String {
        switch self {
        case .all: return "All"
        case .classes: return "Classes"
        case .files: return "Files"
        }
    }

    var placeholder: String {
        switch self {
        case .all: return "Search classes, types, and files..."
        case .classes: return "Search classes, structs, protocols, types..."
        case .files: return "Search project files..."
        }
    }

    func next() -> SearchEverywhereTab {
        let all = Self.allCases
        return all[(rawValue + 1) % all.count]
    }

    func previous() -> SearchEverywhereTab {
        let all = Self.allCases
        return all[(rawValue - 1 + all.count) % all.count]
    }
}

private enum SearchEverywhereItem: Sendable {
    case symbol(ProjectSymbolEntry)
    case file(ProjectFileEntry, isAgentTouched: Bool)
}

@MainActor
final class SearchEverywherePanelController: NSWindowController, NSWindowDelegate, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, PhasmThemeRefreshable {
    var onSelectFile: ((URL) -> Void)?
    var onSelectSymbol: ((ProjectSymbolEntry) -> Void)?
    var onClose: (() -> Void)?

    private let tabsStack = NSStackView()
    private var tabButtons: [SearchEverywhereTab: SearchEverywhereTabButton] = [:]
    private let hintLabel = NSTextField(labelWithString: "Shift+Shift · Tab")
    private let searchField = NSTextField()
    private let emptyLabel = NSTextField(labelWithString: "No matching results")
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()

    private var activeTab: SearchEverywhereTab = .all
    private var rootURL: URL?
    private var isIndexing = false
    private var allFiles: [ProjectFileEntry] = []
    private var allSymbols: [ProjectSymbolEntry] = []
    private var agentTouchedPaths: Set<String> = []
    private var displayedItems: [SearchEverywhereItem] = []
    private var filterTask: Task<Void, Never>?
    private var filterGeneration: UInt64 = 0

    init() {
        let panel = SearchEverywherePanel(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 430),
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
        panel.onSelectTab = { [weak self] tab in
            self?.selectTab(tab)
        }
        setupUI(in: panel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var isVisible: Bool {
        window?.isVisible ?? false
    }

    func show(
        relativeTo parentWindow: NSWindow?,
        rootURL: URL?,
        files: [ProjectFileEntry],
        symbols: [ProjectSymbolEntry],
        agentTouchedPaths: Set<String>,
        isIndexing: Bool = false
    ) {
        self.rootURL = rootURL?.standardizedFileURL
        self.allFiles = files
        self.allSymbols = symbols
        self.agentTouchedPaths = agentTouchedPaths
        self.isIndexing = isIndexing

        searchField.stringValue = ""
        updateTabUI()
        refreshTheme()
        applyFilter()
        positionPanel(relativeTo: parentWindow)

        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(searchField)
    }

    func updateEntries(
        files: [ProjectFileEntry],
        symbols: [ProjectSymbolEntry],
        for rootURL: URL? = nil,
        isIndexing: Bool = false
    ) {
        if let rootURL, let currentRoot = self.rootURL,
           rootURL.standardizedFileURL != currentRoot {
            return
        }
        self.allFiles = files
        self.allSymbols = symbols
        self.isIndexing = isIndexing
        applyFilter()
    }

    func selectTab(_ tab: SearchEverywhereTab) {
        guard activeTab != tab else { return }
        activeTab = tab
        updateTabUI()
        applyFilter()
        window?.makeFirstResponder(searchField)
    }

    func refreshTheme() {
        hintLabel.textColor = PhasmColors.textTertiary
        searchField.textColor = PhasmColors.textPrimary
        emptyLabel.textColor = PhasmColors.textSecondary
        for button in tabButtons.values {
            button.refreshTheme()
        }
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
        case #selector(NSResponder.insertTab(_:)):
            selectTab(activeTab.next())
            return true
        case #selector(NSResponder.insertBacktab(_:)):
            selectTab(activeTab.previous())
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
        switch displayedItems[row] {
        case .symbol(let symbol):
            let id = NSUserInterfaceItemIdentifier("SearchEverywhereSymbolCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? SearchEverywhereSymbolCellView)
                ?? SearchEverywhereSymbolCellView(identifier: id)
            cell.configure(symbol: symbol)
            return cell
        case .file(let entry, let isAgentTouched):
            let id = NSUserInterfaceItemIdentifier("SearchEverywhereFileCell")
            let cell = (tableView.makeView(withIdentifier: id, owner: self) as? SearchEverywhereFileCellView)
                ?? SearchEverywhereFileCellView(identifier: id)
            cell.configure(entry: entry, isAgentTouched: isAgentTouched)
            return cell
        }
    }

    @objc private func tableDoubleClicked() {
        let row = tableView.clickedRow
        guard displayedItems.indices.contains(row) else { return }
        openItem(at: row)
    }

    private func setupUI(in panel: NSPanel) {
        let container = PhasmHudPanelContainerView()
        panel.contentView = container

        tabsStack.orientation = .horizontal
        tabsStack.alignment = .centerY
        tabsStack.spacing = 4
        tabsStack.translatesAutoresizingMaskIntoConstraints = false

        for tab in SearchEverywhereTab.allCases {
            let button = SearchEverywhereTabButton(title: tab.title) { [weak self] in
                self?.selectTab(tab)
            }
            tabButtons[tab] = button
            tabsStack.addArrangedSubview(button)
        }

        hintLabel.font = .systemFont(ofSize: 11, weight: .medium)
        hintLabel.textColor = PhasmColors.textTertiary
        hintLabel.alignment = .right
        hintLabel.translatesAutoresizingMaskIntoConstraints = false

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

        container.addSubview(tabsStack)
        container.addSubview(hintLabel)
        container.addSubview(searchField)
        container.addSubview(separator)
        container.addSubview(scrollView)
        container.addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            tabsStack.topAnchor.constraint(equalTo: container.topAnchor, constant: 10),
            tabsStack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),

            hintLabel.centerYAnchor.constraint(equalTo: tabsStack.centerYAnchor),
            hintLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14),
            hintLabel.leadingAnchor.constraint(greaterThanOrEqualTo: tabsStack.trailingAnchor, constant: 8),

            searchField.topAnchor.constraint(equalTo: tabsStack.bottomAnchor, constant: 8),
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

        updateTabUI()
    }

    private func updateTabUI() {
        for (tab, button) in tabButtons {
            button.isSelectedTab = (tab == activeTab)
        }
        searchField.placeholderString = rootURL == nil
            ? "Open a project folder first..."
            : activeTab.placeholder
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
        let tab = activeTab
        let files = allFiles
        let symbols = allSymbols
        let touchedPaths = agentTouchedPaths
        let indexing = isIndexing

        let emptyMessage: String
        switch tab {
        case .all:
            if files.isEmpty && symbols.isEmpty {
                emptyMessage = indexing ? "Indexing project..." : "No project items indexed"
            } else {
                emptyMessage = "No matching results"
            }
        case .classes:
            if symbols.isEmpty {
                emptyMessage = indexing ? "Indexing classes and types..." : "No classes or types found"
            } else {
                emptyMessage = "No matching classes or types"
            }
        case .files:
            if files.isEmpty {
                emptyMessage = indexing ? "Indexing project files..." : "No project files indexed"
            } else {
                emptyMessage = "No matching files"
            }
        }

        filterTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard !Task.isCancelled else { return }

            let items: [SearchEverywhereItem]
            switch tab {
            case .all:
                items = Self.buildAllTabItems(
                    query: query,
                    files: files,
                    symbols: symbols,
                    agentTouchedPaths: touchedPaths
                )
            case .classes:
                let ranked = ProjectSymbolIndex.filterAndRank(query: query, symbols: symbols, limit: 100)
                items = ranked.map { .symbol($0) }
            case .files:
                let ranked = FuzzyMatcher.filterAndRank(query: query, entries: files, limit: 100)
                items = ranked.map { Self.makeFileItem($0, agentTouchedPaths: touchedPaths) }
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

    nonisolated private static func buildAllTabItems(
        query: String,
        files: [ProjectFileEntry],
        symbols: [ProjectSymbolEntry],
        agentTouchedPaths: Set<String>
    ) -> [SearchEverywhereItem] {
        if query.isEmpty {
            var items: [SearchEverywhereItem] = []
            items.reserveCapacity(100)
            for symbol in symbols.prefix(30) {
                items.append(.symbol(symbol))
            }
            for file in files.prefix(70) {
                items.append(makeFileItem(file, agentTouchedPaths: agentTouchedPaths))
            }
            return items
        }

        var scored: [(item: SearchEverywhereItem, score: Int, isSymbol: Bool, nameLength: Int, sortKey: String)] = []
        scored.reserveCapacity(160)

        for symbol in symbols {
            if let s = ProjectSymbolIndex.score(query: query, symbol: symbol) {
                scored.append((.symbol(symbol), s, true, symbol.name.count, symbol.relativePath))
            }
        }

        guard !Task.isCancelled else { return [] }

        for file in files {
            if let s = FuzzyMatcher.score(query: query, entry: file) {
                scored.append((makeFileItem(file, agentTouchedPaths: agentTouchedPaths), s, false, file.fileName.count, file.relativePath))
            }
        }

        guard !Task.isCancelled else { return [] }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            if lhs.isSymbol != rhs.isSymbol {
                return lhs.isSymbol
            }
            if lhs.nameLength != rhs.nameLength {
                return lhs.nameLength < rhs.nameLength
            }
            return lhs.sortKey.localizedCaseInsensitiveCompare(rhs.sortKey) == .orderedAscending
        }

        return scored.prefix(100).map(\.item)
    }

    nonisolated private static func makeFileItem(
        _ entry: ProjectFileEntry,
        agentTouchedPaths: Set<String>
    ) -> SearchEverywhereItem {
        if agentTouchedPaths.isEmpty {
            return .file(entry, isAgentTouched: false)
        }
        return .file(entry, isAgentTouched: agentTouchedPaths.contains(entry.resolvedPath))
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
        let item = displayedItems[row]
        closePanel()
        switch item {
        case .symbol(let symbol):
            onSelectSymbol?(symbol)
        case .file(let entry, _):
            onSelectFile?(entry.url)
        }
    }
}

@MainActor
private final class SearchEverywherePanel: NSPanel {
    var onSelectTab: ((SearchEverywhereTab) -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, let chars = event.charactersIgnoringModifiers {
            switch chars {
            case "1":
                onSelectTab?(.all)
                return true
            case "2":
                onSelectTab?(.classes)
                return true
            case "3":
                onSelectTab?(.files)
                return true
            default:
                break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
private final class SearchEverywhereTabButton: NSButton, PhasmThemeRefreshable {
    var isSelectedTab = false {
        didSet { updateAppearance() }
    }

    private let onClick: () -> Void
    private var isHovered = false
    private var hoverTrackingArea: NSTrackingArea?

    init(title: String, onClick: @escaping () -> Void) {
        self.onClick = onClick
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        bezelStyle = .regularSquare
        font = .systemFont(ofSize: 11.5, weight: .medium)
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.s
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false
        target = self
        action = #selector(clicked)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 24),
        ])
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(width: base.width + 18, height: 24)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    func refreshTheme() {
        updateAppearance()
    }

    @objc private func clicked() {
        onClick()
    }

    private func updateAppearance() {
        let textColor = isSelectedTab ? PhasmColors.textPrimary : PhasmColors.textSecondary
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: isSelectedTab ? .semibold : .medium),
                .foregroundColor: textColor,
            ]
        )

        if isSelectedTab {
            layer?.backgroundColor = PhasmColors.tabActive.resolvedCGColor(in: self)
            layer?.borderColor = PhasmColors.pillBorder.resolvedCGColor(in: self)
        } else if isHovered {
            layer?.backgroundColor = PhasmColors.tabHover.resolvedCGColor(in: self)
            layer?.borderColor = NSColor.clear.cgColor
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            layer?.borderColor = NSColor.clear.cgColor
        }
    }
}

@MainActor
private final class SearchEverywhereSymbolCellView: NSView, PhasmThemeRefreshable {
    private let badgeView = NSView()
    private let badgeLabel = NSTextField(labelWithString: "")
    private let nameLabel = NSTextField(labelWithString: "")
    private let pathLabel = NSTextField(labelWithString: "")
    private let kindLabel = NSTextField(labelWithString: "")

    private var currentKind: ProjectSymbolKind = .class

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        badgeView.wantsLayer = true
        badgeView.layer?.cornerRadius = PhasmRadius.xs
        badgeView.translatesAutoresizingMaskIntoConstraints = false

        badgeLabel.font = .systemFont(ofSize: 10.5, weight: .bold)
        badgeLabel.alignment = .center
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeView.addSubview(badgeLabel)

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

        kindLabel.font = .systemFont(ofSize: 10.5, weight: .medium)
        kindLabel.textColor = PhasmColors.textTertiary
        kindLabel.alignment = .right
        kindLabel.translatesAutoresizingMaskIntoConstraints = false
        kindLabel.setContentHuggingPriority(.required, for: .horizontal)

        addSubview(badgeView)
        addSubview(nameLabel)
        addSubview(pathLabel)
        addSubview(kindLabel)

        NSLayoutConstraint.activate([
            badgeView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            badgeView.centerYAnchor.constraint(equalTo: centerYAnchor),
            badgeView.widthAnchor.constraint(equalToConstant: 18),
            badgeView.heightAnchor.constraint(equalToConstant: 18),

            badgeLabel.centerXAnchor.constraint(equalTo: badgeView.centerXAnchor),
            badgeLabel.centerYAnchor.constraint(equalTo: badgeView.centerYAnchor),

            nameLabel.leadingAnchor.constraint(equalTo: badgeView.trailingAnchor, constant: PhasmSpacing.s),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            pathLabel.leadingAnchor.constraint(equalTo: nameLabel.trailingAnchor, constant: PhasmSpacing.s),
            pathLabel.trailingAnchor.constraint(lessThanOrEqualTo: kindLabel.leadingAnchor, constant: -PhasmSpacing.s),
            pathLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            kindLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            kindLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(symbol: ProjectSymbolEntry) {
        currentKind = symbol.kind
        badgeLabel.stringValue = Self.badgeLetter(for: symbol.kind)
        nameLabel.stringValue = symbol.name
        pathLabel.stringValue = "\(symbol.relativePath):\(symbol.line)"
        kindLabel.stringValue = symbol.kind.rawValue
        refreshTheme()
    }

    func refreshTheme() {
        let tint = Self.badgeColor(for: currentKind)
        badgeLabel.textColor = tint
        badgeView.layer?.backgroundColor = tint.withAlphaComponent(0.16).resolvedCGColor(in: self)
        nameLabel.textColor = PhasmColors.textPrimary
        pathLabel.textColor = PhasmColors.textSecondary
        kindLabel.textColor = PhasmColors.textTertiary
    }

    private static func badgeLetter(for kind: ProjectSymbolKind) -> String {
        switch kind {
        case .class: return "C"
        case .struct: return "S"
        case .enum: return "E"
        case .protocol: return "P"
        case .actor: return "A"
        case .interface: return "I"
        case .trait: return "T"
        case .type: return "T"
        case .object: return "O"
        case .module: return "M"
        case .record: return "R"
        case .union: return "U"
        }
    }

    private static func badgeColor(for kind: ProjectSymbolKind) -> NSColor {
        switch kind {
        case .class:
            return NSColor(srgbRed: 0.3059, green: 0.5569, blue: 0.9686, alpha: 1) // Blue
        case .struct:
            return NSColor(srgbRed: 0.6549, green: 0.5451, blue: 0.9804, alpha: 1) // Violet
        case .enum:
            return NSColor(srgbRed: 0.9608, green: 0.6196, blue: 0.0431, alpha: 1) // Amber
        case .protocol, .trait:
            return NSColor(srgbRed: 0.1765, green: 0.8314, blue: 0.7490, alpha: 1) // Teal
        case .actor:
            return NSColor(srgbRed: 0.9569, green: 0.4471, blue: 0.7137, alpha: 1) // Pink
        case .interface:
            return NSColor(srgbRed: 0.2902, green: 0.8706, blue: 0.5020, alpha: 1) // Green
        case .type, .record:
            return NSColor(srgbRed: 0.3804, green: 0.7451, blue: 0.9569, alpha: 1) // Sky
        case .object, .union:
            return NSColor(srgbRed: 0.9843, green: 0.5725, blue: 0.2353, alpha: 1) // Orange
        case .module:
            return NSColor(srgbRed: 0.7529, green: 0.5176, blue: 0.9882, alpha: 1) // Purple
        }
    }
}

@MainActor
private final class SearchEverywhereFileCellView: NSView, PhasmThemeRefreshable {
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
