import AppKit
import PhasmCore

enum AgentTimelineEntryKind {
    case user(text: String)
    case agent(kind: AgentResumeKind?, name: String, text: String)
    case tool(calls: [AgentThreadToolCall])
}

struct AgentTimelineEntry {
    let id: String
    let kind: AgentTimelineEntryKind
    let timestamp: Date?

    func matches(query: String) -> Bool {
        switch kind {
        case .user(let text):
            return text.lowercased().contains(query)
        case .agent(_, let name, let text):
            return text.lowercased().contains(query) || name.lowercased().contains(query)
        case .tool(let calls):
            return calls.contains { call in
                call.name.lowercased().contains(query)
                    || (call.detail?.lowercased().contains(query) ?? false)
            }
        }
    }

    static func build(
        from messages: [AgentThreadMessage],
        agentKind: AgentResumeKind?,
        assistantName: String
    ) -> [AgentTimelineEntry] {
        var entries: [AgentTimelineEntry] = []
        entries.reserveCapacity(messages.count)
        for message in messages {
            switch message.role {
            case .user:
                let trimmed = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    entries.append(AgentTimelineEntry(
                        id: "u-\(message.id)",
                        kind: .user(text: trimmed),
                        timestamp: message.timestamp
                    ))
                }
            case .assistant:
                if !message.toolCalls.isEmpty {
                    entries.append(AgentTimelineEntry(
                        id: "t-\(message.id)",
                        kind: .tool(calls: message.toolCalls),
                        timestamp: message.timestamp
                    ))
                }
                let trimmed = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    entries.append(AgentTimelineEntry(
                        id: "a-\(message.id)",
                        kind: .agent(kind: agentKind, name: assistantName, text: trimmed),
                        timestamp: message.timestamp
                    ))
                }
            }
        }
        return entries
    }

    static func build(from history: [PromptHistoryEntry]) -> [AgentTimelineEntry] {
        history.map { entry in
            AgentTimelineEntry(
                id: "h-\(entry.id.uuidString)",
                kind: .user(text: entry.text),
                timestamp: entry.timestamp
            )
        }
    }
}

@MainActor
enum AgentPanelPalette {
    static var agentPurple: NSColor {
        NSColor(name: nil) { appearance in
            let isLight = appearance.bestMatch(from: [.darkAqua, .aqua]) == .aqua
            return isLight
                ? NSColor(srgbRed: 0.486, green: 0.227, blue: 0.929, alpha: 1) // #7C3AED
                : NSColor(srgbRed: 0.655, green: 0.545, blue: 0.980, alpha: 1) // #A78BFA
        }
    }

    static var agentPurpleTint: NSColor {
        agentPurple.withAlphaComponent(0.16)
    }

    static func brandColor(for kind: AgentResumeKind?) -> NSColor {
        guard let kind else {
            return agentPurple
        }
        return PhasmColors.agentBrandColor(for: kind)
    }

    static func brandTint(for kind: AgentResumeKind?) -> NSColor {
        brandColor(for: kind).withAlphaComponent(0.16)
    }

    static var userBlueTint: NSColor {
        PhasmColors.accentBlue.withAlphaComponent(0.16)
    }

    static var railColor: NSColor {
        NSColor(name: nil) { appearance in
            let isLight = appearance.bestMatch(from: [.darkAqua, .aqua]) == .aqua
            return isLight
                ? NSColor.black.withAlphaComponent(0.10)
                : NSColor.white.withAlphaComponent(0.10)
        }
    }

    static var nodeMaskColor: NSColor {
        NSColor(name: nil) { appearance in
            let isLight = appearance.bestMatch(from: [.darkAqua, .aqua]) == .aqua
            return isLight
                ? NSColor(srgbRed: 0.96, green: 0.96, blue: 0.97, alpha: 1)
                : NSColor(srgbRed: 0.11, green: 0.12, blue: 0.14, alpha: 1)
        }
    }
}

@MainActor
final class AgentTimelineJournalView: NSView, PhasmThemeRefreshable {
    static let pageSize = 40

