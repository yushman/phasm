import AppKit
import PhasmCore

@MainActor
final class GitPanelCallbacks {
    var onFocusGitSection: (() -> Void)?
    var onSelectTab: ((GitPanelTab) -> Void)?

    var onOpenDiff: ((URL, Bool) -> Void)?
    var onOpenTurnDiffFile: ((GitTurnSnapshot, GitTurnDiffFile) -> Void)?
    var onOpenFile: ((URL) -> Void)?
    var openTerminalTargetsProvider: (() -> [(tabID: UUID, title: String)])?
    var onSendFileToTerminal: ((URL, UUID) -> Void)?

    var onStagePaths: (([String]) -> Void)?
    var onUnstagePaths: (([String]) -> Void)?
    var onDiscardEntries: (([(path: String, isUntracked: Bool)]) -> Void)?
    var onCommit: ((String, Bool) -> Void)?
    var onCommitAndPush: ((String) -> Void)?

    var onSwitchBranch: ((String) -> Void)?
    var onCheckoutRemoteBranch: ((String) -> Void)?
    var onNewBranch: (() -> Void)?
    var onNewBranchFrom: ((String) -> Void)?
    var onCreateBranchWithName: ((String, String?) -> Void)?
    var onMergeBranch: ((String) -> Void)?
    var onUpdateBranch: ((String) -> Void)?
    var onRenameBranch: ((String) -> Void)?
    var onDeleteBranch: ((String) -> Void)?

    var onFetch: (() -> Void)?
    var onPull: (() -> Void)?
    var onPush: (() -> Void)?
    var onForcePush: (() -> Void)?
    var onStageAll: (() -> Void)?
    var onUnstageAll: (() -> Void)?
    var onStashChanges: (() -> Void)?
    var onPopStash: ((String?) -> Void)?
    var onApplyStash: ((String) -> Void)?
    var onDropStash: ((String) -> Void)?
    var onOpenGitConsole: (() -> Void)?

    var onLoadMoreHistory: (() -> Void)?
    var onToggleExpandCommit: ((GitCommitSummary) -> Void)?
    var onOpenCommitFileDiff: ((GitCommitSummary, GitCommitFileChange) -> Void)?
    var onSendCommitToAgent: ((GitCommitSummary) -> Void)?
    var onClearHistoryFileFilter: (() -> Void)?
    var onShowFileHistory: ((URL) -> Void)?
    var onFilterHistoryToFile: ((String) -> Void)?
    var onCheckoutCommit: ((GitCommitSummary) -> Void)?
    var onCherryPickCommit: ((GitCommitSummary) -> Void)?
    var onRevertCommit: ((GitCommitSummary) -> Void)?

    init() {}
}

@MainActor
struct GitStatusBadgeStyle {
    let letter: String
    let color: NSColor

    static func style(for kind: GitFileChangeKind?) -> GitStatusBadgeStyle {
        switch kind {
        case .modified:
            return GitStatusBadgeStyle(letter: "M", color: PhasmColors.gitModified)
        case .added:
            return GitStatusBadgeStyle(letter: "A", color: PhasmColors.gitAdded)
        case .deleted:
            return GitStatusBadgeStyle(letter: "D", color: PhasmColors.gitDeleted)
        case .renamed:
            return GitStatusBadgeStyle(letter: "R", color: PhasmColors.accentBlue)
        case .copied:
            return GitStatusBadgeStyle(letter: "C", color: PhasmColors.accentBlue)
        case .typeChanged:
            return GitStatusBadgeStyle(letter: "T", color: PhasmColors.gitModified)
        case .unmerged:
            return GitStatusBadgeStyle(letter: "U", color: PhasmColors.gitDeleted)
        case .untracked:
            return GitStatusBadgeStyle(letter: "?", color: PhasmColors.gitAdded)
        case nil:
            return GitStatusBadgeStyle(letter: " ", color: PhasmColors.textSecondary)
        }
    }

    static func badge(for kind: GitFileChangeKind?) -> (String, NSColor) {
        let resolved = style(for: kind)
        return (resolved.letter, resolved.color)
    }
}

@MainActor
final class GitPanelCheckboxButton: NSView, PhasmThemeRefreshable {
    var checkState: GitCheckState = .unchecked {
        didSet {
            if oldValue != checkState {
                needsDisplay = true
            }
        }
    }
    var onToggle: (() -> Void)?

