import AppKit
import PhasmCore

@MainActor
final class CommandPalettePanelController: NSWindowController, NSWindowDelegate, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, PhasmThemeRefreshable {
    var onSelectAction: ((PluginAction) -> Void)?
    var onSelectPluginView: ((PluginView) -> Void)?
    var onSelectTheme: ((PhasmTheme) -> Void)?
    var onOpenSettings: (() -> Void)?
    var onNewWindow: (() -> Void)?
    var onOpenGitConsole: (() -> Void)?
    var onGitBlameLine: (() -> Void)?
    var onGitHistoryForFile: (() -> Void)?
    var onNavigateBack: (() -> Void)?
    var onNavigateForward: (() -> Void)?
    var onOpenCookbook: ((_ pageID: String?, _ anchor: String?) -> Void)?

    private enum PaletteItem {
        case openSettings
        case newWindow
        case navigateBack
        case navigateForward
        case gitConsole
        case gitBlameLine
        case gitHistoryForFile
        case action(PluginAction)
        case pluginView(PluginView)
        case theme(title: String, subtitle: String, theme: PhasmTheme, isActive: Bool)
        case browseCookbook
        case cookbookSection(CookbookSection)

        var title: String {
            switch self {
            case .openSettings: return "Open Settings"
            case .newWindow: return "New Window"
            case .navigateBack: return "Navigate Back"
            case .navigateForward: return "Navigate Forward"
            case .gitConsole: return "Git Console"
            case .gitBlameLine: return "Git Blame Line"
            case .gitHistoryForFile: return "Git History for File"
            case .action(let action): return action.name
            case .pluginView(let view): return view.name
            case .theme(let title, _, _, _): return title
            case .browseCookbook: return "Browse Cookbook"
            case .cookbookSection(let section): return section.title
            }
        }

        var subtitle: String {
            switch self {
            case .openSettings:
                return "Configure theme, editor, hooks, and CLI agents"
            case .newWindow:
                return "Open a new independent Phasm window"
            case .navigateBack:
                return "Jump to previous focused workspace, tab, or terminal"
            case .navigateForward:
                return "Jump to next focused workspace, tab, or terminal"
            case .gitConsole:
                return "Inspect recent Git command output and errors"
            case .gitBlameLine:
                return "Show commit blame for the current editor line"
            case .gitHistoryForFile:
                return "Show commit history for the active file"
            case .action(let action):
                return ([action.command] + action.args).joined(separator: " ")
            case .pluginView(let view):
                return "Plugin View — \(view.pluginID)"
            case .theme(_, let subtitle, _, _):
                return subtitle
            case .browseCookbook:
                return "Open built-in guides and recipes (prefix with ? to search docs)"
            case .cookbookSection(let section):
                if section.snippet.isEmpty {
                    return section.pageTitle
                }
                return "\(section.pageTitle) — \(section.snippet)"
            }
        }

        var badge: String? {
            switch self {
            case .openSettings:
                return "⌘,"
            case .newWindow:
                return "⇧⌘N"
            case .navigateBack:
                return "⌘["
            case .navigateForward:
                return "⌘]"
            case .gitConsole:
                return nil
            case .gitBlameLine:
                return "⌥⌘B"
            case .gitHistoryForFile:
                return nil
            case .action(let action):
                return action.inTerminal ? "Terminal" : nil
            case .pluginView:
                return "Plugin"
            case .theme(_, _, _, let isActive):
                return isActive ? "Active" : "Theme"
            case .browseCookbook, .cookbookSection:
                return "Cookbook"
            }
        }

        func matches(query: String) -> Bool {
            switch self {
            case .openSettings:
                return "open settings preferences config theme editor font hooks agents".contains(query)
            case .newWindow:
                return "new window open independent".contains(query)
            case .navigateBack:
                return "navigate back previous focus history".contains(query)
            case .navigateForward:
                return "navigate forward next focus history".contains(query)
            case .gitConsole:
                return "git console log output errors diagnostics".contains(query)
            case .gitBlameLine:
                return "git blame line commit author history who wrote".contains(query)
            case .gitHistoryForFile:
                return "git history for file log commits".contains(query)
            case .action(let action):
                return action.name.lowercased().contains(query)
                    || action.id.lowercased().contains(query)
                    || action.command.lowercased().contains(query)
            case .pluginView(let view):
                return view.name.lowercased().contains(query)
                    || view.id.lowercased().contains(query)
                    || view.pluginID.lowercased().contains(query)
                    || "plugin view".contains(query)
            case .theme(let title, let subtitle, let theme, _):
                return title.lowercased().contains(query)
                    || subtitle.lowercased().contains(query)
                    || theme.rawValue.lowercased().contains(query)
            case .browseCookbook:
                return "browse open cookbook docs documentation help guide recipes".contains(query)
            case .cookbookSection:
                return false
            }
        }
    }

