import AppKit
import PhasmCore

@MainActor
final class EditorFindBarView: NSView, NSTextFieldDelegate, PhasmThemeRefreshable {
    var onQueryChanged: (() -> Void)?
    var onOptionsChanged: (() -> Void)?
    var onFindNext: (() -> Void)?
    var onFindPrevious: (() -> Void)?
    var onReplaceCurrent: (() -> Void)?
    var onReplaceAll: (() -> Void)?
    var onClose: (() -> Void)?

    var query: String {
        get { findField.stringValue }
        set { findField.stringValue = newValue }
    }

    var replacementText: String {
        get { replaceField.stringValue }
        set { replaceField.stringValue = newValue }
    }

    private(set) var options = EditorSearchOptions()
    private(set) var isReplaceExpanded = false

    private let stackView = NSStackView()
    private let findRow = NSStackView()
    private let replaceRow = NSStackView()

    private let toggleReplaceButton = PhasmHoverButton(
        symbolName: "chevron.right",
        lucideName: "chevron-right",
        iconSize: 12,
        pointSize: 11,
        weight: .medium,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Toggle Replace"
    )
    private let findInputContainer = NSView()
    private let findField = NSTextField()
    private let caseSensitiveButton = EditorFindOptionToggleButton(title: "Aa", toolTip: "Match Case")
    private let wholeWordButton = EditorFindOptionToggleButton(title: "\\b", toolTip: "Match Whole Word")
    private let regexButton = EditorFindOptionToggleButton(title: ".*", toolTip: "Use Regular Expression")
    private let countLabel = NSTextField(labelWithString: "0 / 0")
    private let prevButton = PhasmHoverButton(
        symbolName: "chevron.up",
        lucideName: "chevron-up",
        iconSize: 12,
        pointSize: 11,
        weight: .medium,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Previous Match (⇧⌘G)"
    )
    private let nextButton = PhasmHoverButton(
        symbolName: "chevron.down",
        lucideName: "chevron-down",
        iconSize: 12,
        pointSize: 11,
        weight: .medium,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Next Match (⌘G)"
    )
    private let closeButton = PhasmHoverButton(
        symbolName: "xmark",
        lucideName: "x",
        iconSize: 12,
        pointSize: 11,
        weight: .medium,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Close (Esc)"
    )

    private let replaceSpacer = NSView()
    private let replaceInputContainer = NSView()
    private let replaceField = NSTextField()
    private let replaceButton = PhasmPillButton(
        title: "Replace",
        fontSize: 11.5,
        cornerRadius: PhasmRadius.xs,
        horizontalPadding: 8,
        verticalPadding: 2,
        toolTip: "Replace Match (⏎)"
    )
    private let replaceAllButton = PhasmPillButton(
        title: "All",
        fontSize: 11.5,
        cornerRadius: PhasmRadius.xs,
        horizontalPadding: 8,
        verticalPadding: 2,
        toolTip: "Replace All Matches"
    )

    private var hasRegexError = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.m
        layer?.borderWidth = 1

        shadow = NSShadow()
        shadow?.shadowColor = NSColor.black.withAlphaComponent(0.24)
        shadow?.shadowOffset = NSSize(width: 0, height: -2)
        shadow?.shadowBlurRadius = 8

        setupUI()
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setReplaceExpanded(_ expanded: Bool) {
        isReplaceExpanded = expanded
        replaceRow.isHidden = !expanded
        let icon = PhasmIcons.lucide(
            expanded ? "chevron-down" : "chevron-right",
            size: 12,
            fallbackSymbol: expanded ? "chevron.down" : "chevron.right"
        )
        toggleReplaceButton.image = icon
        invalidateIntrinsicContentSize()
    }

    func focusFindField(selectAll: Bool = true) {
        window?.makeFirstResponder(findField)
        if selectAll && !findField.stringValue.isEmpty {
            findField.selectText(nil)
        }
    }