    private var isHovered = false
    private var isPressed = false
    private var trackingAreaRef: NSTrackingArea?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area

        if let window {
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            let hovered = bounds.contains(point)
            if hovered != isHovered {
                isHovered = hovered
                needsDisplay = true
            }
        }
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        needsDisplay = true

        guard let window else { return }
        while true {
            guard let nextEvent = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) else { break }
            let location = convert(nextEvent.locationInWindow, from: nil)
            let inside = bounds.contains(location)
            if nextEvent.type == .leftMouseUp {
                isPressed = false
                isHovered = inside
                needsDisplay = true
                if inside {
                    onToggle?()
                }
                break
            } else if isPressed != inside {
                isPressed = inside
                needsDisplay = true
            }
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    func refreshTheme() {
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let boxSize: CGFloat = 14
        let boxRect = NSRect(
            x: floor((bounds.width - boxSize) / 2),
            y: floor((bounds.height - boxSize) / 2),
            width: boxSize,
            height: boxSize
        )

        switch checkState {
        case .unchecked:
            let strokeRect = boxRect.insetBy(dx: 0.75, dy: 0.75)
            let path = NSBezierPath(
                roundedRect: strokeRect,
                xRadius: PhasmRadius.xs - 0.5,
                yRadius: PhasmRadius.xs - 0.5
            )
            if isPressed {
                PhasmColors.pillHover.setFill()
                path.fill()
            } else if isHovered {
                PhasmColors.rowHover.setFill()
                path.fill()
            }
            let borderColor = isHovered
                ? PhasmColors.textSecondary
                : PhasmColors.textTertiary.withAlphaComponent(0.65)
            borderColor.setStroke()
            path.lineWidth = 1.25
            path.stroke()

        case .checked, .mixed:
            let fillPath = NSBezierPath(
                roundedRect: boxRect,
                xRadius: PhasmRadius.xs,
                yRadius: PhasmRadius.xs
            )
            let baseColor = PhasmColors.accentBlue
            let fillColor = isPressed ? baseColor.withAlphaComponent(0.82) : baseColor
            fillColor.setFill()
            fillPath.fill()

            NSColor.white.setStroke()
            let glyph = NSBezierPath()
            glyph.lineCapStyle = .round
            glyph.lineJoinStyle = .round

            if checkState == .checked {
                glyph.lineWidth = 1.65
                glyph.move(to: NSPoint(x: boxRect.minX + 3.4, y: boxRect.minY + 7.2))
                glyph.line(to: NSPoint(x: boxRect.minX + 5.9, y: boxRect.minY + 9.7))
                glyph.line(to: NSPoint(x: boxRect.minX + 10.6, y: boxRect.minY + 4.4))
            } else {
                glyph.lineWidth = 1.75
                glyph.move(to: NSPoint(x: boxRect.minX + 3.6, y: boxRect.midY))
                glyph.line(to: NSPoint(x: boxRect.maxX - 3.6, y: boxRect.midY))
            }
            glyph.stroke()
        }
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .checkBox }
    override func accessibilityValue() -> Any? {
        switch checkState {
        case .unchecked: return 0
        case .checked: return 1
        case .mixed: return 2
        }
    }
}

@MainActor
final class GitPanelSectionHeaderCellView: NSTableCellView, PhasmThemeRefreshable {
    private let label = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = PhasmColors.textSecondary
        label.lineBreakMode = .byTruncatingTail
        label.usesSingleLineMode = true
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: PhasmSpacing.sm),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -PhasmSpacing.sm),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String) {
        label.stringValue = title
        refreshTheme()
    }

    func refreshTheme() {
        label.textColor = PhasmColors.textSecondary
    }
}

