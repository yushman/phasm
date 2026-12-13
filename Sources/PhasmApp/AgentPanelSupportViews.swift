import AppKit
import PhasmCore

@MainActor
protocol AgentPanelHoverSyncable: AnyObject {
    func syncHoverWithCursor(in visibleClipView: NSClipView?)
}

extension NSView {
    @MainActor
    func isCursorInsideBounds(in visibleClipView: NSClipView?) -> Bool {
        guard let window, window.isVisible else { return false }
        let locInWindow = window.mouseLocationOutsideOfEventStream
        let insideClip = visibleClipView.map { $0.bounds.contains($0.convert(locInWindow, from: nil)) } ?? true
        return insideClip && bounds.contains(convert(locInWindow, from: nil))
    }
}

@MainActor
final class AgentPanelTabBar: NSView, PhasmThemeRefreshable {
    var onSelectTab: ((AgentPanelTab) -> Void)?

    private let stackView = NSStackView()
    private let composeButton = AgentTabBarItemButton(title: "Compose")
    private let sessionsButton = AgentTabBarItemButton(title: "Sessions")
    private var selectedTab: AgentPanelTab = .compose

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        stackView.orientation = .horizontal
        stackView.distribution = .fillEqually
        stackView.alignment = .centerY
        stackView.spacing = 4
        stackView.translatesAutoresizingMaskIntoConstraints = false

        composeButton.isSelectedTab = true
        composeButton.onTap = { [weak self] in
            self?.select(.compose, notify: true)
        }
        sessionsButton.isSelectedTab = false
        sessionsButton.onTap = { [weak self] in
            self?.select(.sessions, notify: true)
        }

        stackView.addArrangedSubview(composeButton)
        stackView.addArrangedSubview(sessionsButton)
        addSubview(stackView)

        NSLayoutConstraint.activate([
            stackView.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            stackView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            stackView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stackView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
        ])

        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool { false }

    func select(_ tab: AgentPanelTab, notify: Bool) {
        let changed = selectedTab != tab
        selectedTab = tab
        composeButton.isSelectedTab = (tab == .compose)
        sessionsButton.isSelectedTab = (tab == .sessions)
        if notify && changed {
            onSelectTab?(tab)
        }
    }

    func setSessionsCount(_ count: Int?) {
        sessionsButton.setBadgeCount(count)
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
        let isLight = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .aqua
        let tint = isLight
            ? NSColor.black.withAlphaComponent(0.03)
            : NSColor.black.withAlphaComponent(0.14)
        layer?.backgroundColor = tint.resolvedCGColor(in: self)
        composeButton.refreshTheme()
        sessionsButton.refreshTheme()
    }
}

@MainActor
private final class AgentTabBarItemButton: NSView, PhasmThemeRefreshable {
    var onTap: (() -> Void)?
    var isSelectedTab: Bool = false {
        didSet {
            guard oldValue != isSelectedTab else { return }
            applyAppearance()
        }
    }

    private let stackView = NSStackView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let countPill = NSView()
    private let countLabel = NSTextField(labelWithString: "")
    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?

    init(title: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.m

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 12, weight: .medium)
        titleLabel.usesSingleLineMode = true
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        countPill.wantsLayer = true
        countPill.layer?.cornerRadius = 7
        countPill.translatesAutoresizingMaskIntoConstraints = false
        countPill.isHidden = true

        countLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        countLabel.usesSingleLineMode = true
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        countPill.addSubview(countLabel)