    func focusReplaceField(selectAll: Bool = true) {
        window?.makeFirstResponder(replaceField)
        if selectAll && !replaceField.stringValue.isEmpty {
            replaceField.selectText(nil)
        }
    }

    func updateMatchStatus(currentIndex: Int?, totalCount: Int, regexError: String?) {
        hasRegexError = regexError != nil
        if let regexError {
            countLabel.stringValue = "Invalid"
            countLabel.toolTip = regexError
            countLabel.textColor = PhasmColors.gitDeleted
        } else {
            countLabel.toolTip = nil
            if let currentIndex, totalCount > 0 {
                countLabel.stringValue = "\(currentIndex + 1) / \(totalCount)"
                countLabel.textColor = PhasmColors.textSecondary
            } else {
                countLabel.stringValue = "0 / 0"
                countLabel.textColor = query.isEmpty ? PhasmColors.textTertiary : PhasmColors.textSecondary
            }
        }

        let hasMatches = totalCount > 0 && regexError == nil
        prevButton.isEnabled = hasMatches
        nextButton.isEnabled = hasMatches
        replaceButton.isEnabled = hasMatches
        replaceAllButton.isEnabled = hasMatches
        updateFieldBorders()
    }

    func refreshTheme() {
        applyAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func controlTextDidChange(_ obj: Notification) {
        guard (obj.object as? NSTextField) === findField else { return }
        onQueryChanged?()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            onClose?()
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            if control === findField {
                let isShift = NSApp.currentEvent?.modifierFlags.contains(.shift) == true
                if isShift {
                    onFindPrevious?()
                } else {
                    onFindNext?()
                }
                return true
            }
            if control === replaceField {
                onReplaceCurrent?()
                return true
            }
        }
        if commandSelector == #selector(NSResponder.insertTab(_:)) {
            if control === findField, isReplaceExpanded {
                focusReplaceField(selectAll: true)
                return true
            }
        }
        if commandSelector == #selector(NSResponder.insertBacktab(_:)) {
            if control === replaceField {
                focusFindField(selectAll: true)
                return true
            }
        }
        return false
    }

    private func setupUI() {
        stackView.orientation = .vertical
        stackView.alignment = .leading
        stackView.spacing = 6
        stackView.detachesHiddenViews = true
        stackView.translatesAutoresizingMaskIntoConstraints = false

        toggleReplaceButton.target = self
        toggleReplaceButton.action = #selector(toggleReplaceTapped)

        configureInputContainer(findInputContainer)
        configureTextField(findField, placeholder: "Find")

        caseSensitiveButton.target = self
        caseSensitiveButton.action = #selector(toggleCaseSensitive)
        wholeWordButton.target = self
        wholeWordButton.action = #selector(toggleWholeWord)
        regexButton.target = self
        regexButton.action = #selector(toggleRegex)

        let togglesStack = NSStackView(views: [caseSensitiveButton, wholeWordButton, regexButton])
        togglesStack.orientation = .horizontal
        togglesStack.alignment = .centerY
        togglesStack.spacing = 2
        togglesStack.translatesAutoresizingMaskIntoConstraints = false

        findInputContainer.addSubview(findField)
        findInputContainer.addSubview(togglesStack)
        NSLayoutConstraint.activate([
            findInputContainer.widthAnchor.constraint(equalToConstant: 246),
            findInputContainer.heightAnchor.constraint(equalToConstant: 24),

            findField.leadingAnchor.constraint(equalTo: findInputContainer.leadingAnchor, constant: 7),
            findField.trailingAnchor.constraint(equalTo: togglesStack.leadingAnchor, constant: -4),
            findField.centerYAnchor.constraint(equalTo: findInputContainer.centerYAnchor),

            togglesStack.trailingAnchor.constraint(equalTo: findInputContainer.trailingAnchor, constant: -3),
            togglesStack.centerYAnchor.constraint(equalTo: findInputContainer.centerYAnchor),
        ])

        countLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        countLabel.alignment = .right
        countLabel.lineBreakMode = .byTruncatingTail
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        countLabel.setContentHuggingPriority(.required, for: .horizontal)

        prevButton.target = self
        prevButton.action = #selector(prevTapped)
        nextButton.target = self
        nextButton.action = #selector(nextTapped)
        closeButton.target = self
        closeButton.action = #selector(closeTapped)

        findRow.orientation = .horizontal
        findRow.alignment = .centerY
        findRow.spacing = 4
        findRow.translatesAutoresizingMaskIntoConstraints = false
        findRow.addArrangedSubview(toggleReplaceButton)
        findRow.addArrangedSubview(findInputContainer)
        findRow.addArrangedSubview(countLabel)
        findRow.addArrangedSubview(prevButton)
        findRow.addArrangedSubview(nextButton)
        findRow.addArrangedSubview(closeButton)

        for button in [toggleReplaceButton, prevButton, nextButton, closeButton] {
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 22),
                button.heightAnchor.constraint(equalToConstant: 22),
            ])
        }
        NSLayoutConstraint.activate([
            countLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 52),
        ])

        replaceSpacer.translatesAutoresizingMaskIntoConstraints = false
        configureInputContainer(replaceInputContainer)
        configureTextField(replaceField, placeholder: "Replace")

        replaceInputContainer.addSubview(replaceField)
        NSLayoutConstraint.activate([
            replaceSpacer.widthAnchor.constraint(equalToConstant: 22),
            replaceSpacer.heightAnchor.constraint(equalToConstant: 22),
            replaceInputContainer.widthAnchor.constraint(equalToConstant: 246),
            replaceInputContainer.heightAnchor.constraint(equalToConstant: 24),
            replaceField.leadingAnchor.constraint(equalTo: replaceInputContainer.leadingAnchor, constant: 7),
            replaceField.trailingAnchor.constraint(equalTo: replaceInputContainer.trailingAnchor, constant: -7),
            replaceField.centerYAnchor.constraint(equalTo: replaceInputContainer.centerYAnchor),
        ])

        replaceButton.target = self
        replaceButton.action = #selector(replaceTapped)
        replaceAllButton.target = self
        replaceAllButton.action = #selector(replaceAllTapped)

        replaceRow.orientation = .horizontal
        replaceRow.alignment = .centerY
        replaceRow.spacing = 4
        replaceRow.translatesAutoresizingMaskIntoConstraints = false
        replaceRow.addArrangedSubview(replaceSpacer)
        replaceRow.addArrangedSubview(replaceInputContainer)
        replaceRow.addArrangedSubview(replaceButton)
        replaceRow.addArrangedSubview(replaceAllButton)
        replaceRow.isHidden = true

        stackView.addArrangedSubview(findRow)
        stackView.addArrangedSubview(replaceRow)

        addSubview(stackView)
        NSLayoutConstraint.activate([
            stackView.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            stackView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            stackView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            stackView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
        ])
    }

    private func configureInputContainer(_ container: NSView) {
        container.translatesAutoresizingMaskIntoConstraints = false
        container.wantsLayer = true
        container.layer?.cornerRadius = PhasmRadius.s
        container.layer?.borderWidth = 1
    }

    private func configureTextField(_ field: NSTextField, placeholder: String) {
        field.font = .systemFont(ofSize: 12.5)
        field.placeholderString = placeholder
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.lineBreakMode = .byClipping
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
        field.translatesAutoresizingMaskIntoConstraints = false
    }

    private func updateFieldBorders() {
        let findBorder: NSColor = hasRegexError ? PhasmColors.gitDeleted : PhasmColors.pillBorder
        findInputContainer.layer?.borderColor = findBorder.resolvedCGColor(in: self)
        replaceInputContainer.layer?.borderColor = PhasmColors.pillBorder.resolvedCGColor(in: self)
    }

    private func applyAppearance() {
        layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedCGColor(in: self)
        layer?.borderColor = PhasmColors.panelBorder.resolvedCGColor(in: self)

        findInputContainer.layer?.backgroundColor = PhasmColors.mainBackground.resolvedCGColor(in: self)
        replaceInputContainer.layer?.backgroundColor = PhasmColors.mainBackground.resolvedCGColor(in: self)
        updateFieldBorders()

        findField.textColor = PhasmColors.textPrimary
        replaceField.textColor = PhasmColors.textPrimary
        if !hasRegexError {
            countLabel.textColor = PhasmColors.textSecondary
        } else {
            countLabel.textColor = PhasmColors.gitDeleted
        }

        toggleReplaceButton.applyAppearance()
        caseSensitiveButton.refreshTheme()
        wholeWordButton.refreshTheme()
        regexButton.refreshTheme()
        prevButton.applyAppearance()
        nextButton.applyAppearance()
        closeButton.applyAppearance()
        replaceButton.refreshTheme()
        replaceAllButton.refreshTheme()
    }

    @objc private func toggleReplaceTapped() {
        setReplaceExpanded(!isReplaceExpanded)
    }

    @objc private func toggleCaseSensitive() {
        options.isCaseSensitive.toggle()
        caseSensitiveButton.isSelectedOption = options.isCaseSensitive
        onOptionsChanged?()
    }

    @objc private func toggleWholeWord() {
        options.isWholeWord.toggle()
        wholeWordButton.isSelectedOption = options.isWholeWord
        onOptionsChanged?()
    }

    @objc private func toggleRegex() {
        options.isRegex.toggle()
        regexButton.isSelectedOption = options.isRegex
        onOptionsChanged?()
    }

    @objc private func prevTapped() {
        onFindPrevious?()
    }

    @objc private func nextTapped() {
        onFindNext?()
    }

    @objc private func replaceTapped() {
        onReplaceCurrent?()
    }

    @objc private func replaceAllTapped() {
        onReplaceAll?()
    }

    @objc private func closeTapped() {
        onClose?()
    }
}