@MainActor
final class GitPanelInputContainerView: NSView, PhasmThemeRefreshable {
    var onClickBackground: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.s
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseDown(with event: NSEvent) {
        if let onClickBackground {
            onClickBackground()
        } else {
            super.mouseDown(with: event)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func applyAppearance() {
        layer?.backgroundColor = PhasmColors.rowHover.resolvedCGColor(in: self)
        layer?.borderColor = PhasmColors.hairline.resolvedCGColor(in: self)
    }
}

@MainActor
final class SidebarSearchBarView: NSView, NSTextFieldDelegate, PhasmThemeRefreshable {
    static let defaultHeight: CGFloat = 24
    static let topInset: CGFloat = PhasmSpacing.xs
    static let horizontalInset: CGFloat = PhasmSpacing.sm
    static let bottomSpacing: CGFloat = PhasmSpacing.xs

    let textField = NSTextField()

    var onQueryChanged: ((String) -> Void)?
    var onSubmit: ((String) -> Void)?
    var onCancel: (() -> Void)?

    var query: String {
        get { textField.stringValue }
        set {
            guard textField.stringValue != newValue else { return }
            textField.stringValue = newValue
            clearButton.isHidden = newValue.isEmpty
        }
    }

    var placeholder: String {
        get { textField.placeholderString ?? "" }
        set { textField.placeholderString = newValue }
    }

    private let container = GitPanelInputContainerView()
    private let iconView = NSImageView()
    private let clearButton = PhasmHoverButton(
        symbolName: "xmark.circle.fill",
        lucideName: "x",
        iconSize: 10,
        pointSize: 9.5,
        weight: .medium,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Clear Filter"
    )

    init(placeholder: String = "") {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        iconView.image = PhasmIcons.lucide("search", size: 11, fallbackSymbol: "magnifyingglass")
        iconView.imageScaling = .scaleProportionallyDown
        iconView.contentTintColor = PhasmColors.textTertiary
        iconView.translatesAutoresizingMaskIntoConstraints = false

        textField.placeholderString = placeholder
        textField.font = .systemFont(ofSize: 11.5)
        textField.textColor = PhasmColors.textPrimary
        textField.focusRingType = .none
        textField.isBezeled = false
        textField.drawsBackground = false
        textField.usesSingleLineMode = true
        textField.delegate = self
        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        clearButton.target = self
        clearButton.action = #selector(clearTapped)
        clearButton.normalTintColor = PhasmColors.textTertiary
        clearButton.isHidden = true
        clearButton.setContentHuggingPriority(.required, for: .horizontal)
        clearButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        container.addSubview(iconView)
        container.addSubview(textField)
        container.addSubview(clearButton)
        addSubview(container)

        NSLayoutConstraint.activate([
            container.topAnchor.constraint(equalTo: topAnchor),
            container.leadingAnchor.constraint(equalTo: leadingAnchor),
            container.trailingAnchor.constraint(equalTo: trailingAnchor),
            container.bottomAnchor.constraint(equalTo: bottomAnchor),

            iconView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 6),
            iconView.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 11),
            iconView.heightAnchor.constraint(equalToConstant: 11),

            textField.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 4),
            textField.trailingAnchor.constraint(equalTo: clearButton.leadingAnchor, constant: -2),
            textField.centerYAnchor.constraint(equalTo: container.centerYAnchor),

            clearButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -3),
            clearButton.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            clearButton.widthAnchor.constraint(equalToConstant: 16),
            clearButton.heightAnchor.constraint(equalToConstant: 16),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func focus() {
        window?.makeFirstResponder(textField)
    }

    func clear(notify: Bool = true) {
        guard !textField.stringValue.isEmpty else { return }
        textField.stringValue = ""
        clearButton.isHidden = true
        if notify {
            onQueryChanged?("")
        }
    }

    func refreshTheme() {
        container.refreshTheme()
        textField.textColor = PhasmColors.textPrimary
        iconView.contentTintColor = PhasmColors.textTertiary
        clearButton.normalTintColor = PhasmColors.textTertiary
        clearButton.refreshTheme()
    }

    func controlTextDidChange(_ obj: Notification) {
        let value = textField.stringValue
        clearButton.isHidden = value.isEmpty
        onQueryChanged?(value)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            onSubmit?(textField.stringValue)
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            if !textField.stringValue.isEmpty {
                clear(notify: true)
            } else {
                onCancel?()
            }
            return true
        }
        return false
    }

    @objc private func clearTapped() {
        clear(notify: true)
    }
}

@MainActor
final class SidebarBranchPillButton: NSControl, PhasmThemeRefreshable {
    var onClick: (() -> Void)?

    var isActive: Bool = false {
        didSet {
            guard isActive != oldValue else { return }
            applyAppearance()
        }
    }

    private let stackView = NSStackView()
    private let iconView = NSImageView()
    private let branchLabel = NSTextField(labelWithString: "")
    private let counterLabel = NSTextField(labelWithString: "")
    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.s
        translatesAutoresizingMaskIntoConstraints = false
        toolTip = "Branches"