        stackView.orientation = .horizontal
        stackView.alignment = .centerY
        stackView.spacing = 6
        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.addArrangedSubview(titleLabel)
        stackView.addArrangedSubview(countPill)
        addSubview(stackView)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 26),

            countLabel.topAnchor.constraint(equalTo: countPill.topAnchor, constant: 1),
            countLabel.bottomAnchor.constraint(equalTo: countPill.bottomAnchor, constant: -1),
            countLabel.leadingAnchor.constraint(equalTo: countPill.leadingAnchor, constant: 5),
            countLabel.trailingAnchor.constraint(equalTo: countPill.trailingAnchor, constant: -5),

            stackView.centerXAnchor.constraint(equalTo: centerXAnchor),
            stackView.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool { false }

    func setBadgeCount(_ count: Int?) {
        if let count, count > 0 {
            countLabel.stringValue = "\(count)"
            countPill.isHidden = false
        } else {
            countPill.isHidden = true
        }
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
        syncHoverWithCursor(in: enclosingScrollView?.contentView)
    }

    func syncHoverWithCursor(in visibleClipView: NSClipView?) {
        setHovered(isCursorInsideBounds(in: visibleClipView))
    }

    private func setHovered(_ hovered: Bool) {
        guard isHovered != hovered else { return }
        isHovered = hovered
        applyAppearance()
    }

    override func mouseEntered(with event: NSEvent) {
        setHovered(true)
    }

    override func mouseExited(with event: NSEvent) {
        setHovered(false)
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
        let bg: NSColor
        if isSelectedTab {
            bg = PhasmColors.selectedRow
        } else if isHovered {
            bg = PhasmColors.tabHover
        } else {
            bg = .clear
        }
        layer?.backgroundColor = bg.resolvedCGColor(in: self)
        titleLabel.textColor = (isSelectedTab || isHovered) ? PhasmColors.textPrimary : PhasmColors.textSecondary
        titleLabel.font = .systemFont(ofSize: 12, weight: isSelectedTab ? .semibold : .medium)
        countPill.layer?.backgroundColor = PhasmColors.pillFill.resolvedCGColor(in: self)
        countLabel.textColor = PhasmColors.textTertiary
    }
}

@MainActor
final class ComposeChipButton: NSView, PhasmThemeRefreshable {
    var onTap: (() -> Void)?
    var isActive: Bool = false {
        didSet {
            guard oldValue != isActive else { return }
            applyAppearance()
        }
    }

    private let stackView = NSStackView()
    private let iconView: NSImageView?
    private let titleLabel: NSTextField?
    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?

    init(title: String?, symbolName: String? = nil, toolTip: String? = nil) {
        if let symbolName {
            let iv = NSImageView()
            let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
            let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: toolTip ?? title)?
                .withSymbolConfiguration(config)
            img?.isTemplate = true
            iv.image = img
            iv.translatesAutoresizingMaskIntoConstraints = false
            self.iconView = iv
        } else {
            self.iconView = nil
        }

        if let title, !title.isEmpty {
            let lbl = NSTextField(labelWithString: title)
            lbl.font = .systemFont(ofSize: 11, weight: .medium)
            lbl.usesSingleLineMode = true
            lbl.translatesAutoresizingMaskIntoConstraints = false
            self.titleLabel = lbl
        } else {
            self.titleLabel = nil
        }

        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.s
        layer?.borderWidth = 1
        self.toolTip = toolTip

        stackView.orientation = .horizontal
        stackView.alignment = .centerY
        stackView.spacing = 4
        stackView.translatesAutoresizingMaskIntoConstraints = false
        if let iconView {
            stackView.addArrangedSubview(iconView)
        }
        if let titleLabel {
            stackView.addArrangedSubview(titleLabel)
        }
        addSubview(stackView)

        let horizontalPad: CGFloat = titleLabel != nil ? 7 : 6
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 24),
            stackView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: horizontalPad),
            stackView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -horizontalPad),
            stackView.centerYAnchor.constraint(equalTo: centerYAnchor),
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
        syncHoverWithCursor(in: enclosingScrollView?.contentView)
    }

    func syncHoverWithCursor(in visibleClipView: NSClipView?) {
        setHovered(isCursorInsideBounds(in: visibleClipView))
    }

    private func setHovered(_ hovered: Bool) {
        guard isHovered != hovered else { return }
        isHovered = hovered
        applyAppearance()
    }

    override func mouseEntered(with event: NSEvent) {
        setHovered(true)
    }

    override func mouseExited(with event: NSEvent) {
        setHovered(false)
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
        let bg: NSColor
        let border: NSColor
        let fg: NSColor
        if isActive {
            bg = PhasmColors.accentBlue.withAlphaComponent(0.16)
            border = PhasmColors.accentBlue.withAlphaComponent(0.38)
            fg = PhasmColors.accentBlue
        } else if isHovered {
            bg = PhasmColors.selectedRow
            border = PhasmColors.pillBorder
            fg = PhasmColors.textPrimary
        } else {
            bg = PhasmColors.pillFill
            border = PhasmColors.pillBorder
            fg = PhasmColors.textSecondary
        }
        layer?.backgroundColor = bg.resolvedCGColor(in: self)
        layer?.borderColor = border.resolvedCGColor(in: self)
        titleLabel?.textColor = fg
        iconView?.contentTintColor = fg
    }
}