@MainActor
final class EditorGoToLineBarView: NSView, NSTextFieldDelegate, PhasmThemeRefreshable {
    var onSubmit: ((GoToLineTarget) -> Void)?
    var onClose: (() -> Void)?

    private let row = NSStackView()
    private let titleLabel = NSTextField(labelWithString: "Go to Line")
    private let inputContainer = NSView()
    private let inputField = NSTextField()
    private let goButton = PhasmPillButton(
        title: "Go",
        fontSize: 11.5,
        cornerRadius: PhasmRadius.xs,
        horizontalPadding: 8,
        verticalPadding: 2,
        toolTip: "Jump to Line (⏎)"
    )
    private let closeButton = PhasmHoverButton(
        symbolName: "xmark",
        lucideName: "x",
        iconSize: 12,
        pointSize: 11,
        weight: .medium,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Close (Esc)"
    )
    private var isInvalidInput = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.m
        layer?.borderWidth = 1

        shadow = NSShadow()
        shadow?.shadowColor = NSColor.black.withAlphaComponent(0.24)
        shadow?.shadowOffset = NSSize(width: 0, height: -2)
        shadow?.shadowBlurRadius = 8

        setupUI()
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func prepareAndFocus(currentLine: Int, currentColumn: Int) {
        isInvalidInput = false
        inputField.stringValue = ""
        inputField.placeholderString = "\(currentLine):\(currentColumn)"
        updateInputBorder()
        window?.makeFirstResponder(inputField)
    }

