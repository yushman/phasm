import AppKit
import PhasmCore

@MainActor
final class KeymapsWindowController: NSWindowController, NSWindowDelegate, NSTextFieldDelegate, PhasmThemeRefreshable {
    var onDismiss: (() -> Void)?

    private let panel: KeymapsPanel
    private let rootView = PhasmSurfaceView { PhasmColors.mainBackground }
    private let searchContainer = KeymapsSearchBarView()
    private let scrollView = NSScrollView()
    private let documentView = PhasmFlippedView()
    private let columnsContainer = NSStackView()
    private let leftColumnStack = NSStackView()
    private let rightColumnStack = NSStackView()
    private let emptyStateLabel = PhasmThemedLabel(
        text: "",
        size: 12.5,
        weight: .regular,
        role: .secondary,
        alignment: .center
    )
    private let footerDivider = PhasmHairlineView()
    private let footerView = PhasmSurfaceView { PhasmColors.elevatedSurface }

    private weak var hostWindow: NSWindow?
    private var isPresentedAsSheet = false
    private var hasDismissed = false

    init() {
        let panel = KeymapsPanel(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 580),
            styleMask: [.titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.hasShadow = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.appearance = NSApp.appearance
        self.panel = panel

        super.init(window: panel)
        panel.delegate = self
        panel.onDismiss = { [weak self] in
            self?.dismiss()
        }

        setupUI()
        rebuildShortcutColumns(filter: "")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func present(relativeTo parentWindow: NSWindow?) {
        hasDismissed = false
        refreshTheme()

        if let parentWindow {
            hostWindow = parentWindow
            isPresentedAsSheet = true
            parentWindow.beginSheet(panel) { [weak self] _ in
                self?.finishDismissal()
            }
        } else {
            hostWindow = nil
            isPresentedAsSheet = false
            panel.center()
            panel.makeKeyAndOrderFront(nil)
        }
        panel.makeFirstResponder(searchContainer.textField)
    }

    func refreshTheme() {
        panel.appearance = NSApp.appearance
        panel.backgroundColor = PhasmColors.mainBackground.resolvedColor(for: panel.effectiveAppearance)
        refreshPhasmThemeHierarchy(in: panel.contentView)
    }

    func windowWillClose(_ notification: Notification) {
        finishDismissal()
    }

    func controlTextDidChange(_ obj: Notification) {
        let query = searchContainer.textField.stringValue
        searchContainer.updateClearButtonVisibility()
        rebuildShortcutColumns(filter: query)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            dismiss()
            return true
        }
        return false
    }

    private func setupUI() {
        rootView.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView = rootView
        panel.backgroundColor = PhasmColors.mainBackground.resolvedColor(for: panel.effectiveAppearance)

        let header = KeymapsHeaderView(
            title: "Keyboard Shortcuts",
            subtitle: "Quick reference for navigation, editing, Git, and terminal controls."
        ) { [weak self] in
            self?.dismiss()
        }

        searchContainer.textField.delegate = self
        searchContainer.onClear = { [weak self] in
            guard let self else { return }
            self.searchContainer.textField.stringValue = ""
            self.searchContainer.updateClearButtonVisibility()
            self.rebuildShortcutColumns(filter: "")
            self.panel.makeFirstResponder(self.searchContainer.textField)
        }

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        documentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentView

        leftColumnStack.orientation = .vertical
        leftColumnStack.alignment = .leading
        leftColumnStack.spacing = PhasmSpacing.sm
        leftColumnStack.translatesAutoresizingMaskIntoConstraints = false

        rightColumnStack.orientation = .vertical
        rightColumnStack.alignment = .leading
        rightColumnStack.spacing = PhasmSpacing.sm
        rightColumnStack.translatesAutoresizingMaskIntoConstraints = false

        columnsContainer.orientation = .horizontal
        columnsContainer.alignment = .top
        columnsContainer.distribution = .fillEqually
        columnsContainer.spacing = PhasmSpacing.sm
        columnsContainer.translatesAutoresizingMaskIntoConstraints = false
        columnsContainer.addArrangedSubview(leftColumnStack)
        columnsContainer.addArrangedSubview(rightColumnStack)

        emptyStateLabel.isHidden = true

        documentView.addSubview(columnsContainer)
        documentView.addSubview(emptyStateLabel)

        let hintLabel = PhasmThemedLabel(
            text: "Press Esc to close",
            size: 11.5,
            weight: .regular,
            role: .tertiary,
            wraps: false
        )
        let closeButton = PhasmPillButton(
            title: "Close",
            fontSize: 12,
            weight: .medium,
            horizontalPadding: 14,
            verticalPadding: 5
        )
        closeButton.target = self
        closeButton.action = #selector(closeTapped)

        footerView.translatesAutoresizingMaskIntoConstraints = false
        footerView.addSubview(hintLabel)
        footerView.addSubview(closeButton)

        rootView.addSubview(header)
        rootView.addSubview(searchContainer)
        rootView.addSubview(scrollView)
        rootView.addSubview(footerDivider)
        rootView.addSubview(footerView)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: rootView.topAnchor, constant: 20),
            header.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 24),
            header.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -24),

            searchContainer.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 14),
            searchContainer.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 24),
            searchContainer.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -24),

            scrollView.topAnchor.constraint(equalTo: searchContainer.bottomAnchor, constant: 12),
            scrollView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 24),
            scrollView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -24),
            scrollView.bottomAnchor.constraint(equalTo: footerDivider.topAnchor, constant: -12),

            documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),

            columnsContainer.topAnchor.constraint(equalTo: documentView.topAnchor, constant: 2),
            columnsContainer.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
            columnsContainer.trailingAnchor.constraint(equalTo: documentView.trailingAnchor),
            columnsContainer.bottomAnchor.constraint(equalTo: documentView.bottomAnchor, constant: -4),

            emptyStateLabel.topAnchor.constraint(equalTo: documentView.topAnchor, constant: 48),
            emptyStateLabel.leadingAnchor.constraint(equalTo: documentView.leadingAnchor, constant: 16),
            emptyStateLabel.trailingAnchor.constraint(equalTo: documentView.trailingAnchor, constant: -16),

            footerDivider.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            footerDivider.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            footerDivider.bottomAnchor.constraint(equalTo: footerView.topAnchor),

            footerView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            footerView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            footerView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
            footerView.heightAnchor.constraint(equalToConstant: 50),

            hintLabel.leadingAnchor.constraint(equalTo: footerView.leadingAnchor, constant: 24),
            hintLabel.centerYAnchor.constraint(equalTo: footerView.centerYAnchor),

            closeButton.trailingAnchor.constraint(equalTo: footerView.trailingAnchor, constant: -24),
            closeButton.centerYAnchor.constraint(equalTo: footerView.centerYAnchor),
        ])
    }

    private func rebuildShortcutColumns(filter rawQuery: String) {
        for view in leftColumnStack.arrangedSubviews {
            leftColumnStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for view in rightColumnStack.arrangedSubviews {
            rightColumnStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let filteredCategories = KeymapsCatalog.filter(query: rawQuery)

        if filteredCategories.isEmpty {
            columnsContainer.isHidden = true
            emptyStateLabel.stringValue = "No shortcuts matching \"\(trimmed)\""
            emptyStateLabel.isHidden = false
            return
        }

        columnsContainer.isHidden = false
        emptyStateLabel.isHidden = true

        var leftWeight = 0
        var rightWeight = 0
        for category in filteredCategories {
            let card = KeymapsCategoryCard(category: category)
            let weight = category.items.count + 2
            if leftWeight <= rightWeight {
                leftColumnStack.addArrangedSubview(card)
                card.widthAnchor.constraint(equalTo: leftColumnStack.widthAnchor).isActive = true
                leftWeight += weight
            } else {
                rightColumnStack.addArrangedSubview(card)
                card.widthAnchor.constraint(equalTo: rightColumnStack.widthAnchor).isActive = true
                rightWeight += weight
            }
        }

        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func dismiss() {
        if isPresentedAsSheet, let hostWindow {
            hostWindow.endSheet(panel)
            finishDismissal()
        } else {
            panel.orderOut(nil)
            finishDismissal()
        }
    }

    private func finishDismissal() {
        guard !hasDismissed else { return }
        hasDismissed = true
        onDismiss?()
    }

    @objc private func closeTapped() {
        dismiss()
    }
}

@MainActor
private final class KeymapsPanel: NSPanel {
    var onDismiss: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onDismiss?()
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onDismiss?()
    }
}

@MainActor
private final class KeymapsHeaderView: NSView, PhasmThemeRefreshable {
    private let iconBadge = NSView()
    private let iconView = NSImageView()
    private let onClose: () -> Void

    init(title: String, subtitle: String, onClose: @escaping () -> Void) {
        self.onClose = onClose
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        iconBadge.wantsLayer = true
        iconBadge.layer?.cornerRadius = PhasmRadius.m
        iconBadge.layer?.borderWidth = 1
        iconBadge.translatesAutoresizingMaskIntoConstraints = false

        iconView.image = PhasmIcons.lucide("keyboard", size: 17, fallbackSymbol: "keyboard")
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconBadge.addSubview(iconView)

        let titleLabel = PhasmThemedLabel(text: title, size: 17, weight: .semibold, role: .primary, wraps: false)
        let subtitleLabel = PhasmThemedLabel(text: subtitle, size: 12, weight: .regular, role: .secondary)

        let closeButton = PhasmHoverButton(
            symbolName: "xmark",
            lucideName: "x",
            iconSize: 14,
            cornerRadius: PhasmRadius.s,
            toolTip: "Close (Esc)"
        )
        closeButton.target = self
        closeButton.action = #selector(closeTapped)

        addSubview(iconBadge)
        addSubview(titleLabel)
        addSubview(subtitleLabel)
        addSubview(closeButton)

        NSLayoutConstraint.activate([
            iconBadge.topAnchor.constraint(equalTo: topAnchor),
            iconBadge.leadingAnchor.constraint(equalTo: leadingAnchor),
            iconBadge.widthAnchor.constraint(equalToConstant: 36),
            iconBadge.heightAnchor.constraint(equalToConstant: 36),

            iconView.centerXAnchor.constraint(equalTo: iconBadge.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconBadge.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 17),
            iconView.heightAnchor.constraint(equalToConstant: 17),

            closeButton.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 26),
            closeButton.heightAnchor.constraint(equalToConstant: 26),

            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: -1),
            titleLabel.leadingAnchor.constraint(equalTo: iconBadge.trailingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -8),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -8),
            subtitleLabel.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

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

    func refreshTheme() {
        applyAppearance()
    }

    private func applyAppearance() {
        iconBadge.layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedCGColor(in: self)
        iconBadge.layer?.borderColor = PhasmColors.hairline.resolvedCGColor(in: self)
        iconView.contentTintColor = PhasmColors.accentBlue
    }

    @objc private func closeTapped() {
        onClose()
    }
}

@MainActor
private final class KeymapsSearchBarView: NSView, PhasmThemeRefreshable {
    let textField = NSTextField()
    var onClear: (() -> Void)?

    private let iconView = NSImageView()
    private let clearButton = PhasmHoverButton(
        symbolName: "xmark",
        lucideName: "x",
        iconSize: 12,
        cornerRadius: PhasmRadius.xs,
        toolTip: "Clear Filter"
    )

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.m
        layer?.borderWidth = 1

        iconView.image = PhasmIcons.lucide("search", size: 13, fallbackSymbol: "magnifyingglass")
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        textField.isBordered = false
        textField.drawsBackground = false
        textField.focusRingType = .none
        textField.font = .systemFont(ofSize: 12.5, weight: .regular)
        textField.lineBreakMode = .byTruncatingTail
        textField.usesSingleLineMode = true
        textField.translatesAutoresizingMaskIntoConstraints = false

        clearButton.isHidden = true
        clearButton.target = self
        clearButton.action = #selector(clearTapped)

        addSubview(iconView)
        addSubview(textField)
        addSubview(clearButton)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 32),

            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 13),
            iconView.heightAnchor.constraint(equalToConstant: 13),

            textField.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
            textField.trailingAnchor.constraint(equalTo: clearButton.leadingAnchor, constant: -6),
            textField.centerYAnchor.constraint(equalTo: centerYAnchor),

            clearButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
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

    func updateClearButtonVisibility() {
        clearButton.isHidden = textField.stringValue.isEmpty
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    func refreshTheme() {
        applyAppearance()
    }

    private func applyAppearance() {
        layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedCGColor(in: self)
        layer?.borderColor = PhasmColors.hairline.resolvedCGColor(in: self)
        iconView.contentTintColor = PhasmColors.textSecondary
        textField.textColor = PhasmColors.textPrimary
        textField.placeholderAttributedString = NSAttributedString(
            string: "Filter shortcuts by action or key...",
            attributes: [
                .font: NSFont.systemFont(ofSize: 12.5, weight: .regular),
                .foregroundColor: PhasmColors.textTertiary,
            ]
        )
    }

    @objc private func clearTapped() {
        onClear?()
    }
}