@MainActor
final class AgentPanelSearchBar: NSView, PhasmThemeRefreshable, NSTextFieldDelegate {
    var onTextChanged: ((String) -> Void)?

    var stringValue: String {
        get { textField.stringValue }
        set {
            guard textField.stringValue != newValue else { return }
            textField.stringValue = newValue
            syncClearButton()
        }
    }

    private let placeholderText: String
    private let iconView = NSImageView()
    private let textField = NSTextField()
    private let clearButton = PhasmHoverButton(
        symbolName: "xmark.circle.fill",
        pointSize: 12.5,
        weight: .regular,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Clear search"
    )

    init(placeholder: String) {
        self.placeholderText = placeholder
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1

        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        let searchIcon = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Search")?
            .withSymbolConfiguration(symbolConfig)
        searchIcon?.isTemplate = true
        iconView.image = searchIcon
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        textField.isBordered = false
        textField.isBezeled = false
        textField.drawsBackground = false
        textField.focusRingType = .none
        textField.font = .systemFont(ofSize: 12.5, weight: .regular)
        textField.usesSingleLineMode = true
        textField.lineBreakMode = .byTruncatingTail
        textField.cell?.isScrollable = true
        textField.cell?.wraps = false
        textField.delegate = self
        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        textField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        clearButton.target = self
        clearButton.action = #selector(clearTapped)
        clearButton.setAccessibilityLabel("Clear search")
        clearButton.isHidden = true

        addSubview(iconView)
        addSubview(textField)
        addSubview(clearButton)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 34),

            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 14),
            iconView.heightAnchor.constraint(equalToConstant: 14),

            textField.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
            textField.trailingAnchor.constraint(equalTo: clearButton.leadingAnchor, constant: -6),
            textField.centerYAnchor.constraint(equalTo: centerYAnchor),

            clearButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -7),
            clearButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            clearButton.widthAnchor.constraint(equalToConstant: 20),
            clearButton.heightAnchor.constraint(equalToConstant: 20),
        ])

        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(textField)
    }

    func focus() {
        window?.makeFirstResponder(textField)
    }

    func controlTextDidChange(_ obj: Notification) {
        syncClearButton()
        onTextChanged?(textField.stringValue)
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

    @objc private func clearTapped() {
        textField.stringValue = ""
        syncClearButton()
        onTextChanged?("")
        window?.makeFirstResponder(textField)
    }

    private func syncClearButton() {
        clearButton.isHidden = textField.stringValue.isEmpty
    }

    private func applyAppearance() {
        let isLight = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .aqua
        let fill =
            isLight
            ? NSColor.black.withAlphaComponent(0.045)
            : NSColor.black.withAlphaComponent(0.24)
        layer?.backgroundColor = fill.resolvedCGColor(in: self)
        layer?.borderColor = PhasmColors.pillBorder.resolvedCGColor(in: self)
        iconView.contentTintColor = PhasmColors.textSecondary
        textField.textColor = PhasmColors.textPrimary
        textField.placeholderAttributedString = NSAttributedString(
            string: placeholderText,
            attributes: [
                .font: NSFont.systemFont(ofSize: 12.5, weight: .regular),
                .foregroundColor: PhasmColors.textTertiary,
            ]
        )
        clearButton.applyAppearance()
    }
}

@MainActor
final class AgentMetaLineView: NSView, PhasmThemeRefreshable {
    private let stackView = NSStackView()
    private let branchIconView = NSImageView()
    private let textLabel = NSTextField(labelWithString: "")

    init(fontSize: CGFloat = 12, iconSize: CGFloat = 12) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let icon = PhasmIcons.lucide("git-branch", size: iconSize, fallbackSymbol: "arrow.triangle.branch")
        icon?.isTemplate = true
        branchIconView.image = icon
        branchIconView.imageScaling = .scaleProportionallyDown
        branchIconView.translatesAutoresizingMaskIntoConstraints = false
        branchIconView.isHidden = true