    func refreshTheme() {
        applyAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func controlTextDidChange(_ obj: Notification) {
        if isInvalidInput {
            isInvalidInput = false
            updateInputBorder()
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            onClose?()
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            submit()
            return true
        }
        return false
    }

    private func setupUI() {
        titleLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        inputContainer.translatesAutoresizingMaskIntoConstraints = false
        inputContainer.wantsLayer = true
        inputContainer.layer?.cornerRadius = PhasmRadius.s
        inputContainer.layer?.borderWidth = 1

        inputField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        inputField.isBezeled = false
        inputField.drawsBackground = false
        inputField.focusRingType = .none
        inputField.usesSingleLineMode = true
        inputField.cell?.isScrollable = true
        inputField.delegate = self
        inputField.translatesAutoresizingMaskIntoConstraints = false

        inputContainer.addSubview(inputField)
        NSLayoutConstraint.activate([
            inputContainer.widthAnchor.constraint(equalToConstant: 120),
            inputContainer.heightAnchor.constraint(equalToConstant: 24),
            inputField.leadingAnchor.constraint(equalTo: inputContainer.leadingAnchor, constant: 7),
            inputField.trailingAnchor.constraint(equalTo: inputContainer.trailingAnchor, constant: -7),
            inputField.centerYAnchor.constraint(equalTo: inputContainer.centerYAnchor),
        ])

        goButton.target = self
        goButton.action = #selector(goTapped)

        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        NSLayoutConstraint.activate([
            closeButton.widthAnchor.constraint(equalToConstant: 22),
            closeButton.heightAnchor.constraint(equalToConstant: 22),
        ])

        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        row.addArrangedSubview(titleLabel)
        row.addArrangedSubview(inputContainer)
        row.addArrangedSubview(goButton)
        row.addArrangedSubview(closeButton)

        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
        ])
    }

    private func submit() {
        guard let target = EditorSearch.parseGoToLine(inputField.stringValue) else {
            isInvalidInput = true
            updateInputBorder()
            return
        }
        onSubmit?(target)
    }

    private func updateInputBorder() {
        let border: NSColor = isInvalidInput ? PhasmColors.gitDeleted : PhasmColors.pillBorder
        inputContainer.layer?.borderColor = border.resolvedCGColor(in: self)
    }

    private func applyAppearance() {
        layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedCGColor(in: self)
        layer?.borderColor = PhasmColors.panelBorder.resolvedCGColor(in: self)
        titleLabel.textColor = PhasmColors.textSecondary
        inputContainer.layer?.backgroundColor = PhasmColors.mainBackground.resolvedCGColor(in: self)
        inputField.textColor = PhasmColors.textPrimary
        updateInputBorder()
        goButton.refreshTheme()
        closeButton.applyAppearance()
    }

    @objc private func goTapped() {
        submit()
    }

    @objc private func closeTapped() {
        onClose?()
    }
}

