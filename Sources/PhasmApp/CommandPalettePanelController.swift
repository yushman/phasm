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
        self.allItems = CommandPaletteCatalog.buildItems(
            actions: actions,
            pluginViews: pluginViews,
            themes: themes,
            activeTheme: activeTheme,
            includeGitFileCommands: includeGitFileCommands,
            canNavigateBack: canNavigateBack,
            canNavigateForward: canNavigateForward
        )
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
        let result = CommandPaletteCatalog.filter(
            items: allItems,
            rawQuery: searchField.stringValue,
            cookbookIndex: cookbookIndex
        )
        displayedItems = result.items
        emptyLabel.stringValue = result.emptyMessage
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