    var onInsertIntoCompose: ((String) -> Void)?

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let dayHeaderFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d"
        return formatter
    }()

    private let allowInsert: Bool
    private let scrollView = NSScrollView()
    private let documentView = PhasmFlippedView()
    private let contentStack = NSStackView()
    private let stateLabel = NSTextField(wrappingLabelWithString: "")

    private var entries: [AgentTimelineEntry] = []
    private var searchQuery = ""
    private var isLoading = false
    private var emptyHint = "No messages yet"
    private var visibleLimit = AgentTimelineJournalView.pageSize
    private var expandedIDs: Set<String> = []
    private var currentSessionKey: String?

    init(allowInsert: Bool) {
        self.allowInsert = allowInsert
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setupViews()
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func refreshTheme() {
        applyAppearance()
    }

    func setLoading(_ loading: Bool, message: String = "Loading journal…") {
        isLoading = loading
        if loading {
            stateLabel.stringValue = message
        }
        rebuildRows(scrollToBottom: false)
    }

    func setEntries(
        _ newEntries: [AgentTimelineEntry],
        sessionKey: String?,
        emptyHint: String,
        scrollToBottom: Bool
    ) {
        if sessionKey != currentSessionKey {
            currentSessionKey = sessionKey
            visibleLimit = Self.pageSize
            expandedIDs.removeAll()
        }
        isLoading = false
        entries = newEntries
        self.emptyHint = emptyHint
        rebuildRows(scrollToBottom: scrollToBottom)
    }

    func setSearchQuery(_ query: String) {
        let normalized = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard searchQuery != normalized else { return }
        searchQuery = normalized
        rebuildRows(scrollToBottom: false)
    }

    func scrollToBottom() {
        documentView.layoutSubtreeIfNeeded()
        let maxY = max(0, documentView.frame.height - scrollView.contentView.bounds.height)
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: maxY))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func setupViews() {
        contentStack.orientation = .vertical
        contentStack.alignment = .leading
        contentStack.spacing = 10
        contentStack.translatesAutoresizingMaskIntoConstraints = false

        documentView.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(contentStack)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.contentView.drawsBackground = false
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(clipViewBoundsDidChange(_:)),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
        scrollView.documentView = documentView

        stateLabel.font = .systemFont(ofSize: 12, weight: .regular)
        stateLabel.alignment = .center
        stateLabel.maximumNumberOfLines = 3
        stateLabel.preferredMaxLayoutWidth = 320
        stateLabel.translatesAutoresizingMaskIntoConstraints = false
        stateLabel.isHidden = true

        addSubview(scrollView)
        addSubview(stateLabel)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),

            contentStack.topAnchor.constraint(equalTo: documentView.topAnchor, constant: 10),
            contentStack.leadingAnchor.constraint(equalTo: documentView.leadingAnchor, constant: 14),
            contentStack.trailingAnchor.constraint(equalTo: documentView.trailingAnchor, constant: -14),
            contentStack.bottomAnchor.constraint(equalTo: documentView.bottomAnchor, constant: -12),

            stateLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            stateLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            stateLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
            stateLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24),
        ])
    }

    private func rebuildRows(scrollToBottom shouldScroll: Bool) {
        for view in contentStack.arrangedSubviews {
            contentStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        if isLoading {
            scrollView.isHidden = true
            stateLabel.isHidden = false
            return
        }

        let matching = searchQuery.isEmpty
            ? entries
            : entries.filter { $0.matches(query: searchQuery) }

        if matching.isEmpty {
            scrollView.isHidden = true
            stateLabel.stringValue = searchQuery.isEmpty ? emptyHint : "No matching entries"
            stateLabel.isHidden = false
            return
        }

        stateLabel.isHidden = true
        scrollView.isHidden = false

        let effectiveLimit = searchQuery.isEmpty ? visibleLimit : matching.count
        let hiddenOlderCount = max(0, matching.count - effectiveLimit)
        let slice = hiddenOlderCount > 0
            ? Array(matching.suffix(effectiveLimit))
            : matching

        if hiddenOlderCount > 0 {
            let olderWrap = NSView()
            olderWrap.translatesAutoresizingMaskIntoConstraints = false
            let olderButton = TimelinePillButton(title: "Show earlier (+\(hiddenOlderCount))")
            olderButton.onTap = { [weak self] in
                guard let self else { return }
                self.visibleLimit += Self.pageSize
                self.rebuildRows(scrollToBottom: false)
            }
            olderWrap.addSubview(olderButton)
            NSLayoutConstraint.activate([
                olderButton.topAnchor.constraint(equalTo: olderWrap.topAnchor),
                olderButton.bottomAnchor.constraint(equalTo: olderWrap.bottomAnchor),
                olderButton.centerXAnchor.constraint(equalTo: olderWrap.centerXAnchor),
            ])
            contentStack.addArrangedSubview(olderWrap)
            olderWrap.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true
        }

        let now = Date()
        let calendar = Calendar.current
        var groups: [(label: String?, items: [AgentTimelineEntry])] = []
        for item in slice {
            let label = item.timestamp.map { Self.formatDateGroup($0, now: now, calendar: calendar) }
            if let lastIndex = groups.indices.last, groups[lastIndex].label == label {
                groups[lastIndex].items.append(item)
            } else {
                groups.append((label: label, items: [item]))
            }
        }

        let initialTextWidth: CGFloat = {
            let contentWidth = scrollView.contentView.bounds.width
            if contentWidth > 120 {
                return max(80, contentWidth - 28 - 22)
            }
            return 340
        }()

        for group in groups {
            if let label = group.label {
                let header = TimelineDateHeaderView(title: label)
                contentStack.addArrangedSubview(header)
                header.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true
            }

            let groupView = TimelineGroupRailView()
            for item in group.items {
                let timeText = item.timestamp.map { Self.timeFormatter.string(from: $0) } ?? ""
                let isExpanded = expandedIDs.contains(item.id)
                let entryView = TimelineEntryRowView(
                    entry: item,
                    timeText: timeText,
                    isExpanded: isExpanded,
                    allowInsert: allowInsert,
                    initialTextWidth: initialTextWidth
                )
                entryView.onToggleExpand = { [weak self] id in
                    guard let self else { return }
                    if self.expandedIDs.contains(id) {
                        self.expandedIDs.remove(id)
                    } else {
                        self.expandedIDs.insert(id)
                    }
                    self.rebuildRows(scrollToBottom: false)
                }
                entryView.onInsert = { [weak self] text in
                    self?.onInsertIntoCompose?(text)
                }
                groupView.addEntryView(entryView)
            }
            contentStack.addArrangedSubview(groupView)
            groupView.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true
        }

        refreshPhasmThemeHierarchy(in: contentStack)

        if shouldScroll {
            DispatchQueue.main.async { [weak self] in
                self?.scrollToBottom()
            }
        }
    }

    private func applyAppearance() {
        stateLabel.textColor = PhasmColors.textSecondary
        for view in contentStack.arrangedSubviews {
            (view as? PhasmThemeRefreshable)?.refreshTheme()
        }
    }

    @objc private func clipViewBoundsDidChange(_ notification: Notification) {
        let clipView = scrollView.contentView
        for view in contentStack.arrangedSubviews {
            (view as? TimelineGroupRailView)?.syncRowHoverWithCursor(in: clipView)
        }
    }

    static func formatDateGroup(_ date: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return "TODAY"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday)
        {
            return "YESTERDAY"
        }
        return dayHeaderFormatter.string(from: date).uppercased()
    }
}