@MainActor
private final class KeymapsCategoryCard: NSView, PhasmThemeRefreshable {
    private let iconView = NSImageView()
    private let divider = PhasmHairlineView()

    init(category: ShortcutCategory) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.m
        layer?.borderWidth = 1

        iconView.image = PhasmIcons.lucide(
            category.lucideName,
            size: 13,
            fallbackSymbol: category.fallbackSymbol
        )
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        let titleLabel = PhasmThemedLabel(
            text: category.title,
            size: 12,
            weight: .semibold,
            role: .primary,
            wraps: false
        )

        let headerRow = NSStackView(views: [iconView, titleLabel])
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 6
        headerRow.translatesAutoresizingMaskIntoConstraints = false

        let rowsStack = NSStackView()
        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = 6
        rowsStack.translatesAutoresizingMaskIntoConstraints = false

        for item in category.items {
            let row = Self.makeShortcutRow(item)
            rowsStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
        }

        addSubview(headerRow)
        addSubview(divider)
        addSubview(rowsStack)

        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 13),
            iconView.heightAnchor.constraint(equalToConstant: 13),

            headerRow.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            headerRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            headerRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),

            divider.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 8),
            divider.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            divider.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),

            rowsStack.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 8),
            rowsStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            rowsStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            rowsStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])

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

    func refreshTheme() {
        applyAppearance()
    }

    private func applyAppearance() {
        layer?.backgroundColor = PhasmColors.elevatedSurface.resolvedCGColor(in: self)
        layer?.borderColor = PhasmColors.hairline.resolvedCGColor(in: self)
        iconView.contentTintColor = PhasmColors.accentBlue
    }

    private static func makeShortcutRow(_ item: ShortcutItem) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false

        let actionLabel = PhasmThemedLabel(
            text: item.action,
            size: 11.5,
            weight: .regular,
            role: .secondary,
            wraps: false
        )
        actionLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let keysStack = NSStackView(views: item.keys.map { KeymapsKeycapView(text: $0) })
        keysStack.orientation = .horizontal
        keysStack.alignment = .centerY
        keysStack.spacing = 4
        keysStack.translatesAutoresizingMaskIntoConstraints = false
        keysStack.setContentHuggingPriority(.required, for: .horizontal)
        keysStack.setContentCompressionResistancePriority(.required, for: .horizontal)

        row.addSubview(actionLabel)
        row.addSubview(keysStack)

        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 20),

            actionLabel.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            actionLabel.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            actionLabel.trailingAnchor.constraint(lessThanOrEqualTo: keysStack.leadingAnchor, constant: -8),

            keysStack.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            keysStack.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            keysStack.topAnchor.constraint(greaterThanOrEqualTo: row.topAnchor),
            keysStack.bottomAnchor.constraint(lessThanOrEqualTo: row.bottomAnchor),
        ])

        return row
    }
}

@MainActor
private final class KeymapsKeycapView: NSView, PhasmThemeRefreshable {
    private let label = NSTextField(labelWithString: "")

    init(text: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = PhasmRadius.xs
        layer?.borderWidth = 1
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)

        label.stringValue = text
        label.font = .monospacedSystemFont(ofSize: 10.5, weight: .medium)
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)

        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
        ])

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

    func refreshTheme() {
        applyAppearance()
    }

    private func applyAppearance() {
        layer?.backgroundColor = PhasmColors.pillFill.resolvedCGColor(in: self)
        layer?.borderColor = PhasmColors.pillBorder.resolvedCGColor(in: self)
        label.textColor = PhasmColors.textPrimary
    }
}