    private let headerLabel = NSTextField(labelWithString: "Command Palette (Cmd+Shift+P)")
    private let searchField = NSTextField()
    private let emptyLabel = NSTextField(labelWithString: "No matching commands")
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()

    private var allItems: [PaletteItem] = []
    private var displayedItems: [PaletteItem] = []
    private var cookbookIndex: CookbookIndex?

    init() {
        let panel = PhasmKeyablePanel(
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
        relativeTo parentWindow: NSWindow?,
        actions: [PluginAction],
        pluginViews: [PluginView] = [],
        themes: [PhasmColorPalette] = PhasmThemePresets.all,
        activeTheme: PhasmTheme = .system,
        includeGitFileCommands: Bool = false,
        canNavigateBack: Bool = false,
        canNavigateForward: Bool = false,
        cookbookIndex: CookbookIndex? = nil
    ) {
        self.cookbookIndex = cookbookIndex
        var items: [PaletteItem] = [.openSettings, .newWindow]
        if canNavigateBack {
            items.append(.navigateBack)
        }
        if canNavigateForward {
            items.append(.navigateForward)
        }
        items.append(.gitConsole)
        if includeGitFileCommands {
            items.append(.gitBlameLine)
            items.append(.gitHistoryForFile)
        }
        items.append(contentsOf: pluginViews.map { .pluginView($0) })
        items.append(contentsOf: actions.map { .action($0) })

        let builtInModes: [(title: String, subtitle: String, theme: PhasmTheme)] = [
            ("Theme: System", "Follow macOS appearance", .system),
            ("Theme: Dark", "Default dark appearance", .dark),
            ("Theme: Light", "Default light appearance", .light),
            ("Theme: Ghostty (Auto)", "Sync colors from ~/.config/ghostty/config", .ghostty),
        ]
        for mode in builtInModes {
            items.append(.theme(
                title: mode.title,
                subtitle: mode.subtitle,
                theme: mode.theme,
                isActive: activeTheme == mode.theme
            ))
        }

        for palette in themes where palette.id.caseInsensitiveCompare("ghostty") != .orderedSame {
            let theme = PhasmTheme.preset(palette.id)
            let appearanceLabel = palette.appearance == .dark ? "Dark theme" : "Light theme"
            items.append(.theme(
                title: "Theme: \(palette.name)",
                subtitle: "\(appearanceLabel) (\(palette.id))",
                theme: theme,
                isActive: activeTheme == theme
            ))
        }

        self.allItems = items
        searchField.placeholderString = "Type a command, theme, or ? to search Cookbook..."
        searchField.stringValue = ""
        refreshTheme()
        applyFilter()
        positionPanel(relativeTo: parentWindow)

        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(searchField)
    }

    func refreshTheme() {
        headerLabel.textColor = PhasmColors.textSecondary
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
        window?.orderOut(nil)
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
        let id = NSUserInterfaceItemIdentifier("CommandPaletteCell")
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? CommandPaletteCellView)
            ?? CommandPaletteCellView(identifier: id)
        cell.configure(title: item.title, subtitle: item.subtitle, badge: item.badge)
        return cell
    }

    @objc private func tableDoubleClicked() {
        let row = tableView.clickedRow
        guard displayedItems.indices.contains(row) else { return }
        runItem(at: row)
    }