@MainActor
private final class TimelineDateHeaderView: NSView, PhasmThemeRefreshable {
    private let label = NSTextField(labelWithString: "")

    init(title: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        label.stringValue = title
        label.font = .systemFont(ofSize: 10.5, weight: .semibold)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
        ])
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func applyAppearance() {
        label.textColor = PhasmColors.textTertiary
    }
}

@MainActor
private final class TimelineGroupRailView: NSView, PhasmThemeRefreshable {
    private let railView = NSView()
    private let stackView = NSStackView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false

        railView.wantsLayer = true
        railView.translatesAutoresizingMaskIntoConstraints = false

        stackView.orientation = .vertical
        stackView.alignment = .leading
        stackView.spacing = 12
        stackView.translatesAutoresizingMaskIntoConstraints = false

        addSubview(railView)
        addSubview(stackView)

        NSLayoutConstraint.activate([
            railView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 7),
            railView.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            railView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            railView.widthAnchor.constraint(equalToConstant: 1.5),

            stackView.topAnchor.constraint(equalTo: topAnchor),
            stackView.leadingAnchor.constraint(equalTo: leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: trailingAnchor),
            stackView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func addEntryView(_ view: NSView) {
        stackView.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stackView.widthAnchor).isActive = true
    }

    func syncRowHoverWithCursor(in visibleClipView: NSClipView?) {
        for view in stackView.arrangedSubviews {
            (view as? AgentPanelHoverSyncable)?.syncHoverWithCursor(in: visibleClipView)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func applyAppearance() {
        railView.layer?.backgroundColor = AgentPanelPalette.railColor.resolvedCGColor(in: self)
        for view in stackView.arrangedSubviews {
            (view as? PhasmThemeRefreshable)?.refreshTheme()
        }
    }
}

@MainActor
private final class TimelineEntryRowView: NSView, PhasmThemeRefreshable, AgentPanelHoverSyncable {
    var onToggleExpand: ((String) -> Void)?
    var onInsert: ((String) -> Void)?

    private static let userBodyFont = NSFont.systemFont(ofSize: 12.8, weight: .semibold)
    private static let assistantBodyFont = NSFont.systemFont(ofSize: 12.5, weight: .regular)

    private let entry: AgentTimelineEntry
    private let isExpanded: Bool
    private let allowInsert: Bool
    private let initialTextWidth: CGFloat

    private let nodeContainer = NSView()
    private let nodeDot = NSView()
    private let nodeToolBox = NSView()
    private let nodeToolIcon = NSImageView()

    private let headerRow = NSView()
    private let roleBadge = TimelineRoleBadge()
    private let agentHeaderStack = NSStackView()
    private let agentIconBadge = NSView()
    private let agentIconView = NSImageView()
    private let agentNameLabel = NSTextField(labelWithString: "")
    private let timeLabel = NSTextField(labelWithString: "")
    private let actionsStack = NSStackView()
    private let copyButton = PhasmHoverButton(
        symbolName: "doc.on.doc",
        pointSize: 10.5,
        weight: .regular,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Copy"
    )
    private let insertButton = PhasmHoverButton(
        symbolName: "arrow.turn.down.left",
        pointSize: 10.5,
        weight: .regular,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Insert into Compose"
    )

    private let bodyStack = NSStackView()
    private var wrappingLabels: [NSTextField] = []
    private var primaryClampLabel: NSTextField?
    private var measuredProseText: String = ""
    private var measuredFont: NSFont = TimelineEntryRowView.assistantBodyFont
    private var maxCollapsedLines: Int = 0
    private var hiddenCodeLines: Int = 0
    private var lastMeasuredWidth: CGFloat = 0
    private var expandButton: TimelinePillButton?
    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?
    private var copyResetTask: Task<Void, Never>?
    private var copyPayload: String?
    private var insertPayload: String?

    deinit {
        copyResetTask?.cancel()
    }

    init(
        entry: AgentTimelineEntry,
        timeText: String,
        isExpanded: Bool,
        allowInsert: Bool,
        initialTextWidth: CGFloat
    ) {
        self.entry = entry
        self.isExpanded = isExpanded
        self.allowInsert = allowInsert
        self.initialTextWidth = initialTextWidth
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setupViews(timeText: timeText)
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
        syncHoverWithCursor(in: enclosingScrollView?.contentView)
    }

    func syncHoverWithCursor(in visibleClipView: NSClipView?) {
        setHovered(isCursorInsideBounds(in: visibleClipView), animated: false)
    }

    private func setHovered(_ hovered: Bool, animated: Bool) {
        guard isHovered != hovered else { return }
        isHovered = hovered
        guard !actionsStack.isHidden else { return }
        let targetAlpha: CGFloat = hovered ? 1 : 0
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14
                actionsStack.animator().alphaValue = targetAlpha
            }
        } else {
            actionsStack.alphaValue = targetAlpha
        }
    }