        iconView.image = PhasmIcons.lucide("git-branch", size: 12, fallbackSymbol: "arrow.triangle.branch")
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.setContentHuggingPriority(.required, for: .horizontal)
        iconView.setContentCompressionResistancePriority(.required, for: .horizontal)

        branchLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        branchLabel.lineBreakMode = .byTruncatingHead
        branchLabel.usesSingleLineMode = true
        branchLabel.translatesAutoresizingMaskIntoConstraints = false
        branchLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        counterLabel.font = .monospacedSystemFont(ofSize: 10.5, weight: .medium)
        counterLabel.lineBreakMode = .byClipping
        counterLabel.usesSingleLineMode = true
        counterLabel.isHidden = true
        counterLabel.translatesAutoresizingMaskIntoConstraints = false
        counterLabel.setContentHuggingPriority(.required, for: .horizontal)
        counterLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        stackView.orientation = .horizontal
        stackView.alignment = .centerY
        stackView.spacing = 5
        stackView.detachesHiddenViews = true
        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.addArrangedSubview(iconView)
        stackView.addArrangedSubview(branchLabel)
        stackView.addArrangedSubview(counterLabel)

        addSubview(stackView)

        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 12),
            iconView.heightAnchor.constraint(equalToConstant: 12),

            stackView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            stackView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            stackView.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    func configure(branch: String?, ahead: Int = 0, behind: Int = 0, maxLength: Int = 24) {
        let summary = GitPanelFormatting.branchPillSummary(
            branch: branch,
            ahead: ahead,
            behind: behind,
            maxLength: maxLength
        )
        branchLabel.stringValue = summary.displayName
        if let counterText = summary.counterText {
            counterLabel.stringValue = counterText
            counterLabel.isHidden = false
            toolTip = "\(summary.fullName) (\(counterText))"
        } else {
            counterLabel.stringValue = ""
            counterLabel.isHidden = true
            toolTip = summary.fullName
        }
        setAccessibilityLabel(toolTip)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area

        if let window {
            let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            let inside = bounds.contains(point)
            if isHovered != inside {
                isHovered = inside
                applyAppearance()
            }
        } else if isHovered {
            isHovered = false
            applyAppearance()
        }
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
        guard isEnabled else { return }
        if let onClick {
            onClick()
        } else if let action {
            sendAction(action, to: target)
        }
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
        if isHovered {
            bg = PhasmColors.pillHover
        } else if isActive {
            bg = PhasmColors.tabActive
        } else {
            bg = PhasmColors.rowHover
        }
        layer?.backgroundColor = bg.resolvedCGColor(in: self)
        iconView.contentTintColor = isActive ? PhasmColors.accentBlue : PhasmColors.textSecondary
        branchLabel.textColor = PhasmColors.textPrimary
        counterLabel.textColor = PhasmColors.textSecondary
    }
}

@MainActor
final class GitPanelSplitCommitButton: NSView, PhasmThemeRefreshable {
    var onPrimaryClick: (() -> Void)?
    var onMenuClick: ((NSView) -> Void)?

    var isPrimaryEnabled: Bool = false {
        didSet {
            guard isPrimaryEnabled != oldValue else { return }
            primaryButton.isEnabled = isPrimaryEnabled
            applyAppearance()
        }
    }

    private let primaryButton = NSButton()
    private let dividerView = NSView()
    private let menuButton = NSButton()
    private var isPrimaryHovered = false
    private var isMenuHovered = false
    private var primaryTrackingArea: NSTrackingArea?
    private var menuTrackingArea: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.s
        layer?.borderWidth = 1
        layer?.masksToBounds = true
        translatesAutoresizingMaskIntoConstraints = false

        primaryButton.title = "Commit"
        primaryButton.font = .systemFont(ofSize: 11.5, weight: .medium)
        primaryButton.isBordered = false
        primaryButton.bezelStyle = .regularSquare
        primaryButton.focusRingType = .none
        primaryButton.imagePosition = .noImage
        primaryButton.wantsLayer = true
        primaryButton.isEnabled = false
        primaryButton.toolTip = "Commit Staged Changes (Cmd+K)"
        primaryButton.target = self
        primaryButton.action = #selector(primaryTapped)
        primaryButton.translatesAutoresizingMaskIntoConstraints = false
        primaryButton.setContentHuggingPriority(.required, for: .horizontal)
        primaryButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        dividerView.wantsLayer = true
        dividerView.translatesAutoresizingMaskIntoConstraints = false