    private func setupUI(in panel: NSPanel) {
        let container = PhasmHudPanelContainerView()
        panel.contentView = container

        headerLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        headerLabel.textColor = PhasmColors.textSecondary
        headerLabel.translatesAutoresizingMaskIntoConstraints = false

        searchField.font = .systemFont(ofSize: 15)
        searchField.textColor = PhasmColors.textPrimary
        searchField.focusRingType = .none
        searchField.isBezeled = false
        searchField.drawsBackground = false
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false

        let separator = PhasmHairlineView(orientation: .horizontal)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("ActionColumn"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        tableView.headerView = nil
        tableView.rowHeight = 38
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

        container.addSubview(headerLabel)
        container.addSubview(searchField)
        container.addSubview(separator)
        container.addSubview(scrollView)
        container.addSubview(emptyLabel)

        NSLayoutConstraint.activate([
            headerLabel.topAnchor.constraint(equalTo: container.topAnchor, constant: PhasmSpacing.sm),
            headerLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            headerLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14),

            searchField.topAnchor.constraint(equalTo: headerLabel.bottomAnchor, constant: 6),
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
        let rawQuery = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)

        if rawQuery.hasPrefix("?") {
            let docQuery = String(rawQuery.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            if let cookbookIndex, !cookbookIndex.isEmpty {
                displayedItems = cookbookIndex.search(docQuery, limit: 20).map { .cookbookSection($0.section) }
            } else {
                displayedItems = []
            }
            emptyLabel.stringValue = "No matching cookbook topics"
            emptyLabel.isHidden = !displayedItems.isEmpty
            tableView.reloadData()
            if !displayedItems.isEmpty {
                tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
                tableView.scrollRowToVisible(0)
            }
            return
        }

        let query = rawQuery.lowercased()
        if query.isEmpty {
            var items = allItems
            items.append(.browseCookbook)
            displayedItems = items
        } else {
            var matches = allItems
                .filter { $0.matches(query: query) }
                .sorted { lhs, rhs in
                    let lPrefix = lhs.title.lowercased().hasPrefix(query)
                    let rPrefix = rhs.title.lowercased().hasPrefix(query)
                    if lPrefix != rPrefix { return lPrefix }
                    return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
                }

            if PaletteItem.browseCookbook.matches(query: query) {
                matches.append(.browseCookbook)
            }

            if let cookbookIndex, !cookbookIndex.isEmpty {
                let docMatches = cookbookIndex.search(rawQuery, limit: 3)
                matches.append(contentsOf: docMatches.map { .cookbookSection($0.section) })
            }

            displayedItems = matches
        }

        emptyLabel.stringValue = allItems.isEmpty
            ? "No commands available"
            : "No matching commands"
        emptyLabel.isHidden = !displayedItems.isEmpty

        tableView.reloadData()
        if !displayedItems.isEmpty {
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            tableView.scrollRowToVisible(0)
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
        guard !displayedItems.isEmpty else { return }
        let row = tableView.selectedRow >= 0 ? tableView.selectedRow : 0
        runItem(at: row)
    }

    private func runItem(at row: Int) {
        guard displayedItems.indices.contains(row) else { return }
        let item = displayedItems[row]
        closePanel()
        switch item {
        case .openSettings:
            onOpenSettings?()
        case .newWindow:
            onNewWindow?()
        case .navigateBack:
            onNavigateBack?()
        case .navigateForward:
            onNavigateForward?()
        case .gitConsole:
            onOpenGitConsole?()
        case .gitBlameLine:
            onGitBlameLine?()
        case .gitHistoryForFile:
            onGitHistoryForFile?()
        case .action(let action):
            onSelectAction?(action)
        case .pluginView(let view):
            onSelectPluginView?(view)
        case .theme(_, _, let theme, _):
            onSelectTheme?(theme)
        case .browseCookbook:
            onOpenCookbook?(nil, nil)
        case .cookbookSection(let section):
            onOpenCookbook?(section.pageID, section.anchor)
        }
    }
}

@MainActor
private final class CommandPaletteCellView: NSTableCellView, PhasmThemeRefreshable {
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let badgeLabel = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        setupUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String, subtitle: String, badge: String?) {
        titleLabel.stringValue = title
        subtitleLabel.stringValue = subtitle
        badgeLabel.stringValue = badge ?? ""
        badgeLabel.isHidden = badge == nil
        refreshTheme()
    }

    func refreshTheme() {
        titleLabel.textColor = PhasmColors.textPrimary
        subtitleLabel.textColor = PhasmColors.textSecondary
        badgeLabel.textColor = PhasmColors.accentBlue
    }

    private func setupUI() {
        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        titleLabel.textColor = PhasmColors.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        subtitleLabel.textColor = PhasmColors.textSecondary
        subtitleLabel.lineBreakMode = .byTruncatingMiddle
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        badgeLabel.font = .systemFont(ofSize: 10, weight: .semibold)
        badgeLabel.textColor = PhasmColors.accentBlue
        badgeLabel.alignment = .right
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.setContentHuggingPriority(.required, for: .horizontal)
        badgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        addSubview(titleLabel)
        addSubview(subtitleLabel)
        addSubview(badgeLabel)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: badgeLabel.leadingAnchor, constant: -8),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 1),
            subtitleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            subtitleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),

            badgeLabel.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            badgeLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
        ])
    }
}