    override func mouseEntered(with event: NSEvent) {
        setHovered(true, animated: true)
    }

    override func mouseExited(with event: NSEvent) {
        setHovered(false, animated: true)
    }

    override func layout() {
        super.layout()
        let availableWidth = max(80, bounds.width - 22)
        for label in wrappingLabels where abs(label.preferredMaxLayoutWidth - availableWidth) > 0.5 {
            label.preferredMaxLayoutWidth = availableWidth
        }
        if maxCollapsedLines > 0, abs(availableWidth - lastMeasuredWidth) > 1 {
            updateLineClamp(forWidth: availableWidth)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func setupViews(timeText: String) {
        nodeContainer.translatesAutoresizingMaskIntoConstraints = false
        nodeContainer.wantsLayer = true
        nodeContainer.layer?.cornerRadius = 8

        headerRow.translatesAutoresizingMaskIntoConstraints = false

        timeLabel.stringValue = timeText
        timeLabel.font = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        timeLabel.translatesAutoresizingMaskIntoConstraints = false
        timeLabel.isHidden = timeText.isEmpty

        copyButton.target = self
        copyButton.action = #selector(copyButtonTapped)
        copyButton.setAccessibilityLabel("Copy")

        insertButton.target = self
        insertButton.action = #selector(insertButtonTapped)
        insertButton.setAccessibilityLabel("Insert into Compose")

        actionsStack.orientation = .horizontal
        actionsStack.alignment = .centerY
        actionsStack.spacing = 2
        actionsStack.translatesAutoresizingMaskIntoConstraints = false
        actionsStack.alphaValue = 0
        actionsStack.isHidden = true

        bodyStack.orientation = .vertical
        bodyStack.alignment = .leading
        bodyStack.spacing = 5
        bodyStack.translatesAutoresizingMaskIntoConstraints = false

        let leadingHeaderAnchorView: NSView

        switch entry.kind {
        case .user(let text):
            setupDotNode(color: PhasmColors.textSecondary)
            roleBadge.configure(title: "You", tone: .user)
            headerRow.addSubview(roleBadge)
            leadingHeaderAnchorView = roleBadge

            copyPayload = text
            actionsStack.addArrangedSubview(copyButton)
            if allowInsert {
                insertPayload = text
                actionsStack.addArrangedSubview(insertButton)
            }
            actionsStack.isHidden = false
            buildUserTextContent(text: text)

        case .agent(let kind, let name, let text):
            setupDotNode(color: AgentPanelPalette.brandColor(for: kind))
            setupAgentHeader(kind: kind, name: name)
            headerRow.addSubview(agentHeaderStack)
            leadingHeaderAnchorView = agentHeaderStack

            copyPayload = text
            actionsStack.addArrangedSubview(copyButton)
            actionsStack.isHidden = false
            buildAssistantTextContent(text: text)

        case .tool(let calls):
            setupToolNode()
            roleBadge.configure(title: "Tool", tone: .tool)
            headerRow.addSubview(roleBadge)
            leadingHeaderAnchorView = roleBadge
            buildToolContent(calls: calls)
        }

        headerRow.addSubview(timeLabel)
        headerRow.addSubview(actionsStack)

        addSubview(nodeContainer)
        addSubview(headerRow)
        addSubview(bodyStack)

        NSLayoutConstraint.activate([
            nodeContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            nodeContainer.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            nodeContainer.widthAnchor.constraint(equalToConstant: 16),
            nodeContainer.heightAnchor.constraint(equalToConstant: 16),

            headerRow.topAnchor.constraint(equalTo: topAnchor),
            headerRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 22),
            headerRow.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerRow.heightAnchor.constraint(equalToConstant: 20),

            leadingHeaderAnchorView.leadingAnchor.constraint(equalTo: headerRow.leadingAnchor),
            leadingHeaderAnchorView.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),

            timeLabel.leadingAnchor.constraint(equalTo: leadingHeaderAnchorView.trailingAnchor, constant: 6),
            timeLabel.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),

            actionsStack.trailingAnchor.constraint(equalTo: headerRow.trailingAnchor),
            actionsStack.centerYAnchor.constraint(equalTo: headerRow.centerYAnchor),

            copyButton.widthAnchor.constraint(equalToConstant: 20),
            copyButton.heightAnchor.constraint(equalToConstant: 20),
            insertButton.widthAnchor.constraint(equalToConstant: 20),
            insertButton.heightAnchor.constraint(equalToConstant: 20),

            bodyStack.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 4),
            bodyStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 22),
            bodyStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            bodyStack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    private func setupAgentHeader(kind: AgentResumeKind?, name: String) {
        agentIconBadge.wantsLayer = true
        agentIconBadge.layer?.cornerRadius = 5
        agentIconBadge.translatesAutoresizingMaskIntoConstraints = false

        if let kind, let icon = PhasmIcons.agentIcon(kind, size: 12) {
            agentIconView.image = icon
        } else {
            let symbolConfig = NSImage.SymbolConfiguration(pointSize: 10, weight: .medium)
            let sparkles = NSImage(
                systemSymbolName: "sparkles",
                accessibilityDescription: name
            )?.withSymbolConfiguration(symbolConfig)
            sparkles?.isTemplate = true
            agentIconView.image = sparkles
        }
        agentIconView.imageScaling = .scaleProportionallyDown
        agentIconView.translatesAutoresizingMaskIntoConstraints = false
        agentIconBadge.addSubview(agentIconView)

        agentNameLabel.stringValue = name
        agentNameLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        agentNameLabel.usesSingleLineMode = true
        agentNameLabel.translatesAutoresizingMaskIntoConstraints = false

        agentHeaderStack.orientation = .horizontal
        agentHeaderStack.alignment = .centerY
        agentHeaderStack.spacing = 6
        agentHeaderStack.translatesAutoresizingMaskIntoConstraints = false
        agentHeaderStack.addArrangedSubview(agentIconBadge)
        agentHeaderStack.addArrangedSubview(agentNameLabel)

        NSLayoutConstraint.activate([
            agentIconBadge.widthAnchor.constraint(equalToConstant: 18),
            agentIconBadge.heightAnchor.constraint(equalToConstant: 18),

            agentIconView.centerXAnchor.constraint(equalTo: agentIconBadge.centerXAnchor),
            agentIconView.centerYAnchor.constraint(equalTo: agentIconBadge.centerYAnchor),
            agentIconView.widthAnchor.constraint(equalToConstant: 12),
            agentIconView.heightAnchor.constraint(equalToConstant: 12),
        ])
    }