        textLabel.font = .systemFont(ofSize: fontSize, weight: .regular)
        textLabel.lineBreakMode = .byTruncatingTail
        textLabel.usesSingleLineMode = true
        textLabel.translatesAutoresizingMaskIntoConstraints = false
        textLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        stackView.orientation = .horizontal
        stackView.alignment = .centerY
        stackView.spacing = 4
        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.addArrangedSubview(branchIconView)
        stackView.addArrangedSubview(textLabel)
        addSubview(stackView)

        NSLayoutConstraint.activate([
            branchIconView.widthAnchor.constraint(equalToConstant: iconSize),
            branchIconView.heightAnchor.constraint(equalToConstant: iconSize),

            stackView.topAnchor.constraint(equalTo: topAnchor),
            stackView.leadingAnchor.constraint(equalTo: leadingAnchor),
            stackView.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            stackView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var isEmpty: Bool {
        textLabel.stringValue.isEmpty
    }

    func configure(branch: String?, trailingParts: [String]) {
        let trimmedBranch = branch?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var parts: [String] = []
        if !trimmedBranch.isEmpty {
            parts.append(trimmedBranch)
        }
        parts.append(contentsOf: trailingParts.filter { !$0.isEmpty })

        branchIconView.isHidden = trimmedBranch.isEmpty
        textLabel.stringValue = parts.joined(separator: " · ")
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
        branchIconView.contentTintColor = PhasmColors.textSecondary
        textLabel.textColor = PhasmColors.textTertiary
    }
}

@MainActor
final class SessionDateGroupHeaderView: NSView, PhasmThemeRefreshable {
    private let label = NSTextField(labelWithString: "")

    init(title: String, isFirst: Bool) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        label.stringValue = title
        label.font = .systemFont(ofSize: 12.5, weight: .semibold)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: isFirst ? 6 : 14),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),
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
final class FlatSessionRowView: NSView, PhasmThemeRefreshable, AgentPanelHoverSyncable {
    var onSelect: ((AgentDiscoveredSession) -> Void)?

    private let session: AgentDiscoveredSession
    private let isCurrent: Bool
    private let showDivider: Bool

    private let stackView = NSStackView()
    private let topRow = NSView()
    private let activeDot = NSView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let timeLabel = NSTextField(labelWithString: "")
    private let previewLabel: NSTextField?
    private let metaLineView: AgentMetaLineView?
    private let dividerView = PhasmHairlineView(orientation: .horizontal)

    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?