        menuButton.title = ""
        menuButton.isBordered = false
        menuButton.bezelStyle = .regularSquare
        menuButton.focusRingType = .none
        menuButton.imagePosition = .imageOnly
        menuButton.image = PhasmIcons.lucide("chevron-down", size: 10, fallbackSymbol: "chevron.down")
        menuButton.imageScaling = .scaleProportionallyDown
        menuButton.wantsLayer = true
        menuButton.toolTip = "More Commit Options"
        menuButton.target = self
        menuButton.action = #selector(menuTapped)
        menuButton.translatesAutoresizingMaskIntoConstraints = false
        menuButton.setContentHuggingPriority(.required, for: .horizontal)
        menuButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        addSubview(primaryButton)
        addSubview(dividerView)
        addSubview(menuButton)

        NSLayoutConstraint.activate([
            primaryButton.topAnchor.constraint(equalTo: topAnchor),
            primaryButton.bottomAnchor.constraint(equalTo: bottomAnchor),
            primaryButton.leadingAnchor.constraint(equalTo: leadingAnchor),
            primaryButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 58),

            dividerView.topAnchor.constraint(equalTo: topAnchor),
            dividerView.bottomAnchor.constraint(equalTo: bottomAnchor),
            dividerView.leadingAnchor.constraint(equalTo: primaryButton.trailingAnchor),
            dividerView.widthAnchor.constraint(equalToConstant: 1),

            menuButton.topAnchor.constraint(equalTo: topAnchor),
            menuButton.bottomAnchor.constraint(equalTo: bottomAnchor),
            menuButton.leadingAnchor.constraint(equalTo: dividerView.trailingAnchor),
            menuButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            menuButton.widthAnchor.constraint(equalToConstant: 20),
        ])

        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let primaryTrackingArea {
            removeTrackingArea(primaryTrackingArea)
        }
        if let menuTrackingArea {
            removeTrackingArea(menuTrackingArea)
        }
        let primaryArea = NSTrackingArea(
            rect: primaryButton.frame,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: ["segment": "primary"]
        )
        let menuArea = NSTrackingArea(
            rect: menuButton.frame,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: ["segment": "menu"]
        )
        addTrackingArea(primaryArea)
        addTrackingArea(menuArea)
        primaryTrackingArea = primaryArea
        menuTrackingArea = menuArea
    }

    override func mouseEntered(with event: NSEvent) {
        guard let segment = event.trackingArea?.userInfo?["segment"] as? String else { return }
        if segment == "primary" {
            isPrimaryHovered = true
        } else if segment == "menu" {
            isMenuHovered = true
        }
        applyAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        guard let segment = event.trackingArea?.userInfo?["segment"] as? String else { return }
        if segment == "primary" {
            isPrimaryHovered = false
        } else if segment == "menu" {
            isMenuHovered = false
        }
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
        layer?.backgroundColor = PhasmColors.pillFill.resolvedCGColor(in: self)
        layer?.borderColor = PhasmColors.pillBorder.resolvedCGColor(in: self)
        dividerView.layer?.backgroundColor = PhasmColors.pillBorder.resolvedCGColor(in: self)

        let primaryBG = (isPrimaryHovered && isPrimaryEnabled) ? PhasmColors.pillHover : .clear
        primaryButton.layer?.backgroundColor = primaryBG.resolvedCGColor(in: self)

        let menuBG = isMenuHovered ? PhasmColors.pillHover : .clear
        menuButton.layer?.backgroundColor = menuBG.resolvedCGColor(in: self)
        menuButton.contentTintColor = PhasmColors.textSecondary

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        primaryButton.attributedTitle = NSAttributedString(
            string: "Commit",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
                .foregroundColor: isPrimaryEnabled ? PhasmColors.textPrimary : PhasmColors.textTertiary,
                .paragraphStyle: paragraph,
            ]
        )
    }

    @objc private func primaryTapped() {
        guard isPrimaryEnabled else { return }
        onPrimaryClick?()
    }

    @objc private func menuTapped() {
        onMenuClick?(self)
    }
}