    private func setupDotNode(color: NSColor) {
        nodeDot.wantsLayer = true
        nodeDot.layer?.cornerRadius = 3.5
        nodeDot.layer?.backgroundColor = color.cgColor
        nodeDot.translatesAutoresizingMaskIntoConstraints = false
        nodeContainer.addSubview(nodeDot)
        NSLayoutConstraint.activate([
            nodeDot.centerXAnchor.constraint(equalTo: nodeContainer.centerXAnchor),
            nodeDot.centerYAnchor.constraint(equalTo: nodeContainer.centerYAnchor),
            nodeDot.widthAnchor.constraint(equalToConstant: 7),
            nodeDot.heightAnchor.constraint(equalToConstant: 7),
        ])
    }

    private func setupToolNode() {
        nodeToolBox.wantsLayer = true
        nodeToolBox.layer?.cornerRadius = 4
        nodeToolBox.layer?.borderWidth = 1
        nodeToolBox.translatesAutoresizingMaskIntoConstraints = false

        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 8.5, weight: .medium)
        let img = NSImage(systemSymbolName: "wrench", accessibilityDescription: "Tool")?
            .withSymbolConfiguration(symbolConfig)
        img?.isTemplate = true
        nodeToolIcon.image = img
        nodeToolIcon.translatesAutoresizingMaskIntoConstraints = false

        nodeToolBox.addSubview(nodeToolIcon)
        nodeContainer.addSubview(nodeToolBox)