@MainActor
private final class EditorFindOptionToggleButton: NSButton, PhasmThemeRefreshable {
    var isSelectedOption = false {
        didSet {
            guard isSelectedOption != oldValue else { return }
            applyAppearance()
        }
    }

    private var isHovered = false
    private var hoverTrackingArea: NSTrackingArea?

    init(title: String, toolTip: String) {
        super.init(frame: .zero)
        self.title = title
        self.font = .monospacedSystemFont(ofSize: 10.5, weight: .semibold)
        self.toolTip = toolTip
        isBordered = false
        bezelStyle = .regularSquare
        focusRingType = .none
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.xs
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 22),
            heightAnchor.constraint(equalToConstant: 18),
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
        let textColor: NSColor
        if isSelectedOption {
            bg = PhasmColors.accentBlue.withAlphaComponent(0.20)
            border = PhasmColors.accentBlue.withAlphaComponent(0.55)
            textColor = PhasmColors.accentBlue
        } else if isHovered {
            bg = PhasmColors.rowHover
            border = .clear
            textColor = PhasmColors.textPrimary
        } else {
            bg = .clear
            border = .clear
            textColor = PhasmColors.textTertiary
        }

        layer?.backgroundColor = bg.resolvedCGColor(in: self)
        layer?.borderColor = border.resolvedCGColor(in: self)

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: font ?? NSFont.monospacedSystemFont(ofSize: 10.5, weight: .semibold),
                .foregroundColor: textColor,
                .paragraphStyle: paragraph,
            ]
        )
    }
}