    init(
        session: AgentDiscoveredSession,
        timestampText: String,
        projectName: String?,
        isCurrent: Bool,
        showDivider: Bool
    ) {
        self.session = session
        self.isCurrent = isCurrent
        self.showDivider = showDivider

        if let preview = session.lastMessagePreview, !preview.isEmpty {
            let lbl = NSTextField(wrappingLabelWithString: preview)
            lbl.font = .systemFont(ofSize: 14, weight: .regular)
            lbl.maximumNumberOfLines = 2
            lbl.lineBreakMode = .byTruncatingTail
            lbl.usesSingleLineMode = false
            lbl.cell?.wraps = true
            lbl.cell?.truncatesLastVisibleLine = true
            lbl.isEditable = false
            lbl.isSelectable = false
            lbl.drawsBackground = false
            lbl.isBezeled = false
            lbl.translatesAutoresizingMaskIntoConstraints = false
            lbl.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            self.previewLabel = lbl
        } else {
            self.previewLabel = nil
        }

        var trailingParts: [String] = []
        if let projectName, !projectName.isEmpty {
            trailingParts.append(projectName)
        }
        if let messages = session.messageCount, messages > 0 {
            trailingParts.append(messages == 1 ? "1 message" : "\(messages) messages")
        }
        if let tools = session.toolCount, tools > 0 {
            trailingParts.append(tools == 1 ? "1 tool" : "\(tools) tools")
        }

        let hasBranch = !(session.gitBranch?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        if hasBranch || !trailingParts.isEmpty {
            let meta = AgentMetaLineView(fontSize: 13, iconSize: 14)
            meta.configure(branch: session.gitBranch, trailingParts: trailingParts)
            self.metaLineView = meta
        } else {
            self.metaLineView = nil
        }

        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.masksToBounds = true

        setupViews(timestampText: timestampText)
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func layout() {
        super.layout()
        if let previewLabel {
            let availableWidth = max(80, bounds.width - 24)
            if abs(previewLabel.preferredMaxLayoutWidth - availableWidth) > 0.5 {
                previewLabel.preferredMaxLayoutWidth = availableWidth
            }
        }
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
        syncHoverWithCursor(in: enclosingScrollView?.contentView)
    }

    func syncHoverWithCursor(in visibleClipView: NSClipView?) {
        setHovered(isCursorInsideBounds(in: visibleClipView))
    }

    private func setHovered(_ hovered: Bool) {
        guard isHovered != hovered else { return }
        isHovered = hovered
        applyAppearance()
    }

    override func mouseEntered(with event: NSEvent) {
        setHovered(true)
    }

    override func mouseExited(with event: NSEvent) {
        setHovered(false)
    }

    override func mouseUp(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        if bounds.contains(loc) {
            onSelect?(session)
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

    private func setupViews(timestampText: String) {
        topRow.translatesAutoresizingMaskIntoConstraints = false

        activeDot.wantsLayer = true
        activeDot.layer?.cornerRadius = 3.5
        activeDot.translatesAutoresizingMaskIntoConstraints = false
        activeDot.isHidden = !isCurrent

        titleLabel.stringValue = session.title
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.usesSingleLineMode = true
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        timeLabel.stringValue = timestampText
        timeLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        timeLabel.usesSingleLineMode = true
        timeLabel.translatesAutoresizingMaskIntoConstraints = false
        timeLabel.setContentHuggingPriority(.required, for: .horizontal)
        timeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        let titleLeadingStack = NSStackView(views: isCurrent ? [activeDot, titleLabel] : [titleLabel])
        titleLeadingStack.orientation = .horizontal
        titleLeadingStack.alignment = .centerY
        titleLeadingStack.spacing = 7
        titleLeadingStack.translatesAutoresizingMaskIntoConstraints = false
        titleLeadingStack.setHuggingPriority(.defaultLow, for: .horizontal)
        titleLeadingStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        topRow.addSubview(titleLeadingStack)
        topRow.addSubview(timeLabel)

        stackView.orientation = .vertical
        stackView.alignment = .leading
        stackView.spacing = 4
        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.addArrangedSubview(topRow)
        if let previewLabel {
            stackView.addArrangedSubview(previewLabel)
        }
        if let metaLineView {
            stackView.addArrangedSubview(metaLineView)
        }

        addSubview(stackView)
        addSubview(dividerView)

        var constraints: [NSLayoutConstraint] = [
            stackView.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            stackView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            stackView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            stackView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),

            topRow.widthAnchor.constraint(equalTo: stackView.widthAnchor),
            topRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 20),

            titleLeadingStack.leadingAnchor.constraint(equalTo: topRow.leadingAnchor),
            titleLeadingStack.centerYAnchor.constraint(equalTo: topRow.centerYAnchor),
            titleLeadingStack.trailingAnchor.constraint(lessThanOrEqualTo: timeLabel.leadingAnchor, constant: -8),

            timeLabel.trailingAnchor.constraint(equalTo: topRow.trailingAnchor),
            timeLabel.centerYAnchor.constraint(equalTo: topRow.centerYAnchor),

            dividerView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            dividerView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            dividerView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ]

        if isCurrent {
            constraints.append(contentsOf: [
                activeDot.widthAnchor.constraint(equalToConstant: 7),
                activeDot.heightAnchor.constraint(equalToConstant: 7),
            ])
        }
        if let previewLabel {
            constraints.append(previewLabel.widthAnchor.constraint(equalTo: stackView.widthAnchor))
        }
        if let metaLineView {
            constraints.append(metaLineView.widthAnchor.constraint(equalTo: stackView.widthAnchor))
        }
        NSLayoutConstraint.activate(constraints)
    }

    private func applyAppearance() {
        let bg: NSColor
        if isCurrent {
            bg = PhasmColors.selectedRow
        } else if isHovered {
            bg = PhasmColors.rowHover
        } else {
            bg = .clear
        }
        layer?.backgroundColor = bg.resolvedCGColor(in: self)
        activeDot.layer?.backgroundColor = PhasmColors.runningGreen.resolvedCGColor(in: self)
        titleLabel.textColor = PhasmColors.textPrimary
        timeLabel.textColor = PhasmColors.textTertiary
        previewLabel?.textColor = PhasmColors.textSecondary
        metaLineView?.refreshTheme()
        dividerView.setColor(PhasmColors.hairline)
        dividerView.isHidden = !showDivider || isCurrent || isHovered
    }
}