        NSLayoutConstraint.activate([
            nodeToolBox.topAnchor.constraint(equalTo: nodeContainer.topAnchor),
            nodeToolBox.leadingAnchor.constraint(equalTo: nodeContainer.leadingAnchor),
            nodeToolBox.trailingAnchor.constraint(equalTo: nodeContainer.trailingAnchor),
            nodeToolBox.bottomAnchor.constraint(equalTo: nodeContainer.bottomAnchor),

            nodeToolIcon.centerXAnchor.constraint(equalTo: nodeToolBox.centerXAnchor),
            nodeToolIcon.centerYAnchor.constraint(equalTo: nodeToolBox.centerYAnchor),
        ])
    }

    private func buildUserTextContent(text: String) {
        measuredProseText = text
        measuredFont = Self.userBodyFont
        maxCollapsedLines = 2
        hiddenCodeLines = 0

        let label = makeTextLabel(text, font: Self.userBodyFont, maxLines: isExpanded ? 0 : 2)
        primaryClampLabel = label
        bodyStack.addArrangedSubview(label)
        label.widthAnchor.constraint(equalTo: bodyStack.widthAnchor).isActive = true

        addExpandPill()
        updateLineClamp(forWidth: initialTextWidth)
    }

    private func buildAssistantTextContent(text: String) {
        let segments = AgentThreadMarkdownSplitter.split(text)
        var proseChunks: [String] = []
        var codeBlocks: [(language: String?, code: String)] = []
        for segment in segments {
            switch segment {
            case .text(let chunk):
                proseChunks.append(chunk)
            case .codeBlock(let language, let code):
                codeBlocks.append((language: language, code: code))
            }
        }

        let proseText = proseChunks.joined(separator: "\n\n")
        measuredProseText = proseText
        measuredFont = Self.assistantBodyFont
        maxCollapsedLines = 3
        hiddenCodeLines = codeBlocks.reduce(0) { partial, block in
            partial + max(1, Self.codeLineCount(block.code))
        }

        if isExpanded {
            for segment in segments {
                switch segment {
                case .text(let chunk):
                    let label = makeTextLabel(chunk, font: Self.assistantBodyFont, maxLines: 0)
                    bodyStack.addArrangedSubview(label)
                    label.widthAnchor.constraint(equalTo: bodyStack.widthAnchor).isActive = true
                case .codeBlock(let language, let code):
                    let blockView = AgentThreadCodeBlockView(language: language, code: code)
                    bodyStack.addArrangedSubview(blockView)
                    blockView.widthAnchor.constraint(equalTo: bodyStack.widthAnchor).isActive = true
                }
            }
        } else {
            if !proseText.isEmpty {
                let label = makeTextLabel(proseText, font: Self.assistantBodyFont, maxLines: 3)
                primaryClampLabel = label
                bodyStack.addArrangedSubview(label)
                label.widthAnchor.constraint(equalTo: bodyStack.widthAnchor).isActive = true
            }
            for block in codeBlocks {
                let lineCount = Self.codeLineCount(block.code)
                let pill = TimelineCodeBlockPillView(language: block.language, lineCount: lineCount)
                let entryID = entry.id
                pill.onTap = { [weak self] in
                    self?.onToggleExpand?(entryID)
                }
                bodyStack.addArrangedSubview(pill)
            }
        }

        addExpandPill()
        updateLineClamp(forWidth: initialTextWidth)
    }

    private func addExpandPill() {
        let pill = TimelinePillButton(title: "")
        let entryID = entry.id
        pill.onTap = { [weak self] in
            self?.onToggleExpand?(entryID)
        }
        pill.isHidden = true
        expandButton = pill
        bodyStack.addArrangedSubview(pill)
    }

    private func updateLineClamp(forWidth width: CGFloat) {
        lastMeasuredWidth = width
        let proseLines = Self.measureWrappedLineCount(
            text: measuredProseText,
            font: measuredFont,
            width: width
        )
        let hiddenProseLines = max(0, proseLines - maxCollapsedLines)
        let totalHidden = hiddenProseLines + hiddenCodeLines

        if !isExpanded, let label = primaryClampLabel {
            let shouldClamp = hiddenProseLines > 0
            label.maximumNumberOfLines = shouldClamp ? maxCollapsedLines : 0
            label.lineBreakMode = shouldClamp ? .byTruncatingTail : .byWordWrapping
        }

        if let expandButton {
            if totalHidden > 0 {
                expandButton.setTitle(isExpanded ? "Show less" : "+ \(totalHidden) more")
                expandButton.isHidden = false
            } else {
                expandButton.isHidden = true
            }
        }
    }

    private static func measureWrappedLineCount(
        text: String,
        font: NSFont,
        width: CGFloat
    ) -> Int {
        guard !text.isEmpty, width > 1 else { return 0 }
        let storage = NSTextStorage(string: text, attributes: [.font: font])
        let layoutManager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.maximumNumberOfLines = 0
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        layoutManager.ensureLayout(for: container)

        var lineCount = 0
        var glyphIndex = 0
        let glyphCount = layoutManager.numberOfGlyphs
        while glyphIndex < glyphCount {
            var lineRange = NSRange()
            layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: &lineRange)
            lineCount += 1
            glyphIndex = NSMaxRange(lineRange)
        }
        return max(lineCount, 1)
    }

    private static func codeLineCount(_ code: String) -> Int {
        guard !code.isEmpty else { return 0 }
        return code.split(separator: "\n", omittingEmptySubsequences: false).count
    }

    private func buildToolContent(calls: [AgentThreadToolCall]) {
        let visibleCalls = isExpanded ? calls : Array(calls.prefix(2))
        let hiddenCount = max(0, calls.count - 2)

        for call in visibleCalls {
            let row = NSTextField(labelWithString: "")
            row.lineBreakMode = .byTruncatingTail
            row.usesSingleLineMode = true
            row.translatesAutoresizingMaskIntoConstraints = false
            row.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

            let attr = NSMutableAttributedString(
                string: call.name,
                attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .medium),
                    .foregroundColor: PhasmColors.textPrimary,
                ]
            )
            if let detail = call.detail, !detail.isEmpty {
                attr.append(NSAttributedString(
                    string: "  \(detail)",
                    attributes: [
                        .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
                        .foregroundColor: PhasmColors.textSecondary,
                    ]
                ))
            }
            row.attributedStringValue = attr
            bodyStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: bodyStack.widthAnchor).isActive = true
        }

        if hiddenCount > 0 {
            let pill = TimelinePillButton(title: isExpanded ? "Show less" : "+ \(hiddenCount) more")
            let entryID = entry.id
            pill.onTap = { [weak self] in
                self?.onToggleExpand?(entryID)
            }
            expandButton = pill
            bodyStack.addArrangedSubview(pill)
        }
    }

    private func makeTextLabel(_ text: String, font: NSFont, maxLines: Int) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = font
        label.isEditable = false
        label.isSelectable = true
        label.drawsBackground = false
        label.isBezeled = false
        label.maximumNumberOfLines = maxLines
        label.lineBreakMode = maxLines > 0 ? .byTruncatingTail : .byWordWrapping
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        wrappingLabels.append(label)
        return label
    }

    @objc private func copyButtonTapped() {
        guard let text = copyPayload else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)

        copyResetTask?.cancel()
        copyButton.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "Copied")
        copyButton.normalTintColor = PhasmColors.runningGreen
        copyButton.activeTintColor = PhasmColors.runningGreen
        copyResetTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled, let self else { return }
            self.copyButton.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "Copy")
            self.copyButton.normalTintColor = nil
            self.copyButton.activeTintColor = nil
        }
    }

    @objc private func insertButtonTapped() {
        guard let text = insertPayload else { return }
        onInsert?(text)
    }

    private func applyAppearance() {
        nodeContainer.layer?.backgroundColor = AgentPanelPalette.nodeMaskColor.resolvedCGColor(in: self)
        switch entry.kind {
        case .user:
            nodeDot.layer?.backgroundColor = PhasmColors.accentBlue.resolvedCGColor(in: self)
            roleBadge.refreshTheme()
        case .agent(let kind, _, _):
            let brandColor = AgentPanelPalette.brandColor(for: kind)
            nodeDot.layer?.backgroundColor = brandColor.resolvedCGColor(in: self)
            agentIconBadge.layer?.backgroundColor = AgentPanelPalette.brandTint(for: kind).resolvedCGColor(in: self)
            agentIconView.contentTintColor = brandColor
            agentNameLabel.textColor = PhasmColors.textPrimary
        case .tool:
            nodeToolBox.layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedCGColor(in: self)
            nodeToolBox.layer?.borderColor = PhasmColors.pillBorder.resolvedCGColor(in: self)
            nodeToolIcon.contentTintColor = PhasmColors.textSecondary
            roleBadge.refreshTheme()
        }
        timeLabel.textColor = PhasmColors.textTertiary
        copyButton.applyAppearance()
        insertButton.applyAppearance()
        expandButton?.refreshTheme()
        for label in wrappingLabels {
            label.textColor = PhasmColors.textPrimary
        }
        for view in bodyStack.arrangedSubviews {
            (view as? PhasmThemeRefreshable)?.refreshTheme()
        }
    }
}

@MainActor
private final class TimelineRoleBadge: NSView, PhasmThemeRefreshable {
    enum Tone {
        case user
        case agent
        case tool
    }

    private let label = NSTextField(labelWithString: "")
    private var tone: Tone = .user

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 4

        label.font = .systemFont(ofSize: 10.5, weight: .semibold)
        label.usesSingleLineMode = true
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 1.5),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1.5),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String, tone: Tone) {
        self.tone = tone
        label.stringValue = title
        applyAppearance()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func applyAppearance() {
        switch tone {
        case .user:
            layer?.backgroundColor = PhasmColors.pillFill.resolvedCGColor(in: self)
            label.textColor = PhasmColors.textPrimary
        case .agent:
            layer?.backgroundColor = AgentPanelPalette.agentPurpleTint.resolvedCGColor(in: self)
            label.textColor = AgentPanelPalette.agentPurple
        case .tool:
            layer?.backgroundColor = PhasmColors.pillFill.resolvedCGColor(in: self)
            label.textColor = PhasmColors.textSecondary
        }
    }
}

@MainActor
final class TimelinePillButton: NSView, PhasmThemeRefreshable {
    var onTap: (() -> Void)?

    private let label = NSTextField(labelWithString: "")
    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?

    init(title: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.borderWidth = 1

        label.stringValue = title
        label.font = .systemFont(ofSize: 10.5, weight: .medium)
        label.usesSingleLineMode = true
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
        ])
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool { false }

    func setTitle(_ title: String) {
        label.stringValue = title
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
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

    override func mouseUp(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        if bounds.contains(loc) {
            onTap?()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func applyAppearance() {
        let bg = isHovered ? PhasmColors.selectedRow : PhasmColors.pillFill
        layer?.backgroundColor = bg.resolvedCGColor(in: self)
        layer?.borderColor = PhasmColors.pillBorder.resolvedCGColor(in: self)
        label.textColor = isHovered ? PhasmColors.textPrimary : PhasmColors.textSecondary
    }
}

@MainActor
private final class TimelineCodeBlockPillView: NSView, PhasmThemeRefreshable {
    var onTap: (() -> Void)?

    private let label = NSTextField(labelWithString: "")
    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?

    init(language: String?, lineCount: Int) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.borderWidth = 1

        let trimmedLang = language?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let linesText = lineCount == 1 ? "1 line" : "\(lineCount) lines"
        if trimmedLang.isEmpty {
            label.stringValue = "</> \(linesText)"
        } else {
            label.stringValue = "</> \(trimmedLang) · \(linesText)"
        }
        label.font = .monospacedSystemFont(ofSize: 10.5, weight: .medium)
        label.usesSingleLineMode = true
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
        ])
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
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

    override func mouseUp(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        if bounds.contains(loc) {
            onTap?()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func applyAppearance() {
        let bg = isHovered ? PhasmColors.selectedRow : PhasmColors.elevatedSurface
        layer?.backgroundColor = bg.resolvedCGColor(in: self)
        layer?.borderColor = PhasmColors.pillBorder.resolvedCGColor(in: self)
        label.textColor = isHovered ? PhasmColors.textPrimary : PhasmColors.textSecondary
    }
}

@MainActor
final class AgentThreadCodeBlockView: NSView, PhasmThemeRefreshable {
    private static let maxCollapsedLines = 8

    private let code: String
    private let allLines: [Substring]
    private let hiddenLineCount: Int
    private var isCodeExpanded = false

    private let headerBar = NSView()
    private let languageLabel = NSTextField(labelWithString: "")
    private let copyButton = PhasmHoverButton(
        symbolName: "doc.on.doc",
        pointSize: 10.5,
        weight: .regular,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Copy"
    )
    private let divider = PhasmHairlineView(orientation: .horizontal)
    private let codeLabel = NSTextField(wrappingLabelWithString: "")
    private let footerDivider = PhasmHairlineView(orientation: .horizontal)
    private let toggleExpandButton: TimelinePillButton?
    private var copyFeedbackTask: Task<Void, Never>?

    deinit {
        copyFeedbackTask?.cancel()
    }

    init(language: String?, code: String) {
        self.code = code
        self.allLines = code.split(separator: "\n", omittingEmptySubsequences: false)
        self.hiddenLineCount = max(0, allLines.count - Self.maxCollapsedLines)
        if hiddenLineCount > 0 {
            let suffix = hiddenLineCount == 1 ? "line" : "lines"
            self.toggleExpandButton = TimelinePillButton(title: "+ \(hiddenLineCount) more \(suffix)")
        } else {
            self.toggleExpandButton = nil
        }

        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.s
        layer?.borderWidth = 1
        layer?.masksToBounds = true

        headerBar.translatesAutoresizingMaskIntoConstraints = false

        let trimmedLang = language?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        languageLabel.stringValue = trimmedLang.isEmpty ? "code" : trimmedLang
        languageLabel.font = .monospacedSystemFont(ofSize: 10.5, weight: .medium)
        languageLabel.usesSingleLineMode = true
        languageLabel.lineBreakMode = .byTruncatingTail
        languageLabel.translatesAutoresizingMaskIntoConstraints = false
        languageLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        languageLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        copyButton.target = self
        copyButton.action = #selector(copyCodeTapped)
        copyButton.setAccessibilityLabel("Copy code")

        headerBar.addSubview(languageLabel)
        headerBar.addSubview(copyButton)

        codeLabel.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        codeLabel.isEditable = false
        codeLabel.isSelectable = true
        codeLabel.drawsBackground = false
        codeLabel.isBezeled = false
        codeLabel.lineBreakMode = .byCharWrapping
        codeLabel.translatesAutoresizingMaskIntoConstraints = false
        codeLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        addSubview(headerBar)
        addSubview(divider)
        addSubview(codeLabel)

        var constraints: [NSLayoutConstraint] = [
            headerBar.topAnchor.constraint(equalTo: topAnchor),
            headerBar.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerBar.heightAnchor.constraint(equalToConstant: 24),

            languageLabel.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 8),
            languageLabel.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            languageLabel.trailingAnchor.constraint(lessThanOrEqualTo: copyButton.leadingAnchor, constant: -6),

            copyButton.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -4),
            copyButton.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            copyButton.widthAnchor.constraint(equalToConstant: 20),
            copyButton.heightAnchor.constraint(equalToConstant: 20),

            divider.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            divider.leadingAnchor.constraint(equalTo: leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: trailingAnchor),

            codeLabel.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 6),
            codeLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            codeLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
        ]

        if let toggleExpandButton {
            toggleExpandButton.onTap = { [weak self] in
                self?.toggleCodeExpansion()
            }
            addSubview(footerDivider)
            addSubview(toggleExpandButton)
            constraints.append(contentsOf: [
                footerDivider.topAnchor.constraint(equalTo: codeLabel.bottomAnchor, constant: 6),
                footerDivider.leadingAnchor.constraint(equalTo: leadingAnchor),
                footerDivider.trailingAnchor.constraint(equalTo: trailingAnchor),

                toggleExpandButton.topAnchor.constraint(equalTo: footerDivider.bottomAnchor, constant: 5),
                toggleExpandButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
                toggleExpandButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),
            ])
        } else {
            constraints.append(
                codeLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6)
            )
        }

        NSLayoutConstraint.activate(constraints)
        syncRenderedCode()
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func layout() {
        super.layout()
        let availableWidth = max(60, bounds.width - 16)
        if abs(codeLabel.preferredMaxLayoutWidth - availableWidth) > 0.5 {
            codeLabel.preferredMaxLayoutWidth = availableWidth
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func toggleCodeExpansion() {
        isCodeExpanded.toggle()
        syncRenderedCode()
        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    private func syncRenderedCode() {
        if !isCodeExpanded && hiddenLineCount > 0 {
            codeLabel.stringValue = allLines.prefix(Self.maxCollapsedLines).joined(separator: "\n")
            let suffix = hiddenLineCount == 1 ? "line" : "lines"
            toggleExpandButton?.setTitle("+ \(hiddenLineCount) more \(suffix)")
        } else {
            codeLabel.stringValue = code
            toggleExpandButton?.setTitle("Show less")
        }
    }

    @objc private func copyCodeTapped() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(code, forType: .string)

        copyFeedbackTask?.cancel()
        copyButton.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "Copied")
        copyButton.normalTintColor = PhasmColors.runningGreen
        copyButton.activeTintColor = PhasmColors.runningGreen
        copyFeedbackTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled, let self else { return }
            self.copyButton.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "Copy")
            self.copyButton.normalTintColor = nil
            self.copyButton.activeTintColor = nil
        }
    }

    private func applyAppearance() {
        layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedCGColor(in: self)
        layer?.borderColor = PhasmColors.pillBorder.resolvedCGColor(in: self)
        languageLabel.textColor = PhasmColors.textTertiary
        copyButton.applyAppearance()
        divider.setColor(PhasmColors.hairline)
        footerDivider.setColor(PhasmColors.hairline)
        toggleExpandButton?.refreshTheme()
        codeLabel.textColor = PhasmColors.textPrimary
    }
}
